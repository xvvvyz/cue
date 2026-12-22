import { bedtime, targets } from './body.ts';
import { dayShape, trainingWeek } from './day.ts';
import { get, set } from './db.ts';
import { describePerson } from './describe.ts';
import { addMacros } from './kitchen.ts';
import { now } from './now.ts';
import { askForPlan, merge, SLOTS } from './plan.ts';
import { fedFor, raceOn } from './races.ts';
import { list, MACROS, obj, pick, str } from './schema.ts';
import { addDays, clock, daysBetween, range, weekday, WEEKDAYS } from './time.ts';
import { personOn } from './trips.ts';
import type { Macros, Slot, Trip } from './types.ts';

// Food on a trip: things to order there, not things to make.

const AWAY = obj({
  meals: {
    ...list(obj({
      date: str, slot: pick(...SLOTS),
      name: { ...str, description: 'What to have, in at most four words: "Chicken burrito bowl".' },
      where: { ...str, description: 'The place, with its street if it helps: "Sweetgreen, W Madison St". "Hotel breakfast", "Airport" or "Any supermarket" when that is right.' },
      order: { ...list(str), description: 'What to ask for or pick up, one line each, with the changes that matter: "Double chicken", "Dressing on the side".' },
      steps: { ...list(str), description: 'Only for something put together in their kitchen there. Otherwise empty.' },
      macros: MACROS,
    })),
  },
});
type AwayAnswer = { meals: { date: string; slot: Slot; name: string; where: string; order: string[]; steps: string[]; macros: Macros }[] };

const AWAY_SYSTEM = `You plan what one person eats while they are away from home, so that they hit their targets without cooking, logging or thinking. They will order exactly what you say.

- Find real places near where they stay and what they serve, with web search. Prefer chains and counters that publish their nutrition, open at that hour and no more than a short walk. Do not search for more than eight things.
- Keep it easy: the same good breakfast every day is fine, lunch near where they will be, one nicer dinner if they are there for pleasure.
- Snacks come from any supermarket or convenience store and need no fridge, unless they have a kitchen.
- With a kitchen, breakfasts and some dinners are simple things put together from one small shop there: no recipe over ten minutes. Say what to buy in the order lines.
- On the day they set off, breakfast is at home and quick, and the rest is what travels or what stations and airports sell. On the day they come back, dinner can be picked up on the way home.
- Macros are for exactly what you tell them to order. Use published numbers, and round up rather than down when you estimate.
- Allergies and dislikes are absolute.`;

/** What is wrong with a trip's meals, in words Claude can act on. */
export function awayProblems(a: AwayAnswer, wanted: { date: string; slots: Slot[] }[], want: Macros) {
  const out: string[] = [];
  for (const { date, slots } of wanted) {
    const meals = a.meals.filter((m) => m.date === date);
    for (const slot of slots) if (meals.filter((m) => m.slot === slot).length !== 1) out.push(`${date} needs exactly one ${slot}.`);
    if (slots.length < SLOTS.length) continue;
    const sum = addMacros(meals.map((m) => m.macros));
    if (Math.abs(sum.kcal - want.kcal) > want.kcal * 0.12) out.push(`${date} adds up to ${sum.kcal} kcal. It should be about ${want.kcal}.`);
    else if (sum.protein < want.protein * 0.85) out.push(`${date} has ${sum.protein} g protein. It should be about ${want.protein}.`);
  }
  return out;
}

/** Plans up to a week of a trip: things to order, not things to make. */
export async function planAway(trip: Trip, from: string) {
  const p = get('profile')!;
  const { day: today, minute } = now();
  p.goal = fedFor(p.goal, from);
  const want = targets(p, today);
  const week = addDays(from, 6);
  const end = trip.back < week ? trip.back : week;
  const wanted = range(from, end).map((date) => {
    const shape = dayShape(personOn(p, date), date, undefined, 0, bedtime(personOn(p, addDays(date, 1))));
    return { date, slots: date === today ? SLOTS.filter((s) => shape[s] + 60 > minute) : SLOTS };
  });
  const training = trainingWeek(p, today, daysBetween(today, end) + 1);
  const prompt = `${describePerson(p, today)}

They are away from ${trip.leave} to ${trip.back}, staying in: ${trip.place}.${trip.kitchen ? ' They have a kitchen there.' : ' They have no kitchen there.'}${trip.forWork ? ' It is a work trip.' : ''}${trip.notes ? `\nThey say: ${trip.notes}` : ''}

Targets for every whole day: ${want.kcal} kcal, ${want.protein} g protein, ${want.carbs} g carbohydrate, ${want.fat} g fat. Within 8% is good.

Plan these:
${wanted.map(({ date, slots }) => {
    const s = training.get(date);
    const what = s?.run === 'race' ? `RACE at ${clock(raceOn(date)?.start ?? 480)}` : [s?.lift && 'lifting', s?.run && 'a run'].filter(Boolean).join(' and ') || 'no training';
    return `- ${date} ${WEEKDAYS[weekday(date)]}: ${slots.join(', ') || 'nothing'}; ${what}${date === trip.leave ? '; the day they set off' : ''}${date === trip.back ? '; the day they come home' : ''}`;
  }).join('\n')}`;
  const value = await askForPlan<AwayAnswer>({
    name: 'plan for your trip', system: AWAY_SYSTEM, prompt, schema: AWAY, timeoutMs: 10 * 60_000,
    check: (a) => awayProblems(a, wanted, want), isLivable: (problem) => !problem.includes('exactly one'),
  });
  const old = get('plan');
  const key = (m: AwayAnswer['meals'][number]) => `out-${m.date.slice(5).replace('-', '')}-${m.slot}`;
  const meals = value.meals.filter((m) => wanted.some((w) => w.date === m.date && w.slots.includes(m.slot)));
  set('plan', merge(old, {
    store: old?.store ?? { name: '', address: '', why: '' }, foods: [], prep: [],
    recipes: meals.map((m) => ({ id: key(m), name: m.name, minutes: 30, batch: false, ingredients: [], steps: m.steps, serve: '', storage: '', out: { where: m.where, items: m.order, macros: m.macros } })),
    days: wanted.map(({ date }) => ({ date, meals: meals.filter((m) => m.date === date).map((m) => ({ slot: m.slot, recipe: key(m), servings: 1 })) })),
  }, null, from, end, today, {}));
}
