import { ask, type Image } from './ai.ts';
import { cleanLaps, wasMade } from './belt.ts';
import { db, dropWorkout, get, putTask, putWorkout, setUndo, taskById, tasksBetween, tz, workoutById, workoutsSince, type Workout } from './db.ts';
import { dayOf, today as dayNow } from './now.ts';
import { distanceUnit } from './numbers.ts';
import { bool, maybe, num, obj } from './schema.ts';
import { addDays, civil, monday, weeksTo } from './time.ts';
import { Bad, type RunResult, type RunType, type Task } from './types.ts';
import { words } from './words.ts';

// Runs, wherever they come from: recorded by the phone, read off a treadmill, or from a watch.

const within = (n: unknown, low: number, high: number) => (typeof n === 'number' && n >= low && n <= high ? n : undefined);

/** Only what makes sense, so one bad number does not follow someone around. */
function clean(r: RunResult): RunResult {
  if (!(r.meters >= 0 && r.meters < 500_000 && r.seconds > 0 && r.endedAt >= r.startedAt)) throw new Bad(words().run.check);
  return {
    startedAt: r.startedAt, endedAt: r.endedAt, meters: r.meters, seconds: r.seconds, points: Array.isArray(r.points) ? r.points : [],
    ...(r.treadmill && { treadmill: true }), climb: within(r.climb, 0, 20_000), incline: within(r.incline, 0, 40), hr: within(r.hr, 40, 230), kcal: within(r.kcal, 1, 20_000), efforts: r.efforts, ...(r.treadmill && { laps: cleanLaps(r.laps) }),
  };
}

type Span = Pick<RunResult, 'startedAt' | 'endedAt' | 'seconds' | 'treadmill'>;
export const overlaps = (a: Pick<Span, 'startedAt' | 'endedAt'>, b: Pick<Span, 'startedAt' | 'endedAt'>) => a.startedAt < b.endedAt && a.endedAt > b.startedAt;
/** One run recorded twice. A treadmill's is logged some time after, so there its length says so. */
const isSame = (a: Span, b: Span, isSameDay: boolean) =>
  overlaps(a, b) || (isSameDay && !!(a.treadmill || b.treadmill) && Math.abs(a.seconds - b.seconds) < 0.2 * Math.max(a.seconds, b.seconds));

/** Not done in Cue. Google Health was read too, once, and what came from there is still on record. */
export const isFromWatch = (w: Pick<Workout, 'id'>) => /^(apple|google):/.test(w.id);

/** What a watch says about a run that is on record already: its heart rate and calories are news. Null when it is a new one. */
export function knownRun(day: string, r: Span & { hr?: number; kcal?: number }) {
  // A day either side: in another time zone it can be on another one.
  const found = workoutsSince(addDays(day, -1), 'run', addDays(day, 1)).find((x) => isSame(x.data, r, x.day === day));
  const w = found && workoutById(found.id);
  if (!w) return null;
  if ((r.hr && !w.data.hr) || (r.kcal && !w.data.kcal)) putWorkout({ ...w, data: { ...w.data, hr: w.data.hr ?? r.hr, kcal: w.data.kcal ?? r.kcal } });
  return w;
}

/** "Morning run", for one that was not planned. */
function nameOf(run: RunResult) {
  const { run: say } = words();
  if (run.treadmill) return say.treadmill;
  const h = civil(run.startedAt, tz()).minute / 60;
  return h < 4 || h >= 21 ? say.night : h < 11 ? say.morning : h < 14 ? say.midday : h < 17 ? say.afternoon : say.evening;
}

/** Puts a run on record. Without a task it takes the place of the one planned that day. */
export function saveRun(id: string, raw: RunResult, task: Task | null) {
  const run = clean(raw);
  const day = dayOf(run.startedAt);
  const known = knownRun(day, run);
  // The watch had it first. The phone's distance, or the treadmill's, is the better one.
  const twin = known && isFromWatch(known) ? known : null;
  if (twin) {
    run.hr ??= twin.data.hr;
    run.kcal ??= twin.data.kcal;
    // Logged later, but this is when it was.
    if (run.treadmill) { run.startedAt = twin.startedAt; run.endedAt = Math.max(twin.endedAt, twin.startedAt + run.seconds * 1000); }
    dropWorkout(twin.id);
  }
  let planned = task;
  if (!planned) {
    const found = taskById(`${day}:run`);
    if (found && (found.task.status === 'todo' || (found.task.status === 'done' && !found.undo?.workout) || (twin && found.undo?.workout === twin.id))) {
      planned = found.task;
      putTask({ ...planned, status: 'done', doneAt: run.endedAt });
      setUndo(planned.id, { ...found.undo, workout: id });
    }
  }
  const type: RunType = planned?.detail.type === 'run' ? planned.detail.run : 'easy';
  putWorkout({ id, day, kind: 'run', name: planned?.title ?? nameOf(run), startedAt: run.startedAt, endedAt: run.endedAt, data: { ...run, run: type, ...(run.laps && { made: wasMade(run.laps, planned?.detail.type === 'run' ? planned.detail : null) }) } });
}

/** The task a run completed, if any. */
export function taskOf(run: string) {
  const row = db.query<{ id: string }, [string]>("SELECT id FROM tasks WHERE json_extract(undo, '$.workout') = ?").get(run);
  return row ? taskById(row.id) : null;
}

// ---------------------------------------------------------------------------
// Looking back

type Sum = { meters: number; seconds: number; climb: number; runs: number };

const item = ({ id, day, name, startedAt, endedAt, data, mapped }: Workout) => ({
  id, day, name, startedAt, endedAt, meters: data.meters, seconds: data.seconds, run: data.run ?? 'easy',
  treadmill: !!data.treadmill, mapped, climb: data.climb ?? null, incline: data.incline ?? null, hr: data.hr ?? null, kcal: data.kcal ?? null,
});

const sum = (list: Workout[]): Sum => list.reduce((s, w) => ({ meters: s.meters + w.data.meters, seconds: s.seconds + w.data.seconds, climb: s.climb + (w.data.climb ?? 0), runs: s.runs + 1 }), { meters: 0, seconds: 0, climb: 0, runs: 0 });

/** The best time over each distance, and the longest run. */
export function records(runs: Workout[]) {
  const best = new Map<string, { key: string; seconds: number; day: string; id: string }>();
  for (const w of runs) for (const [key, seconds] of Object.entries((w.data.efforts ?? {}) as Record<string, number>)) {
    if (seconds > 0 && seconds < (best.get(key)?.seconds ?? Infinity)) best.set(key, { key, seconds, day: w.day, id: w.id });
  }
  const far = runs.reduce<Workout | null>((a, w) => (w.data.meters > (a?.data.meters ?? 0) ? w : a), null);
  return { records: [...best.values()], longest: far && { meters: far.data.meters as number, day: far.day, id: far.id } };
}

/** Everything the running page shows. */
export function running() {
  const today = dayNow();
  const all = workoutsSince('', 'run');
  const week = monday(today);
  const weeks = weeksTo(today, 12).map((day) => ({ day, ...sum(all.filter((w) => monday(w.day) === day)) }));
  const togo = tasksBetween(today, addDays(week, 6)).reduce((s, t) => s + (t.status === 'todo' && t.detail.type === 'run' ? t.detail.meters : 0), 0);
  return {
    weeks, togo, year: sum(all.filter((w) => w.day >= `${today.slice(0, 4)}-01-01`)), total: sum(all),
    ...records(all),
    runs: all.map(item).reverse(),
  };
}

/** One run whole, by its id or by the task it completed. */
export function runPage(id: string) {
  const w = workoutById(id) ?? workoutById(taskById(id)?.undo?.workout ?? '');
  return w?.kind === 'run' ? { ...item(w), task: taskOf(w.id)?.task.id ?? null, points: w.data.points ?? [], efforts: w.data.efforts ?? {} } : null;
}

// ---------------------------------------------------------------------------
// A treadmill's screen

const TREADMILL = obj({
  readable: { ...bool, description: 'False when there is no treadmill, watch or running app summary in the photos, or neither the distance nor the time can be read.' },
  distance: maybe(num),
  unit: { type: ['string', 'null'], enum: ['mi', 'km', null], description: 'As the screen says, or as the speed and time imply. Null when nothing tells.' },
  seconds: { ...maybe(num), description: 'Time spent, in seconds. "32:10" is 1930. Elapsed, not remaining, and without a cool-down that is counted separately. Never the pace, which looks the same.' },
  pace: { ...maybe(num), description: 'Seconds for each mile or kilometre, where it shows that. "12:16 /mi" is 736.' },
  speed: { ...maybe(num), description: 'Average speed in the same unit an hour, only if it says average or the screen shows a summary.' },
  incline: { ...maybe(num), description: 'Average or constant incline in percent. Null when it only shows the incline of that moment.' },
  hr: { ...maybe(num), description: 'Average heart rate. Not the one of that moment.' },
  kcal: maybe(num),
});
type Screen = { readable: boolean; distance: number | null; unit: 'mi' | 'km' | null; seconds: number | null; pace: number | null; speed: number | null; incline: number | null; hr: number | null; kcal: number | null };

/** `clock` is how long the phone was running along, in seconds. */
export async function readTreadmill(images: Image[], clock: number) {
  const units = get('profile')?.units ?? 'imperial';
  const { value } = await ask<Screen>({
    system: 'You read the numbers off a treadmill’s screen after a run. Several photos may show the same run on different pages of the display. Mind the labels: speed, incline, pace, laps and calories sit next to time and distance. Segment displays drop their dot easily, so check that distance, time and speed fit each other. Never guess a number that is not there.',
    prompt: `Read the run. This person thinks in ${units === 'imperial' ? 'miles' : 'kilometers'}.`,
    schema: TREADMILL, images, effort: 'low', timeoutMs: 50_000,
  });
  return fromScreen(value, units, clock);
}

/** The time a screen shows, or what follows from the rest. A pace is easily taken for it: it is one when that is the pace as well, or when it only fits the clock as one. */
function timeOn({ distance, seconds, pace, speed }: Screen, clock: number) {
  if (!distance) return seconds;
  const fits = (time: number) => Math.abs(time - clock) < 0.1 * clock;
  const isPace = !!seconds && (seconds === pace || (!fits(seconds) && fits(seconds * distance)));
  if (seconds && !isPace) return seconds;
  const each = seconds || pace || (speed && 3600 / speed);
  return each ? each * distance : null;
}

/** The run a screen shows. What it leaves out follows from the rest where it can. */
export function fromScreen(s: Screen, units: 'imperial' | 'metric', clock = 0) {
  const unit = distanceUnit(s.unit ? (s.unit === 'mi' ? 'imperial' : 'metric') : units).meters;
  const distance = s.distance ?? (s.speed && s.seconds ? (s.speed * s.seconds) / 3600 : null);
  const seconds = timeOn(s, clock);
  if (!s.readable || (!distance && !seconds)) throw new Bad(words().run.unread);
  return { meters: distance ? Math.round(distance * unit) : null, seconds: seconds ? Math.round(seconds) : null, incline: s.incline, hr: s.hr, kcal: s.kcal };
}
