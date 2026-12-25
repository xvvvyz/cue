import { bedtime, targets } from './body.ts';
import { dayShape, trainingWeek } from './day.ts';
import { get, set } from './db.ts';
import { describeKitchen, describePerson } from './describe.ts';
import { addMacros, recipeOfPortion } from './kitchen.ts';
import { now } from './now.ts';
import { whole } from './numbers.ts';
import { askForPlan, merge, SLOTS, stockBy, type Problems } from './plan.ts';
import { fedFor, raceOn } from './races.ts';
import { list, MACROS, num, obj, pick, str } from './schema.ts';
import { addDays, clock, daysBetween, range, weekday, WEEKDAYS } from './time.ts';
import { personOn, trips } from './trips.ts';
import type { Macros, Slot, Trip } from './types.ts';

// Food on a trip: things to order there, not things to make.

const AWAY = obj({
  home: { ...num, description: 'When they are home again on the last day, in minutes after midnight by the clock at home: from the times they give, else your best guess for the journey.' },
  meals: {
    ...list(obj({
      date: str, slot: pick(...SLOTS),
      name: { ...str, description: 'What to have, in at most four words: "Chicken burrito bowl".' },
      where: { ...str, description: 'The place, with its street if it helps: "Sweetgreen, W Madison St". "Hotel breakfast", "Airport" or "Any supermarket" when that is right.' },
      order: { ...list(str), description: 'What to ask for or pick up, one line each, with the changes that matter: "Double chicken", "Dressing on the side". What is made at home, with its amounts.' },
      steps: { ...list(str), description: 'How to make what is made in their kitchen there, with heat, times and doneness temperatures. Otherwise empty.' },
      macros: MACROS,
      home: { ...list(obj({ key: str, amount: { ...num, description: 'Grams, or the number of portions of what is cooked already.' } })), description: 'What of it comes from the kitchen at home, by its key there. Otherwise empty.' },
    })),
  },
});
type AwayAnswer = { home?: number; meals: { date: string; slot: Slot; name: string; where: string; order: string[]; steps: string[]; macros: Macros; home?: { key: string; amount: number }[] }[] };

const AWAY_SYSTEM = `You plan what one person eats while they are away from home, so that they hit their targets without cooking, logging or thinking. They will order exactly what you say.

- Find real places near where they stay and what they serve, with web search. Prefer chains and counters that publish their nutrition, open at the hour of the meal and no more than a short walk. Do not search for more than eight things.
- Keep it easy: the same good breakfast every day is fine, lunch near where they will be, one nicer dinner if they are there for pleasure.
- Snacks come from any supermarket or convenience store and need no fridge, unless they have a kitchen.
- With a kitchen, breakfasts and some dinners are simple things put together from one small shop there: no recipe over ten minutes. Say what to buy in the order lines.
- On the day they set off, breakfast is quick, from what the kitchen at home has or else bought on the way, and the rest is what travels or what stations and airports sell. On the day they come back, what is eaten before they are home is from the station, the airport or the road, wherever they are at that hour, and a dinner after that is picked up on the way home.
- Macros are for exactly what you tell them to order. Use published numbers, and round up rather than down when you estimate.
- Allergies and dislikes are absolute.`;

export function awayProblems(a: AwayAnswer, wanted: { date: string; slots: Slot[] }[], want: Macros): Problems {
  const fatal: string[] = [], minor: string[] = [];
  for (const { date, slots } of wanted) {
    const meals = a.meals.filter((m) => m.date === date);
    for (const slot of slots) if (meals.filter((m) => m.slot === slot).length !== 1) fatal.push(`${date} needs exactly one ${slot}.`);
    if (slots.length < SLOTS.length) continue;
    const sum = addMacros(meals.map((m) => m.macros));
    if (Math.abs(sum.kcal - want.kcal) > want.kcal * 0.12) minor.push(`${date} adds up to ${sum.kcal} kcal. It should be about ${want.kcal}.`);
    else if (sum.protein < want.protein * 0.85) minor.push(`${date} has ${sum.protein} g protein. It should be about ${want.protein}.`);
  }
  return { fatal, minor };
}

/** Plans up to a week of a trip: things to order, not things to make. */
export async function planAway(trip: Trip, from: string) {
  const p = get('profile')!;
  const { day: today, minute } = now();
  p.goal = fedFor(p.goal, from);
  const week = addDays(from, 6);
  const end = trip.back < week ? trip.back : week;
  const wanted = range(from, end).map((date) => {
    const shape = dayShape(personOn(p, date), date, undefined, 0, bedtime(personOn(p, addDays(date, 1))));
    return { date, shape, slots: date === today ? SLOTS.filter((s) => shape[s] + 60 > minute) : SLOTS };
  });
  const want = targets(p, from);
  const stock = stockBy(from);
  const training = trainingWeek(p, today, daysBetween(today, end) + 1);
  const prompt = `${describePerson(p, today)}

They are away from ${trip.leave} to ${trip.back}, staying in: ${trip.place}.${trip.kitchen ? ' They have a kitchen there.' : ' They have no kitchen there.'}${trip.forWork ? ' It is a work trip.' : ''}${trip.notes ? `\nThey say: ${trip.notes}` : ''}

Targets for every whole day: ${want.kcal} kcal, ${want.protein} g protein, ${want.carbs} g carbohydrate, ${want.fat} g fat. Within 8% is good.

Plan these:
${wanted.map(({ date, slots, shape }) => {
    const s = training.get(date);
    const what = s?.run === 'race' ? `RACE at ${clock(raceOn(date)?.start ?? 480)}` : [s?.lift && 'lifting', s?.run && 'a run'].filter(Boolean).join(' and ') || 'no training';
    return `- ${date} ${WEEKDAYS[weekday(date)]}: ${slots.map((x) => `${x} at ${clock(shape[x])}`).join(', ') || 'nothing'}; ${what}${date === trip.leave ? '; the day they set off' : ''}${date === trip.back ? '; the day they come home' : ''}`;
  }).join('\n')}${wanted.some((w) => w.date === trip.leave) ? `\n\nIn the kitchen at home, for before they set off:\n${describeKitchen(today, stock)}` : ''}`;
  const value = await askForPlan<AwayAnswer>({
    name: 'plan for your trip', system: AWAY_SYSTEM, prompt, schema: AWAY, timeoutMs: 10 * 60_000,
    check: (a) => awayProblems(a, wanted, want),
  });
  if (end === trip.back) set('trips', trips().map((t) => (t.id === trip.id ? { ...t, home: whole(value.home, 0, 1639, 17 * 60) } : t)));
  const old = get('plan');
  const key = (m: AwayAnswer['meals'][number]) => `out-${m.date.slice(5).replace('-', '')}-${m.slot}`;
  const meals = value.meals.filter((m) => wanted.some((w) => w.date === m.date && w.slots.includes(m.slot)));
  /** What is really there, and only on the day they set off. */
  const fromHome = (m: AwayAnswer['meals'][number]) => (m.date !== trip.leave ? [] : (m.home ?? []).flatMap(({ key, amount }) => {
    const there = stock.find((s) => s.key === key)?.amount ?? 0;
    return there && amount > 0 ? [{ key, amount: Math.min(amount, there) }] : [];
  }));
  set('plan', merge(old, {
    store: old?.store ?? { name: '', address: '', why: '' }, foods: [], prep: [],
    recipes: meals.map((m) => {
      const home = fromHome(m);
      return {
        id: key(m), name: m.name, minutes: 30, batch: false, steps: m.steps, serve: '', storage: '',
        ingredients: home.filter((h) => recipeOfPortion(h.key) === null).map((h) => ({ food: h.key, grams: h.amount, qty: 0, unit: '' })),
        out: { where: m.where, items: m.order, macros: m.macros, portions: Object.fromEntries(home.flatMap((h) => { const id = recipeOfPortion(h.key); return id === null ? [] : [[id, h.amount]]; })) },
      };
    }),
    days: wanted.map(({ date }) => ({ date, meals: meals.filter((m) => m.date === date).map((m) => ({ slot: m.slot, recipe: key(m), servings: 1 })) })),
  }, null, from, end, today, Object.fromEntries(stock.flatMap((s) => (s.food ? [[s.key, s.food]] : [])))));
}
