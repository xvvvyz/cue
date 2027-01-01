import { get, set } from './db.ts';
import { today } from './now.ts';
import { clamp } from './numbers.ts';
import { bool, list, maybe, num, obj, pick, str } from './schema.ts';
import { addDays } from './time.ts';
import { DELOAD_EVERY, defaultProgram, plateStep } from './training.ts';
import type { Exercise, Gear, Program, Warmup, WorkSet } from './types.ts';
import { words } from './words.ts';

// The lifting program, as Claude reads it from what someone says or sends.

const EXERCISE = obj({
  name: str,
  equipment: pick('barbell', 'dumbbell', 'machine', 'bodyweight'),
  sets: num,
  reps: { ...num, description: 'Target reps, or the bottom of a range.' },
  repsMax: { ...maybe(num), description: 'Top of a rep range such as 8-12, else null.' },
  timed: { ...bool, description: 'True when reps are seconds.' },
  rest: { ...num, description: 'Seconds between sets. 180 for heavy compound lifts, 90 for accessories, unless they say.' },
  work: {
    type: ['array', 'null'],
    items: obj({
      percent: { ...num, description: 'Of the working weight in `lifts`.' },
      reps: num,
      plus: { ...bool, description: 'True for "5+" or AMRAP: that many or more.' },
      rest: { ...maybe(num), description: 'Seconds of rest after this set, where it differs. 0 between drop sets.' },
    }),
    description: `Every working set in order, when they are not all the same weight and reps; else null. The working weight is the heaviest set, so that one is 100. Pyramid: 70x12, 80x10, 90x8, 100x6. Reverse pyramid: 100x6, 90x8, 80x10. Top set and back-offs: 100x5, 85x8, 85x8, 85x8. Ramp: 50x5, 63x5, 75x5, 88x5, 100x5. Drop set: 100x10 with rest 0, 80x10 with rest 0, 60x10. When they give the weights, work out the percent from them. If the program goes by a training max, as 5/3/1 does, the working weight is that max: 65x5, 75x5, 85x5 plus.`,
  },
  raises: { ...bool, description: 'False when doing this one does not add weight next time: a light day, or 5/3/1 before the last week of a cycle (each week is its own workout in the rotation). Else true.' },
});

export const PROGRAM = obj({
  name: { ...str, description: 'What they call it, or else what it is in one to three words, as in "Upper lower".' },
  unit: pick('lb', 'kg'),
  bar: { ...num, description: 'Weight of the empty bar: 45 lb or 20 kg unless they say.' },
  workouts: { ...list(obj({ name: str, exercises: list(EXERCISE) })), description: 'In rotation order.' },
  lifts: {
    ...list(obj({ name: str, weight: num, increment: num })),
    description: 'One for every distinct exercise name: its next working weight (the total on the bar; one dumbbell; 0 for bodyweight) and what a success adds: 5 lb or 2.5 kg, half that for a woman pressing or rowing, and up to twice that for deadlifts and for squats of a beginner. A weight they gave without saying for how many reps may be their best: start at 85% of it.',
  },
  warmup: {
    type: ['array', 'null'],
    items: obj({ percent: { ...num, description: 'Of the first working set. 0 is the empty bar.' }, reps: num }),
    description: 'The warm-up sets of the barbell lifts, lightest first, when they want their own. null for the usual: 0x5, 55x5, 75x3, 90x2. Straight fives: 0x5, 55x5, 75x5, 90x5. Empty for none.',
  },
  next: { ...num, description: 'Index of the workout to do next. 0 unless they say.' },
  isSlow: { ...bool, description: 'True when they can no longer add weight every single time: they have lifted for more than a year, their weights are heavy for their size, they are over 50, or they lift to stay fit through a pregnancy or an illness. False for a beginner, or someone coming back.' },
  deloadEvery: { ...num, description: `Weeks of lifting before a lighter one. ${DELOAD_EVERY} unless they say; 0 for never.` },
});

/** What they have to lift with. */
export const GEAR = {
  plates: {
    type: ['array', 'null'], items: obj({ weight: num, pairs: { ...num, description: 'One for each side of the bar is a pair: four 10s are 2.' } }),
    description: 'All the plates they own, when they lift with their own. null when they train in a gym or have not said: as many as it takes of 20, 10, 5 and 2.5 kg, or of 45, 35, 25, 10, 5 and 2.5 lb. With smaller ones, list them all with 10 pairs each.',
  },
  dumbbells: {
    type: ['array', 'null'], items: num,
    description: 'The weight of ONE dumbbell for every size they own: "5 to 25 by fives" is 5, 10, 15, 20, 25. For adjustable ones, every setting. null when they train in a gym or have not said.',
  },
};

type RawGear = { plates?: Gear['plates']; dumbbells?: Gear['dumbbells'] };

/** Nothing when it is a gym. */
function cleanGear({ plates, dumbbells }: RawGear): Gear | undefined {
  const real = (w: number) => w > 0 && w <= 200;
  const own = plates && plates.filter((x) => real(x.weight) && x.pairs >= 1).slice(0, 12).map((x) => ({ weight: x.weight, pairs: Math.min(10, Math.floor(x.pairs)) })).sort((a, b) => b.weight - a.weight);
  const sizes = dumbbells?.filter(real);
  if (!own && !sizes?.length) return undefined;
  return { plates: own ?? null, dumbbells: sizes?.length ? [...new Set(sizes)].sort((a, b) => a - b).slice(0, 80) : null };
}

export function setGear({ bar, ...raw }: RawGear & { bar?: number | null }) {
  const program = get('program');
  if (program) set('program', { ...program, bar: bar && bar > 0 && bar <= 100 ? bar : program.bar, gear: cleanGear(raw) });
}

/** For Claude, wherever it may be given a program to read. */
export const LOGS = 'Their program may be a file: a plan, or the export of an app that logs workouts (StrongLifts, Strong, Hevy and others). From a log, work out the program from the last few weeks: which exercises go together, in what rotation, the sets and reps they aim for, and which workout comes next. The next working weight is what they lifted last, plus the usual step if they made every rep, never an old best and never a warm-up set. Mind the units and the order of the dates.';

export type RawProgram = Omit<Program, 'lifts' | 'warmup'> & { warmup?: Warmup[] | null; lifts: { name: string; weight: number; increment: number }[] };

/** The sets of an exercise one by one, or nothing when they are all alike. */
function cleanWork(work: WorkSet[] | null | undefined): WorkSet[] | undefined {
  const sets = (work ?? []).slice(0, 12).map((s) => ({
    percent: clamp(Math.round(s.percent), 20, 110), reps: Math.max(1, Math.round(s.reps)),
    ...(s.plus && { plus: true }), ...(typeof s.rest === 'number' && { rest: clamp(Math.round(s.rest), 0, 600) }),
  }));
  return new Set(sets.map((s) => JSON.stringify(s))).size > 1 || sets[0]?.plus || (sets[0] && sets[0].percent !== 100) ? sets : undefined;
}

/** Lightest first, and all of it lighter than the work. */
const cleanWarmup = (sets: Warmup[]) =>
  sets.slice(0, 8).map((s) => ({ percent: clamp(Math.round(s.percent), 0, 95), reps: clamp(Math.round(s.reps), 1, 30) })).sort((a, b) => a.percent - b.percent);

function cleanExercise({ work: raw, raises, ...e }: Exercise): Exercise {
  const work = cleanWork(raw);
  const top = work?.reduce((a, b) => (b.percent > a.percent ? b : a));
  return {
    ...e,
    sets: work?.length ?? clamp(Math.round(e.sets), 1, 12),
    reps: top?.reps ?? Math.max(1, Math.round(e.reps)),
    repsMax: !work && e.repsMax && e.repsMax > e.reps ? Math.round(e.repsMax) : null,
    rest: Math.max(15, Math.round(e.rest)),
    ...(work && { work }), ...(raises === false && { raises }),
  };
}

/** The program as Claude read it, made safe to run. */
export function cleanProgram(raw: RawProgram): Program {
  const lifts: Program['lifts'] = {};
  const old = get('program');
  for (const l of raw.lifts) {
    const before = old?.lifts[l.name];
    lifts[l.name] = { weight: Math.max(0, l.weight), increment: Math.max(0, l.increment), fails: before?.weight === l.weight ? before.fails : 0, ...(before?.wins && before.weight === l.weight && { wins: before.wins }) };
  }
  const workouts = raw.workouts.filter((w) => w.exercises.length).map((w) => ({
    // "A" reads as a workout only with the word in front.
    name: w.name.length < 3 ? words().lift.workout(w.name) : w.name,
    exercises: w.exercises.map(cleanExercise),
  }));
  if (!workouts.length) return defaultProgram(raw.unit);
  for (const w of workouts) for (const e of w.exercises) lifts[e.name] ??= { weight: e.equipment === 'barbell' ? raw.bar : 0, increment: e.equipment === 'bodyweight' ? 0 : plateStep(raw.unit), fails: 0 };
  return {
    name: raw.name.replace(/(\d) ?x ?(?=\d)/gi, '$1×'), unit: raw.unit, bar: raw.bar, workouts, lifts, next: Math.max(0, Math.round(raw.next)) % workouts.length, ...(raw.isSlow && { isSlow: true }),
    ...(raw.warmup && { warmup: cleanWarmup(raw.warmup) }),
    deloadEvery: clamp(Math.round(raw.deloadEvery ?? DELOAD_EVERY), 0, 16), deloadFrom: old?.deloadFrom ?? null, ...(old?.gear && { gear: old.gear }),
  };
}

/** Makes the next seven days an easy week, or calls one off. */
export function setDeload(on: boolean) {
  const program = get('program');
  if (program) set('program', { ...program, deloadFrom: on ? today() : addDays(today(), -7) });
}
