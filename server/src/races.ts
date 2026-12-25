import { randomUUID } from 'node:crypto';
import { get, set, type Workout } from './db.ts';
import { today } from './now.ts';
import { clamp, distanceUnit } from './numbers.ts';
import { addDays, daysBetween, isDay } from './time.ts';
import { Bad, type Goal, type Profile, type Race, type RunDetail, type RunStep, type RunType } from './types.ts';
import { words } from './words.ts';

// Training for a race, worked back from its day: long runs build past the distance (or as
// near as is sensible for a long one), hard running gets closer to race pace, then it eases
// off. Everything is counted from what was really run, so a missed week changes the ones after.

export const races = () => get('races') ?? [];

/** Those still to be run, soonest first. */
export const ahead = (day: string, list = races()) => list.filter((r) => r.day >= day).sort((a, b) => (a.day < b.day ? -1 : 1));

export const raceOn = (day: string, list = races()) => list.find((r) => r.day === day) ?? null;

/** A race as the phone or Claude gives it, made safe to plan with. */
export function cleanRace(raw: Partial<Race>): Race {
  const { day = '', meters = 0, target } = raw;
  if (!isDay(day)) throw new Bad(words().race.day);
  if (daysBetween(today(), day) > 800) throw new Bad(words().race.far);
  if (!(meters >= 400 && meters <= 250_000)) throw new Bad(words().race.distance);
  const start = Number(raw.start ?? 480);
  return {
    id: raw.id || randomUUID(), name: (raw.name ?? '').trim().slice(0, 60) || words().run.race, day, meters: Math.round(meters),
    start: start >= 0 && start < 1440 ? Math.round(start) : 480,
    // Between a world record and a slow walk.
    target: target && target / meters > 0.13 && target / meters < 1.5 ? Math.round(target) : null,
    sure: raw.sure !== false,
  };
}

/** Replaces the races still to come. One already run stays, for the days that ease back in after it. */
export function setRaces(list: Partial<Race>[]) {
  const clean = list.slice(0, 8).map(cleanRace);
  const past = races().filter((r) => r.day < today() && r.day >= addDays(today(), -30) && !clean.some((c) => c.id === r.id));
  set('races', [...past, ...clean].sort((a, b) => (a.day < b.day ? -1 : 1)));
}

/** How many runs a week to give someone who is training for a race and has not said. */
export const runsFor = (list: Race[], lifts: number) =>
  Math.max(0, ...list.map((r) => (r.meters > 16_000 ? 4 : 3))) - (list.length && lifts >= 5 ? 1 : 0);

// ---------------------------------------------------------------------------
// The weeks

type Phase = 'base' | 'build' | 'pace' | 'taper' | 'race';
/** Seven days that end on the weekday of the race. */
export type Week = { from: string; to: string; phase: Phase; long: number; total: number };

/** The long run's part of a week, by runs a week. */
const SHARE = [1, 1, 0.6, 0.45, 0.38, 0.34, 0.31, 0.29];

/** Weeks that ease off, the race's own included. */
const tapering = (meters: number) => (meters < 8000 ? 1 : meters <= 25_000 ? 2 : 3);

/** The longest run worth doing before a race. */
export const longest = (meters: number) =>
  meters <= 12_000 ? Math.max(meters * 1.25, Math.min(meters * 1.6, 8000)) : meters <= 22_000 ? Math.max(15_000, meters * 0.9) : Math.max(19_800, Math.min(32_000, meters * 0.76));

/** To half a mile or half a kilometre. */
export const tidy = (meters: number, units: Profile['units']) => {
  const half = distanceUnit(units).meters / 2;
  return Math.round(Math.max(2, Math.round(meters / half)) * half);
};

type Runner = Pick<Profile, 'runsPerWeek' | 'weeklyRunKm' | 'units'>;
type Ran = Pick<Workout, 'kind' | 'day' | 'data'>;

export function course(p: Runner, race: Race, workouts: Ran[], from: string): Week[] {
  const left = daysBetween(from, race.day);
  if (left < 0) return [];
  const n = clamp(p.runsPerWeek, 1, 7);
  const share = SHARE[n]!;
  const first = Math.floor(left / 7);
  const start = addDays(race.day, -7 * first - 6);

  // Where they are: the last four weeks, or what they said until there are two weeks to go by.
  const runs = workouts.filter((w) => w.kind === 'run' && w.day < start);
  const recent = runs.filter((w) => w.day >= addDays(start, -28));
  const weeks = [1, 2, 3, 4].map((w) => recent.filter((x) => x.day >= addDays(start, -7 * w) && x.day < addDays(start, -7 * (w - 1))).reduce((s, x) => s + x.data.meters, 0)).filter((m) => m > 0);
  const isNew = !runs.some((w) => w.day < addDays(start, -14));
  const said = isNew ? p.weeklyRunKm * 1000 : 0;
  let load = Math.max(n * 3000, said, weeks.reduce((a, b) => a + b, 0) / Math.max(1, weeks.length));
  let long = Math.max(3000, said * share, ...recent.map((w) => w.data.meters));

  const peak = longest(race.meters);
  const taper = tapering(race.meters);
  long = Math.min(long, peak * 1.5);
  // Someone who has yet to start has nothing to rest from.
  const isDown = (k: number) => k % 4 === 3 && !(k === first - taper && !recent.length);
  const out: Week[] = [];
  for (let w = first; w >= 0; w--) {
    const k = w - taper;
    const week = { from: addDays(race.day, -7 * w - 6), to: addDays(race.day, -7 * w) };
    const add = (phase: Phase, l: number, total: number) => {
      const meters = l ? tidy(l, p.units) : 0;
      out.push({ ...week, phase, long: meters, total: Math.round(Math.max(total, meters + (n - 1) * 2000)) });
    };
    if (w === 0) { add('race', 0, load * 0.5); continue; }
    if (k < 0) { const ease = w === 1 ? 0.55 : 0.75; add('taper', long * ease, load * (ease + 0.1)); continue; }
    const phase = k >= 14 ? 'base' : k >= 6 ? 'build' : 'pace';
    // Three weeks up, one down. The weeks up share what is left to add, a tenth more at most.
    if (isDown(k)) { add(phase, long * 0.75, load * 0.75); continue; }
    let ups = 0;
    for (let i = k; i >= 0; i--) if (!isDown(i)) ups++;
    long += Math.max(0, Math.min((peak - long) / ups, Math.max(800, long * 0.1)));
    load = Math.min(Math.max(load, long / share), load * 1.12);
    add(phase, long, load);
  }
  return out;
}

/** The week a day is in, of the race that asks the most of it. A race's own week goes first. */
export function weekFor(p: Runner, workouts: Ran[], from: string, list = races()) {
  const all = ahead(from, list).map((race) => ({ race, weeks: course(p, race, workouts, from) }));
  return (day: string) => {
    const on = all.flatMap(({ race, weeks }) => weeks.filter((w) => w.from <= day && day <= w.to).map((week) => ({ race, week })));
    return on.find((x) => x.week.phase === 'race') ?? on.sort((a, b) => b.week.long - a.week.long)[0] ?? null;
  };
}

/** What races ask of a day, for laying out the week: days until the next one, and since the last. */
export function around(day: string, list = races()) {
  const next = ahead(day, list)[0];
  const last = list.filter((r) => r.day < day).sort((a, b) => (a.day < b.day ? 1 : -1))[0];
  return {
    left: next ? daysBetween(day, next.day) : null,
    since: last ? daysBetween(last.day, day) : null,
    /** Days without training after it, and days without hard running. */
    off: last ? (last.meters > 25_000 ? 4 : last.meters > 12_000 ? 2 : 1) : 0,
    easy: last ? (last.meters > 25_000 ? 14 : 7) : 0,
  };
}

/** The weeks up to a race, and a line only when there is less time than it asks for. */
export function outlook(p: Runner, race: Race, workouts: Ran[], from: string): { weeks: Week[]; line: string | null } {
  const weeks = course(p, race, workouts, from);
  const long = weeks.filter((w) => w.long > 0 && w.phase !== 'taper');
  const { race: say } = words();
  if (!long.length) return { weeks, line: say.close };
  const best = Math.max(...long.map((w) => w.long));
  if (best < longest(race.meters) * 0.8) return { weeks, line: say.soon(`${Number((best / distanceUnit(p.units).meters).toFixed(1))}`, p.units === 'imperial') };
  return { weeks, line: null };
}

// ---------------------------------------------------------------------------
// The runs

const pace = (perMeter: number, units: Profile['units']) => {
  const s = Math.round(perMeter * distanceUnit(units).meters);
  return words().run.pace(`${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`, units === 'imperial');
};
/** One step of a run. */
export const step = (kind: RunStep['kind'], label: string, by: { seconds?: number; meters?: number }, cue: string): RunStep => ({ kind, label, seconds: by.seconds ?? null, meters: by.meters ?? null, cue });

/** All of it at a pace that is easy to keep up. */
export const easyRun = (run: RunType, label: string, meters: number): RunDetail =>
  ({ type: 'run', run, meters, steps: [step('steady', label, { meters }, words().step.easyCue)] });

/** Hard bits with a rest between them, after a warm-up and before a cool-down. `pace` is the easy one, in seconds a kilometre. */
export function intervals(units: Profile['units'], pace: number, { reps, seconds, between, name = words().step.hard, cue = words().step.hardCue }: { reps: number; seconds: number; between: number; name?: string; cue?: string }): RunDetail {
  const { step: say } = words();
  const steps = [step('warm', say.warm, { seconds: 600 }, say.warmCue)];
  for (let i = 1; i <= reps; i++) {
    steps.push(step('hard', say.rep(name, i, reps), { seconds }, cue));
    if (i < reps) steps.push(step('easy', say.recover, { seconds: between }, say.recoverCue));
  }
  steps.push(step('cool', say.cool, { seconds: 300 }, say.coolCue));
  return { type: 'run', run: 'quality', meters: tidy((steps.reduce((s, x) => s + x.seconds!, 0) / pace) * 1000, units), steps };
}

export function raceDetail(race: Race, units: Profile['units']): RunDetail {
  const { run, step: say } = words();
  const cue = race.target ? say.targetCue(pace(race.target / race.meters, units)) : say.raceCue;
  return { type: 'run', run: 'race', meters: race.meters, steps: [step('steady', run.race, { meters: race.meters }, cue)] };
}

/** One run of a week on the way to a race. */
export function buildRun(run: RunType, p: Pick<Profile, 'units' | 'runsPerWeek'>, { race, week }: { race: Race; week: Week }, easy: number): RunDetail {
  const { step: say } = words();
  const n = Math.max(1, p.runsPerWeek);
  // At what they aim for, if they do; else by feel.
  const effort = race.target ? `${pace(race.target / race.meters, p.units)}.` : say.racePaceCue;
  // Every other week near the race, the end of the long run goes at the pace of the race.
  const fast = week.phase === 'pace' && race.meters <= 45_000 && (daysBetween(week.to, race.day) / 7) % 2 === 0 ? tidy(week.long * 0.2, p.units) : 0;
  if (run === 'long') {
    if (!fast) return easyRun(run, say.long, week.long);
    return { type: 'run', run, meters: week.long, steps: [step('steady', say.long, { meters: week.long - fast }, say.easyCue), step('hard', say.racePace, { meters: fast }, effort)] };
  }
  const rest = tidy(Math.min((week.total - week.long) / Math.max(1, week.long ? n - 1 : n), 14_000), p.units);
  if (run === 'easy' || run === 'race') return easyRun('easy', say.easy, rest);
  if (week.phase === 'base' || fast) {
    // Easy, with a few quick bits at the end: speed without the strain, also when the long run is the hard one.
    const steps = [step('steady', say.easy, { meters: rest }, say.easyCue)];
    for (let i = 1; i <= 4; i++) steps.push(step('hard', say.rep(say.stride, i, 4), { seconds: 20 }, say.strideCue), step('easy', say.recover, { seconds: 60 }, say.walkCue));
    return { type: 'run', run, meters: rest + 1000, steps };
  }
  const spare = Math.max(0, (rest / 1000) * easy - 900);
  const [reps, seconds, between] = week.phase === 'race' ? [3, 60, 90] : week.phase === 'taper' ? [3, 180, 120]
    : week.phase === 'pace' && race.meters > 6000 ? [clamp(Math.round(spare / 600), 2, 4), 480, 120]
      : [clamp(Math.round(spare / 300), 3, 6), 180, 120];
  return intervals(p.units, easy, { reps, seconds, between, ...(week.phase !== 'build' && { name: say.racePace, cue: effort }) });
}

// ---------------------------------------------------------------------------
// The rest of life

/** The goal food is planned by. Nobody races well on a deficit, so it ends before the race. */
export function fedFor(goal: Goal, day: string, list = races()): Goal {
  if (goal !== 'lose' && goal !== 'recomp') return goal;
  return list.some((r) => { const left = daysBetween(day, r.day); return left >= -2 && left <= (r.meters < 8000 ? 7 : 21); }) ? 'maintain' : goal;
}

/** Carbohydrate a day to fill up on before a race of well over an hour, in grams a kilo: the two days before it. 0 on any other day. */
export function storedFor(day: string, list = races()) {
  return list.some((r) => r.meters >= 18_000 && [1, 2].includes(daysBetween(day, r.day))) ? 7 : 0;
}

/** Getting up for a race: two and a half hours before it, moved to in steps over the days before. */
export function wakeFor(wake: number, day: string, list = races()) {
  const { left } = around(day, list);
  if (left === null || left > 4) return wake;
  const needed = ahead(day, list)[0]!.start - 150;
  return needed >= wake ? wake : left === 0 ? needed : Math.max(needed, wake - 45 * (5 - left));
}
