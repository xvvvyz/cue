import type { Exercise, LiftDetail, LiftResult, LiftSet, Program, Profile, RunDetail, RunType, Warmup, WorkSet } from './types.ts';
import type { Asked, Workout } from './db.ts';
import { hasHeart, isFrail } from './body.ts';
import { clamp, distanceUnit } from './numbers.ts';
import { around, easyRun, intervals, step, tidy } from './races.ts';
import { addDays, daysBetween, range, weekday } from './time.ts';
import { words } from './words.ts';

export type Session = { lift: boolean; run: RunType | null };

/**
 * What each day trains, worked out forward from what was actually done, so a
 * missed session moves the week along by itself.
 *
 * Lifts never fall on more than two days running and rest a day between them when
 * there are three or fewer. Runs take the other days. The hard run avoids the
 * day before a lift, the long run takes the weekend, one day in seven is free,
 * and a week with more sessions than days puts an easy run after a lift.
 *
 * With a race ahead the long run comes first on the weekend, on legs that did not lift the
 * day before. Whoever lifts and runs five days or more then lifts three days running to fit it in. The race's own week has no long run and no lifting in its last two days.
 *
 * What they moved to a day is on it whatever the week would say, unless they are resting.
 */
export function planTraining(p: Profile, today: string, count: number, done: Map<string, Session>, skipped: Map<string, Session>, isOff = (_: string) => false, race: (day: string) => ReturnType<typeof around> = () => ({ left: null, since: null, off: 0, easy: 0 }), asked: (day: string) => Asked | undefined = () => undefined) {
  const out = new Map<string, Session>();
  const history = new Map(done);
  const at = (d: string) => history.get(d);
  const back = (d: string, n: number) => range(addDays(d, -n), addDays(d, -1));
  const lifts = p.liftsPerWeek;
  const runs = isFrail(p) ? Math.min(3, p.runsPerWeek) : p.runsPerWeek;
  /** A day between runs, for legs that are new to it or have to be careful. */
  const isSpaced = (!!p.newRunner || !!p.limits?.gentle) && runs <= 4;
  const doubles = Math.max(0, lifts + runs - 6);
  // The weekend, or the last day of the week they do train on.
  const free = [6, 0, 5, 4, 3, 2, 1].filter((d) => !p.noTrain?.includes(d));
  /** The days they named, as long as there are as many as they want to train. */
  const named = (days: number[] | undefined, n: number) => (days?.length === n && n ? days : null);
  const liftDays = named(p.liftDays, lifts), runDays = named(p.runDays, runs);
  const ends = (runDays ? free.filter((d) => runDays.includes(d)) : free);
  const longDays = ends.filter((d) => d === 6 || d === 0).length ? ends.filter((d) => d === 6 || d === 0) : ends.slice(0, 1);

  for (const day of range(today, addDays(today, count - 1))) {
    const actual = day === today ? done.get(day) : undefined;
    const passed = day === today ? skipped.get(day) : undefined;
    const week = back(day, 6);
    const session: Session = { lift: actual?.lift ?? false, run: actual?.run ?? null };
    const { left, since, off, easy } = race(day);
    const resting = !!p.restUntil && day <= p.restUntil;
    const want = asked(day);
    if (!resting && left !== 0) {
      if (want?.lift && lifts > 0 && !passed?.lift) session.lift = true;
      if (want?.run && runs > 0 && !passed?.run) session.run ??= want.run;
    }
    if (left === 0) {
      if (!resting && !passed?.run) session.run ??= 'race';
    } else if (!resting && !isOff(day) && !p.noTrain?.includes(weekday(day)) && left !== 1 && !(since !== null && since <= off)) {
      const raceWeek = left !== null && left < 7;
      const lifted = week.filter((d) => at(d)?.lift).length;
      const yesterday = at(addDays(day, -1));
      const spaced = liftDays ? liftDays.includes(weekday(day)) : lifts <= 3 ? !yesterday?.lift : !back(day, left !== null && lifts >= 5 && runs >= 5 ? 3 : 2).every((d) => at(d)?.lift);
      const weekend = longDays.includes(weekday(day));
      const longDue = !raceWeek && !isFrail(p) && !week.some((d) => at(d)?.run === 'long');
      // With one day for it, or a race ahead, the long run goes before lifting.
      const fresh = longDue && runs > 0 && !passed?.run && (left !== null ? weekend || (lifts <= 3 && weekday(day) === 5) : weekend && longDays.length === 1);
      if (!session.lift && want?.lift !== false && !passed?.lift && lifts > 0 && lifted < lifts && spaced && !(fresh && !liftDays) && !(left !== null && left <= 2)) session.lift = true;

      const active = week.every((d) => at(d)?.lift || at(d)?.run);
      const ran = week.filter((d) => at(d)?.run);
      const doubled = week.filter((d) => at(d)?.lift && at(d)?.run).length;
      const room = !!runDays || (session.lift ? doubled < doubles : !active);
      const long = longDue && weekend && (!session.lift || !!runDays);
      // Weekdays leave one run for the weekend, and a light week leaves days between sessions.
      const saved = longDue && !weekend && runs > 1 && !p.newRunner ? 1 : 0;
      // Not the day before the long run either.
      const spread = runDays ? runDays.includes(weekday(day)) : isSpaced ? !yesterday?.run : long || lifts + runs > 4 || !(yesterday?.lift || yesterday?.run || (saved && weekday(addDays(day, 1)) === longDays[0]));
      if (!session.run && want?.run !== null && !passed?.run && runs > 0 && ran.length < runs - (runDays ? 0 : saved) && room && spread) {
        const hardDue = runs > 1 && !p.limits?.gentle && !(p.easyRuns && left === null) && !(left !== null && left < 3) && !(since !== null && since <= easy) && !week.some((d) => at(d)?.run === 'quality');
        if (long) session.run = 'long';
        // Five lifts and a long run leave no other day for it.
        else if (session.lift && !(left !== null && lifts >= 5 && runs >= 4)) session.run = 'easy';
        else if (hardDue && !weekend && yesterday?.run !== 'long' && !(saved && weekday(addDays(day, 1)) === longDays[0])) session.run = 'quality';
        else session.run = 'easy';
      }
    }
    history.set(day, session);
    out.set(day, session);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Lifting

const round = (w: number, step: number) => Math.round(w / step) * step;
export const plateStep = (unit: 'lb' | 'kg') => (unit === 'lb' ? 5 : 2.5);
const isBar = (equipment: Exercise['equipment']) => equipment === 'barbell';

/** Every weight there is for a kind of exercise, lightest first, or null where anything goes. */
function weights(p: Program, equipment: Exercise['equipment']): number[] | null {
  if (equipment === 'dumbbell') return p.gear?.dumbbells ?? null;
  if (!isBar(equipment)) return null;
  // Kilos come as 20, 10, 5 and 2.5 unless they say, so there are 5 between one weight and the next.
  if (!p.gear?.plates) return p.unit === 'kg' ? Array.from({ length: 121 }, (_, i) => p.bar + i * 5) : null;
  let sides = new Set([0]);
  for (const { weight, pairs } of p.gear.plates) sides = new Set([...sides].flatMap((s) => Array.from({ length: pairs + 1 }, (_, n) => Math.round((s + n * weight) * 100) / 100)));
  return [...sides].map((s) => p.bar + s * 2).sort((a, b) => a - b);
}

/** The closest that can be loaded. Of two as close it is the lighter. */
function fit(p: Program, equipment: Exercise['equipment'], weight: number, step = isBar(equipment) ? plateStep(p.unit) : 1) {
  if (weight <= 0) return weight;
  const have = weights(p, equipment);
  if (have?.length) return have.reduce((a, b) => (Math.abs(b - weight) < Math.abs(a - weight) - 1e-6 ? b : a));
  return Math.max(isBar(equipment) ? p.bar : step, round(weight, step));
}

/** The bar, then up to three climbing sets. */
const WARMUP: Warmup[] = [{ percent: 0, reps: 5 }, { percent: 55, reps: 5 }, { percent: 75, reps: 3 }, { percent: 90, reps: 2 }];

/** Without the sets that are hardly heavier than the one before. Muscles already warm skip the empty bar. */
export function warmups(p: Program, weight: number, isWarm = false): LiftSet[] {
  if (weight <= p.bar * 1.2) return [];
  let last = { percent: 0, weight: p.bar };
  return (p.warmup ?? WARMUP).flatMap(({ percent, reps }) => {
    const w = percent ? fit(p, 'barbell', (weight * percent) / 100) : p.bar;
    if (w >= weight || (percent !== last.percent && w < last.weight + plateStep(p.unit) * 2)) return [];
    last = { percent, weight: w };
    return percent || !isWarm ? [{ weight: w, reps }] : [];
  });
}

/** What a set at a share of the working weight is loaded with. */
const loadOf = (p: Program, ex: Exercise, weight: number, percent: number) => (percent === 100 ? weight : fit(p, ex.equipment, (weight * percent) / 100, plateStep(p.unit)));

/** Every set of an exercise with what it is done with. */
export const setsOf = (p: Program, ex: Exercise, weight: number): LiftSet[] =>
  (ex.work?.map((s) => ({ weight: s.weight ?? loadOf(p, ex, weight, s.percent), reps: s.reps })) ?? Array.from({ length: ex.sets }, () => ({ weight, reps: ex.reps })));

/** The warm-up of one exercise. Later ones start on muscles already warm. */
export const leadUp = (p: Program, ex: Exercise, weight: number, index: number) =>
  (ex.equipment === 'barbell' && !ex.timed ? warmups(p, setsOf(p, ex, weight)[0]?.weight ?? weight, index > 0) : []);

/** Nothing heavier can be put together. */
const isAll = (p: Program, ex: Exercise, weight: number) => weight > 0 && !ex.timed && weight === weights(p, ex.equipment)?.at(-1);

function describe(program: Program, ex: Exercise, weight: number) {
  const { lift } = words();
  if (isAll(program, ex, weight)) return lift.allThereIs;
  const fails = program.lifts[ex.name]?.fails ?? 0;
  if (fails === 1) return lift.again;
  if (fails === 2) return lift.third;
  if (program.lifts[ex.name]?.wins) return lift.oncemore;
  if (weight <= program.bar && isBar(ex.equipment)) return lift.justTheBar;
  return ex.work?.at(-1)?.plus ? lift.plus : '';
}

/** What the program has, by name. Where a name is there twice, the first counts. */
export const exercisesOf = (p: Program | null) => new Map((p?.workouts ?? []).flatMap((w) => w.exercises).reverse().map((e) => [e.name, e]));

const equipmentOf = (p: Program, name: string) => exercisesOf(p).get(name)?.equipment ?? 'barbell';

/** A share of a weight, as it can be loaded. All of it is only changed by what there is to load. */
function lighter(p: Program, name: string, weight: number, share: number) {
  const equipment = equipmentOf(p, name);
  return share >= 1 && !weights(p, equipment) ? weight : fit(p, equipment, weight * Math.min(1, share));
}

/** Every working weight taken down, for coming back after a break. */
export function easeBack(program: Program, share: number): Program {
  if (share >= 1) return program;
  return { ...program, lifts: Object.fromEntries(Object.entries(program.lifts).map(([name, l]) => [name, { ...l, weight: lighter(program, name, l.weight, share), fails: 0 }])) };
}

/** What is left of the working weights after time off: two weeks cost 10%, three 20%, more 30%. */
export function afterBreak(last: string | undefined, day: string) {
  const weeks = last ? Math.floor(daysBetween(last, day) / 7) : 0;
  return weeks < 2 ? 1 : 1 - Math.min(3, weeks - 1) / 10;
}

export const DELOAD_EVERY = 6;

/**
 * The easy week that is on or coming, as its first and last day. One is due after so many
 * weeks of lifting without a break, and it starts on the day of its first workout.
 */
export function deloadWeek(program: Program, lifts: { day: string; deload: boolean }[], today: string): { from: string; to: string } | null {
  const week = (from: string) => ({ from, to: addDays(from, 6) });
  if (program.deloadFrom && addDays(program.deloadFrom, 6) >= today) return week(program.deloadFrom);
  const every = program.deloadEvery ?? DELOAD_EVERY;
  if (!every) return null;
  let block: string | null = null;
  let easy: string | null = null;
  let before: string | null = null;
  for (const l of [...lifts].sort((a, b) => (a.day < b.day ? -1 : 1))) {
    // Ten days off are a rest of their own.
    if (before && daysBetween(before, l.day) >= 10) { block = null; easy = null; }
    if (l.deload) { easy ??= l.day; block = null; } else { block ??= l.day; easy = null; }
    before = l.day;
  }
  if (easy && addDays(easy, 6) >= today) return week(easy);
  if (!block || !before || daysBetween(before, today) >= 10) return null;
  // One asked for, or called off, starts the count again.
  const since = program.deloadFrom ? addDays(program.deloadFrom, 7) : '';
  const due = addDays(since > block ? since : block, every * 7);
  return week(due > today ? due : today);
}

/** How a workout is made easier: a deload has fewer sets too. */
export type Ease = 'deload' | 'tired' | null;

/** The program's next workout, as it will be done. */
export function nextLift(p: Program, ease: Ease = null): LiftDetail {
  const w = p.workouts[p.next % p.workouts.length]!;
  return {
    type: 'lift',
    workout: w.name,
    unit: p.unit,
    ...(ease && { deload: true }),
    exercises: w.exercises.map((ex, j) => {
      const weight = lighter(p, ex.name, p.lifts[ex.name]?.weight ?? 0, ease === 'deload' ? 0.7 : ease === 'tired' ? 0.9 : 1);
      const sets = ease === 'deload' ? Math.ceil(ex.sets * 0.6) : ex.sets;
      // With no more weight to add, there are still reps to add.
      const more = isAll(p, ex, weight) && Array.from({ length: sets }, (_, i): WorkSet => ({ percent: 100, reps: ex.repsMax ?? ex.reps, ...(i === sets - 1 && { plus: true }) }));
      const work = ease ? ex.work?.slice(0, sets).map((s) => ({ ...s, plus: false })) : ex.work ?? (more || undefined);
      return {
        ...ex,
        ...(work && { work }),
        sets,
        // Nothing is chased in an easy workout, so a range is done at its bottom.
        repsMax: ease || work ? null : ex.repsMax,
        weight,
        warmups: leadUp(p, { ...ex, work }, weight, j),
        note: ease ? '' : describe(p, ex, weight),
      };
    }),
  };
}

/**
 * How often a weight has to go well before there is more. Once, for a beginner and a small step. More often when what there
 * is to load makes the step bigger than the program wants or than a tenth of the weight, and when weight should come slowly.
 */
function winsFor(p: Program, ex: Exercise, lift: { weight: number; increment: number }) {
  const step = heavier(p, ex, lift.weight, lift.increment) - lift.weight;
  if (step <= 0 || lift.weight <= 0) return 1;
  const isSmall = isBar(ex.equipment) && step <= plateStep(p.unit);
  // Every lift on every training day, or weight that should come slowly.
  const often = (p.workouts.length === 1 ? 2 : 1) * (p.isSlow ? 2 : 1);
  const big = Math.max(lift.increment > 0 ? Math.round(step / lift.increment) : 1, isSmall ? 1 : Math.ceil(step / lift.weight / 0.1 - 0.01));
  return clamp(big * often, 1, 3);
}

/** What a lift goes up to once it went well: the next weight there is, or no further than the last. On a bar that is a plate on each side, unless they said they have smaller ones. */
function heavier(p: Program, ex: Exercise, weight: number, increment: number) {
  const more = Math.round((weight + (increment > 0 && isBar(ex.equipment) && !p.gear?.plates ? Math.max(increment, plateStep(p.unit)) : increment)) * 100) / 100;
  const have = weights(p, ex.equipment);
  return have ? Math.max(weight, have.find((w) => w >= more) ?? have.at(-1) ?? 0) : more;
}

/** What it drops to after three misses running: 10% less, or the first weight below that. */
function dropped(p: Program, ex: Exercise, weight: number, increment: number) {
  const have = weights(p, ex.equipment);
  if (have?.length) return have.findLast((w) => w <= weight * 0.9) ?? have[0]!;
  return isBar(ex.equipment) ? Math.max(p.bar, round(weight * 0.9, plateStep(p.unit))) : Math.max(0, round(weight * 0.9, Math.max(increment, 1)));
}

/** The reps each set has to get for the weight to go up. */
const aims = (e: Exercise) => e.work?.map((s) => s.reps) ?? Array<number>(e.sets).fill(e.repsMax ?? e.reps);

/** The program after a workout that went as planned. */
export function assume(p: Program, d: LiftDetail): Program {
  return advance(p, { startedAt: 0, endedAt: 0, deload: d.deload, exercises: d.exercises.map((e) => ({ name: e.name, weight: e.weight, target: e.reps, reps: aims(e), justToday: e.justToday })) });
}

/**
 * The program after a workout. Every set at its reps adds the increment (or,
 * with a rep range, every set at the top of it). Three misses running drop the
 * weight 10%. A lift that was not touched stays as it was.
 */
export function advance(program: Program, result: LiftResult): Program {
  const p = structuredClone(program);
  const workout = p.workouts[p.next % p.workouts.length];
  const doneAny = result.exercises.some((e) => e.reps.some((r) => r > 0));
  if (!workout || !doneAny) return p;
  if (result.deload) {
    // It only moves on to the next workout. The working weights wait.
    p.next = (p.next + 1) % p.workouts.length;
    return p;
  }
  for (const done of result.exercises) {
    const ex = workout.exercises.find((e) => e.name === done.name);
    const lift = p.lifts[done.name];
    if (!ex || !lift || ex.raises === false || done.justToday || !done.reps.some((r) => r > 0)) continue;
    if (lift.weight !== done.weight) delete lift.wins;
    lift.weight = done.weight;
    const aim = aims(ex);
    const all = (isEnough: (reps: number, set: number) => boolean) => done.reps.length >= ex.sets && done.reps.slice(0, ex.sets).every(isEnough);
    if (all((r, i) => r >= aim[i]!)) {
      lift.fails = 0;
      // Without a weight on record there is nothing to add to.
      if (ex.timed || done.weight <= 0) continue;
      const wins = (lift.wins ?? 0) + 1;
      if (wins < winsFor(p, ex, lift)) { lift.wins = wins; continue; }
      delete lift.wins;
      lift.weight = heavier(p, ex, done.weight, lift.increment);
    } else if (!ex.work && all((r) => r >= ex.reps)) {
      lift.fails = 0;
    } else if (++lift.fails >= 3) {
      lift.fails = 0;
      lift.weight = dropped(p, ex, done.weight, lift.increment);
    }
  }
  p.next = (p.next + 1) % p.workouts.length;
  return p;
}

/** Seconds of rest in an exercise. A set may have its own. */
const resting = (e: Exercise) => e.work?.reduce((sum, set) => sum + (set.rest ?? e.rest), 0) ?? e.sets * e.rest;

/** With 40 seconds a set, a minute a warm-up set and five to get going, to the nearest five. */
export const liftMinutes = (d: LiftDetail) =>
  Math.round((d.exercises.reduce((sum, e) => sum + e.sets * 40 + resting(e) + e.warmups.length * 60, 0) / 60 + 5) / 5) * 5;

/** StrongLifts 5×5, for someone who gives no program of their own. */
export function defaultProgram(unit: 'lb' | 'kg'): Program {
  const { workout, squat, bench, row, press, deadlift } = words().lift;
  const lb = unit === 'lb';
  const ex = (name: string, sets = 5): Exercise => ({ name, equipment: 'barbell', sets, reps: 5, repsMax: null, timed: false, rest: 180 });
  const lift = (l: number, k: number, inc: [number, number] = [5, 2.5]) => ({ weight: lb ? l : k, increment: lb ? inc[0] : inc[1], fails: 0 });
  return {
    name: 'StrongLifts 5×5', unit, bar: lb ? 45 : 20, next: 0,
    workouts: [
      { name: workout('A'), exercises: [ex(squat), ex(bench), ex(row)] },
      { name: workout('B'), exercises: [ex(squat), ex(press), ex(deadlift, 1)] },
    ],
    lifts: {
      [squat]: lift(45, 20), [bench]: lift(45, 20), [row]: lift(65, 30), [press]: lift(45, 20), [deadlift]: lift(95, 40, [10, 5]),
    },
  };
}

// ---------------------------------------------------------------------------
// Running

/** Easy pace of someone with no runs on record, in seconds a kilometre, by how far they run a week. */
const EASY_PACE = (km: number) => (km < 15 ? 440 : km < 50 ? 390 : 340);
const WALK_PACE = 690;
const FIRST_PACE = 540; // of someone who runs a minute and walks the next

/**
 * From walking to half an hour of running in six weeks, three runs a week: seconds to run and
 * to walk, and how often. It goes by the runs done, so a missed one is still to come.
 */
const FIRST_RUNS: [run: number, walk: number, times: number][] = [
  [60, 90, 8], [90, 120, 6], [120, 90, 6], [180, 90, 5], [240, 120, 4], [300, 120, 4], [420, 120, 3], [600, 120, 2], [900, 120, 2],
];
const RUNS_EACH = 2;

/** Walks that come before the first step is run. With a heart to look after they go on until they say that they run. */
export const walksFirst = (p: Partial<Pick<Profile, 'limits' | 'newRunner'>> & Parameters<typeof hasHeart>[0]) => (!p.limits?.gentle ? 0 : hasHeart(p) ? Infinity : 6);

/** The walk that comes after `done` others: from half an hour to three quarters. */
export function walk(done: number, units: Profile['units']): RunDetail {
  const { step: say, run } = words(), brisk = Math.min(35, 20 + Math.floor(done / 2) * 5) * 60;
  return {
    type: 'run', run: 'easy', meters: tidy(((brisk + 600) / WALK_PACE) * 1000, units),
    steps: [step('warm', say.walk, { seconds: 300 }, run.stop), step('steady', say.brisk, { seconds: brisk }, say.talkCue), step('cool', say.walk, { seconds: 300 }, say.coolCue)],
  };
}

/** How far they are with learning to run, or null for someone who can. */
export function firstRuns(p: Pick<Profile, 'newRunner' | 'weeklyRunKm'> & Parameters<typeof walksFirst>[0], workouts: Workout[]) {
  const runs = workouts.filter((w) => w.kind === 'run');
  if (!p.newRunner || p.weeklyRunKm > 0 || runs.length >= FIRST_RUNS.length * RUNS_EACH + walksFirst(p)) return null;
  // Whoever has run three kilometres in one go, and not slowly, is past this.
  if (runs.some((w) => w.data.meters >= 3000 && w.data.seconds / (w.data.meters / 1000) < 450)) return null;
  return runs.length;
}

/** The run that comes after `done` others, for someone learning to. */
export function firstRun(done: number, units: Profile['units']): RunDetail {
  const { step: say } = words();
  const [run, walk, times] = FIRST_RUNS[Math.min(Math.floor(done / RUNS_EACH), FIRST_RUNS.length - 1)]!;
  const steps = [step('warm', say.walk, { seconds: 300 }, say.briskCue)];
  for (let i = 1; i <= times; i++) {
    steps.push(step('steady', say.rep(say.run, i, times), { seconds: run }, say.easyCue));
    if (i < times) steps.push(step('easy', say.walk, { seconds: walk }, say.recoverCue));
  }
  steps.push(step('cool', say.walk, { seconds: 300 }, say.coolCue));
  return { type: 'run', run: 'easy', meters: tidy((steps.reduce((s, x) => s + x.seconds!, 0) / FIRST_PACE) * 1000, units), steps };
}

/** The easy pace of someone with a heart, joints or years to be careful with: twelve minutes a mile. */
const CAREFUL = 450;

/** Easy pace, from the last month of runs. Until there are three, from the race they aim for and how much they run. */
export function easyPace(workouts: Workout[], p: Pick<Profile, 'weeklyRunKm' | 'limits' | 'birthYear' | 'weightKg' | 'heightCm'>, races: { meters: number; target?: number | null }[] = []) {
  const paces = workouts.filter((w) => w.kind === 'run' && w.data.meters > 1500).map((w) => w.data.seconds / (w.data.meters / 1000)).sort((a, b) => a - b);
  if (paces.length >= 3) return paces[Math.floor(paces.length / 2)]!;
  // A fifth to a third slower than they race, the more so the shorter the race.
  const aims = races.flatMap((r) => (r.target ? [(r.target / (r.meters / 1000)) * (r.meters > 30_000 ? 1.2 : r.meters > 15_000 ? 1.27 : 1.35)] : []));
  const isCareful = !aims.length && p.weeklyRunKm < 25 && (p.limits?.gentle || p.birthYear <= new Date().getFullYear() - 60 || p.weightKg >= 30 * (p.heightCm / 100) ** 2);
  return clamp(isCareful ? CAREFUL : Math.min(EASY_PACE(p.weeklyRunKm), ...aims), 240, 540);
}

/** Kilometres to run this week: 8% over the recent average, with every fourth week lighter. */
export function weeklyKm(p: Profile, workouts: Workout[], today: string) {
  const recent = [1, 2, 3].map((w) =>
    workouts.filter((x) => x.kind === 'run' && x.day >= addDays(today, -7 * w) && x.day < addDays(today, -7 * (w - 1)))
      .reduce((s, x) => s + x.data.meters / 1000, 0));
  const ran = recent.filter((k) => k > 0);
  // What they said counts until there are two weeks to go by.
  const isNew = !workouts.some((x) => x.kind === 'run' && x.day < addDays(today, -14));
  const base = Math.max(isNew ? p.weeklyRunKm : 0, ran.reduce((a, b) => a + b, 0) / Math.max(1, ran.length));
  const start = Math.max(base, p.runsPerWeek * 3);
  const deload = Math.floor(Date.parse(today) / (7 * 86_400_000)) % 4 === 3;
  return ran.length === 0 ? start : start * (deload ? 0.8 : 1.08);
}

/** The most for someone who weighs too little, until that is put right: about half an hour. */
const SHORT_RUN = 4000;

export function runDetail(run: RunType, p: Profile, km: number, pace: number): RunDetail {
  const { step } = words();
  const share = { easy: 1, quality: 1, long: 1.5, race: 1 };
  const n = Math.max(1, p.runsPerWeek);
  const units = n === 1 ? 1 : n + 0.5;
  const meters = tidy(Math.min((km * 1000 * (n === 1 ? 1 : share[run])) / units, isFrail(p) ? SHORT_RUN : Infinity), p.units);
  if (run !== 'quality') return easyRun(run, run === 'long' ? step.long : step.easy, meters);
  const work = Math.max(600, (meters / 1000) * pace - 900);
  return intervals(p.units, pace, { reps: clamp(Math.round(work / 300), 3, 6), seconds: 180, between: 120 });
}

/** To five minutes. `known` is how long it takes, where a treadmill sets the speed. */
export const runMinutes = (d: RunDetail, pace: number, known = d.steps.reduce((s, x) => s + (x.seconds ?? ((x.meters ?? 0) / 1000) * pace), 0)) =>
  Math.round(known / 60 / 5) * 5 || 5;

/** Metres as "3.1 mi" or "5 km". */
export function distance(meters: number, units: Profile['units'], places = 1) {
  const unit = distanceUnit(units);
  return `${Number((meters / unit.meters).toFixed(places))} ${unit.name}`;
}
