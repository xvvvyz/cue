import { extraOn, isRough, phaseOn } from './cycle.ts';
import type { WeighIn } from './db.ts';
import { clamp } from './numbers.ts';
import { fedFor } from './races.ts';
import { addDays, daysBetween } from './time.ts';
import { plans, type DayHealth, type Macros, type Profile } from './types.ts';

/** Milligrams of iron a day for women who may have periods, who need the most. Null for everyone else, who get enough. */
export function ironFor(p: Profile, day: string) {
  const years = age(p, day);
  return p.sex === 'female' && years >= 14 && years <= 50 ? (years < 19 ? 15 : 18) : null;
}

export const age = (p: Profile, day: string) => Number(day.slice(0, 4)) - p.birthYear;

/** Daily calories and macros: Mifflin-St Jeor, an activity factor from the training week, then the goal. What the cycle adds goes on top, as carbohydrate. */
export function targets(p: Profile, day: string): Macros {
  const extra = extraOn(day);
  const years = age(p, day);
  const rest = 10 * p.weightKg + 6.25 * p.heightCm - 5 * years + (p.sex === 'male' ? 5 : -161);
  const burn = rest * (1.35 + 0.035 * Math.min(8, p.liftsPerWeek + p.runsPerWeek + (p.exerciseDays ?? 0)));
  // No deficit for someone still growing.
  const change = { lose: years < 18 ? 0 : -0.2, recomp: years < 18 ? 0 : -0.08, maintain: 0, gain: 0.1 }[p.goal];
  const floor = Math.max(p.sex === 'male' ? 1500 : 1200, rest);
  const kcal = Math.round(Math.max(floor, burn * (1 + change) + p.kcalOffset) / 10) * 10;
  // Protein by a reference weight, so it does not run away at a high body weight.
  const reference = Math.min(p.weightKg, 27 * (p.heightCm / 100) ** 2);
  const protein = Math.round((p.goal === 'lose' || p.goal === 'recomp' ? 2.1 : 1.8) * reference);
  const fat = Math.round(Math.max(0.8 * reference, (kcal * 0.27) / 9));
  return { kcal: kcal + extra, protein, fat, carbs: Math.max(50, Math.round((kcal - protein * 4 - fat * 9) / 4)) + Math.round(extra / 4) };
}

/** What to eat on a day, with its races in mind. Null for someone who does not have their food planned. */
export const targetsOn = (p: Profile, day: string) => (plans(p, 'food') ? targets({ ...p, goal: fedFor(p.goal, day) }, day) : null);

/** Kilograms a week, by least squares over three weeks of weigh-ins, or a whole cycle; null until there is enough to say. */
export function weightTrend(weights: WeighIn[], today: string, days = 21) {
  const points = weights
    .filter((w) => w.day >= addDays(today, -days))
    .map((w) => ({ x: daysBetween(today, w.day), y: w.kg }));
  if (points.length < 3 || points.at(-1)!.x - points[0]!.x < 10) return null;
  const mx = points.reduce((s, p) => s + p.x, 0) / points.length;
  const my = points.reduce((s, p) => s + p.y, 0) / points.length;
  const slope = points.reduce((s, p) => s + (p.x - mx) * (p.y - my), 0) / points.reduce((s, p) => s + (p.x - mx) ** 2, 0);
  return slope * 7;
}

/** Moves daily calories toward what the scale says they should be, at most 150 a week. */
export function adaptedOffset(p: Profile, trend: number | null) {
  if (trend === null) return p.kcalOffset;
  const wanted = p.weightKg * { lose: -0.006, recomp: -0.002, maintain: 0, gain: 0.0025 }[p.goal];
  const step = clamp(((wanted - trend) * 7700) / 7, -150, 150);
  return Math.round(clamp(p.kcalOffset + step, -500, 500));
}

/** `why` is what makes a workout lighter, when it is. */
export type Readiness = { level: 'good' | 'ok'; line: string } | { level: 'low'; line: string; why: string } | null;

/**
 * How recovered today is, against the last month: sleep, heart rate variability and resting heart rate.
 * In the second half of the cycle the heart beats faster and more evenly by itself, so there it takes more to say something.
 */
export function readiness(p: Profile, health: DayHealth[], today: string): Readiness {
  if (isRough(today)) return { level: 'low', line: 'Take it easy today: it’s a rough one.', why: 'A rough day' };
  const usual = phaseOn(today, today) === 'second' ? { hrv: 0.76, rhr: 7 } : { hrv: 0.8, rhr: 5 };
  const now = health.find((h) => h.day === today);
  if (!now?.sleepMinutes) return null;
  const before = health.filter((h) => h.day < today && h.day >= addDays(today, -30));
  const mean = (xs: number[]) => (xs.length >= 7 ? xs.reduce((a, b) => a + b, 0) / xs.length : null);
  const hrv = mean(before.flatMap((h) => h.hrv ?? []));
  const rhr = mean(before.flatMap((h) => h.restingHr ?? []));
  let strain = 0;
  const why: string[] = [];
  const short = p.sleepNeed - now.sleepMinutes;
  if (short > 120) { strain += 2; why.push('short sleep'); } else if (short > 60) { strain += 1; why.push('light sleep'); }
  if (hrv && now.hrv && now.hrv < hrv * usual.hrv) { strain += 1; why.push('low HRV'); }
  if (rhr && now.restingHr && now.restingHr > rhr + usual.rhr) { strain += 1; why.push('raised heart rate'); }
  if (strain >= 2) return { level: 'low', line: `Take it easy today: ${why.join(' and ')}.`, why: 'You’re under-recovered' };
  if (strain === 1) return { level: 'ok', line: `A little under par: ${why[0]}.` };
  return { level: 'good', line: 'Well recovered.' };
}

/** Bedtime. Tonight's is up to 30 minutes earlier after nights that ran short, when there is a watch to say so. */
export function bedtime(p: Profile, health: DayHealth[] = [], today = '') {
  const nights = health.filter((h) => h.sleepMinutes && h.day > addDays(today, -3) && h.day <= today).map((h) => h.sleepMinutes!);
  const debt = nights.length ? p.sleepNeed - nights.reduce((a, b) => a + b, 0) / nights.length : 0;
  const early = debt >= 60 ? 30 : debt >= 30 ? 15 : 0;
  // A quarter of an hour to fall asleep.
  return p.wake + 1440 - p.sleepNeed - 15 - early;
}
