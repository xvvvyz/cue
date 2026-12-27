import { db, get, healthSince, pantry, tasksBetween, weighIns, workoutsSince } from './db.ts';
import { cycleNow } from './cycle.ts';
import { bedtime, readiness, targetsOn } from './body.ts';
import { current, dropJobs } from './jobs.ts';
import { nextDeload } from './day.ts';
import { now } from './now.ts';
import { addDays, monday, weeksTo } from './time.ts';
import { ahead, outlook } from './races.ts';
import { rewards } from './rewards.ts';
import { liftGoals, towards } from './strength.ts';
import { personOn, trips } from './trips.ts';

/** Everything the phone shows, in one piece. It keeps the last one and works from it offline. */
export function state() {
  const p = get('profile');
  const { day, minute } = now();
  const base = {
    day, minute, ready: !!p && !!get('program'), ...current(), reply: get('reply'),
  };
  if (!p) return { ...base, targets: null, bed: null, health: null, tasks: [], kitchen: [], trips: [], races: [], liftGoals: [], wake: null, trends: null, profile: null, program: null, deload: null, plan: null, rewards: null, cycle: null };
  const health = healthSince(addDays(day, -31));
  const today = health.find((h) => h.day === day);
  const plan = get('plan');
  const workouts = workoutsSince(addDays(day, -90));
  const runs = workouts.filter((w) => w.kind === 'run');
  const lifts = new Map<string, { day: string; value: number }[]>();
  for (const w of workouts) if (w.kind === 'lift' && !w.data.deload) for (const e of w.data.exercises) if (e.weight > 0) lifts.set(e.name, [...(lifts.get(e.name) ?? []), { day: w.day, value: e.weight }]);
  const program = get('program');
  return {
    ...base,
    targets: targetsOn(p, day),
    bed: bedtime(personOn(p, addDays(day, 1)), health, day),
    wake: personOn(p, day).wake,
    trips: trips().filter((t) => t.back >= day),
    liftGoals: liftGoals().map((g) => towards(g, workouts, get('program'))),
    races: ahead(day).map((r) => ({ ...r, ...outlook(p, r, workouts, day) })),
    health: { sleepMinutes: today?.sleepMinutes ?? null, steps: today?.steps ?? null, readiness: readiness(p, health, day) },
    tasks: tasksBetween(addDays(day, -7), addDays(day, 6)),
    kitchen: pantry().map(({ food, ...s }) => ({ ...s, product: food?.product ?? null, packGrams: food?.packGrams ?? null, packLabel: food?.packLabel ?? null })),
    trends: {
      weight: weighIns(addDays(day, -90)).map((w) => ({ day: w.day, value: w.kg })),
      sleep: health.filter((h) => h.sleepMinutes).map((h) => ({ day: h.day, value: h.sleepMinutes! })),
      run: weeksTo(day, 8).map((week) => ({ day: week, value: Math.round(runs.filter((w) => monday(w.day) === week).reduce((s, w) => s + w.data.meters, 0)) })),
      lifts: Object.entries(program?.lifts ?? {}).map(([name, l]) => ({ name, weight: l.weight, points: lifts.get(name) ?? [] })),
    },
    rewards: rewards(),
    cycle: cycleNow(day),
    profile: p,
    program,
    deload: program ? nextDeload(program, day) : null,
    plan: plan ? { store: plan.store, end: plan.end, nextShop: plan.shops.find((d) => d >= day) ?? null } : null,
  };
}

/** Changes when anything the phone shows does. */
export function revision(s: ReturnType<typeof state>) {
  return Bun.hash(JSON.stringify({ ...s, minute: 0 })).toString(36);
}

/** Starts over. What they did stays. */
export function wipe() {
  dropJobs();
  db.exec('DELETE FROM kv WHERE key NOT IN (\'tz\', \'lang\', \'home\', \'pairing\', \'cycle\'); DELETE FROM tasks; DELETE FROM pantry; DELETE FROM applied;');
}

/** Every day gone by, with all that was on it. */
export const history = () => ({ tasks: tasksBetween('', addDays(now().day, -1)) });
