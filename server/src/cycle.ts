import { ask } from './ai.ts';
import { get, set } from './db.ts';
import { readFiles, type Upload } from './files.ts';
import { today as dayNow } from './now.ts';
import { clamp } from './numbers.ts';
import { addDays, daysBetween, isDay, range } from './time.ts';
import { ironFor } from './body.ts';
import { list, maybe, obj, str } from './schema.ts';
import { Bad, plans, type Profile } from './types.ts';
import { words } from './words.ts';

// The menstrual cycle, and the little that is worth changing for it. Training stays as it is: in trials,
// lifting by phase did no better than lifting by the program. What does change with the cycle is how much
// is burned, what a normal resting heart rate is, and how much water there is on the scale.

/** How much they bled: 0 not at all, 1 spotting, 2 light, 3 medium, 4 heavy. */
type Entry = {
  flow: number;
  /** Said in Cue, so nothing that is imported takes its place. */
  mine?: true;
};
export type Cycle = {
  on: boolean;
  /** On hormonal birth control there are no phases to go by. */
  hormonal: boolean;
  days: Record<string, Entry>;
  /** A day they said was a rough one. */
  rough?: string;
};
export type Phase = 'period' | 'first' | 'second';
/** `guess` is when only its first day is known, so its end is what is usual. */
type Period = { from: string; to: string; guess?: true };

const NONE: Cycle = { on: false, hormonal: false, days: {} };
const LENGTH = 28, BLEEDING = 5;
/** Ovulation is about this long before the next period, however long the cycle. */
const SECOND = 14;
/** Extra a day in the second half. Women eat about 170 kcal more then, of which rest burns only a part. */
const EXTRA = 100;

const cycle = () => get('cycle') ?? NONE;
const middle = (all: number[]) => { const s = [...all].sort((a, b) => a - b), n = s.length >> 1; return s.length % 2 ? s[n]! : Math.round((s[n - 1]! + s[n]!) / 2); };

/** Days of it, by the latest periods whose end is known. */
function usualBleeding(all: Period[]) {
  const known = all.filter((p) => !p.guess && p.to > p.from).slice(-8).map((p) => daysBetween(p.from, p.to) + 1);
  return known.length ? middle(known) : BLEEDING;
}

/** Days of bleeding put together. Spotting does not start one, and a new one is at least two weeks after the last. */
export function periods(days: Cycle['days']): Period[] {
  const out: Period[] = [];
  for (const day of Object.keys(days).filter((d) => days[d]!.flow >= 2).sort()) {
    const last = out.at(-1);
    if (last && daysBetween(last.to, day) <= 3) last.to = day;
    else if (!last || daysBetween(last.from, day) >= 15) out.push({ from: day, to: day });
  }
  const usual = usualBleeding(out);
  return out.map((p) => {
    if (p.to > p.from) return p;
    let to = p.from;
    while (daysBetween(p.from, to) < usual - 1 && days[addDays(to, 1)]?.flow !== 0) to = addDays(to, 1);
    return to > p.from ? { ...p, to, guess: true } : p;
  });
}

/** What their cycles are like, and when the next one is due. */
function outlook(c: Cycle, today: string) {
  const all = periods(c.days);
  const last = all.at(-1) ?? null;
  // One that was not written down makes a cycle look like two.
  const lengths = all.slice(1).map((p, i) => daysBetween(all[i]!.from, p.from)).filter((n) => n <= 60).slice(-8);
  const length = lengths.length ? middle(lengths) : LENGTH;
  const spread = lengths.length ? Math.max(...lengths) - Math.min(...lengths) : 0;
  const isRegular = lengths.length < 3 || spread <= 9;
  const margin = lengths.length < 3 ? 4 : clamp(Math.round(spread / 2), 1, 5);
  const due = last && !c.hormonal && isRegular ? addDays(last.from, length) : null;
  // Later than it could be: something is different this time, so there is nothing to go by.
  const next = due && today <= addDays(due, margin) ? due : null;
  return { last, lengths, length, isRegular, margin, bleeding: usualBleeding(all), due, next };
}
type Outlook = ReturnType<typeof outlook>;

/** Still bleeding, as far as is known. Someone who writes down every day has stopped when they stop. */
function isBleeding(c: Cycle, last: Period, day: string) {
  if (c.days[day]) return c.days[day]!.flow >= 2;
  return day >= last.from && day <= (last.guess ? last.to : addDays(last.to, 1)) && c.days[addDays(day, -1)]?.flow !== 0;
}

/** Where in the cycle a day is, today or to come. Null when that is not known. */
export function phaseOn(day: string, today = dayNow(), c = cycle(), known?: Outlook): Phase | null {
  if (!c.on || c.hormonal) return null;
  const { last, length, bleeding, next } = known ?? outlook(c, today);
  if (!last || day < last.from) return null;
  if (isBleeding(c, last, day)) return 'period';
  if (!next) return null;
  // Due today or before and not here yet, so tomorrow at the earliest.
  const from = next > today ? next : addDays(today, 1);
  if (day < from) return daysBetween(day, next) <= SECOND ? 'second' : 'first';
  const n = daysBetween(from, day);
  return n < bleeding ? 'period' : length - n <= SECOND ? 'second' : 'first';
}

/** Calories a day has on top because of the cycle. */
export const extraOn = (day: string, today = dayNow()) => (phaseOn(day, today) === 'second' ? EXTRA : 0);

/** Days of weigh-ins to judge the trend by. A whole cycle of them, or the water before a period looks like fat. */
export function trendDays(today = dayNow()) {
  const c = cycle();
  return c.on && !c.hormonal ? clamp(outlook(c, today).length, 21, 35) : 21;
}

export const isRough = (day: string) => cycle().on && cycle().rough === day;

/** What a doctor should hear about, by the ranges doctors use. */
function concern(c: Cycle, { last, lengths, length, bleeding }: Outlook, today: string) {
  const { cycle: say } = words();
  if (c.hormonal || !last) return null;
  if (daysBetween(last.from, today) > 90) return say.none;
  if (lengths.length >= 3 && (length < 24 || length > 38)) return say.length(length);
  if (bleeding > 8) return say.bleeding(bleeding);
  return null;
}

/** What Cue makes of it today, a line each, with the symbol it is shown by. */
function effects(p: Profile, c: Cycle, phase: Phase | null, today: string) {
  const eats = plans(p, 'food'), trains = p.liftsPerWeek + p.runsPerWeek > 0, { cycle: say } = words();
  return [
    trains && { symbol: 'figure.strengthtraining.traditional', line: c.rough === today ? say.lighter : say.asPlanned },
    eats && phase === 'second' && { symbol: 'fork.knife', line: say.extra(EXTRA) },
    phase === 'second' && { symbol: 'heart', line: say.heart },
    eats && { symbol: 'scalemass', line: say.weight },
    eats && ironFor(p, today) !== null && { symbol: 'leaf', line: say.iron },
  ].filter((x) => !!x);
}

/** What the phone shows. Null when they do not track it. */
export function cycleNow(today = dayNow()) {
  const c = cycle();
  if (!c.on) return null;
  const known = outlook(c, today), { last, length, isRegular, margin, bleeding, due, next } = known;
  const phase = phaseOn(today, today, c, known), p = get('profile');
  return {
    hormonal: c.hormonal, rough: c.rough === today,
    day: last ? daysBetween(last.from, today) + 1 : null, isBleeding: !!last && isBleeding(c, last, today),
    phase, length, bleeding, regular: isRegular,
    next, margin, late: due && !next ? daysBetween(due, today) : null,
    effects: p && last && !c.hormonal ? effects(p, c, phase, today) : [], concern: concern(c, known, today),
  };
}

/** Everything on record, for the calendar. */
export function cyclePage() {
  const c = cycle();
  return { days: Object.entries(c.days).sort(([a], [b]) => (a < b ? -1 : 1)).map(([day, { flow }]) => ({ day, flow })), periods: periods(c.days).reverse() };
}

export type CycleChange = {
  on?: boolean;
  hormonal?: boolean;
  /** Days they put right themselves, by how much they bled. */
  days?: { day: string; flow: number }[];
  /** From Apple Health or another app's file. */
  imported?: { day: string; flow: number }[];
  /** Their period is over. The first day without bleeding is today. */
  ended?: boolean;
  rough?: boolean;
  erase?: boolean;
};

/** False when it changed nothing, as when the phone sends the same days again. */
export function changeCycle({ on, hormonal, days = [], imported = [], ended, rough, erase }: CycleChange) {
  if (erase) { set('cycle', null); return true; }
  if (ended) { hear('ended', dayNow()); return true; }
  const today = dayNow(), c = cycle();
  if (![days, imported].every((all) => Array.isArray(all) && all.length <= 20_000 && all.every((d) => isDay(d?.day) && Number.isInteger(d.flow) && d.flow >= 0 && d.flow <= 4))) throw new Bad('Expected days.');
  const next: Cycle = { ...c, days: { ...c.days }, ...(typeof on === 'boolean' && { on }), ...(typeof hormonal === 'boolean' && { hormonal }) };
  for (const { day, flow } of imported) if (day <= today && !next.days[day]?.mine) next.days[day] = { flow };
  for (const { day, flow } of days) if (day <= today) next.days[day] = { flow, mine: true };
  if (rough !== undefined) { if (rough) next.rough = today; else delete next.rough; }
  if (Bun.deepEquals(next, c)) return false;
  set('cycle', next);
  return true;
}

const REPORT = obj({
  periods: {
    ...list(obj({ from: str, to: { ...maybe(str), description: 'The last day of bleeding, not of the cycle. Null when it does not say.' } })),
    description: 'Every period that has been, as YYYY-MM-DD. None that are only predicted. Empty when there are none.',
  },
});

/** The days of bleeding in what another app made to be looked at, such as Flo's report for a doctor. They are only kept once the phone sends them back. */
export async function readPeriods(files: Upload[]) {
  const { text, pdfs } = readFiles(files), today = dayNow();
  const { value } = await ask<{ periods: { from: string; to: string | null }[] }>({
    system: 'You read the dates of someone’s periods out of what their period tracking app gave them. Take only what is there.',
    prompt: `Today is ${today}. A date without a year is the latest one that is not after today.${text && `\n\n${text}`}`,
    schema: REPORT, images: pdfs, effort: 'low', timeoutMs: 80_000,
  });
  const days = daysOf(value.periods, today);
  if (!days.length) throw new Bad(words().cycle.unread);
  return { days };
}

/** Any longer than two weeks and the end is not one. */
export const daysOf = (all: { from: string; to: string | null }[], today: string) => {
  const bled = all.filter((p) => isDay(p.from)).flatMap(({ from, to }) => range(from, to && isDay(to) && to > from && daysBetween(from, to) < 15 ? to : from));
  return [...new Set(bled)].filter((d) => d <= today).sort().map((day) => ({ day, flow: 3 }));
};

/** Something they said of it, in words. That turns it on, too. */
export function hear(what: 'started' | 'ended' | 'rough', day: string) {
  const today = dayNow();
  if (!isDay(day) || day > today || day < addDays(today, -400)) throw new Bad(words().cycle.whichDay);
  if (what === 'rough') { changeCycle({ on: true, rough: true }); return; }
  if (what === 'started') { changeCycle({ on: true, days: [{ day, flow: 3 }] }); return; }
  const c = cycle(), last = periods(c.days).findLast((p) => p.from <= day);
  // The days up to it are known now, too. The last day of bleeding is the one before it was over.
  const bled = last && daysBetween(last.from, day) <= 14 ? range(last.from, addDays(day, -1)).filter((d) => !c.days[d]) : [];
  changeCycle({ on: true, days: [...bled.map((d) => ({ day: d, flow: 3 })), { day, flow: 0 }] });
}

/** For Claude, and only when they ask about it. */
export function describeCycle(today = dayNow()) {
  const s = cycleNow(today);
  if (!s?.day) return '';
  return `Menstrual cycle: day ${s.day}, usually ${s.length} days${s.hormonal ? ', on hormonal birth control' : ''}${s.isBleeding ? ', on their period' : ''}${s.next ? `. Next period around ${s.next}, give or take ${s.margin} days` : ''}. Cue leaves training as it is and plans ${EXTRA} kcal more a day in the two weeks before a period.`;
}
