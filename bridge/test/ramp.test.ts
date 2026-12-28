import assert from 'node:assert/strict';
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { buildApi } from '../src/api.js';
import { MAX_DROP, RampRunner, type RampProgram } from '../src/ramp.js';
import { bufferFor, parseStatus } from '../src/reverie.js';
import { Scheduler } from '../src/scheduler.js';
import { ScheduleStore } from '../src/store.js';
import { MockTransport } from '../src/transport.js';

const MIN = 60_000;
const program: RampProgram = {
  enabled: true, startHour: 22, startMinute: 30, endHour: 6, endMinute: 30,
  daysOfWeekMask: 127, head: 40, feet: 20, moveToStart: true,
};
const evening = new Date(2026, 11, 28, 22, 0).getTime(); // Monday

function rig(opts: { reports?: boolean; path?: string } = {}) {
  const clock = { t: evening };
  const bed = new MockTransport(opts.reports ?? true);
  const ramp = new RampRunner(bed, opts.path ?? null, () => clock.t);
  const history: { t: number; head: number; feet: number }[] = [];
  const run = async (until: number, r = ramp) => {
    while (clock.t < until) {
      clock.t += MIN / 2;
      await r.tick();
      const prev = history.at(-1);
      if (!prev || prev.head !== bed.head || prev.feet !== bed.feet) {
        history.push({ t: clock.t, head: bed.head, feet: bed.feet });
      }
    }
  };
  return { clock, bed, ramp, run, history };
}
const at = (day: number, h: number, m = 0) => new Date(2026, 11, day, h, m).getTime();

for (const reports of [true, false]) {
  test(`normal night, position reports: ${reports}`, async () => {
    const { bed, ramp, run, history } = rig({ reports });
    await ramp.setProgram(program);
    await run(at(28, 22, 29));
    assert.equal(bed.sent.length, 0);
    await run(at(28, 22, 32));
    assert.deepEqual([bed.head, bed.feet], [40, 20]);
    await run(at(29, 2, 30));
    assert.ok(Math.abs(bed.head - 20) <= 1, `halfway head=${bed.head}`);
    await run(at(29, 6, 32));
    assert.deepEqual([bed.head, bed.feet], [0, 0]);
    assert.equal(ramp.run!.status, 'done');
    const moves = history.filter((h) => h.head <= 40).slice(1);
    for (let i = 2; i < moves.length; i++) {
      assert.ok(moves[i - 1]!.head - moves[i]!.head <= 1, 'one point at a time');
      assert.ok(moves[i]!.head <= moves[i - 1]!.head, 'never up');
    }
    assert.ok(ramp.run!.moves <= 49, `moves=${ramp.run!.moves}`);
    console.log(`   moves in the night: ${ramp.run!.moves}`);
    const n = bed.sent.length;
    await run(at(29, 12));
    assert.equal(bed.sent.length, n, 'quiet after finishing');
    await run(at(29, 22, 32));
    assert.equal(bed.head, 40, 'starts again next night');
  });
}

test('stop holds the bed and it does not restart the same night', async () => {
  const { bed, ramp, run } = rig();
  await ramp.setProgram(program);
  await run(at(28, 22, 33));
  await ramp.stop();
  await run(at(29, 7));
  assert.equal(bed.head, 40);
  assert.equal(ramp.run!.status, 'stopped');
});

test('unreachable for two hours: catches up gently', async () => {
  const { bed, ramp, run, history } = rig();
  await ramp.setProgram(program);
  await run(at(29, 1));
  bed.failing = true;
  await run(at(29, 4));
  assert.ok(ramp.run!.lastError);
  bed.failing = false;
  await run(at(29, 6, 35));
  assert.deepEqual([bed.head, bed.feet], [0, 0]);
  for (let i = 2; i < history.length; i++) assert.ok(history[i - 1]!.head - history[i]!.head <= MAX_DROP);
});

test('unreachable until long after the end: gives up', async () => {
  const { bed, ramp, run } = rig();
  await ramp.setProgram(program);
  await run(at(29, 1));
  bed.failing = true;
  await run(at(29, 8));
  bed.failing = false;
  const h = bed.head;
  await run(at(29, 10));
  assert.equal(bed.head, h);
  assert.equal(ramp.run!.status, 'failed');
});

test('restart in the middle of the night resumes', async () => {
  const path = join(mkdtempSync(join(tmpdir(), 'ramp-')), 'ramp.json');
  const { clock, bed, ramp, run } = rig({ path });
  await ramp.setProgram(program);
  await run(at(29, 2));
  const before = bed.head;
  const again = new RampRunner(bed, path, () => clock.t);
  await again.load();
  await run(at(29, 2, 30), again);
  assert.ok(bed.head <= before && bed.head >= before - 4);
  await run(at(29, 6, 32), again);
  assert.equal(bed.head, 0);
});

test('lowered with the remote: never pushed back up', async () => {
  const { bed, ramp, run } = rig();
  await ramp.setProgram(program);
  await run(at(29, 0));
  bed.head = 5; bed.feet = 0;
  let max = 0;
  for (let t = at(29, 0); t < at(29, 6, 32); t += 5 * MIN) { await run(t); max = Math.max(max, bed.head); }
  assert.ok(max <= 5, `max=${max}`);
});

test('raised with the remote mid-night: re-plans and still ends flat', async () => {
  const { bed, ramp, run } = rig();
  await ramp.setProgram(program);
  await run(at(29, 3));
  bed.head = 60;
  await run(at(29, 3, 30));
  assert.ok(bed.head > 50);
  await run(at(29, 6, 40));
  assert.deepEqual([bed.head, bed.feet], [0, 0]);
});

test('start from the current position needs a bed that reports it', async () => {
  const a = rig(); a.bed.head = 30;
  await a.ramp.startNow({ ...program, moveToStart: false });
  assert.equal(a.bed.sent.length, 0);
  assert.equal(a.ramp.run!.from.head, 30);
  const b = rig({ reports: false });
  await b.ramp.startNow({ ...program, moveToStart: false });
  assert.equal(b.ramp.run!.status, 'failed');
  assert.equal(b.bed.sent.length, 0);
});

test('steep short descent keeps every drop small', async () => {
  const { ramp, run, history } = rig();
  await ramp.setProgram({ ...program, head: 100, endHour: 0, endMinute: 0 });
  await run(at(29, 0, 5));
  assert.equal(history.at(-1)!.head, 0);
  for (let i = 2; i < history.length; i++) assert.ok(history[i - 1]!.head - history[i]!.head <= MAX_DROP);
});

test('day mask and start after midnight window', async () => {
  const { bed, ramp, run } = rig();
  await ramp.setProgram({ ...program, daysOfWeekMask: 1 << 2 }); // Tuesday only
  await run(at(29, 7));
  assert.equal(bed.sent.length, 0);
  await run(at(29, 22, 32));
  assert.equal(bed.head, 40);
});

test('protocol bytes match smartbed-mqtt', () => {
  assert.equal(bufferFor({ kind: 'headMove', value: 40 }).toString('hex'), '5551282c');
  assert.equal(bufferFor({ kind: 'flat' }).toString('hex'), '550550');
  assert.equal(bufferFor({ kind: 'massageWave', value: 2 }).toString('hex'), '554217');
  assert.deepEqual(parseStatus(Buffer.from([0x55, 0, 40, 20, 0, 0, 0, 0, 0])), { head: 40, feet: 20 });
  assert.equal(parseStatus(Buffer.from([1, 2])), null);
});

test('api: auth, validation, manual changes', async () => {
  const { bed, ramp } = rig();
  const store = new ScheduleStore('/dev/null');
  const app = buildApi('t', { store, bed, ramp, scheduler: new Scheduler(store, bed, ramp) }, false);
  const headers = { authorization: 'Bearer t' };
  const post = (url: string, payload: object) => app.inject({ method: 'POST', url, headers, payload });
  assert.equal((await app.inject({ url: '/ramp' })).statusCode, 401);
  assert.equal((await app.inject({ method: 'POST', url: '/command', payload: { command: { kind: 'flat' } } })).statusCode, 401);
  assert.equal(bed.sent.length, 0);
  assert.equal((await post('/command', { command: { kind: 'headMove' } })).statusCode, 400);
  assert.equal((await post('/command', { command: { kind: 'nope' } })).statusCode, 400);
  assert.equal((await post('/ramp/start', { ...program, head: 400 })).statusCode, 400);
  assert.equal((await post('/ramp/start', program)).statusCode, 200);
  await ramp.tick();
  assert.equal(ramp.active, true);
  bed.failing = true;
  assert.equal((await post('/command', { command: { kind: 'motorStop' } })).statusCode, 503);
  assert.equal(ramp.active, false, 'stop cancels even when the bed is unreachable');
});
