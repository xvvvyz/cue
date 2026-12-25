import { Database } from 'bun:sqlite';
import { randomUUID } from 'node:crypto';
import { mkdirSync, renameSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import type { Cycle } from './cycle.ts';
import type { DayHealth, Detail, Food, Location, Plan, Profile, Program, Race, RunType, Task, Trip } from './types.ts';
import type { Lang } from './words.ts';

export const DATA_DIR = process.env.DATA_DIR ?? './data';
mkdirSync(DATA_DIR, { recursive: true });

export const db = new Database(process.env.NODE_ENV === 'test' ? ':memory:' : join(DATA_DIR, 'cue.db'), { create: true });
db.exec(`
  PRAGMA journal_mode = WAL;
  PRAGMA synchronous = NORMAL;
  PRAGMA busy_timeout = 5000;
  CREATE TABLE IF NOT EXISTS kv (key TEXT PRIMARY KEY, value TEXT NOT NULL);
  CREATE TABLE IF NOT EXISTS tasks (
    id TEXT PRIMARY KEY, day TEXT NOT NULL, minute INTEGER NOT NULL, until INTEGER NOT NULL, minutes INTEGER NOT NULL,
    kind TEXT NOT NULL, title TEXT NOT NULL, note TEXT NOT NULL, detail TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'todo', done_at INTEGER, pinned INTEGER NOT NULL DEFAULT 0,
    -- how to take completing it back
    undo TEXT
  );
  CREATE INDEX IF NOT EXISTS tasks_day ON tasks (day);
  -- What is in the kitchen. A cooked portion's key is portion:<recipe> and its amount is servings; the rest is grams.
  CREATE TABLE IF NOT EXISTS pantry (
    key TEXT PRIMARY KEY, name TEXT NOT NULL, amount REAL NOT NULL, location TEXT NOT NULL, expires TEXT, food TEXT
  );
  CREATE TABLE IF NOT EXISTS workouts (
    id TEXT PRIMARY KEY, day TEXT NOT NULL, kind TEXT NOT NULL, name TEXT NOT NULL,
    started_at INTEGER NOT NULL, ended_at INTEGER NOT NULL, data TEXT NOT NULL
  );
  CREATE INDEX IF NOT EXISTS workouts_day ON workouts (day);
  CREATE TABLE IF NOT EXISTS weights (day TEXT PRIMARY KEY, kg REAL NOT NULL);
  -- What Apple Health knows about each day.
  CREATE TABLE IF NOT EXISTS health (day TEXT PRIMARY KEY, data TEXT NOT NULL);
  -- Actions already applied, so a phone that retries does not do them twice.
  CREATE TABLE IF NOT EXISTS applied (id TEXT PRIMARY KEY, at INTEGER NOT NULL);
  -- Work for Claude that was taken on and is not done, for after a restart.
  CREATE TABLE IF NOT EXISTS jobs (id INTEGER PRIMARY KEY AUTOINCREMENT, input TEXT NOT NULL, tries INTEGER NOT NULL DEFAULT 0);
  CREATE TABLE IF NOT EXISTS devices (token TEXT PRIMARY KEY, name TEXT NOT NULL, at INTEGER NOT NULL, seen INTEGER);
  -- The sign-in to Google Health, from when there was one.
  DELETE FROM kv WHERE key = 'google';
`);
// Made before devices were seen.
if (!db.query<{ name: string }, []>('PRAGMA table_info(devices)').all().some((c) => c.name === 'seen')) db.exec('ALTER TABLE devices ADD COLUMN seen INTEGER');

/** A copy to back up. The file itself is not whole while the server runs: the latest is still beside it. */
export function copyDb() {
  if (db.filename === ':memory:') return;
  const copy = join(DATA_DIR, 'backup.db'), next = `${copy}.new`;
  rmSync(next, { force: true });
  db.query('VACUUM INTO ?').run(next);
  renameSync(next, copy);
}

/** False or null: moved away from that day. */
export type Asked = { lift?: boolean; run?: RunType | null };

/** Portions that go off together. Null is in the freezer. */
export type Lot = { n: number; until: string | null };

type KV = {
  profile: Profile;
  program: Program;
  plan: Plan;
  tz: string;
  /** What their phone is set to. */
  lang: Lang;
  reply: { id: string; text: string; at: number };
  /** The code the next phone pairs with. */
  pairing: { code: string; until: number; wrong: number };
  planFailures: { count: number; at: number; error: string };
  adaptedAt: string;
  trips: Trip[];
  races: Race[];
  /** Training they moved, by day: what a day has, or no longer has, whatever the week would give it. */
  asked: Record<string, Asked>;
  /** Out of the freezer, by food: how much of the stock, and until when it is good. */
  thawed: Record<string, { grams: number; until: string }>;
  /** Until when what is left of an opened pack can be eaten. */
  opened: Record<string, string>;
  /** Cooked portions, by their key in the kitchen, as they were put away. */
  lots: Record<string, Lot[]>;
  /** The last training to come in for a task that was gone, for if it is undone. */
  late: { task: string; undo: Undo };
  /** Days off sick or hurt. */
  rests: { from: string; to: string }[];
  /** The time zone they live in. */
  home: string;
  /** Minutes the body was behind the clock on the day the time zone changed. */
  lag: { minutes: number; day: string };
  /** Their periods, for those who track them. */
  cycle: Cycle;
  /** How long planning took last time, in seconds. */
  planTook: number;
};

export function get<K extends keyof KV>(key: K): KV[K] | null {
  const row = db.query<{ value: string }, [string]>('SELECT value FROM kv WHERE key = ?').get(key);
  return row ? JSON.parse(row.value) : null;
}

/** Whether this is the first time something with this id comes in. A phone that got no answer sends it again. */
export const once = (id: string) => db.query('INSERT OR IGNORE INTO applied VALUES (?, ?)').run(id, Date.now()).changes > 0;

export function set<K extends keyof KV>(key: K, value: KV[K] | null) {
  if (value === null) db.query('DELETE FROM kv WHERE key = ?').run(key);
  else db.query('INSERT INTO kv VALUES (?, ?) ON CONFLICT (key) DO UPDATE SET value = excluded.value').run(key, JSON.stringify(value));
}

/** Something to say to them, shown until they put it away. */
export const reply = (text: string) => set('reply', { id: randomUUID(), text, at: Date.now() });

export const tz = () => get('tz') ?? process.env.TZ ?? 'America/Los_Angeles';

type TaskRow = Omit<Task, 'detail' | 'pinned' | 'doneAt'> & { detail: string; pinned: number; done_at: number | null; undo: string | null };

function toTask({ detail, pinned, done_at, undo: _, ...row }: TaskRow): Task {
  return { ...row, detail: JSON.parse(detail) as Detail, pinned: !!pinned, doneAt: done_at };
}

export function tasksBetween(start: string, end: string) {
  return db.query<TaskRow, [string, string]>('SELECT * FROM tasks WHERE day BETWEEN ? AND ? ORDER BY day, minute, id').all(start, end).map(toTask);
}

export function taskById(id: string) {
  const row = db.query<TaskRow, [string]>('SELECT * FROM tasks WHERE id = ?').get(id);
  return row ? { task: toTask(row), undo: row.undo ? (JSON.parse(row.undo) as Undo) : null } : null;
}

/** What completing a task changed, to be put back if it is undone. */
export type Undo = {
  /** Amounts to add back to the kitchen. */
  pantry?: Record<string, number>;
  /** How long what was taken would have kept. */
  kept?: Record<string, { expires: string | null; location: Location; opened?: string; thawed?: KV['thawed'][string] }>;
  program?: Program;
  workout?: string;
  weight?: string;
  /** What the scale had said that day, if anything, and what they were taken to weigh. */
  weighed?: { day: number | null; usual: number | null };
  /** What there was of what it took out of the freezer, or put away. */
  thawed?: Record<string, KV['thawed'][string] | null>;
  lots?: KV['lots'];
  detail?: Detail;
  title?: string;
};

export function putTask(t: Task) {
  db.query(`INSERT INTO tasks (id, day, minute, until, minutes, kind, title, note, detail, status, done_at, pinned)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT (id) DO UPDATE SET day = excluded.day, minute = excluded.minute, until = excluded.until, minutes = excluded.minutes,
      kind = excluded.kind, title = excluded.title, note = excluded.note, detail = excluded.detail, status = excluded.status,
      done_at = excluded.done_at, pinned = excluded.pinned`)
    .run(t.id, t.day, Math.round(t.minute), Math.round(t.until), Math.round(t.minutes), t.kind, t.title, t.note, JSON.stringify(t.detail), t.status, t.doneAt, t.pinned ? 1 : 0);
}

export function setUndo(id: string, undo: Undo | null) {
  db.query('UPDATE tasks SET undo = ? WHERE id = ?').run(undo ? JSON.stringify(undo) : null, id);
}

export function dropTask(id: string) {
  db.query('DELETE FROM tasks WHERE id = ?').run(id);
}

export type Stock = { key: string; name: string; amount: number; location: Location; expires: string | null; food: Food | null };

export function pantry(): Stock[] {
  return db.query<Omit<Stock, 'food'> & { food: string | null }, []>('SELECT * FROM pantry WHERE amount > 0 ORDER BY name COLLATE NOCASE').all()
    .map((r) => ({ ...r, food: r.food ? JSON.parse(r.food) : null }));
}

export function putStock(s: Stock) {
  if (s.amount <= 0.01) db.query('DELETE FROM pantry WHERE key = ?').run(s.key);
  else db.query(`INSERT INTO pantry VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT (key) DO UPDATE SET name = excluded.name, amount = excluded.amount,
    location = excluded.location, expires = excluded.expires, food = excluded.food`)
    .run(s.key, s.name, s.amount, s.location, s.expires, s.food ? JSON.stringify(s.food) : null);
}

export type Workout = {
  /** `other` is what only a watch knows of: that it was, and not what was done. */
  id: string; day: string; kind: 'lift' | 'run' | 'other'; name: string; startedAt: number; endedAt: number; data: any;
  /** Has a route. */
  mapped: boolean;
};
type WorkoutRow = Omit<Workout, 'data' | 'startedAt' | 'endedAt' | 'mapped'> & { data: string; started_at: number; ended_at: number; mapped: number | null };
const toWorkout = ({ data, started_at, ended_at, mapped, ...r }: WorkoutRow): Workout =>
  ({ ...r, data: JSON.parse(data), startedAt: started_at, endedAt: ended_at, mapped: !!mapped });
const WORKOUT = "id, day, kind, name, started_at, ended_at, json_array_length(data, '$.points') > 1 AS mapped";

/** All of them without a day, up to and with `until`. The routes are left out, being most of the data: only `workoutById` has them. */
export function workoutsSince(day = '', kind: Workout['kind'] | null = null, until = '9999') {
  return db.query<WorkoutRow, [string, string | null, string]>(`SELECT ${WORKOUT}, json_remove(data, '$.points') AS data FROM workouts WHERE day BETWEEN ?1 AND ?3 AND kind = ifnull(?2, kind) ORDER BY started_at`)
    .all(day, kind, until).map(toWorkout);
}

export function workoutById(id: string) {
  const row = db.query<WorkoutRow, [string]>(`SELECT ${WORKOUT}, data FROM workouts WHERE id = ?`).get(id);
  return row ? toWorkout(row) : null;
}

export function putWorkout(w: Omit<Workout, 'mapped'>) {
  db.query('INSERT OR REPLACE INTO workouts VALUES (?, ?, ?, ?, ?, ?, ?)')
    .run(w.id, w.day, w.kind, w.name, w.startedAt, w.endedAt, JSON.stringify(w.data));
}

export function dropWorkout(id: string) {
  db.query('DELETE FROM workouts WHERE id = ?').run(id);
}

export type WeighIn = { day: string; kg: number };

export function weighIns(since: string) {
  return db.query<WeighIn, [string]>('SELECT * FROM weights WHERE day >= ? ORDER BY day').all(since);
}

export function putWeight(day: string, kg: number | null) {
  if (kg === null) db.query('DELETE FROM weights WHERE day = ?').run(day);
  else db.query('INSERT OR REPLACE INTO weights VALUES (?, ?)').run(day, kg);
}

export function healthSince(day: string): DayHealth[] {
  return db.query<{ day: string; data: string }, [string]>('SELECT * FROM health WHERE day >= ? ORDER BY day').all(day)
    .map((r) => ({ ...JSON.parse(r.data), day: r.day }));
}

export function patchHealth(day: string, change: Partial<DayHealth>) {
  const row = db.query<{ data: string }, [string]>('SELECT data FROM health WHERE day = ?').get(day);
  db.query('INSERT OR REPLACE INTO health VALUES (?, ?)').run(day, JSON.stringify({ ...(row ? JSON.parse(row.data) : {}), ...change }));
}
