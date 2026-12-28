import pino from 'pino';
import { buildApi } from './api.js';
import { RampRunner } from './ramp.js';
import { Scheduler } from './scheduler.js';
import { ScheduleStore } from './store.js';
import { MockTransport, type BedTransport } from './transport.js';

const log = pino({ name: 'main' });

function requireEnv(key: string): string {
  const v = process.env[key];
  if (!v) throw new Error(`Missing env var ${key}`);
  return v;
}

async function buildTransport(): Promise<BedTransport> {
  const kind = process.env.TRANSPORT ?? 'bluetooth';
  switch (kind) {
    case 'bluetooth': return new (await import('./noble.js')).NobleTransport();
    case 'mock': return new MockTransport(true, (c) => log.info({ c }, 'mock bed'));
    case 'esp32': return new (await import('./esphome.js')).EsphomeBridge({
      host: requireEnv('ESPHOME_HOST'),
      port: process.env.ESPHOME_PORT ? Number(process.env.ESPHOME_PORT) : undefined,
      password: process.env.ESPHOME_PASSWORD,
      encryptionKey: process.env.ESPHOME_ENCRYPTION_KEY,
      bedAddress: requireEnv('REVERIE_BLE_ADDRESS'),
    });
    default: throw new Error(`Unknown TRANSPORT "${kind}" (bluetooth, esp32 or mock)`);
  }
}

async function main() {
  const token = requireEnv('API_TOKEN');
  if (token === 'change-me') throw new Error('Set a real API_TOKEN in .env');

  const bed = await buildTransport();
  await bed.start();

  const store = new ScheduleStore(process.env.SCHEDULES_FILE ?? './data/schedules.json');
  await store.load();
  const ramp = new RampRunner(bed, process.env.RAMP_FILE ?? './data/ramp.json');
  await ramp.load();
  const scheduler = new Scheduler(store, bed, ramp);
  scheduler.reload();

  const port = process.env.PORT ? Number(process.env.PORT) : 8080;
  await buildApi(token, { store, scheduler, bed, ramp }).listen({ port, host: '0.0.0.0' });
  ramp.startTimer();
  log.info({ transport: bed.name, port }, 'Reverie bridge ready');
}

main().catch((err) => {
  log.error({ err }, 'fatal');
  process.exit(1);
});
