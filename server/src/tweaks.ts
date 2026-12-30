import { beltMeters } from './belt.ts';
import { get, set } from './db.ts';
import { isWeight } from './lifts.ts';
import { today } from './now.ts';
import { within } from './numbers.ts';
import { leadUp, setsOf } from './training.ts';
import { Bad, type LiftDetail, type LiftEntry, type LiftSet, type Program, type RunDetail, type RunStep, type StretchDetail, type Tweak, type WorkSet } from './types.ts';
import { words } from './words.ts';

// What they changed about one workout, stretch or run before starting it. It is kept by name, or for a run by the kind
// of part, and laid over whatever is planned, so planning again keeps it, and neither the program nor any other day learns of it.

const isCount = (n: unknown): n is number => Number.isInteger(n) && (n as number) >= 1 && (n as number) <= 7200;

/** Every set has reps, and either all of them have weight or none has. */
const areSets = (all: unknown): all is LiftSet[] =>
  Array.isArray(all) && all.length > 0 && all.length <= 50 && all.every((s) => isCount(s?.reps) && isWeight(s.weight) && s.weight > 0 === all[0].weight > 0);

function checked({ gone, sets, seconds, meters, speed, incline }: Tweak): Tweak {
  if (gone) return { gone };
  if (areSets(sets)) return { sets: sets.map(({ weight, reps }) => ({ weight, reps })) };
  const fine = { seconds: isCount(seconds) ? seconds : undefined, meters: within(meters, 50, 100_000), speed: within(speed, 0.5, 25), incline: within(incline, 0, 15) };
  if (Object.values(fine).some((n) => n !== undefined)) return fine;
  throw new Bad(words().lift.check);
}

/** Changes one exercise, hold or kind of part of a task. Without a name the task goes back to how it was planned. */
export function tweak(task: string, name?: string, change?: Tweak) {
  const all = Object.fromEntries(Object.entries(get('tweaks') ?? {}).filter(([id]) => id.slice(0, 10) >= today()));
  if (name && change) all[task] = { ...all[task], [name]: checked(change) };
  else delete all[task];
  set('tweaks', all);
}

/** They go along when the task moves to another day. */
export function moveTweaks(from: string, to: string) {
  const { [from]: moved, [to]: _, ...rest } = get('tweaks') ?? {};
  if (moved) set('tweaks', { ...rest, [to]: moved });
}

/** What is left of a list, each with its change. Null when none of it was changed. Never empty. */
function tweaked<T extends { name: string }>(task: string, planned: T[], change: (x: T, to: Tweak) => T) {
  const tweaks = get('tweaks')?.[task];
  if (!tweaks || !planned.some((x) => tweaks[x.name])) return null;
  const left = planned.filter((x) => !tweaks[x.name]?.gone);
  return (left.length ? left : planned).map((x) => (tweaks[x.name] ? change(x, tweaks[x.name]!) : x));
}

/** An exercise with other sets. The working weight is that of the heaviest. */
function withSets(e: LiftEntry, sets: LiftSet[]): LiftEntry {
  const top = sets.reduce((a, b) => (b.weight > a.weight ? b : a)), { work: was, ...rest } = e;
  const work = sets.map(({ weight, reps }, i): WorkSet => {
    const old = was?.[i], isAsLong = old?.reps === reps;
    return { percent: top.weight ? (weight / top.weight) * 100 : 100, reps, ...(isAsLong && old.plus && { plus: true }), ...(old?.rest != null && { rest: old.rest }), ...(weight !== top.weight && { weight }) };
  });
  const isAlike = work.every((s) => Bun.deepEquals(s, { percent: 100, reps: top.reps }));
  return { ...rest, weight: top.weight, sets: sets.length, reps: top.reps, repsMax: isAlike && top.reps === e.reps ? e.repsMax : null, ...(!isAlike && { work }), note: '', justToday: true };
}

export function tweakedLift(task: string, d: LiftDetail, program: Program): LiftDetail {
  const exercises = tweaked(task, d.exercises, (e, { sets }) => (!sets || Bun.deepEquals(sets, setsOf(program, e, e.weight)) ? e : withSets(e, sets)));
  return exercises ? { ...d, planned: d.exercises, exercises: exercises.map((e, i) => ({ ...e, warmups: leadUp(program, e, e.weight, i) })) } : d;
}

export function tweakedStretch(task: string, d: StretchDetail): StretchDetail {
  const holds = tweaked(task, d.holds, (h, { seconds = h.seconds }) => ({ ...h, seconds }));
  return holds ? { ...d, planned: d.holds, holds } : d;
}

/** Each part goes on for as far or as long as it did, whichever it is measured in, unless they said otherwise. */
export function tweakedRun(task: string, d: RunDetail): RunDetail {
  const tweaks = get('tweaks')?.[task];
  if (!tweaks) return d;
  const steps = d.steps.map((s): RunStep => {
    const to = tweaks[s.kind];
    if (!to) return s;
    const long = s.seconds !== null ? { seconds: to.seconds ?? s.seconds } : { meters: to.meters ?? s.meters };
    return { ...s, ...long, ...(s.belt && { belt: { ...s.belt, speed: to.speed ?? s.belt.speed, incline: to.incline ?? s.belt.incline } }) };
  });
  if (Bun.deepEquals(steps, d.steps)) return d;
  return { ...d, planned: d.steps, steps, meters: d.meters + beltMeters(steps) - beltMeters(d.steps) };
}
