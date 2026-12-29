import { randomUUID } from 'node:crypto';
import { get, set, tz } from './db.ts';
import { today } from './now.ts';
import { wakeFor } from './races.ts';
import { addDays, civil, daysBetween, isDay, isHoliday, weekday } from './time.ts';
import { Bad, type Exercise, type LiftDetail, type Profile, type Trip } from './types.ts';
import { words } from './words.ts';

// Being away. The kitchen, the store and the barbell are at home, so on a trip meals
// become things to order or pick up there, lifting fits the gym there, and shopping and
// cooking wait. The body follows the clock at its own speed.

export const trips = () => get('trips') ?? [];

/** The trip a day belongs to, counting the days of leaving and coming back. */
export const tripOn = (day: string): Trip | null => trips().find((t) => t.leave <= day && day <= t.back) ?? null;

/** Away from the kitchen. On the day of coming back it is within reach again. */
export const isAway = (day: string) => trips().some((t) => t.leave <= day && day < t.back);

/** A day spent getting there or back has no training in it. */
export const isTravelDay = (day: string) => trips().some((t) => t.leave === day || t.back === day);

/** When they come home that day, or null on any other. Late in the afternoon, as long as nobody knows. */
export function homeAt(day: string) {
  const trip = trips().find((t) => t.back === day && t.leave < day);
  return trip ? trip.home ?? 17 * 60 : null;
}

/** Home too late that day to go to the store. */
export const isHomeLate = (day: string) => (homeAt(day) ?? 0) > 19 * 60 + 30;

/** Adds a trip, in place of any it overlaps. Returns the days that changed. */
export function putTrip(raw: Partial<Trip>) {
  const { leave = '', back = '' } = raw, { trip: say } = words();
  if (![leave, back].every(isDay)) throw new Bad(say.dates);
  if (back < leave) throw new Bad(say.order);
  if (back < today()) throw new Bad(say.over);
  if (daysBetween(leave, back) > 90) throw new Bad(say.long);
  const trip: Trip = {
    id: raw.id || randomUUID(), place: (raw.place ?? '').trim().slice(0, 120) || say.somewhere, leave, back,
    gym: raw.gym && ['full', 'dumbbells', 'none'].includes(raw.gym) ? raw.gym : 'none',
    kitchen: !!raw.kitchen, forWork: !!raw.forWork, notes: (raw.notes ?? '').trim().slice(0, 1000),
  };
  const others = trips();
  const replaced = others.filter((t) => t.id === trip.id || (t.leave <= trip.back && t.back >= trip.leave));
  set('trips', [...others.filter((t) => !replaced.includes(t)), trip].sort((a, b) => (a.leave < b.leave ? -1 : 1)));
  return span([...replaced, trip]);
}

export function dropTrip(id: string) {
  const gone = trips().filter((t) => t.id === id);
  set('trips', trips().filter((t) => t.id !== id));
  return gone.length ? span(gone) : null;
}

const span = (list: Trip[]) => ({ from: list.map((t) => t.leave).sort()[0]!, to: list.map((t) => t.back).sort().at(-1)! });

/** Why the food has to be planned again, if days that changed are days already planned. */
export function whyReplan(days: { from: string; to: string } | null) {
  const plan = get('plan');
  return days && plan && days.to >= today() && days.from <= plan.end ? 'Their travel plans changed.' : null;
}

// ---------------------------------------------------------------------------
// The clock

const offset = (at: number, zone: string) => {
  const c = civil(at, zone);
  return Date.parse(`${c.date}T00:00:00Z`) / 60_000 + c.minute - Math.floor(at / 60_000);
};

/** How far the body is behind the clock, in minutes. It makes up about an hour a day. */
function behind(day: string) {
  const lag = get('lag');
  if (!lag) return 0;
  return Math.sign(lag.minutes) * Math.max(0, Math.abs(lag.minutes) - 60 * Math.max(0, daysBetween(lag.day, day)));
}

/** How much later (or, going west, earlier) to get up: two hours at most, and gone within three days. */
export function easing(day: string) {
  const lag = get('lag');
  if (!lag) return 0;
  return Math.sign(lag.minutes) * Math.max(0, Math.min(120, Math.abs(lag.minutes)) - 40 * Math.max(0, daysBetween(lag.day, day)));
}

/** The phone is in another time zone. Returns something to say about it, if it is news. */
export function moveTo(zone: string) {
  const known = get('tz');
  const from = tz();
  if (known && !get('home')) set('home', known);
  const at = Date.now();
  // The short way round the globe.
  const shift = known ? ((((offset(at, zone) - offset(at, from) + 720) % 1440) + 1440) % 1440) - 720 : 0;
  const total = behind(today()) + shift;
  set('tz', zone);
  if (shift) set('lag', Math.abs(total) >= 180 ? { minutes: total, day: today() } : null);
  if (!shift || zone === get('home') || !get('profile') || tripOn(today())) return null;
  return words().trip.newZone;
}

/** Up an hour before work, when they said a time that would have them late. */
export const riseFor = (wake: number, work: Profile['work']) =>
  (work && work.end > work.start && work.start < wake + 30 && work.end > wake ? Math.max(3 * 60, work.start - 60) : wake);

/** When they work and get up on a day, which may still be from before a new job. */
export const hoursOn = ({ work, wake, oldWork }: Profile, day: string): Pick<Profile, 'work' | 'wake'> => (oldWork && day < oldWork.until ? { work: oldWork.work, wake: oldWork.wake } : { work, wake });

/** When a shift is over. One at night ends the morning after, past 1440. */
export const shiftEnd = ({ start, end }: { start: number; end: number }) => (end > start ? end : end + 1440);

/** The shift they have on a day, or null when they are off. */
function shiftOn(p: Profile, day: string): Profile['work'] {
  const { work } = hoursOn(p, day), on = weekday(day);
  if (!work?.days.includes(on)) return null;
  // An office is closed on a holiday. Whoever works weekends, nights or only some weekdays may well be needed.
  if (isHoliday(day) && work.end > work.start && [...work.days].sort().join('') === '12345') return null;
  const { other, ...usual } = work, own = other?.find((o) => o.days.includes(on));
  return own ? { ...usual, start: own.start, end: own.end } : usual;
}

/** The night after a shift that ends past midnight is slept out, where getting up as ever would leave less than six hours of it. */
function lieIn(p: Profile, day: string) {
  const eve = addDays(day, -1), { wake } = hoursOn(p, eve), work = shiftOn(p, eve);
  if (!work || tripOn(eve)) return 0;
  const end = shiftEnd(work) - 1440;
  return end > 0 && end < wake && wake - end - 40 < 6 * 60 ? end + 40 + p.sleepNeed : 0;
}

/** The person as they are on a day. `work` is that day's shift, and null when they are off or on a trip that is not for work. They get up when they said, but for adjusting to the clock, a race's early start, or a day whose shift starts before the others. */
export function personOn(usually: Profile, day: string): Profile {
  const p = { ...usually, ...hoursOn(usually, day) };
  const trip = tripOn(day);
  const ease = easing(day);
  // The world elsewhere is open by day, also for someone who works nights.
  const isNight = p.wake >= 12 * 60;
  const usual = trip && isNight && day > trip.leave ? 7 * 60 + 30 : Math.max(p.wake, lieIn(usually, day));
  const work = trip && (!trip.forWork || isTravelDay(day)) ? null : trip && isNight ? { days: [weekday(day)], start: 9 * 60, end: 17 * 60 } : shiftOn(usually, day);
  // Up in time where only that day starts early. Otherwise they get up when they said, and are at work after that.
  const rise = work && p.work && work.start < p.work.start ? riseFor(usual, work) : usual;
  const isLate = riseFor(rise, work) < rise, start = rise + 30;
  return { ...p, work: work && isLate ? (start < work.end ? { ...work, start } : null) : work, oldWork: undefined, wake: wakeFor(rise + Math.round(ease / 5) * 5, day) };
}

// ---------------------------------------------------------------------------
// Lifting without the usual gym

type Move = [name: keyof ReturnType<typeof words>['away'], sets: number, reps: number, max: number | null, timed?: boolean];
const MOVES: Record<'dumbbells' | 'none', [Move[], Move[]]> = {
  dumbbells: [
    [['goblet', 4, 8, 12], ['bench', 4, 8, 12], ['row', 4, 8, 12], ['plank', 3, 45, null, true]],
    [['romanian', 4, 8, 12], ['press', 4, 8, 12], ['split', 3, 8, 12], ['side', 3, 30, null, true]],
  ],
  none: [
    [['bulgarian', 4, 10, 15], ['pushUp', 4, 10, 20], ['bridge', 3, 12, 15], ['plank', 3, 45, null, true]],
    [['lunge', 4, 10, 15], ['pike', 4, 6, 12], ['superman', 3, 30, null, true], ['side', 3, 30, null, true]],
  ],
};

/** A full-body workout for the gym at hand. The program at home stays where it was. */
export function awayLift(gym: 'dumbbells' | 'none', index: number, unit: 'lb' | 'kg'): LiftDetail {
  const { away } = words();
  return {
    type: 'lift', workout: gym === 'none' ? away.nothing : away.dumbbells, unit, away: true,
    exercises: MOVES[gym][index % 2]!.map(([name, sets, reps, repsMax, timed = false], i) => ({
      // A plank takes no weight.
      name: away[name], equipment: (gym === 'none' || timed ? 'bodyweight' : 'dumbbell') as Exercise['equipment'], sets, reps, repsMax, timed, rest: 90, weight: 0, warmups: [],
      note: i || gym === 'none' ? '' : away.pick,
    })),
  };
}
