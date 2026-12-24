import { isWeight, weigh } from './actions.ts';
import { get, set } from './db.ts';
import { today } from './now.ts';
import { whole } from './numbers.ts';
import { Bad, plans, type Profile } from './types.ts';
import { words } from './words.ts';

/** Whether a body can be planned for. Without food its weight does not matter. */
export function checkBody(p: Pick<Profile, 'heightCm' | 'weightKg' | 'birthYear'>, eats: boolean) {
  if (!(p.heightCm > 90 && p.heightCm < 250 && p.birthYear > 1900 && (!eats || isWeight(p.weightKg)))) throw new Bad(words().no.body);
}

/** Changes what is known about them. Returns why food has to be planned, if they just started having it planned. */
export function changeProfile(change: Partial<Profile>): string | null {
  const old = get('profile')!;
  const p = { ...old, ...change };
  p.off = (['food', 'sleep'] as const).filter((x) => p.off?.includes(x));
  p.exerciseDays = whole(p.exerciseDays, 0, 7);
  const eats = plans(p, 'food'), starts = eats && !plans(old, 'food');
  if (starts) checkBody(p, true);
  set('profile', p);
  if (change.weightKg) weigh(today(), change.weightKg);
  // Nothing of it is left to shop for, and starting again starts afresh.
  if (!eats) { set('plan', null); set('planFailures', null); }
  return starts ? 'They just started having Cue plan their food.' : null;
}
