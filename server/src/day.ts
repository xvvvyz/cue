import { isFrail } from './body.ts';
import { get, tasksBetween, workoutsSince } from './db.ts';
import { around, races } from './races.ts';
import { addDays, weekday } from './time.ts';
import { afterBreak, deloadWeek, easeBack, planTraining, type Session } from './training.ts';
import { homeAt, isTravelDay, personOn, shiftEnd } from './trips.ts';
import { STRENGTH, type Profile, type Program, type Slot } from './types.ts';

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

/** The shop takes what time there is between getting up and going to work. */
function isShopNight(p: Profile, day: string) {
  const { work, wake } = personOn(p, day);
  return !!work && work.start > wake && work.start - wake < 5 * 60 && work.end < work.start && !!get('plan')?.shops.includes(day);
}

export function trainingWeek(p: Profile, today: string, count = AHEAD) {
  const { done, skipped } = trainingHistory(today);
  const list = races();
  const asked = get('asked') ?? {};
  return planTraining(p, today, count, done, skipped, (day) => isTravelDay(day) || isShopNight(p, day), (day) => around(day, list), (day) => asked[day]);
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

/** Whether training on an empty stomach would do them harm. */
const eatsFirst = (p: Profile) => !!p.limits?.eatFirst || isFrail(p);

/** From this many minutes on, a morning session needs a meal before it. */
export const LONG = 80;

/**
 * When they train, going by when they like to. Work comes first: what does not fit before a shift goes
 * after it, or the other way round, and it all ends two hours before bed.
 */
function trainingTime(p: Profile, shift: { start: number; end: number } | null, minutes: number, bed: number): { at: number; when: Profile['train'] } {
  const { wake } = p;
  const isFed = minutes >= LONG || eatsFirst(p);
  const last = bed - 120 - minutes;
  // Three quarters of an hour to wash, eat and get there.
  const before = !shift ? Infinity : shift.start > wake ? shift.start - 45 - minutes : -Infinity;
  const after = shift ? shift.end + 40 : -Infinity;
  if (p.train === 'morning') {
    const at = wake + (isFed && wake + 90 <= before ? 90 : 40);
    if (at <= before && !(eatsFirst(p) && at < wake + 90 && after <= last)) return { at: Math.min(at, last), when: 'morning' };
    if ((before >= wake + 10 && !eatsFirst(p)) || after > last) return { at: Math.max(wake + 10, before), when: 'morning' };
    return { at: Math.max(after, 17 * 60), when: 'evening' };
  }
  if (p.train === 'midday') {
    // In the lunch hour, or once a shift that ends early is over.
    const noon = Math.max(12 * 60, wake + 60);
    return { at: Math.min(shift && shift.end < 14 * 60 && shift.end + 30 > noon ? shift.end + 30 : noon, last), when: 'midday' };
  }
  const at = Math.max(after, shift ? 17 * 60 : 16 * 60 + 30, wake + 90);
  if (last < after - 25 && before >= wake + 10) return { at: before, when: 'evening' };
  return { at: Math.min(at, last), when: 'evening' };
}

/** Whether a meal is eaten at work, away from the kitchen. */
export function isAtWork({ work }: Profile, shape: ReturnType<typeof dayShape>, slot: Slot) {
  if (!work || work.atHome !== false || work.start < shape.wake) return false;
  return shape[slot] >= work.start && shape[slot] < shiftEnd(work);
}

/** When things happen on a day, around waking, work, training and bed, for the person as they are on it. */
export function dayShape(p: Profile, day: string, session: Session | undefined, trainMinutes: number, bed: number, raceAt: number | null = null) {
  const { wake, work } = p;
  const shift = work && { start: work.start, end: shiftEnd(work) };
  const isLate = !!shift && shift.end > Math.min(21 * 60 + 30, bed - 90);
  // A race keeps its own time.
  const isRace = raceAt !== null && session?.run === 'race';
  const training = (session?.lift || session?.run) && trainMinutes > 0 ? (isRace ? { at: raceAt, when: null } : trainingTime(p, shift, trainMinutes, bed)) : null;
  const train = training?.at ?? null, when = training?.when ?? null, ends = train === null ? 0 : train + trainMinutes;

  // Before work, and clear of the training: long before a race, and before a long session in the morning.
  let breakfast = wake + 45;
  if (shift && shift.start > wake && breakfast + 20 > shift.start) breakfast = Math.max(wake + 10, shift.start - 30);
  if (isRace) breakfast = Math.max(wake + 15, raceAt - 130);
  else if (when === 'morning') breakfast = (trainMinutes >= LONG || eatsFirst(p)) && train! >= wake + 80 ? wake + 15 : shift && shift.start > wake ? Math.min(ends + 20, Math.max(ends, shift.start - 15)) : ends + 20;
  else if (train !== null) breakfast = train < wake + 60 ? ends + 20 : Math.max(wake + 10, Math.min(breakfast, train - 75));

  let lunch = Math.max(12 * 60 + 15, breakfast + 180);
  if (isRace) lunch = Math.max(lunch, ends + 45);
  else if (when === 'morning') lunch = Math.max(lunch, ends + 30);
  else if (when === 'midday') lunch = ends + 15;

  let dinner = Math.min(Math.max(18 * 60 + 30, lunch + 300), bed - 150);
  // Home from work first. On a late shift it is eaten there.
  if (shift && !isLate && dinner >= shift.start && dinner < shift.end + 30) dinner = Math.min(shift.end + 45, bed - 90);
  if (when === 'evening' && train! > lunch) dinner = Math.min(Math.max(dinner, ends + 25), bed - 90);

  // Carbs an hour or so before a session later in the day, before lunch too if breakfast was at dawn. Otherwise halfway to dinner.
  let snack = Math.round((lunch + dinner) / 2 / 15) * 15;
  if (when === 'evening' && train! > lunch) snack = Math.max(lunch + 90, train! - 75);
  if (when === 'midday' && train! - breakfast >= 420) snack = train! - 60;

  // After a long session in the morning, right away: breakfast before it was small.
  if (when === 'morning' && (session?.run === 'long' || trainMinutes >= LONG) && breakfast < train! && lunch - ends > 90) snack = ends + 20;

  // Up long before lunch, that is where the snack is needed.
  else if (when !== 'evening' && lunch - breakfast > 420) snack = Math.round((breakfast + lunch) / 2 / 15) * 15;

  // Straight after work, or mid-morning on a day off. With a late shift there is only the time before it.
  const free = isLate ? Math.max(breakfast + 30, 10 * 60) : null;
  const back = homeAt(day);
  const shop = back !== null ? back + 15 : free ?? (shift ? shift.end + 15 : Math.max(breakfast + 45, 10 * 60));
  // Before a day they keep free, such as a Sabbath, it is done early.
  const isEve = p.noTrain?.includes((weekday(day) + 1) % 7);
  const cook = free !== null ? free + 45 : shift ? Math.max(isEve ? 0 : dinner - 45, shift.end + 15) : Math.max((isEve ? 13 : 15) * 60, breakfast + 60);
  return { wake, train, breakfast, lunch, snack, dinner, shop, cook, bed, isLate, /** Home from a shift that ends near bedtime. */ home: isLate ? shift!.end + 25 : 0 };
}
