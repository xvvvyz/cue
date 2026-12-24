import type { StretchDetail } from './types.ts';
import type { Session } from './training.ts';
import { words } from './words.ts';

/** Seconds of each, and whether it has two sides. */
const HOLDS = {
  couch: [45, true], hamstring: [40, true], calf: [30, true], figure4: [40, true], pigeon: [45, true], frog: [60, false],
  chest: [30, true], child: [40, true], book: [40, true], squat: [60, false], twist: [45, true], legs: [90, false],
} as const;
type Hold = keyof typeof HOLDS;

const AFTER_RUN: Hold[] = ['calf', 'couch', 'hamstring', 'figure4', 'legs'];
const AFTER_LIFT: Hold[] = ['squat', 'couch', 'chest', 'child', 'pigeon', 'legs'];
const AFTER_REST: Hold[] = ['book', 'child', 'frog', 'hamstring', 'twist', 'legs'];

/** Eight to ten minutes for what today worked, ending with something that slows you down for bed. */
export function stretchFor(session: Session | undefined): StretchDetail {
  const { holds } = words();
  return {
    type: 'stretch',
    holds: (session?.lift ? AFTER_LIFT : session?.run ? AFTER_RUN : AFTER_REST).map((key) => {
      const [name, cue] = holds[key], [seconds, sides] = HOLDS[key];
      return { name, cue, seconds, sides };
    }),
  };
}

export const stretchMinutes = (d: StretchDetail) => Math.round(d.holds.reduce((s, x) => s + (x.seconds + 8) * (x.sides ? 2 : 1), 0) / 60);
