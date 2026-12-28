import Fastify, { type FastifyInstance } from 'fastify';
import { timingSafeEqual } from 'node:crypto';
import { validateProgram, type RampRunner } from './ramp.js';
import { payloadFor, type CommandKind } from './reverie.js';
import type { Scheduler } from './scheduler.js';
import type { ScheduleRecord, ScheduleStore } from './store.js';
import type { BedTransport } from './transport.js';

export interface ApiDeps { store: ScheduleStore; scheduler: Scheduler; bed: BedTransport; ramp: RampRunner }

function sameToken(a: string, b: string): boolean {
  const x = Buffer.from(a), y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
}

function validCommand(c: any): c is CommandKind {
  try {
    const payload = payloadFor(c);
    return Array.isArray(payload) && payload.every((b) => Number.isInteger(b));
  } catch { return false; }
}

export function buildApi(token: string, deps: ApiDeps, logger = true): FastifyInstance {
  const app = Fastify({ logger });
  const { store, scheduler, bed, ramp } = deps;

  app.addHook('onRequest', async (req, reply) => {
    if (!sameToken(req.headers.authorization ?? '', `Bearer ${token}`)) {
      return reply.code(401).send({ error: 'unauthorized' });
    }
  });

  app.get('/health', async () => ({ ok: true, transport: bed.name }));

  app.get('/schedules', async () => store.list());
  app.put<{ Body: { schedules: ScheduleRecord[] } }>('/schedules', async (req) => {
    await store.replaceAll(req.body.schedules);
    scheduler.reload();
    return { count: req.body.schedules.length };
  });
  app.post<{ Body: ScheduleRecord }>('/schedules', async (req) => {
    await store.upsert(req.body);
    scheduler.reload();
    return req.body;
  });
  app.delete<{ Params: { id: string } }>('/schedules/:id', async (req) => {
    await store.remove(req.params.id);
    scheduler.reload();
    return { ok: true };
  });

  app.post<{ Body: { command: CommandKind } }>('/command', async (req, reply) => {
    const command = req.body?.command;
    if (!validCommand(command)) return reply.code(400).send({ error: 'invalid command' });
    // Cancel the descent before touching Bluetooth: "stop" must work even if the bed is unreachable.
    if (command.kind === 'motorStop') await ramp.noteManual(command);
    try {
      await bed.send([command]);
    } catch (err: any) {
      return reply.code(503).send({ error: String(err?.message ?? err) });
    }
    if (command.kind !== 'motorStop') await ramp.noteManual(command);
    return { ok: true };
  });

  app.get('/position', async (_req, reply) => {
    try {
      return { position: await bed.readPosition() };
    } catch (err: any) {
      return reply.code(503).send({ error: String(err?.message ?? err) });
    }
  });

  app.get('/ramp', async () => ramp.status());
  app.put<{ Body: unknown }>('/ramp', async (req, reply) => {
    try {
      await ramp.setProgram(validateProgram(req.body));
    } catch (err: any) { return reply.code(400).send({ error: err.message }); }
    return ramp.status();
  });
  app.post<{ Body: unknown }>('/ramp/start', async (req, reply) => {
    let program;
    try { program = validateProgram(req.body); }
    catch (err: any) { return reply.code(400).send({ error: err.message }); }
    // Reply right away; reaching the bed can take 20 s. The app polls GET /ramp.
    ramp.startNow(program).catch((err) => app.log.error(err));
    return { ok: true };
  });
  app.post('/ramp/stop', async () => {
    await ramp.stop();
    bed.send([{ kind: 'motorStop' }]).catch((err) => app.log.warn(err));
    return ramp.status();
  });

  return app;
}
