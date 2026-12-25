import { extraOn, isRough, phaseOn } from './cycle.ts';
import type { WeighIn } from './db.ts';
import { clamp } from './numbers.ts';
import { fedFor, storedFor } from './races.ts';
import { addDays, daysBetween } from './time.ts';
import { plans, type DayHealth, type Macros, type Plan, type Profile, type Slot } from './types.ts';
import { words } from './words.ts';

type Told = Partial<Pick<Profile, 'aim' | 'food' | 'notes'>>;
const said = (p: Told) => [p.aim, p.food, ...(p.notes ?? [])].join(' ');
/** Rich in vitamin K. */
const GREENS = /broccoli|spinach|kale|chard|collard|brussels|asparagus|cabbage|lettuce|greens|arugula|parsley|cilantro|green beans|br[oó]coli|espinaca|acelga|repollo|lechuga|esp[aá]rrago|perejil/i;
const WARFARIN = /warfarin|coumadin|warfarina/i;
const isPregnant = (p: Profile) => p.sex === 'female' && /\bpregnant\b|embarazada/i.test(said(p)) && !/\b(not|trying to get|get|getting) pregnant|no (estoy|está) embarazada/i.test(said(p));

export const keepsSabbath = (p: Profile) => !!p.noTrain?.includes(6) && /\b(sabb?ath?|shabb?(at|os|es))\b/i.test(said(p));
const hasGout = (p: Profile) => /\b(gout|gota)\b/i.test(said(p));
/** Whose heart decides how hard they can go. */
export const hasHeart = (p: Told) => /\b(stents?|heart (attack|condition|disease|failure|surgery|operation)|cardiac|angina|bypass|coraz[oó]n|infarto|card[ií]ac[oa]s?)\b/i.test(said(p));

/** What they need more of, or less, than the usual plan has, in words for Claude. */
export function needs(p: Profile, day: string, plan: Plan | null = null) {
  const iron = ironFor(p, day), text = said(p), days = Object.values(plan?.days ?? {}), greens = new Map<string, number>();
  for (const m of days.flat()) for (const i of plan!.recipes[m.recipe]?.ingredients ?? []) if (GREENS.test(plan!.foods[i.food]?.name ?? '')) greens.set(i.food, (greens.get(i.food) ?? 0) + (i.grams * m.servings) / days.length);
  return [
    iron !== null && `Iron: ${iron} mg a day. Every day has something rich in it (beef, mussels, sardines, lentils, beans, tofu, fortified oats), and what comes from plants goes with something rich in vitamin C.`,
    WARFARIN.test(text) && 'Vitamin K stays the same from day to day and from one period to the next, because of the warfarin: the same green vegetables as last period, in the same amounts.' + (greens.size ? ` That was ${[...greens].map(([key, n]) => `${Math.round(n)} g of ${key}`).join(', ')} a day.` : ''),
    /\bjain/i.test(text) && 'Jain: no honey either, and none in anything packaged. Read its list of ingredients.',
    hasGout(p) && 'Gout: at most 170 g of meat, poultry and fish a day, weighed raw. The rest of the protein is dairy, eggs, tofu and beans.',
    /phosph|f[oó]sforo/i.test(text) && 'Low phosphorus: nothing with "phos" in its list of ingredients. Look that up for everything processed.',
  ].filter((x) => x !== false);
}

/** What someone should hear once before the food changes. */
export const headsUp = (p: Profile) => [
  isPregnant(p) && words().headsUp.pregnant,
  plans(p, 'food') && WARFARIN.test(said(p)) && words().headsUp.warfarin,
].filter((x) => x !== false);

/** Milligrams of iron a day for women who may have periods, who need the most. Null for everyone else, who get enough. */
export function ironFor(p: Profile, day: string) {
  const years = age(p, day);
  if (p.sex !== 'female' || years < 14 || years > 50) return null;
  // Iron from plants is taken up less well, which counts as needing 1.8 times as much.
  return Math.round((isPregnant(p) ? 27 : years < 19 ? 15 : 18) * (/\b(vegan|vegetarian|vegan[oa]|vegetarian[oa])\b/i.test(said(p)) ? 1.8 : 1));
}

export const age = (p: Profile, day: string) => Number(day.slice(0, 4)) - p.birthYear;

/** Under this there is nothing to lose. */
const LEAN = 18.5;

/** Whether they can eat less than they burn. Not while still growing, when thin already, or when it would do harm. */
const canLose = (p: Profile, day: string) => age(p, day) >= 18 && p.weightKg >= LEAN * (p.heightCm / 100) ** 2 && !p.limits?.noDeficit;
/** Too light for their height. */
const isUnderweight = (p: Pick<Profile, 'weightKg' | 'heightCm'>) => p.weightKg > 0 && p.weightKg < LEAN * (p.heightCm / 100) ** 2;
/** Running every day, or far, or on an empty stomach is what they have to stop. */
export const isFrail = (p: Pick<Profile, 'limits' | 'weightKg' | 'heightCm'>) => !!p.limits?.gentle && isUnderweight(p);
/** So light, and going without, that a doctor has to say whether they can train at all. */
export const needsClearance = (p: Pick<Profile, 'limits' | 'weightKg' | 'heightCm'>) => isFrail(p) && p.weightKg < 17.5 * (p.heightCm / 100) ** 2;
/** Someone whose body goes without because they weigh too little has to gain, whatever they ask for. */
export const goalOf = (p: Profile, day: string) => (p.limits?.noDeficit && isUnderweight(p) ? 'gain' : p.goal === 'gain' || canLose(p, day) ? p.goal : 'maintain');

/**
 * Daily calories and macros: Mifflin-St Jeor, an activity factor from the training week, then the goal.
 * What the cycle adds, and what stores up for a long race, goes on top as carbohydrate.
 */
export function targets(p: Profile, day: string): Macros {
  const { extraKcal = 0, maxProtein = null, maxCarbs = null } = p.limits ?? {};
  const years = age(p, day);
  const rest = 10 * p.weightKg + 6.25 * p.heightCm - 5 * years + (p.sex === 'male' ? 5 : -161);
  // Weeks without training are days without it too. A few days off are not.
  const rests = !!p.restUntil && daysBetween(day, p.restUntil) > 7 && !p.limits?.noDeficit;
  if (rests) p = { ...p, liftsPerWeek: 0, runsPerWeek: 0 };
  const other = p.liftsPerWeek + (p.exerciseDays ?? 0);
  // About a calorie a kilo for each kilometre, which for someone who runs a lot is more than a session counts for.
  const burn = Math.max(rest * (1.35 + 0.035 * Math.min(8, other + p.runsPerWeek)), rest * (1.35 + 0.035 * Math.min(8, other)) + (p.runsPerWeek ? (p.weeklyRunKm * p.weightKg) / 7 : 0));
  // Growing takes some too.
  const change = { lose: -0.2, recomp: -0.08, maintain: 0, gain: 0.1 }[goalOf(p, day)] + (years < 18 ? 0.08 : 0);
  const floor = Math.max(p.sex === 'male' ? 1500 : 1200, rest);
  const kcal = Math.round(Math.max(floor, burn * (1 + change) + p.kcalOffset + extraKcal) / 10) * 10;
  // Protein by a reference weight, so it does not run away at a high body weight.
  const reference = Math.min(p.weightKg, 27 * (p.heightCm / 100) ** 2);
  const protein = Math.min(maxProtein ?? Infinity, Math.round((years >= 65 || hasGout(p) ? 1.6 : p.goal === 'lose' || p.goal === 'recomp' ? 2.1 : 1.8) * reference));
  const fat = Math.round(Math.max(0.8 * reference, (kcal * 0.27) / 9));
  const carbs = Math.max(50, Math.round((kcal - protein * 4 - fat * 9) / 4));
  // With few carbohydrates allowed, the rest of the calories is fat.
  if (maxCarbs !== null && carbs > maxCarbs) return { kcal, protein, carbs: maxCarbs, fat: Math.round((kcal - protein * 4 - maxCarbs * 4) / 9) };
  const extra = extraOn(day) + Math.max(0, storedFor(day) * p.weightKg - carbs) * 4;
  return { kcal: Math.round(kcal + extra), protein, fat, carbs: Math.round(carbs + extra / 4) };
}

/** What to eat on a day, with its races in mind. Null for someone who does not have their food planned. */
export const targetsOn = (p: Profile, day: string) => (plans(p, 'food') ? targets({ ...p, goal: fedFor(p.goal, day) }, day) : null);

/** What each meal is of a day, give or take. */
export const SHARE: Record<Slot, number> = { breakfast: 0.25, lunch: 0.3, snack: 0.15, dinner: 0.3 };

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

/** Calories a day off or on top, within what is safe: nothing off for someone who should not lose. */
export const safeOffset = (p: Profile, kcal: number, day: string) => Math.round(clamp(kcal, canLose(p, day) ? -500 : 0, 500));

/** Moves daily calories toward what the scale says they should be, at most 150 a week. Never down for someone who should not lose. */
export function adaptedOffset(p: Profile, trend: number | null, day: string) {
  if (trend === null) return p.kcalOffset;
  const wanted = p.weightKg * { lose: -0.006, recomp: -0.002, maintain: 0, gain: 0.0025 }[goalOf(p, day)];
  const step = clamp(((wanted - trend) * 7700) / 7, -150, 150);
  return safeOffset(p, p.kcalOffset + step, day);
}

/** `why` is what makes a workout lighter, when it is. */
export type Readiness = { level: 'good' | 'ok'; line: string } | { level: 'low'; line: string; why: string } | null;

/**
 * How recovered today is, against the last month: sleep, heart rate variability and resting heart rate.
 * In the second half of the cycle the heart beats faster and more evenly by itself, so there it takes more to say something.
 */
export function readiness(p: Profile, health: DayHealth[], today: string): Readiness {
  const { list, ready: say } = words();
  if (isRough(today)) return { level: 'low', line: say.rough, why: say.roughWhy };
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
  if (short > 120) { strain += 2; why.push(say.shortSleep); } else if (short > 60) { strain += 1; why.push(say.lightSleep); }
  if (hrv && now.hrv && now.hrv < hrv * usual.hrv) { strain += 1; why.push(say.hrv); }
  if (rhr && now.restingHr && now.restingHr > rhr + usual.rhr) { strain += 1; why.push(say.heart); }
  if (strain >= 2) return { level: 'low', line: say.easy(list(why)), why: say.lowWhy };
  if (strain === 1) return { level: 'ok', line: say.under(why[0]!) };
  return { level: 'good', line: say.good };
}

/** Bedtime. Tonight's is up to 30 minutes earlier after nights that ran short, when there is a watch to say so. */
export function bedtime(p: Profile, health: DayHealth[] = [], today = '') {
  const nights = health.filter((h) => h.sleepMinutes && h.day > addDays(today, -3) && h.day <= today).map((h) => h.sleepMinutes!);
  const debt = nights.length ? p.sleepNeed - nights.reduce((a, b) => a + b, 0) / nights.length : 0;
  const early = debt >= 60 ? 30 : debt >= 30 ? 15 : 0;
  // A quarter of an hour to fall asleep.
  return p.wake + 1440 - p.sleepNeed - 15 - early;
}
