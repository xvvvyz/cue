import { db, get, workoutById, workoutsSince, type Workout } from './db.ts';
import { today as dayNow } from './now.ts';
import { clamp, distanceUnit } from './numbers.ts';
import { isFromWatch, records } from './runs.ts';
import { addDays, daysBetween, monday, range, weeksTo } from './time.ts';
import { exercisesOf } from './training.ts';
import { tripOn } from './trips.ts';
import type { Exercise, LiftResult, Program, Task } from './types.ts';
import { words } from './words.ts';

// What there is to be proud of. All of it is worked out from what was done, so nothing is
// kept here, and something undone takes its reward along.

type DayState = 'kept' | 'missed' | 'off' | 'open';
/** One that has been earned has its day; one still ahead says how much of it is done. */
type Medal = { id: string; kind: 'streak' | 'workouts' | 'distance' | 'far' | 'moved' | 'plates' | 'race'; value: string; name: string; /** Under the medal, which has the number on it. */ label: string; day: string | null; share: number };
type Best = { name: string; weight: number; reps: number; timed: boolean; day: string };

// ---------------------------------------------------------------------------
// Days in a row

/** What makes up a day. Getting up and going to bed are not for ticking off. */
const COUNTS = new Set<Task['kind']>(['meal', 'prep', 'shop', 'lift', 'run', 'stretch']);

/** A day is kept by training, or by doing two thirds of what was planned. */
export function dayState(tasks: Pick<Task, 'kind' | 'status'>[], trained: boolean, isOff: boolean): DayState {
  const all = tasks.filter((t) => COUNTS.has(t.kind));
  const done = all.filter((t) => t.status === 'done');
  if (trained || done.some((t) => t.kind === 'lift' || t.kind === 'run') || (all.length > 0 && done.length >= (all.length * 2) / 3)) return 'kept';
  return isOff || !all.length ? 'off' : 'missed';
}

/**
 * Days kept, one after the other. Days off sick or away do not break the row, and neither
 * does one missed day in seven. Today only counts once it is kept.
 */
export function streak(days: { day: string; state: DayState }[]) {
  let now = 0, best = 0;
  let slip: string | null = null;
  /** The day each length was first reached. */
  const reached: string[] = [];
  for (const { day, state } of days) {
    if (state === 'kept') {
      now += 1;
      if (now > best) { best = now; reached.push(day); }
    } else if (state === 'missed') {
      if (slip && daysBetween(slip, day) < 7) now = 0;
      slip = day;
    }
  }
  return { now, best, reached };
}

// ---------------------------------------------------------------------------
// Lifting

const KG = 0.45359237;
const inUnit = (weight: number, from: string | undefined, to: string) => (!from || from === to ? weight : from === 'lb' ? weight * KG : weight / KG);
type Exercises = LiftResult['exercises'];

const loads = (e: Exercises[number]) => e.reps.map((reps, i) => ({ weight: e.weights?.[i] ?? e.weight, reps }));

/** Weight moved in a workout. A dumbbell's weight is that of one, and there are two. */
function moved(exercises: Exercises, find: (name: string) => Exercise | undefined) {
  return exercises.reduce((s, e) => s + (find(e.name)?.timed ? 0 : (find(e.name)?.equipment === 'dumbbell' ? 2 : 1) * loads(e).reduce((a, b) => a + b.weight * b.reps, 0)), 0);
}

/** More weight, or as much for more reps. */
const beats = (a: { weight: number; reps: number }, b: { weight: number; reps: number }) => a.weight > b.weight + 0.01 || (Math.abs(a.weight - b.weight) <= 0.01 && a.reps > b.reps);

// ---------------------------------------------------------------------------
// Medals

const STEPS = {
  streak: [7, 14, 30, 60, 100, 200, 365, 500, 1000],
  workouts: [1, 10, 25, 50, 100, 200, 300, 500, 1000, 2000],
  distance: [10, 25, 50, 100, 250, 500, 1000, 2000, 5000],
  moved: { lb: [50_000, 100_000, 250_000, 500_000, 1_000_000, 2_000_000, 5_000_000, 10_000_000], kg: [25_000, 50_000, 100_000, 250_000, 500_000, 1_000_000, 2_000_000, 5_000_000] },
  plates: { lb: [135, 225, 315, 405, 495], kg: [60, 100, 140, 180, 220] },
};
const FAR = [
  { meters: 5000, value: '5K', name: 'first5k', label: 'first5k' },
  { meters: 10_000, value: '10K', name: 'first10k', label: 'first10k' },
  { meters: 21_097, value: '13.1', name: 'half', label: 'halfLabel' },
  { meters: 42_195, value: '26.2', name: 'marathon', label: 'marathon' },
] as const;

const short = (n: number) => (n >= 1_000_000 ? `${n / 1_000_000}M` : n >= 10_000 ? `${n / 1000}k` : `${n}`);

/** The medals of one kind that have been earned, and the next one. `reached` is the day something came to a number, if it has. */
function ladder(kind: Medal['kind'], steps: readonly number[], have: number, reached: (n: number) => string | undefined, words: (n: number) => { value: string; name: string; label: string }): Medal[] {
  const out: Medal[] = [];
  for (const n of steps) {
    const day = reached(n) ?? null;
    const { value, name, label } = words(n);
    out.push({ id: `${kind}:${n}`, kind, value, name, label, day, share: day ? 1 : clamp(have / n, 0, 0.99) });
    if (!day) break;
  }
  return out;
}

/** For a sum over workouts: the day it passed each number. */
function passing(all: Workout[], amount: (w: Workout) => number) {
  const sums: { day: string; total: number }[] = [];
  let total = 0;
  for (const w of all) sums.push({ day: w.day, total: (total += amount(w)) });
  return { total, reached: (n: number) => sums.find((s) => s.total >= n)?.day };
}

/** The shape of a run's route in a square of 100, north up, in as few points as show it. */
export function outline(points: number[][], count = 48): number[][] | null {
  const at = points.filter((p) => p.length >= 3);
  if (at.length < 2) return null;
  const narrow = Math.cos((at[0]![1]! * Math.PI) / 180);
  const all = at.map((p) => [p[2]! * narrow, -p[1]!] as const);
  const xs = all.map((p) => p[0]), ys = all.map((p) => p[1]);
  const [left, top] = [Math.min(...xs), Math.min(...ys)];
  const [wide, high] = [Math.max(...xs) - left, Math.max(...ys) - top];
  const size = Math.max(wide, high);
  // Someone who went nowhere, or round and round on the spot, has no shape to show.
  if (size < 0.0005) return null;
  const n = Math.min(count, all.length);
  return Array.from({ length: n }, (_, i) => all[Math.round((i * (all.length - 1)) / (n - 1))]!)
    .map(([x, y]) => [Math.round((x - left + (size - wide) / 2) / size * 100), Math.round((y - top + (size - high) / 2) / size * 100)]);
}

// ---------------------------------------------------------------------------
// All of it

/** Every day since they began here, and whether it was kept. Years of runs from a watch before that were on no plan. */
function daysTo(today: string, trained: Set<string>, begun?: string) {
  const tasks = Map.groupBy(db.query<Pick<Task, 'day' | 'kind' | 'status'>, [string]>('SELECT day, kind, status FROM tasks WHERE day <= ? ORDER BY day').all(today), (t) => t.day);
  const rests = get('rests') ?? [];
  const first = [...tasks.keys(), ...(begun ? [begun] : [])].sort()[0] ?? today;
  return range(first < today ? first : today, today).map((day) => {
    const state = dayState(tasks.get(day) ?? [], trained.has(day), !!tripOn(day) || rests.some((r) => r.from <= day && day <= r.to));
    return { day, state: day === today && state === 'missed' ? ('open' as const) : state };
  });
}

type Lifted = { day: string; exercises: Exercises };
/** The best set of a lift, what it started from, and the day each of the plate marks was reached. */
type Progress = { best: Best; from: number; reached: Map<number, string> };

function liftProgress(lifts: Lifted[], find: (name: string) => Exercise | undefined, marks: number[]) {
  const out = new Map<string, Progress>();
  for (const { day, exercises } of lifts) for (const e of exercises) {
    const top = loads(e).filter((s) => s.reps > 0).reduce<{ weight: number; reps: number } | null>((a, b) => (!a || beats(b, a) ? b : a), null);
    if (!top) continue;
    const set = { weight: Math.round(top.weight * 100) / 100, reps: top.reps };
    const old = out.get(e.name);
    const best = !old || beats(set, old.best) ? { name: e.name, ...set, timed: find(e.name)?.timed ?? false, day } : old.best;
    const reached = old?.reached ?? new Map<number, string>();
    for (const n of marks) if (set.weight >= n && !reached.has(n)) reached.set(n, day);
    out.set(e.name, { best, from: old?.from ?? set.weight, reached });
  }
  return [...out.values()];
}

/** The outlines of some runs, by their ids. */
function routesOf(ids: string[]) {
  const routes: Record<string, number[][]> = {};
  for (const id of new Set(ids)) {
    const line = outline(workoutById(id)?.data.points ?? []);
    if (line) routes[id] = line;
  }
  return routes;
}

const sum = (all: Workout[], amount: (w: Workout) => number) => all.reduce((s, w) => s + amount(w), 0);

function work(today: string) {
  // A walk is good, and not training.
  const all = workoutsSince().filter((w) => w.kind !== 'other' || w.data.type !== 'walking');
  const lifts = all.filter((w) => w.kind === 'lift');
  const runs = all.filter((w) => w.kind === 'run');
  const program = get('program');
  const units = get('profile')?.units ?? 'imperial';
  const unit: Program['unit'] = program?.unit ?? (units === 'imperial' ? 'lb' : 'kg');
  const known = exercisesOf(program);
  const find = (name: string) => known.get(name);
  const exercises = (w: Workout): Exercises => w.data.exercises.map((e: Exercises[number]) => ({ ...e, weight: inUnit(e.weight, w.data.unit, unit), weights: e.weights?.map((x) => inUnit(x, w.data.unit, unit)) }));
  const lifted = new Map(lifts.map((w) => [w.id, moved(exercises(w), find)]));
  const progress = liftProgress(lifts.map((w) => ({ day: w.day, exercises: exercises(w) })), find, STEPS.plates[unit]);

  const days = daysTo(today, new Set(all.map((w) => w.day)), all.find((w) => !isFromWatch(w))?.day);
  const row = streak(days);
  const states = new Map(days.map((d) => [d.day, d.state]));

  const minutes = (w: Workout) => (w.kind === 'run' ? w.data.seconds / 60 : clamp((w.endedAt - w.startedAt) / 60_000, 0, 180));
  const week = monday(today);
  const now = all.filter((w) => w.day >= week);
  const left = db.query<{ n: number }, [string, string]>("SELECT count(*) AS n FROM tasks WHERE day BETWEEN ? AND ? AND kind IN ('lift', 'run') AND status = 'todo'").get(today, addDays(week, 6))!.n;

  const { meters: per } = distanceUnit(units);
  const { medal } = words(), isMiles = units === 'imperial', whole = (n: number) => n.toLocaleString('en-US');
  const count = passing(all, () => 1), far = passing(runs, (w) => w.data.meters / per), total = passing(lifts, (w) => lifted.get(w.id)!);
  const farthest = Math.max(0, ...runs.map((w) => w.data.meters));
  const medals: Medal[] = [
    ...ladder('streak', STEPS.streak, row.now, (n) => row.reached[n - 1], (n) => ({ value: `${n}`, name: medal.streak(`${n}`), label: medal.streakLabel })),
    ...ladder('workouts', STEPS.workouts, count.total, count.reached, (n) => ({ value: `${n}`, name: n === 1 ? medal.first : medal.workouts(`${n}`), label: n === 1 ? medal.firstLabel : medal.workoutsLabel })),
    ...ladder('distance', STEPS.distance, far.total, far.reached, (n) => ({ value: short(n), name: medal.ran(whole(n), isMiles), label: medal.ranLabel(isMiles) })),
    ...ladder('moved', STEPS.moved[unit], total.total, total.reached, (n) => ({ value: short(n), name: medal.lifted(whole(n), unit), label: medal.liftedLabel(unit === 'lb') })),
    ...ladder('far', FAR.map((f) => f.meters), farthest, (n) => runs.find((w) => w.data.meters >= n)?.day, (n) => { const { value, name, label } = FAR.find((f) => f.meters === n)!; return { value, name: medal[name], label: medal[label] }; }),
    ...progress.filter(({ best }) => find(best.name)?.equipment === 'barbell').flatMap(({ best: { name, weight }, from, reached }) =>
      // Only what was reached here: someone who came in with two plates did not earn them today.
      ladder('plates', STEPS.plates[unit].filter((n) => n > from), weight, (n) => reached.get(n), (n) => ({ value: `${n}`, name: `${name}, ${n} ${unit}`, label: name }))
        .map((m) => ({ ...m, id: `plates:${name}:${m.value}` }))),
    ...runs.filter((w) => w.data.run === 'race').map((w): Medal => ({ id: `race:${w.id}`, kind: 'race', value: `${Number((w.data.meters / per).toFixed(1))}`, name: w.name, label: w.name, day: w.day, share: 1 })),
  ];
  const earned = medals.filter((m) => m.day).sort((a, b) => (a.day! < b.day! ? 1 : a.day! > b.day! ? -1 : 0));
  // The next of a few kinds, the closest first. One of the lifts is enough.
  const ahead = medals.filter((m) => !m.day && (m.share > 0 || m.kind === 'streak' || m.kind === 'workouts')).sort((a, b) => b.share - a.share);
  const next = ahead.filter((m, i) => m.kind !== 'plates' || ahead.findIndex((x) => x.kind === 'plates') === i).slice(0, 3);

  const fast = records(runs), weeks = weeksTo(today, 12), recent = all.filter((w) => w.day >= weeks[0]!);
  return {
    streak: { days: row.now, best: row.best, week: range(addDays(today, -6), today).map((day) => ({ day, state: states.get(day) ?? ('off' as const) })) },
    weeks: weeks.map((day) => ({ day, minutes: Math.round(sum(recent.filter((w) => monday(w.day) === day), minutes)) })),
    week: { workouts: now.length, left, lifted: Math.round(sum(now, (w) => lifted.get(w.id) ?? 0)), meters: Math.round(sum(now, (w) => (w.kind === 'run' ? w.data.meters : 0))) },
    /** The most weight moved in one workout. */
    most: Math.round(Math.max(0, ...lifted.values())),
    lifts: progress.map((l) => l.best),
    ...fast,
    /** What the record runs looked like from above, by run. */
    routes: routesOf([...fast.records.map((r) => r.id), ...(fast.longest ? [fast.longest.id] : [])]),
    medals: [...next, ...earned],
  };
}

let last: { key: string; value: ReturnType<typeof work> } | null = null;

/** Asked for on every look at the server, so it is only worked out again after something was written. */
export function rewards() {
  const day = dayNow();
  const key = `${day} ${db.query<{ n: number }, []>('SELECT total_changes() AS n').get()!.n}`;
  if (last?.key !== key) last = { key, value: work(day) };
  return last.value;
}

/** For Claude, when they ask how it is going. */
export function describeRewards() {
  const r = rewards(), unit = get('program')?.unit ?? 'lb';
  return [
    `Streak: ${r.streak.days} days on plan, best ${r.streak.best}.`,
    r.lifts.length && `Best lifts: ${r.lifts.map((l) => `${l.name} ${l.timed ? `${l.reps} s` : l.weight ? `${l.weight} ${unit} × ${l.reps}` : `${l.reps} reps`} (${l.day})`).join(', ')}.`,
    r.records.length && `Fastest: ${r.records.map((x) => `${x.key} in ${Math.floor(x.seconds / 60)}:${String(Math.floor(x.seconds % 60)).padStart(2, '0')} (${x.day})`).join(', ')}.`,
    r.longest && `Longest run: ${(r.longest.meters / 1000).toFixed(2)} km (${r.longest.day}).`,
  ].filter(Boolean).join('\n');
}
