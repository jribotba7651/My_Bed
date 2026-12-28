/**
 * Night descent: lowers head and feet a little at a time so the bed is flat by a chosen hour.
 *
 * Safety rules:
 *  - After the optional move to the starting position, it only ever goes down.
 *  - One move never drops more than MAX_DROP points, even when catching up.
 *  - Raised by hand during the night: it re-plans from there. Raised after the end time: it lets go.
 *  - If it could not reach the bed until long after the end time, it gives up instead of moving.
 */
import { promises as fs } from 'node:fs';
import { dirname } from 'node:path';
import pino from 'pino';
import type { CommandKind } from './reverie.js';
import type { BedTransport } from './transport.js';

const log = pino({ name: 'ramp' });

export const MAX_DROP = 5;
export const PREFERRED_GAP_MIN = 10; // fewer motor starts
const START_WINDOW_MIN = 10;
const GIVE_UP_AFTER_END_MIN = 60;
const RAISED_BY_HAND = 3;
const MIN = 60_000;

export interface RampProgram {
  enabled: boolean;
  startHour: number; startMinute: number;
  endHour: number; endMinute: number;
  /** bit 0 = Sunday .. bit 6 = Saturday, for the day the descent starts */
  daysOfWeekMask: number;
  head: number; // 0-100
  feet: number;
  /** true: put the bed at head/feet when starting. false: start from wherever the bed says it is. */
  moveToStart: boolean;
}

export interface Pair { head: number; feet: number }

export interface RampRun {
  startedAt: number;
  endAt: number;
  from: Pair;
  fromAt: number;
  last: Pair;
  lastMoveAt: number;
  moves: number;
  status: 'starting' | 'running' | 'done' | 'stopped' | 'failed';
  note?: string;
  lastError?: string;
  positionReported: boolean;
}

interface Persisted { program: RampProgram | null; run: RampRun | null; lastStartedDay: string | null }

export function validateProgram(p: any): RampProgram {
  const int = (key: string, max: number) => {
    const v = p?.[key];
    if (!Number.isInteger(v) || v < 0 || v > max) throw new Error(`${key} must be an integer 0-${max}`);
    return v as number;
  };
  return {
    enabled: p?.enabled === true,
    startHour: int('startHour', 23), startMinute: int('startMinute', 59),
    endHour: int('endHour', 23), endMinute: int('endMinute', 59),
    daysOfWeekMask: int('daysOfWeekMask', 127),
    head: int('head', 100), feet: int('feet', 100),
    moveToStart: p?.moveToStart !== false,
  };
}

/** Next time the clock reads hour:minute strictly after `after`, in local time. */
export function nextClock(after: number, hour: number, minute: number): number {
  const d = new Date(after);
  d.setHours(hour, minute, 0, 0);
  if (d.getTime() <= after) d.setDate(d.getDate() + 1);
  return d.getTime();
}

export function planAt(run: Pick<RampRun, 'from' | 'fromAt' | 'endAt'>, now: number): Pair {
  const span = run.endAt - run.fromAt;
  const left = span <= 0 ? 0 : Math.max(0, Math.min(1, (run.endAt - now) / span));
  return { head: Math.ceil(run.from.head * left), feet: Math.ceil(run.from.feet * left) };
}

/** Minutes between moves: 10 when possible, shorter if that would mean drops over MAX_DROP. */
export function gapMinutes(run: Pick<RampRun, 'from' | 'fromAt' | 'endAt'>): number {
  const range = Math.max(run.from.head, run.from.feet);
  if (range === 0) return PREFERRED_GAP_MIN;
  const minutes = (run.endAt - run.fromAt) / MIN;
  return Math.max(1, Math.min(PREFERRED_GAP_MIN, Math.floor((minutes * (MAX_DROP - 1)) / range)));
}

const dayKey = (t: number) => {
  const d = new Date(t);
  return `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}`;
};

export class RampRunner {
  private state: Persisted = { program: null, run: null, lastStartedDay: null };
  private timer?: NodeJS.Timeout;
  private busy: Promise<void> = Promise.resolve();
  /** Bumped by stop() so a tick that is mid-flight knows not to move anything else. */
  private generation = 0;

  constructor(
    private transport: BedTransport,
    private path: string | null,
    private now: () => number = Date.now,
  ) {}

  async load(): Promise<void> {
    if (!this.path) return;
    try {
      this.state = { ...this.state, ...JSON.parse(await fs.readFile(this.path, 'utf8')) };
    } catch (err: any) {
      if (err.code !== 'ENOENT') throw err;
    }
  }

  startTimer(): void {
    this.timer = setInterval(() => { void this.tick(); }, MIN / 2);
    void this.tick();
  }

  stopTimer(): void { clearInterval(this.timer); }

  get program() { return this.state.program; }
  get run() { return this.state.run; }
  get active(): boolean {
    return this.state.run?.status === 'running' || this.state.run?.status === 'starting';
  }

  status() {
    const run = this.state.run;
    return {
      program: this.state.program,
      run: run && {
        ...run,
        gapMinutes: gapMinutes(run),
        target: this.active ? planAt(run, this.now()) : run.last,
      },
    };
  }

  async setProgram(program: RampProgram): Promise<void> {
    this.state.program = program;
    await this.save();
  }

  async startNow(program: RampProgram): Promise<void> {
    await this.begin(program);
    await this.tick();
  }

  async stop(note = 'Parada desde el teléfono'): Promise<void> {
    this.generation++;
    if (this.active) {
      this.state.run!.status = 'stopped';
      this.state.run!.note = note;
      await this.save();
    }
  }

  /** Call after any manual command, so the descent does not fight what the person just did. */
  async noteManual(command: CommandKind): Promise<void> {
    if (!this.active) return;
    const run = this.state.run!;
    switch (command.kind) {
      case 'headMove': return this.rebase({ ...run.last, head: command.value });
      case 'feetMove': return this.rebase({ ...run.last, feet: command.value });
      case 'flat': return this.rebase({ head: 0, feet: 0 });
      case 'motorStop': return this.stop('Parada con el botón de parar');
      case 'zeroG': case 'antiSnore': case 'recallMemory':
        return this.stop('Cambiaste la cama a mano, así que paré la bajada');
      default: return;
    }
  }

  tick(): Promise<void> {
    const run = this.busy.then(() => this.step()).catch((err) => log.error({ err }, 'tick failed'));
    this.busy = run;
    return run;
  }

  private async rebase(to: Pair): Promise<void> {
    const run = this.state.run!;
    run.from = { ...to };
    run.last = { ...to };
    run.fromAt = this.now();
    run.lastMoveAt = this.now();
    run.status = 'running';
    await this.save();
  }

  private async begin(program: RampProgram): Promise<void> {
    const now = this.now();
    const from = { head: program.head, feet: program.feet };
    this.generation++;
    this.state.lastStartedDay = dayKey(now);
    this.state.run = {
      startedAt: now, endAt: nextClock(now, program.endHour, program.endMinute),
      from, fromAt: now, last: { ...from }, lastMoveAt: 0, moves: 0,
      status: 'starting', positionReported: false,
      note: program.moveToStart ? undefined : 'from-current',
    };
    await this.save();
  }

  private async maybeAutoStart(): Promise<void> {
    const p = this.state.program;
    if (!p?.enabled || this.active) return;
    const now = this.now();
    const start = new Date(now);
    start.setHours(p.startHour, p.startMinute, 0, 0);
    // Just after midnight, a 23:55 start belongs to yesterday.
    if (start.getTime() > now) start.setDate(start.getDate() - 1);
    if (now - start.getTime() >= START_WINDOW_MIN * MIN) return;
    if ((p.daysOfWeekMask & (1 << start.getDay())) === 0) return;
    if (this.state.lastStartedDay === dayKey(start.getTime())) return;
    await this.begin(p);
    this.state.lastStartedDay = dayKey(start.getTime());
    await this.save();
  }

  private async step(): Promise<void> {
    await this.maybeAutoStart();
    if (!this.active) return;
    const run = this.state.run!;
    const generation = this.generation;
    const stale = () => generation !== this.generation || !this.active;
    const now = this.now();

    if (now > run.endAt + GIVE_UP_AFTER_END_MIN * MIN) {
      run.status = 'failed';
      run.note = 'No pude terminar a tiempo, así que dejé la cama como estaba';
      return this.save();
    }

    try {
      if (run.status === 'starting') {
        if (run.note === 'from-current') {
          const pos = await this.transport.readPosition();
          if (stale()) return;
          if (!pos) {
            run.status = 'failed';
            run.note = 'La cama no dice en qué posición está. Activa "ponerla en esta posición al empezar"';
            return this.save();
          }
          run.from = { head: pos.head, feet: pos.feet };
          run.positionReported = true;
        } else {
          await this.transport.send(moves(run.from));
          if (stale()) return;
          run.lastMoveAt = this.now();
        }
        run.last = { ...run.from };
        run.status = 'running';
        run.note = undefined;
        run.lastError = undefined;
        return this.save();
      }

      const flat = run.last.head === 0 && run.last.feet === 0;
      if (flat) {
        run.status = 'done';
        return this.save();
      }

      const plan = planAt(run, now);
      const behind = Math.max(run.last.head - plan.head, run.last.feet - plan.feet);
      if (behind <= 0) return;
      const catchingUp = behind > MAX_DROP || now >= run.endAt;
      const gap = catchingUp ? 1 : gapMinutes(run);
      if (now - run.lastMoveAt < gap * MIN) return;

      const pos = await this.transport.readPosition();
      if (stale()) return;
      let current = run.last;
      if (pos) {
        run.positionReported = true;
        if (pos.head > run.last.head + RAISED_BY_HAND || pos.feet > run.last.feet + RAISED_BY_HAND) {
          if (now >= run.endAt) {
            // Awake and sitting up after the end time: leave the bed alone.
            run.last = { head: pos.head, feet: pos.feet };
            run.status = 'done';
            run.note = 'Subiste la cama después de la hora final, así que la dejé ahí';
            return this.save();
          }
          log.info({ pos, last: run.last }, 'raised by hand, re-planning from here');
          return this.rebase({ head: pos.head, feet: pos.feet });
        }
        // Lowered by hand: accept it, never push back up.
        current = { head: Math.min(run.last.head, pos.head), feet: Math.min(run.last.feet, pos.feet) };
      }

      const next = {
        head: Math.max(Math.min(plan.head, current.head), current.head - MAX_DROP),
        feet: Math.max(Math.min(plan.feet, current.feet), current.feet - MAX_DROP),
      };
      const cmds: CommandKind[] = [];
      if (next.head < current.head) cmds.push({ kind: 'headMove', value: next.head });
      if (next.feet < current.feet) cmds.push({ kind: 'feetMove', value: next.feet });
      if (cmds.length) {
        await this.transport.send(cmds);
        run.moves++;
        run.lastMoveAt = this.now();
        log.info({ next }, 'lowered');
      }
      if (stale()) return this.save();
      run.last = next;
      run.lastError = undefined;
      if (next.head === 0 && next.feet === 0) run.status = 'done';
      await this.save();
    } catch (err: any) {
      if (stale()) return;
      run.lastError = String(err?.message ?? err); // retried on the next tick
      log.warn({ err }, 'could not reach the bed, will retry');
      await this.save();
    }
  }

  private async save(): Promise<void> {
    if (!this.path) return;
    await fs.mkdir(dirname(this.path), { recursive: true });
    const tmp = `${this.path}.tmp`;
    await fs.writeFile(tmp, JSON.stringify(this.state, null, 2));
    await fs.rename(tmp, this.path);
  }
}

function moves(p: Pair): CommandKind[] {
  return [{ kind: 'headMove', value: p.head }, { kind: 'feetMove', value: p.feet }];
}
