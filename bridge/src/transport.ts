import type { CommandKind } from './reverie.js';

export interface BedPosition { head: number; feet: number; at: number }

/** Anything that can deliver commands to the bed. */
export interface BedTransport {
  readonly name: string;
  start(): Promise<void>;
  /** Resolves once the commands were written. Rejects if the bed was unreachable. */
  send(commands: CommandKind[]): Promise<void>;
  /** Position reported by the bed itself, or null when the bed does not report one. */
  readPosition(): Promise<BedPosition | null>;
}

/** Pretend bed for trying the app and the night descent without moving anything. */
export class MockTransport implements BedTransport {
  readonly name = 'mock';
  readonly sent: CommandKind[] = [];
  head = 0;
  feet = 0;
  failing = false;

  constructor(private reportsPosition = true, private log?: (c: CommandKind) => void) {}

  async start(): Promise<void> {}

  async send(commands: CommandKind[]): Promise<void> {
    if (this.failing) throw new Error('mock: bed unreachable');
    for (const c of commands) {
      this.sent.push(c);
      this.log?.(c);
      if (c.kind === 'headMove') this.head = c.value;
      if (c.kind === 'feetMove') this.feet = c.value;
      if (c.kind === 'flat') this.head = this.feet = 0;
    }
  }

  async readPosition(): Promise<BedPosition | null> {
    if (this.failing) throw new Error('mock: bed unreachable');
    return this.reportsPosition ? { head: this.head, feet: this.feet, at: Date.now() } : null;
  }
}
