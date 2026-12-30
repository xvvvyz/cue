import type { Profile } from './types.ts';

export const clamp = (n: number, low: number, high: number) => Math.max(low, Math.min(high, n));
/** A whole number within bounds, whatever was sent. */
export const whole = (n: unknown, low: number, high: number, or = 0) => (Number.isFinite(Number(n)) ? clamp(Math.round(Number(n)), low, high) : or);
/** A number within bounds, or none if it is not one. */
export const within = (n: unknown, low: number, high: number) => (typeof n === 'number' && n >= low && n <= high ? n : undefined);

const MILE = 1609.344;

/** The unit someone counts distance in. */
export const distanceUnit = (units: Profile['units']) => (units === 'imperial' ? { meters: MILE, name: 'mi' } : { meters: 1000, name: 'km' });
