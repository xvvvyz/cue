import { db, healthSince, once, patchHealth, putTask, putWeight, putWorkout, setUndo, taskById, tz, weighIns, workoutsSince } from './db.ts';
import { isWeight, weigh } from './actions.ts';
import { knownRun, overlaps } from './runs.ts';
import { dayOf, today as dayNow } from './now.ts';
import { layOut } from './tasks.ts';
import { addDays, civil, monday, weeksTo } from './time.ts';
import { Bad, STRENGTH } from './types.ts';
import { words } from './words.ts';

// What a watch records, by way of Apple Health, which the phone reads and sends.

/** A night on record completes going to bed and getting up. */
function logSleep(day: string, bedAt: number, wokeAt: number) {
  for (const [id, at] of [[`${addDays(day, -1)}:sleep`, bedAt], [`${day}:wake`, wokeAt]] as const) {
    const t = taskById(id)?.task;
    if (t?.status === 'todo') putTask({ ...t, status: 'done', doneAt: at });
  }
}

type WatchRun = { id: string; startedAt: number; endedAt: number; meters: number; seconds: number; hr?: number; kcal?: number; climb?: number; /** Indoors. */ treadmill?: boolean };

/** A run recorded on the watch completes the day's run. Once: taken back, it stays back. */
export function logRun({ id, startedAt, endedAt, meters, seconds, hr, kcal, climb, treadmill }: WatchRun) {
  if (!(endedAt > startedAt + 5 * 60_000)) return;
  const day = dayOf(startedAt);
  // Recorded by Cue too, or by two apps.
  const isNew = once(id);
  if (knownRun(day, { startedAt, endedAt, seconds, hr, kcal }) || !isNew) return;
  const task = taskById(`${day}:run`)?.task;
  const type = task?.detail.type === 'run' ? task.detail.run : 'easy';
  putWorkout({ id, day, kind: 'run', name: task?.title ?? words().run.any, startedAt, endedAt, data: { startedAt, endedAt, meters, seconds, points: [], run: type, hr, kcal, climb, ...(treadmill && { treadmill }) } });
  if (task?.status === 'todo') { putTask({ ...task, status: 'done', doneAt: endedAt }); setUndo(task.id, { workout: id }); }
}

type WatchWorkout = { id: string; type: string; name: string; startedAt: number; endedAt: number; seconds: number; meters?: number; hr?: number; kcal?: number };

/** Any other workout the watch recorded. Weights done in Cue that day are on record already, set by set. */
function logOther({ id, type, name, startedAt, endedAt, seconds, meters, hr, kcal }: WatchWorkout) {
  if (!(endedAt > startedAt + 5 * 60_000)) return;
  const day = dayOf(startedAt);
  if (type === STRENGTH && workoutsSince(addDays(day, -1), 'lift', addDays(day, 1)).some((w) => w.day === day || overlaps(w, { startedAt, endedAt }))) return;
  putWorkout({ id, day, kind: 'other', name: String(name).slice(0, 40), startedAt, endedAt, data: { type: String(type).slice(0, 40), seconds, meters, hr, kcal } });
}

/** Everything they did, the latest first, and what it came to each week. */
export function workouts() {
  const all = workoutsSince();
  const seconds = (w: (typeof all)[number]): number => w.data.seconds ?? Math.max(0, w.endedAt - w.startedAt) / 1000;
  const weeks = weeksTo(dayNow(), 12), recent = all.filter((w) => w.day >= weeks[0]!);
  return {
    weeks: weeks.map((day) => {
      const week = recent.filter((w) => monday(w.day) === day);
      return { day, minutes: Math.round(week.reduce((s, w) => s + seconds(w), 0) / 60), count: week.length };
    }),
    workouts: all.map((w) => ({
      id: w.id, day: w.day, type: w.kind === 'other' ? (w.data.type as string) : w.kind, name: w.name, startedAt: w.startedAt, endedAt: w.endedAt, seconds: seconds(w),
      meters: w.data.meters ?? null, hr: w.data.hr ?? null, kcal: w.data.kcal ?? null,
    })).reverse(),
  };
}

/** Every night on record, the oldest first. */
export const nights = () => healthSince('').filter((h) => h.sleepMinutes).map((h) => ({
  day: h.day, minutes: h.sleepMinutes!, bedAt: h.bedAt ?? null, wokeAt: h.wokeAt ?? null, hrv: h.hrv ?? null, restingHr: h.restingHr ?? null,
}));

export type AppleHealth = {
  nights: { bedAt: number; wokeAt: number; minutes: number; hrv?: number }[];
  days: { day: string; restingHr?: number; steps?: number }[];
  weights: { at: number; kg: number }[];
  runs: WatchRun[];
  /** All that are not runs. An older app does not send them. */
  workouts?: WatchWorkout[];
};

/** The last month of Apple Health, or a year before that. The phone may send all of it again, so nothing here may depend on it being new. */
export const logApple = db.transaction((a: AppleHealth) => {
  if (![a?.nights, a?.days, a?.weights, a?.runs].every(Array.isArray)) throw new Bad('Expected Apple Health.');
  const today = dayNow();
  const known = new Map(healthSince('').map((h) => [h.wokeAt, h.day]));
  for (const n of a.nights) {
    // The day it was on where they were.
    const day = known.get(n.wokeAt) ?? civil(n.wokeAt, tz()).date;
    // Before 4 am the night may not be over.
    if (day > today) continue;
    patchHealth(day, { sleepMinutes: n.minutes, bedAt: n.bedAt, wokeAt: n.wokeAt, hrv: n.hrv });
    logSleep(day, n.bedAt, n.wokeAt);
  }
  for (const { day, restingHr, steps } of a.days) {
    if (day <= today) patchHealth(day, { ...(restingHr && { restingHr }), ...(steps && { steps }) });
  }
  const weighed = new Set(weighIns('').map((w) => w.day));
  for (const w of a.weights) {
    const day = dayOf(w.at);
    // Once, or in another time zone it would be on the day beside it too.
    if (!isWeight(w.kg) || !once(`weight:${w.at}`) || weighed.has(day)) continue;
    // One from long ago is only for the record: it does not say what they weigh now.
    if (day > addDays(today, -40)) weigh(day, w.kg); else putWeight(day, w.kg);
    weighed.add(day);
  }
  for (const r of a.runs) logRun({ ...r, id: `apple:${r.id}` });
  if (Array.isArray(a.workouts)) for (const w of a.workouts) logOther({ ...w, id: `apple:${w.id}` });
  layOut();
});
