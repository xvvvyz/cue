import { isWeight, weigh } from './actions.ts';
import { get, set } from './db.ts';
import { today } from './now.ts';
import { safeOffset } from './body.ts';
import { whole } from './numbers.ts';
import { bool, list, maybe, num, obj } from './schema.ts';
import { isDay } from './time.ts';
import { hoursOn, riseFor } from './trips.ts';
import { Bad, plans, type Limits, type Profile } from './types.ts';
import { words } from './words.ts';

/** What their health asks, as Claude reads it from what they say. */
export const LIMITS = {
  ...obj({
    gentle: { ...bool, description: 'True when training has to stay easy: pregnant, less than six months after a birth, a heart condition, periods lost to eating little, a joint replaced or an operation in the last year, kidney disease, told by a doctor to take it easy, or when they ask for easy runs only.' },
    eatFirst: { ...bool, description: 'True when exercise can bring their blood sugar down dangerously: insulin, or a sulfonylurea such as glipizide.' },
    noDeficit: { ...bool, description: 'True when losing weight would do harm: pregnant, breastfeeding a baby under a year, an eating disorder now or before, periods lost to eating little, or eating dangerously little.' },
    extraKcal: { ...num, description: '340 in the second trimester, 450 in the third, 400 when a baby lives on breast milk alone, 200 when it does in part. Otherwise 0.' },
    maxProtein: { ...maybe(num), description: 'Grams of protein a day, only when a doctor or an illness such as kidney disease sets a maximum. For a kidney disease without a number, 0.8 per kg of body weight.' },
    maxCarbs: { ...maybe(num), description: 'Grams of carbohydrate a day, only when they follow a diet that sets it or give a number. Keto: 45 in all when they count net carbs.' },
  }),
  description: 'Only from what they say about their health, how they eat and how hard they can train, not from their goal.',
};

/** Within what a body can take. Nothing at all when there is nothing out of the ordinary. */
function cleanLimits(raw: Partial<Limits> | null | undefined): Limits | undefined {
  const most = (n: number | null | undefined, least: number) => (typeof n === 'number' && n > 0 ? Math.max(least, Math.round(n)) : null);
  const limits = { gentle: !!raw?.gentle, ...(raw?.eatFirst && { eatFirst: true }), noDeficit: !!raw?.noDeficit, extraKcal: whole(raw?.extraKcal, 0, 600), maxProtein: most(raw?.maxProtein, 30), maxCarbs: most(raw?.maxCarbs, 20) };
  return limits.gentle || limits.eatFirst || limits.noDeficit || limits.extraKcal || limits.maxProtein || limits.maxCarbs ? limits : undefined;
}

const HOURS = { days: { ...list(num), description: '0 is Sunday' }, start: num, end: num };
export const WORK = {
  ...obj({
    ...HOURS, atHome: { ...bool, description: 'True only if they say they work from home, or are at home all day. School is work too, with the practice after it.' },
    other: { ...list(obj(HOURS)), description: 'Which of the days have other hours, such as a shorter Friday. Usually empty.' },
  }),
  type: ['object', 'null'], description: 'Working hours in minutes after midnight, with any commute, on all days they work. Null if they have none.',
};
export const NO_TRAIN = { ...list(num), description: 'Weekdays they rule out for training, 0 is Sunday. For a Sabbath from Friday evening to Saturday night: 6. Empty unless they say.' };
export const NAMED = {
  liftDays: { ...list(num), description: 'The weekdays they say they lift on, 0 is Sunday. Empty unless they name them.' },
  runDays: { ...list(num), description: 'The weekdays they say they run on. Empty unless they name them.' },
  easyRuns: { ...bool, description: 'True when they describe the runs they do and none of them is fast: only easy ones, and maybe a long one.' },
};
export const SHOPS_RARELY = { ...bool, description: 'True when they say they can only shop every two weeks or less.' };
export const TO_STORE = { ...num, description: 'Minutes it takes them to get to the store, if they say it is far. Otherwise 10.' };
/** Weekdays, each once. */
const weekdaysOf = (raw: number[] | null | undefined) => [...new Set((raw ?? []).filter((d) => Number.isInteger(d) && d >= 0 && d < 7))].sort();
/** Not all seven, or there would be no week to plan. */
const cleanDays = (raw: number[] | null | undefined) => {
  const days = weekdaysOf(raw);
  return days.length && days.length < 7 ? days : undefined;
};

/** Whether a body can be planned for. Without food its weight does not matter. */
export function checkBody(p: Pick<Profile, 'heightCm' | 'weightKg' | 'birthYear'>, eats: boolean) {
  if (!(p.heightCm > 90 && p.heightCm < 250 && p.birthYear > 1900 && (!eats || isWeight(p.weightKg)))) throw new Bad(words().no.body);
}

/** What Claude or a phone made of them, as numbers that mean something. The phone cannot read a fraction of a day or a minute. */
export function tidy(p: Profile): Profile {
  const hours = <T extends { days: number[]; start: number; end: number }>(h: T): T => ({ ...h, days: weekdaysOf(h.days), start: whole(h.start, 0, 2 * 1440), end: whole(h.end, 0, 2 * 1440) });
  return {
    ...p, wake: whole(p.wake, 0, 1439, 7 * 60), sleepNeed: whole(p.sleepNeed, 240, 720, 480), shopDay: whole(p.shopDay, 0, 7) % 7, liftsPerWeek: whole(p.liftsPerWeek, 0, 7), runsPerWeek: whole(p.runsPerWeek, 0, 7),
    // A day named only for its own hours is worked too.
    work: p.work && { ...hours({ ...p.work, days: [...p.work.days, ...(p.work.other ?? []).flatMap((o) => o.days)] }), other: p.work.other?.length ? p.work.other.map(hours) : undefined },
    limits: cleanLimits(p.limits), noTrain: cleanDays(p.noTrain), liftDays: weekdaysOf(p.liftDays), runDays: weekdaysOf(p.runDays), toStore: whole(p.toStore, 0, 120), exerciseDays: whole(p.exerciseDays, 0, 7),
  };
}

/** Changes what is known about them. Returns why food has to be planned, if they just started having it planned. */
export function changeProfile({ workFrom, ...change }: Partial<Profile> & { workFrom?: string | null }): string | null {
  const old = get('profile')!;
  const p = tidy({ ...old, ...change });
  if (!Bun.deepEquals(p.work, old.work)) {
    p.oldWork = workFrom && isDay(workFrom) && workFrom > today() ? { until: workFrom, ...hoursOn(old, today()) } : undefined;
    // Work that starts earlier than it did may take getting up earlier, too.
    if (p.work && change.wake === undefined && p.work.start < (old.work?.start ?? Infinity)) p.wake = riseFor(p.wake, p.work);
  } else if (p.oldWork && change.wake !== undefined) p.oldWork = { ...p.oldWork, wake: p.wake };
  p.off = (['food', 'sleep'] as const).filter((x) => p.off?.includes(x));
  p.kcalOffset = safeOffset(p, p.kcalOffset, today());
  const eats = plans(p, 'food'), starts = eats && !plans(old, 'food');
  if (starts) checkBody(p, true);
  set('profile', p);
  const program = get('program');
  if (p.limits?.gentle && program && !program.isSlow) set('program', { ...program, isSlow: true });
  if (change.weightKg) weigh(today(), change.weightKg);
  // Nothing of it is left to shop for, and starting again starts afresh.
  if (!eats) { set('plan', null); set('planFailures', null); }
  return starts ? 'They just started having Cue plan their food.' : null;
}
