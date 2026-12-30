import { age, hasHeart } from './body.ts';
import { get, set, type Workout } from './db.ts';
import { clamp, distanceUnit } from './numbers.ts';
import { easyRun, step, tidy } from './races.ts';
import { afterBreak } from './training.ts';
import type { Belt, Lap, Profile, Race, RunDetail, RunResult, RunStep } from './types.ts';
import { words } from './words.ts';

// What a treadmill is set to, and how that goes up. It works like the weights: a run done as planned
// makes a later one a little harder, and one that was turned down on the way goes on from there. All of
// it follows from the runs on record, so one that is deleted or undone takes its step back with it.

/** What they asked for in words. It holds until the next run of that sort says otherwise. */
export type BeltAsk = { at: number; on?: boolean | null; easy?: number | null; hard?: number | null; hill?: number | null };

/** Every treadmill goes in tenths, of miles or of kilometres an hour. */
const tenths = (kmh: number, units: Profile['units']) => {
  const unit = distanceUnit(units).meters / 10_000;
  return Number((Math.round(kmh / unit) * unit).toFixed(3));
};
const stepOf = (units: Profile['units']) => (units === 'imperial' ? 0.160934 : 0.2);
/** Below what the belt can tell apart. */
const NEAR = 0.05;

const WALK = 5.4, SLOW_WALK = 4.6;
/** Easy runs at one speed before it goes up. */
const EASY_TIMES = 3;
/** With no speed to go by, people run faster than is easy. */
const UNTOLD = 0.88;
const HILL = { from: 4, step: 0.5, most: 8 };

const speedOf = (meters: number, seconds: number) => (meters / seconds) * 3.6;
const secondsOf = (s: RunStep) => s.seconds ?? (s.belt ? ((s.meters ?? 0) / s.belt.speed) * 3.6 : 0);

/** What a run was done at where it counts, and whether that was all that was asked. Null when it had none of that sort. */
function done(w: Workout, of: Belt['of']) {
  const laps = ((w.data.laps ?? []) as Lap[]).filter((l) => l.of === of && l.seconds >= 20);
  const last = laps.at(-1);
  if (last) return { speed: last.speed, incline: last.incline, made: w.data.made !== false, isSet: true };
  // Read off its screen or told, so there is only what it came to.
  if (of !== 'easy' || w.data.laps || w.data.run === 'quality' || !(w.data.meters > 0 && w.data.seconds > 0)) return null;
  return { speed: speedOf(w.data.meters, w.data.seconds) * (w.data.told ? 1 : UNTOLD), incline: (w.data.incline as number | undefined) ?? null, made: true, isSet: false };
}

/** Whether a run went as it was planned: long enough, and never turned down. */
export function wasMade(laps: Lap[], plan: RunDetail | null) {
  const of = plan && (['hill', 'hard', 'easy'] as const).find((x) => plan.steps.some((s) => s.belt?.of === x));
  if (!of) return true;
  const steps = plan.steps.filter((s) => s.belt?.of === of), mine = laps.filter((l) => l.of === of), last = mine.at(-1);
  const long = (list: number[]) => list.reduce((a, b) => a + b, 0), aim = steps[0]!.belt!;
  return !!last && long(mine.map((l) => l.seconds)) >= 0.9 * long(steps.map(secondsOf)) && last.speed > aim.speed - NEAR && last.incline > aim.incline - NEAR;
}

/** The laps as the phone sends them, without what no treadmill does. */
export function cleanLaps(laps: RunResult['laps']): Lap[] | undefined {
  const fine = (Array.isArray(laps) ? laps : []).slice(0, 200).filter((l) => typeof l?.of === 'string' && l.seconds > 0 && l.speed > 0 && l.speed <= 30 && l.incline >= -10 && l.incline <= 40);
  return fine.length ? fine.map(({ of, speed, incline, seconds }) => ({ of, speed, incline, seconds: Math.round(seconds) })) : undefined;
}

/** Whether they run on one now: the last run was, unless they have said something since. */
export function isOnBelt(workouts: Workout[]) {
  const last = workouts.filter((w) => w.kind === 'run').at(-1), ask = get('belt');
  return ask && typeof ask.on === 'boolean' && ask.at > (last?.endedAt ?? 0) ? ask.on : !!last?.data.treadmill;
}

/**
 * Sets the belt for runs, in the order they come. `pace` is the easy one, in seconds a kilometre.
 * Whoever `isLearning` to run has longer to run each time, which is enough.
 *
 * Easy running goes up a tenth after three runs at the same speed, and not while the heart says that
 * it is not easy. Hard running takes turns: faster on the flat, a tenth more each time, then uphill at the easy
 * speed, half a percent steeper each time.
 */
export function beltFor(p: Profile, workouts: Workout[], pace: number, today: string, isLearning = false) {
  const { units } = p, up = stepOf(units), ask = get('belt');
  const mill = workouts.filter((w) => w.kind === 'run' && w.data.treadmill).reverse();
  const rest = 1 - (1 - afterBreak(workouts.filter((w) => w.kind === 'run').at(-1)?.day, today)) / 2;
  const isOn = isOnBelt(workouts);
  const of = (sort: Belt['of']) => mill.flatMap((w) => { const x = done(w, sort); return x ? [{ ...x, at: w.endedAt, hr: w.data.hr as number | undefined }] : []; });
  const asked = (sort: 'easy' | 'hard' | 'hill', since = 0) => (ask && ask.at > since ? ask[sort] ?? null : null);

  // What a run came to with the walks in it is no speed to run at.
  const easies = of('easy').filter((x) => !isLearning || x.isSet), last = easies[0];
  const same = easies.slice(0, EASY_TIMES).filter((x) => x.made && Math.abs(x.speed - last!.speed) < NEAR && !(x.hr && x.hr > 0.8 * (208 - 0.7 * age(p, today))));
  const isDue = same.length === EASY_TIMES && !isLearning && !hasHeart(p);
  const easy = tenths(asked('easy', last?.at) ?? (last ? last.speed * rest + (isDue && rest === 1 ? up : 0) : 3600 / pace), units);
  // As much as the air takes outside. Someone to be careful with starts flat.
  const flat = last?.incline ?? (p.limits?.gentle ? 0 : 1);

  const fast = of('hard')[0], steep = of('hill')[0], slope = steep?.incline ?? HILL.from;
  // Past this the easy speed has to come up first.
  const raise = (from: number) => (from + up <= easy * 1.35 ? from + up : from);
  let hard = asked('hard', fast?.at) ?? (fast ? (fast.made && rest === 1 ? raise(fast.speed) : fast.speed * rest) : easy * 1.18);
  let hill = asked('hill', steep?.at) ?? (steep?.made && slope < HILL.most ? slope + HILL.step : slope);
  // The one that was not last.
  let isUphill = !!fast && !((steep?.at ?? 0) > fast.at);
  const walked = of('walk')[0]?.speed;

  const { step: say } = words();
  const set = (sort: Belt['of'], speed: number, incline = flat): Belt => ({ of: sort, speed: tenths(speed, units), incline });
  const walking = set('walk', walked ?? (p.limits?.gentle ? 5 : WALK));

  /** `race` when its hard part is run at the pace of one. */
  return (d: RunDetail, race: Race | null): RunDetail => {
    if (d.run === 'race') return d;
    const isWalk = d.steps[1]?.label === say.brisk, isFirst = !isWalk && d.steps[0]?.label === say.walk;
    const isRacePace = (s: RunStep) => s.label.startsWith(say.racePace), isStride = (s: RunStep) => s.label.startsWith(say.stride);
    // Twenty seconds are over before the belt is up to speed.
    if (isOn && d.steps.some(isStride)) d = easyRun('easy', say.easy, d.meters);
    const reps = d.steps.filter((s) => s.kind === 'hard' && !isRacePace(s) && !isStride(s)).length;
    const climbs = isOn && isUphill && reps > 0;
    const belt = (s: RunStep): Belt => {
      if (isWalk) return s.kind === 'steady' ? walking : set('warm', Math.min(SLOW_WALK, walking.speed));
      if (isFirst) return s.kind === 'steady' ? set('easy', easy) : walking;
      if (s.kind === 'easy') return walking;
      if (s.kind === 'warm' || s.kind === 'cool') return set('warm', easy * 0.9);
      if (s.kind === 'steady') return set('easy', easy);
      if (isRacePace(s)) return set('race', race?.target ? speedOf(race.meters, race.target) : easy * 1.1);
      if (isStride(s)) return set('stride', easy * 1.25);
      return climbs ? set('hill', easy, clamp(hill, 0, 15)) : set('hard', hard);
    };
    let i = 0;
    const steps = d.steps.map((s) => {
      const on = { ...s, belt: belt(s) };
      return on.belt.of === 'hill' ? { ...step(s.kind, say.rep(say.hill, ++i, reps), { seconds: s.seconds ?? undefined, meters: s.meters ?? undefined }, say.hillCue), belt: on.belt } : on;
    });
    if (isOn && reps) {
      // The next one still to come goes on from here.
      if (climbs) hill = Math.min(HILL.most, hill + HILL.step); else hard = raise(hard);
      isUphill = !isUphill;
    }
    if (!isOn) return { ...d, steps };
    const isTimed = d.steps.every((s) => s.seconds);
    return { ...d, steps, treadmill: true, ...(isTimed && { meters: tidy(steps.reduce((sum, s) => sum + (s.seconds! * s.belt.speed) / 3.6, 0), units) }) };
  };
}

/** How long a run takes on the belt, in seconds. */
export const beltSeconds = (d: RunDetail) => d.steps.reduce((sum, s) => sum + secondsOf(s), 0);

/** "7.4 mph", or "5%" for hills: what there is to a run on a treadmill besides how far. */
export function beltNote(d: RunDetail, units: Profile['units']) {
  const main = d.treadmill && (d.steps.find((s) => s.kind === 'hard') ?? d.steps.find((s) => s.kind === 'steady'))?.belt;
  if (!main) return null;
  const { run: say } = words();
  return main.of === 'hill' ? say.incline(main.incline) : `${Number((main.speed / (distanceUnit(units).meters / 1000)).toFixed(1))} ${units === 'imperial' ? 'mph' : 'km/h'}`;
}

/** Changes what the belt is set to from now on, or whether they use one. Speeds in km/h. */
export function askBelt({ on, easy, hard, hill }: Omit<BeltAsk, 'at'>) {
  const old = get('belt'), fine = (n: unknown, low: number, high: number) => (typeof n === 'number' && n >= low && n <= high ? n : undefined);
  const speeds = { easy: fine(easy, 2, 25), hard: fine(hard, 2, 25), hill: fine(hill, 0, 15) };
  set('belt', { ...old, ...Object.fromEntries(Object.entries(speeds).filter(([, v]) => v !== undefined)), ...(typeof on === 'boolean' && { on }), at: Date.now() });
}
