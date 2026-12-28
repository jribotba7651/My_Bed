import pino from 'pino';
import type { Characteristic, Peripheral } from '@stoprocent/noble';
import {
  REVERIE_SERVICE_UUID, REVERIE_WRITE_CHARACTERISTIC_UUID, bufferFor, parseStatus, type CommandKind,
} from './reverie.js';
import type { BedPosition, BedTransport } from './transport.js';

const log = pino({ name: 'bluetooth' });
const SERVICE = REVERIE_SERVICE_UUID.replaceAll('-', '');
const CHARACTERISTIC = REVERIE_WRITE_CHARACTERISTIC_UUID.replaceAll('-', '');

const SCAN_TIMEOUT_MS = 20_000;
const POSITION_WAIT_MS = 2_000;
// The bed is assumed to accept one connection at a time, so let go quickly and leave it free
// for the phone and the original Reverie app.
const IDLE_DISCONNECT_MS = 8_000;

const sleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));

function withTimeout<T>(p: Promise<T>, ms: number, message: string): Promise<T> {
  let timer: NodeJS.Timeout;
  return Promise.race([
    p,
    new Promise<never>((_, reject) => { timer = setTimeout(() => reject(new Error(message)), ms); }),
  ]).finally(() => clearTimeout(timer));
}

/** Talks to the bed with this computer's own Bluetooth radio. No ESP32 needed. */
export class NobleTransport implements BedTransport {
  readonly name = 'bluetooth';
  private noble: any;
  private peripheral?: Peripheral;
  private characteristic?: Characteristic;
  private position: BedPosition | null = null;
  private idleTimer?: NodeJS.Timeout;
  private queue: Promise<unknown> = Promise.resolve();

  async start(): Promise<void> {
    // Loaded lazily so the ESP32 and mock modes never touch Bluetooth.
    const mod: any = await import('@stoprocent/noble');
    this.noble = mod.default ?? mod;
    this.noble.on('stateChange', (s: string) => log.info({ state: s }, 'bluetooth adapter'));
  }

  send(commands: CommandKind[]): Promise<void> {
    return this.exclusive(async () => {
      const ch = await this.connect();
      const withoutResponse = ch.properties.includes('writeWithoutResponse');
      for (const [i, command] of commands.entries()) {
        if (i > 0) await sleep(1_500); // let one motor finish its small move before the next
        const data = bufferFor(command);
        log.info({ command, hex: data.toString('hex') }, 'write');
        await withTimeout(ch.writeAsync(data, withoutResponse), 5_000, 'La cama no aceptó el comando');
      }
      await sleep(300);
    });
  }

  readPosition(): Promise<BedPosition | null> {
    return this.exclusive(async () => {
      this.position = null;
      await this.disconnect(); // a fresh subscription is the best chance of a fresh report
      await this.connect();
      const deadline = Date.now() + POSITION_WAIT_MS;
      while (!this.position && Date.now() < deadline) await sleep(100);
      return this.position;
    });
  }

  private exclusive<T>(job: () => Promise<T>): Promise<T> {
    const run = this.queue.then(async () => {
      clearTimeout(this.idleTimer);
      try {
        return await job();
      } catch (err) {
        await this.disconnect();
        throw err;
      } finally {
        this.idleTimer = setTimeout(() => { void this.exclusiveDisconnect(); }, IDLE_DISCONNECT_MS);
      }
    });
    this.queue = run.catch(() => undefined);
    return run;
  }

  private exclusiveDisconnect(): Promise<void> {
    const run = this.queue.then(() => this.disconnect());
    this.queue = run.catch(() => undefined);
    return run;
  }

  private async connect(): Promise<Characteristic> {
    if (this.characteristic && this.peripheral?.state === 'connected') return this.characteristic;

    await withTimeout(this.noble.waitForPoweredOnAsync(10_000), 11_000,
      'Bluetooth apagado o sin permiso en esta computadora');
    const peripheral = await this.find();
    this.peripheral = peripheral;
    peripheral.once('disconnect', () => {
      if (this.peripheral === peripheral) { this.characteristic = undefined; this.peripheral = undefined; }
    });
    await withTimeout(peripheral.connectAsync(), 10_000, 'No pude conectar con la cama');
    const { characteristics } = await withTimeout(
      peripheral.discoverSomeServicesAndCharacteristicsAsync([SERVICE], [CHARACTERISTIC]),
      10_000, 'La cama no respondió al conectar');
    const ch = characteristics[0];
    if (!ch) throw new Error('Esta cama no usa el protocolo Reverie que conocemos');
    this.characteristic = ch;

    if (ch.properties.includes('notify') || ch.properties.includes('indicate')) {
      ch.on('data', (data: Buffer) => {
        log.info({ hex: data.toString('hex') }, 'report from bed');
        const parsed = parseStatus(data);
        if (parsed) this.position = { ...parsed, at: Date.now() };
      });
      await withTimeout(ch.subscribeAsync(), 5_000, 'No pude escuchar a la cama')
        .catch((err) => log.warn({ err }, 'no position reports'));
    }
    return ch;
  }

  private async find(): Promise<Peripheral> {
    let onDiscover: (p: Peripheral) => void = () => {};
    try {
      return await withTimeout(new Promise<Peripheral>((resolve, reject) => {
        onDiscover = resolve;
        this.noble.on('discover', onDiscover);
        this.noble.startScanningAsync([SERVICE], false).catch(reject);
      }), SCAN_TIMEOUT_MS, 'No veo la cama. Puede estar lejos o conectada a otro teléfono');
    } finally {
      this.noble.removeListener('discover', onDiscover);
      await this.noble.stopScanningAsync().catch(() => undefined);
    }
  }

  private async disconnect(): Promise<void> {
    const p = this.peripheral;
    this.characteristic = undefined;
    this.peripheral = undefined;
    if (p && p.state !== 'disconnected') {
      await withTimeout(p.disconnectAsync(), 5_000, 'disconnect timeout').catch(() => undefined);
    }
  }
}
