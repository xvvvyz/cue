import { createHash, randomBytes, randomInt } from 'node:crypto';
import { db, get, set } from './db.ts';
import { Bad } from './types.ts';

/** Which phones may come in. The first one to a new server does. After that a phone needs a code, from a paired phone or the server itself. */
export type Device = { id: string; name: string; at: number; seen: number | null; isThis: boolean };

/** There is no code yet, so the app is to ask for one. */
export class NeedsCode extends Bad {}

const MINUTES = 60_000;
/** Wrong guesses before a code is no good any more. */
const TRIES = 5;

type Row = { token: string; name: string; at: number; seen: number | null };
const rows = () => db.query<Row, []>('SELECT * FROM devices ORDER BY at').all();
/** Names a device without giving its key away. */
const idOf = (token: string) => createHash('sha256').update(token).digest('hex').slice(0, 8);

const tokenOf = (req: Request) => req.headers.get('authorization')?.replace(/^Bearer /, '') ?? '';

export function authorized(req: Request) {
  const token = tokenOf(req);
  const row = token ? db.query<Row, [string]>('SELECT * FROM devices WHERE token = ?').get(token) : null;
  if (!row) return false;
  if (Date.now() - (row.seen ?? 0) > 5 * MINUTES) db.query('UPDATE devices SET seen = ? WHERE token = ?').run(Date.now(), token);
  return true;
}

export const devices = (req?: Request): Device[] =>
  rows().map(({ token, name, at, seen }) => ({ id: idOf(token), name, at, seen, isThis: !!req && token === tokenOf(req) }));

/** Whoever has it cannot come in from then on. Not the one asking, who would lock themselves out. */
export function removeDevice(id: string, req?: Request) {
  const row = rows().find((r) => idOf(r.token) === id);
  if (!row) throw new Bad('That device is gone already.');
  if (req && row.token === tokenOf(req)) throw new Bad('That is the phone you are holding.');
  db.query('DELETE FROM devices WHERE token = ?').run(row.token);
}

/** Nobody has been here, so there is nothing to keep from anyone. Starting over keeps what was logged, so that counts too. */
export const isNew = () =>
  !rows().length && !get('profile') && !['workouts', 'weights', 'health'].some((table) => db.query(`SELECT 1 FROM ${table} LIMIT 1`).get());

/** A new code, instead of any other, good for ten minutes. */
export function newCode() {
  const code = String(randomInt(1_000_000)).padStart(6, '0'), until = Date.now() + 10 * MINUTES;
  set('pairing', { code, until, wrong: 0 });
  return { code, until };
}

/** "482193" as "482 193". */
export const spaced = (code: string) => `${code.slice(0, 3)} ${code.slice(3)}`;

function check(said: unknown) {
  if (typeof said !== 'string' || !said) throw new NeedsCode('This server asks for a code.');
  const p = get('pairing');
  if (!p || p.until < Date.now()) throw new Bad('That code has run out. Get a new one.');
  if (p.wrong >= TRIES) throw new Bad('Too many wrong codes. Get a new one.');
  if (said.replace(/\D/g, '') !== p.code) {
    set('pairing', { ...p, wrong: p.wrong + 1 });
    throw new Bad('That’s not the code.');
  }
}

/** The key for a phone that may come in. */
export function pair(name: string, said?: unknown) {
  if (!isNew()) check(said);
  const now = Date.now();
  const token = randomBytes(32).toString('base64url');
  db.query('INSERT INTO devices (token, name, at, seen) VALUES (?, ?, ?, ?)').run(token, name.slice(0, 80), now, now);
  set('pairing', null);
  return token;
}
