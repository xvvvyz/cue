import { get, tasksBetween, workoutsSince } from './db.ts';
import { around, races } from './races.ts';
import { addDays, weekday } from './time.ts';
import { afterBreak, deloadWeek, easeBack, planTraining, type Session } from './training.ts';
import { isTravelDay } from './trips.ts';
import { STRENGTH, type Profile, type Program } from './types.ts';

// What a day has in it, and when.

/** How far ahead the days are laid out. */
export const AHEAD = 7;

/** What was trained, and what was passed on, from the workouts and tasks on record. */
function trainingHistory(today: string) {
  const done = new Map<string, Session>();
  const skipped = new Map<string, Session>();
  const mark = (m: Map<string, Session>, day: string, change: Partial<Session>) => m.set(day, { lift: false, run: null, ...m.get(day), ...change });
  for (const w of workoutsSince(addDays(today, -8))) {
    if (w.kind === 'run') mark(done, w.day, { run: w.data.run ?? 'easy' });
    // Weights lifted without Cue take a day to recover from all the same. Today's is still theirs to tick off.
    else if (w.kind === 'lift' || (w.data.type === STRENGTH && w.day < today)) mark(done, w.day, { lift: true });
  }
  for (const t of tasksBetween(addDays(today, -8), today)) {
    if (t.kind !== 'lift' && t.kind !== 'run') continue;
    const change = t.detail.type === 'run' ? { run: t.detail.run } : { lift: true };
    if (t.status === 'done') mark(done, t.day, change);
    if (t.status === 'skipped') mark(skipped, t.day, change);
  }
  return { done, skipped };
}

export function trainingWeek(p: Profile, today: string, count = AHEAD) {
  const { done, skipped } = trainingHistory(today);
  const list = races();
  const asked = get('asked') ?? {};
  return planTraining(p, today, count, done, skipped, isTravelDay, (day) => around(day, list), (day) => asked[day]);
}

/** The last day the program was lifted before a day. What was done in a hotel gym does not hold a squat. */
export function lastLift(day: string) {
  return workoutsSince(addDays(day, -365), 'lift').filter((w) => !w.data.away && w.day < day).at(-1)?.day;
}

/** The program as a day finds it, lighter after a break. */
export const programOn = (program: Program, day: string) => easeBack(program, afterBreak(lastLift(day), day));

/** The easy week that is on or coming, going by the lifting on record. */
export function nextDeload(program: Program, today: string) {
  const lifts = workoutsSince(addDays(today, -120), 'lift');
  return deloadWeek(program, lifts.map((w) => ({ day: w.day, deload: !!w.data.deload })), today);
}

/** When things happen on a day, around waking, work, training and bed. */
export function dayShape(p: Profile, day: string, session: Session | undefined, trainMinutes: number, bed: number, raceAt: number | null = null) {
  const works = p.work?.days.includes(weekday(day)) ? p.work : null;
  const wake = p.wake;
  const trains = !!(session?.lift || session?.run) && trainMinutes > 0;
  let train: number | null = null;
  if (trains) {
    if (p.train === 'morning') train = wake + 40;
    else if (p.train === 'midday') train = 12 * 60;
    else train = works ? Math.max(works.end + 40, 17 * 60) : 16 * 60 + 30;
    // Whatever was asked for, training ends two hours before bed.
    train = Math.min(train, bed - 120 - trainMinutes);
  }
  // A race keeps its own time, with breakfast long enough before it.
  if (raceAt !== null && session?.run === 'race') train = raceAt;
  const early = train !== null && train === raceAt;
  const breakfast = early ? Math.max(wake + 15, raceAt! - 130) : train !== null && p.train === 'morning' ? train + trainMinutes + 20 : wake + 45;
  let lunch = Math.max(12 * 60 + 15, breakfast + 180);
  if (early) lunch = Math.max(lunch, train! + trainMinutes + 45);
  else if (train !== null && p.train === 'midday') lunch = train + trainMinutes + 15;
  let dinner = Math.min(Math.max(18 * 60 + 30, lunch + 300), bed - 150);
  if (!early && train !== null && p.train === 'evening') dinner = Math.min(Math.max(dinner, train + trainMinutes + 25), bed - 90);
  // Carbs an hour or so before an evening session, otherwise halfway to dinner.
  const snack = !early && train !== null && p.train === 'evening' ? Math.max(lunch + 90, train - 75) : Math.round((lunch + dinner) / 2 / 15) * 15;
  // Straight after work, or mid-morning on a day off.
  const shop = works ? works.end + 15 : Math.max(breakfast + 45, 10 * 60);
  const cook = works ? Math.max(dinner - 45, works.end + 15) : 15 * 60;
  return { wake, train, breakfast, lunch, snack, dinner, shop, cook, bed };
}
