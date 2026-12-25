// A day runs from 4 am to 4 am, so what is done after midnight counts for the
// evening it belongs to. Minutes past 1440 are those small hours.

import { words } from './words.ts';

const ROLLOVER = 240;
const formats = new Map<string, Intl.DateTimeFormat>();

function format(tz: string) {
  let f = formats.get(tz);
  if (!f) {
    f = new Intl.DateTimeFormat('en-CA', {
      timeZone: tz, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit',
    });
    formats.set(tz, f);
  }
  return f;
}

export function validTz(tz: string) {
  try { format(tz); return true; } catch { return false; }
}

/** The calendar date and minute of the day at an instant. */
export function civil(at: number, tz: string) {
  const p = Object.fromEntries(format(tz).formatToParts(at).map((x) => [x.type, x.value]));
  return { date: `${p.year}-${p.month}-${p.day}`, minute: Number(p.hour) * 60 + Number(p.minute) };
}

/** The day an instant belongs to, with the 4 am rollover. */
export function moment(at: number, tz: string) {
  const { date, minute } = civil(at, tz);
  return minute < ROLLOVER ? { day: addDays(date, -1), minute: minute + 1440 } : { day: date, minute };
}

export function addDays(day: string, n: number) {
  const d = new Date(`${day}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

export function daysBetween(a: string, b: string) {
  return Math.round((Date.parse(`${b}T12:00:00Z`) - Date.parse(`${a}T12:00:00Z`)) / 86_400_000);
}

export function weekday(day: string) {
  return new Date(`${day}T12:00:00Z`).getUTCDay();
}

/** The Monday a day's week starts on. */
export const monday = (day: string) => addDays(day, -((weekday(day) + 6) % 7));

/** The Mondays of the last weeks, this one included. */
export const weeksTo = (day: string, count: number) => Array.from({ length: count }, (_, i) => addDays(monday(day), -7 * (count - 1 - i)));

export const isDay = (s: string) => /^\d{4}-\d{2}-\d{2}$/.test(s) && !Number.isNaN(Date.parse(s));

export function range(start: string, end: string) {
  const days: string[] = [];
  for (let d = start; d <= end; d = addDays(d, 1)) days.push(d);
  return days;
}

/** Days on which most stores are closed. */
export const isHoliday = (day: string) => ['01-01', '12-25'].includes(day.slice(5)) || (day.slice(5, 7) === '11' && weekday(day) === 4 && Math.ceil(Number(day.slice(8)) / 7) === 4);

/** Days on which they close before the evening. */
export const closesEarly = (day: string) => ['12-24', '12-31'].includes(day.slice(5));

export const WEEKDAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

/** 390 as "6:30 AM", in any language: the phone turns it into what its clock says. */
export function clock(minute: number) {
  const m = ((Math.round(minute) % 1440) + 1440) % 1440;
  const h = Math.floor(m / 60);
  const rest = m % 60;
  return `${h % 12 || 12}${rest ? `:${String(rest).padStart(2, '0')}` : ''} ${h < 12 ? 'AM' : 'PM'}`;
}

export function duration(minutes: number) {
  const m = Math.round(minutes);
  return words().duration(Math.floor(m / 60), m % 60);
}
