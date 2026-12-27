import { get, putWorkout, set, workoutById, workoutsSince, type Workout } from './db.ts';
import { programOn } from './day.ts';
import { taskOf } from './runs.ts';
import { advance, exercisesOf } from './training.ts';
import { Bad, type LiftResult, type LiftSet } from './types.ts';
import { words } from './words.ts';

// Lifting, looking back: every workout there has been, and putting right what was logged wrong.

type Done = LiftResult & { away?: boolean; unit?: 'lb' | 'kg' };
type Entry = LiftResult['exercises'][number];

/** The latest first. What the program knows about an exercise goes along, to say what it came to. */
export function lifting() {
  const program = get('program');
  const known = exercisesOf(program);
  return {
    lifts: workoutsSince('', 'lift').reverse().map(({ id, day, name, startedAt, endedAt, data }) => ({
      id, day, name, startedAt, endedAt, unit: data.unit ?? program?.unit ?? 'lb', deload: !!data.deload,
      exercises: (data as Done).exercises.map((e) => ({ ...e, equipment: known.get(e.name)?.equipment ?? null, timed: known.get(e.name)?.timed ?? false })),
    })),
  };
}

/** Workouts of the program that came after one. */
export const liftsAfter = (w: Workout) => workoutsSince(w.day, 'lift').filter((x) => !x.data.away && x.startedAt > w.startedAt);

export const isWeight = (n: unknown): n is number => typeof n === 'number' && n >= 0 && n <= 2000;
const areReps = (all: unknown): all is number[] => Array.isArray(all) && all.length > 0 && all.length <= 50 && all.every((n) => Number.isInteger(n) && n >= 0 && n <= 7200);

const areWarmups = (all: unknown): all is LiftSet[] => Array.isArray(all) && all.length <= 20 && all.every((s) => isWeight(s?.weight)) && (!all.length || areReps(all.map((s) => s.reps)));

type Times = Entry['at'];

function corrected(was: Entry, now: Entry | undefined): Entry {
  if (now?.name !== was.name) return was;
  if (!isWeight(now.weight) || !areReps(now.reps) || (now.weights && !(now.weights.length === now.reps.length && now.weights.every(isWeight))) || (now.warmups && !areWarmups(now.warmups))) throw new Bad(words().lift.check);
  // Set by set, or not at all. The phone knows which are left.
  const { at, warmAt, ...rest } = was;
  const timesOf = (all: unknown, known: Times, n = 0) => [all, known].find((x): x is NonNullable<Times> => Array.isArray(x) && x.length === n && x.every((t) => t === null || Number.isFinite(t)));
  const ats = timesOf(now.at, at, now.reps.length), warmAts = timesOf(now.warmAt, warmAt, (now.warmups ?? was.warmups)?.length);
  const times = { ...(at && ats && { at: ats }), ...(warmAt && warmAts && { warmAt: warmAts }) };
  return { ...rest, ...times, weight: now.weight, reps: now.reps, ...(now.weights && { weights: now.weights }), ...(now.warmups && { warmups: now.warmups.map(({ weight, reps }) => ({ weight, reps })) }) };
}

/**
 * Corrects a workout on record. The next working weight of a lift was worked out from it, so
 * that follows, unless the lift has been done or changed since.
 */
export function fixLift(id: string, now: Entry[]) {
  const w = workoutById(id);
  if (w?.kind !== 'lift') return;
  const was = w.data as Done;
  const exercises = was.exercises.map((e, i) => corrected(e, now[i]));
  putWorkout({ ...w, data: { ...was, exercises } });

  const program = get('program');
  const start = taskOf(id)?.undo?.program;
  if (!program || !start || was.away) return;
  const before = programOn(start, w.day);
  const led = advance(before, was).lifts, leads = advance(before, { ...was, exercises }).lifts;
  const since = new Set(liftsAfter(w).flatMap((x) => (x.data as Done).exercises.map((e) => e.name)));
  const lifts = { ...program.lifts };
  for (const { name } of exercises) {
    const have = lifts[name], old = led[name], next = leads[name];
    if (have && old && next && !since.has(name) && have.weight === old.weight && have.fails === old.fails) lifts[name] = { ...have, weight: next.weight, fails: next.fails };
  }
  set('program', { ...program, lifts });
}
