import { tz } from './db.ts';
import { addDays, moment } from './time.ts';

// The day it is for the person, wherever they are.

export const momentOf = (at: number) => moment(at, tz());
export const dayOf = (at: number) => momentOf(at).day;
export const now = () => momentOf(Date.now());
export const today = () => now().day;

/** The first day there is still time to shop. */
export function shoppingDay() {
  const { day, minute } = now();
  return minute < 18 * 60 ? day : addDays(day, 1);
}
