import { get, set, type Workout } from './db.ts';
import { daysBetween } from './time.ts';
import type { LiftGoal, LiftResult, Program } from './types.ts';

// What they want to lift one day, how near they are and how long it still takes. The program is not
// changed by it: it adds weight as fast as it can anyway.

/** The most they could lift once, going by a set of more (Epley). Past a dozen reps that says little. */
const best = (weight: number, reps: number) => (reps <= 1 ? weight : weight * (1 + Math.min(reps, 12) / 30));
/** What that comes to for a set of so many reps. */
const forReps = (most: number, reps: number) => most / best(1, reps);

const inUnit = (weight: number, from: string, to: string) => (from === to ? weight : from === 'kg' ? weight / 0.45359237 : weight * 0.45359237);

/** Without the words that only say it is done the usual way. */
const plain = (name: string) => name.toLowerCase().replace(/\b(barbell|flat|conventional|back(?= squat))\b/g, '').replace(/\s+/g, ' ').trim();

/** The exercise they mean: "bench" is the Bench Press, and "deadlift" not the Romanian one, nor the other way round. */
function exerciseNamed(name: string, names: string[]) {
  const wanted = plain(name);
  if (!wanted) return undefined;
  return names.find((n) => plain(n) === wanted) ?? names.filter((n) => plain(n).includes(wanted)).sort((a, b) => a.length - b.length)[0];
}

/** One for each exercise. Any that make no sense are left out. */
export function cleanLiftGoals(raw: Partial<LiftGoal>[], unit: LiftGoal['unit']): LiftGoal[] {
  const names = Object.keys(get('program')?.lifts ?? {});
  const clean = raw.flatMap((g): LiftGoal[] => {
    const name = (g.name ?? '').trim().slice(0, 60), weight = Number(g.weight), reps = Math.round(Number(g.reps ?? 1));
    if (!name || !(weight > 0 && weight <= 2000)) return [];
    return [{ name: exerciseNamed(name, names) ?? name, weight, reps: reps >= 1 && reps <= 30 ? reps : 1, unit: g.unit === 'lb' || g.unit === 'kg' ? g.unit : unit }];
  });
  return [...new Map(clean.map((g) => [g.name, g])).values()].slice(0, 8);
}

export const liftGoals = () => get('liftGoals') ?? [];

/** Sets the goal for one exercise, or drops it when there is no weight. */
export function putLiftGoal(raw: Partial<LiftGoal>) {
  const program = get('program'), name = exerciseNamed(raw.name ?? '', [...Object.keys(program?.lifts ?? {}), ...liftGoals().map((g) => g.name)]) ?? raw.name;
  set('liftGoals', cleanLiftGoals([...liftGoals().filter((g) => g.name !== name), { ...raw, name }], program?.unit ?? 'lb'));
}

/** How near a goal is, by what they lifted lately. Until there is a program, nothing is missing from it. */
export function towards(goal: LiftGoal, workouts: Workout[], program: Program | null) {
  const { name, reps, unit } = goal, points: { day: string; value: number }[] = [];
  let isDone = false;
  for (const w of workouts) {
    if (w.kind !== 'lift' || w.data.deload) continue;
    const sets = (w.data as LiftResult).exercises.filter((e) => e.name === name)
      .flatMap((e) => e.reps.map((n, i) => ({ weight: inUnit(e.weights?.[i] ?? e.weight, w.data.unit ?? program?.unit ?? unit, unit), reps: n })))
      .filter((s) => s.reps > 0 && s.weight > 0);
    if (!sets.length) continue;
    isDone ||= sets.some((s) => s.reps >= reps && s.weight >= goal.weight - 0.5);
    points.push({ day: w.day, value: Math.round(forReps(Math.max(...sets.map((s) => best(s.weight, s.reps))), reps) * 10) / 10 });
  }
  const now = points.length ? Math.max(...points.slice(-3).map((p) => p.value)) : null;
  // Two weeks and three workouts say how fast it goes, though not for longer than a year.
  const first = points[0], last = points.at(-1), span = first && last ? daysBetween(first.day, last.day) : 0;
  const perDay = points.length >= 3 && span >= 14 ? (last!.value - first!.value) / span : 0;
  const days = now === null || isDone ? null : now >= goal.weight ? 0 : perDay > 0 ? Math.ceil((goal.weight - now) / perDay) : null;
  return { ...goal, now, points, isDone, days: days !== null && days <= 365 ? days : null, isPlanned: !program || program.workouts.some((w) => w.exercises.some((e) => e.name === name)) };
}

/** For Claude, wherever a plan is made. */
export const describeLiftGoals = () => liftGoals().map((g) => `${g.name} ${g.weight} ${g.unit} for ${g.reps === 1 ? '1 rep' : `${g.reps} reps`}`);
