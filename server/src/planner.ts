import { planAway } from './away.ts';
import { adaptedOffset, bedtime, targets, weightTrend } from './body.ts';
import { trendDays } from './cycle.ts';
import { dayShape, trainingWeek } from './day.ts';
import { get, pantry, set, weighIns } from './db.ts';
import { describeKitchen, describeNeeds, describePerson } from './describe.ts';
import { addMacros, macrosOf } from './kitchen.ts';
import { now, today as dayNow } from './now.ts';
import { askForPlan, merge, SLOTS, type Answer } from './plan.ts';
import { tell } from './progress.ts';
import { fedFor, raceOn } from './races.ts';
import { bool, FOOD, INGREDIENT, list, maybe, num, obj, pick, str } from './schema.ts';
import { addDays, clock, daysBetween, range, weekday, WEEKDAYS } from './time.ts';
import { isAway, personOn, tripOn, trips } from './trips.ts';
import type { Food, Macros, Profile, Slot } from './types.ts';

// A week of food at home, from one shop.

const PLAN = obj({
  store: obj({ name: str, address: str, why: { ...str, description: 'Why this store, in under 12 words.' } }),
  market: {
    ...obj({
      name: str, address: str,
      when: { ...str, description: 'The day and the hours: "Saturday, 9 AM to 1 PM".' },
    }),
    type: ['object', 'null'], description: 'A farmers market near them that is open on these dates. Null if you could not confirm one.',
  },
  foods: list(obj({ ...FOOD.properties, season: { ...bool, description: 'True for produce, fish and the like that is in season near them on these dates. False for anything else.' } })),
  recipes: list(obj({
    id: { ...str, description: 'kebab-case' },
    name: { ...str, description: 'At most four words. No adjectives that sell.' },
    minutes: { ...num, description: 'Hands-on plus waiting, when made on the day.' },
    batch: { ...bool, description: 'True when a cooking session makes it ahead and it is eaten from the fridge or freezer.' },
    ingredients: list(INGREDIENT),
    steps: { ...list(str), description: 'How to cook it. Short imperative sentences with heat levels, times and doneness temperatures. Name ingredients without amounts, which are listed beside the steps and scaled. For a batch recipe, the steps of the cooking session, through to portioning and storing.' },
    serve: { ...str, description: 'Batch only: how to serve one portion, one sentence. Otherwise empty.' },
    storage: { ...str, description: 'Batch only: container, fridge or freezer, how long. Otherwise empty.' },
  })),
  days: list(obj({ date: str, meals: list(obj({ slot: pick(...SLOTS), recipe: str, servings: num })) })),
  prep: {
    ...list(obj({
      date: str,
      title: { ...str, description: 'At most five words: "Cook chicken and rice", "Move salmon to fridge".' },
      minutes: num,
      recipe: { ...maybe(str), description: 'The batch recipe this makes, or null for a chore such as thawing.' },
      servings: { ...num, description: 'Portions made. 0 for a chore.' },
      steps: { ...list(str), description: 'For a chore only. Empty for a cooking session, which shows the steps of its recipe.' },
    })),
    description: 'Cooking sessions and thawing. Every batch recipe needs one before its first meal.',
  },
});

const SYSTEM = `You plan food for one person who wants excellent results for almost no effort. They will buy exactly what you list and eat exactly what you plan, without logging anything, so be precise.

How to plan
- Few ingredients, used across several meals and used up. One shop covers the whole period.
- Repetition is good: one or two breakfasts, one or two snacks, two or three lunches and dinners.
- Lunches come from cooking ahead. Weeknight dinners take the minutes given or less, or come from a batch.
- At most two cooking sessions in the period, each under 75 minutes, on the days with the most free time. The first can be on the shopping day, after shopping.
- Whole foods first: vegetables or fruit at every meal, 30 g of fiber a day, oily fish twice a week unless they dislike it, protein spread evenly over the meals.
- More carbohydrate on hard training days, around the session. The daily calories stay the same.
- The evening before a race and its morning: food they know, plenty of carbohydrate, little fiber and fat. Breakfast on race day is small and at least two hours before the start; the meal after it is a big one.
- Eat what spoils first. Fresh fish and berries belong in the first three days; meat for later days goes in the freezer with a thawing chore the evening before it is needed. Cooked food keeps four days in the fridge at most.
- Build the vegetables and fruit around what is in season near their ZIP code on these dates, local where the store has it. For the rest frozen is better than flown in. What they like comes first.
- Use what is in the kitchen before buying more, starting with what expires first.
- Allergies and dislikes are absolute.

Products and store
- Choose one store: the one they name, or the best fit near them for price and quality. Say which location if you can tell.
- Use web search to check that the main products exist at that store, and their size, price and nutrition label. Store brands are good. Do not search for more than a dozen things; common produce and staples you know.
- Look for one farmers market near their ZIP code, with a search or two on top of those. It has to be open in this part of the year, on the shopping day if there is one, or else as few days from it as possible. Take the day and the hours from its own page or the town’s, this year’s. If you cannot confirm them, market is null. It is an extra: everything you list has to be at the store too.
- per100 comes from the label or USDA data for the food as it is sold. packGrams is the edible weight.
- Salt, pepper, oil and spices are foods like any other. List them unless the kitchen has them.

Every date gets breakfast, lunch, snack and dinner. The servings of a meal can be any number that makes the day's totals come out, but prefer 1 and set the grams in the recipe right. Check your sums: for each day add up grams × per100 / 100 before answering.`;

/** The days a new plan covers: up to and including the next shopping day at least three days on. */
export function period(p: Profile, first: string) {
  let end = first;
  while (weekday(end) !== p.shopDay) end = addDays(end, 1);
  if (daysBetween(first, end) < 2) end = addDays(end, 7);
  return { start: first, end };
}

/** What is wrong with an answer, in words Claude can act on. */
export function problems(a: Answer, dates: string[], wantOn: (date: string) => Macros, known: Record<string, Food>, shopDay: string, first: Slot[] = [], stock = new Map<string, number>()) {
  const out: string[] = [];
  const foods = { ...known, ...Object.fromEntries(a.foods.map((f) => [f.key, f])) };
  const recipes = new Map(a.recipes.map((r) => [r.id, r]));
  for (const f of a.foods) {
    if (!(f.packGrams > 0)) out.push(`${f.key}: packGrams must be above 0.`);
    const { kcal, protein, carbs, fat } = f.per100;
    const energy = protein * 4 + carbs * 4 + fat * 9;
    if (kcal > 40 && (energy < kcal * 0.6 || energy > kcal * 1.45)) out.push(`${f.key}: ${kcal} kcal per 100 g does not match its macros (${Math.round(energy)} kcal).`);
  }
  for (const r of a.recipes) for (const i of r.ingredients) if (!foods[i.food]) out.push(`Recipe ${r.id} uses "${i.food}", which is not in foods.`);
  const made = new Map<string, { date: string; servings: number }[]>();
  for (const x of a.prep) {
    if (x.date < shopDay || x.date > dates.at(-1)!) out.push(`Prep "${x.title}" is on ${x.date}, outside the period.`);
    if (!x.recipe) continue;
    if (!recipes.get(x.recipe)?.batch) out.push(`Prep "${x.title}" makes "${x.recipe}", which is not a batch recipe.`);
    made.set(x.recipe, [...(made.get(x.recipe) ?? []), { date: x.date, servings: x.servings }]);
  }
  // Before the first shop there is only what the kitchen has.
  const left = new Map(stock);
  for (const m of first.length ? (a.days.find((d) => d.date === shopDay)?.meals ?? []) : []) {
    const r = recipes.get(m.recipe);
    if (!first.includes(m.slot)) out.push(`${shopDay} ${m.slot} is already past.`);
    else if (!r) out.push(`${shopDay} ${m.slot}: no recipe "${m.recipe}".`);
    else if (r.batch) out.push(`${shopDay} ${m.slot} cannot be a batch recipe, nothing is cooked yet.`);
    else if (m.slot !== 'dinner') for (const i of r.ingredients) {
      const has = (left.get(i.food) ?? 0) - i.grams * m.servings;
      if (has < -1) out.push(`${shopDay} ${m.slot} needs more ${i.food} than the kitchen has before the shop. Use less, something else, or leave the meal out.`);
      left.set(i.food, has);
    }
  }
  const eaten = new Map<string, number>();
  for (const date of dates) {
    const meals = a.days.find((d) => d.date === date)?.meals ?? [];
    for (const slot of SLOTS) if (meals.filter((m) => m.slot === slot).length !== 1) out.push(`${date} needs exactly one ${slot}.`);
    const parts: Macros[] = [];
    for (const m of meals) {
      const r = recipes.get(m.recipe);
      if (!r) { out.push(`${date} ${m.slot}: no recipe "${m.recipe}".`); continue; }
      parts.push(macrosOf({ foods }, r.ingredients, m.servings));
      if (r.batch) {
        const total = (eaten.get(r.id) ?? 0) + m.servings;
        eaten.set(r.id, total);
        const ready = (made.get(r.id) ?? []).filter((c) => c.date < date || (c.date === date && m.slot === 'dinner')).reduce((s, c) => s + c.servings, 0);
        if (ready + 0.01 < total) out.push(`${date} ${m.slot} eats portion ${total} of ${r.id}, but only ${ready} are cooked before then.`);
      }
    }
    const sum = addMacros(parts);
    const want = wantOn(date);
    if (Math.abs(sum.kcal - want.kcal) > want.kcal * 0.06) out.push(`${date} adds up to ${sum.kcal} kcal (${sum.protein} P, ${sum.carbs} C, ${sum.fat} F). It should be ${want.kcal}.`);
    else if (sum.protein < want.protein * 0.92) out.push(`${date} has ${sum.protein} g protein. It should be ${want.protein}.`);
  }
  return out;
}

/**
 * Plans what comes after what is planned: a trip if the next day is on one, else a week
 * at home from the next shopping trip. `shop` is the day to shop on.
 */
export async function planAhead(shop: string, reason = '') {
  tell('search');
  const today = dayNow();
  const next = addDays(shop, 1);
  if (isAway(shop)) {
    const old = get('plan');
    const planned = !reason && old?.days[shop]?.some((m) => old.recipes[m.recipe]?.out);
    const from = planned ? next : tripOn(today) ? today : shop;
    return planAway(tripOn(from)!, from);
  }
  const trip = tripOn(next);
  return trip ? planAway(trip, next) : planFood(shop, reason);
}

/** Plans a week at home. Its first full day of meals is the day after the shop. */
async function planFood(shop: string, reason = '') {
  const p = get('profile')!;
  const { day: today, minute } = now();
  const old = get('plan');

  const span = trendDays(today);
  const trend = weightTrend(weighIns(addDays(today, -span)), today, span);
  if (trend !== null && (get('adaptedAt') ?? '') <= addDays(today, -6)) {
    p.kcalOffset = adaptedOffset({ ...p, goal: fedFor(p.goal, today) }, trend);
    set('profile', p);
    set('adaptedAt', today);
  }

  const { start, end: last } = period(p, addDays(shop, 1));
  p.goal = fedFor(p.goal, start);
  // A trip ends it early.
  const trip = trips().find((t) => t.leave > start && t.leave <= addDays(last, 1));
  const end = trip ? addDays(trip.leave, -1) : last;
  const dates = range(start, end);
  const wantOn = (d: string) => targets(p, d);
  // All alike, but for the days on which a cycle takes more.
  const want = dates.map(wantOn).reduce((a, b) => (b.kcal < a.kcal ? b : a));
  const more = dates.filter((d) => wantOn(d).kcal > want.kcal);
  const week = trainingWeek(p, today, daysBetween(today, end) + 1);
  const known: Record<string, Food> = Object.fromEntries(pantry().flatMap((s) => (s.food ? [[s.key, s.food]] : [])));
  const recent = old ? [...new Set(Object.values(old.recipes).map((r) => r.name))].slice(0, 12) : [];

  const shapeOf = (d: string) => dayShape(personOn(p, d), d, week.get(d), 60, bedtime(personOn(p, addDays(d, 1))));
  // With no plan behind it, the rest of today is fed from the kitchen as it is.
  const first = shop === today && !old?.days[today]?.length ? SLOTS.filter((s) => shapeOf(today)[s] + 60 > minute) : [];
  const share = { breakfast: 0.25, lunch: 0.3, snack: 0.15, dinner: 0.3 };
  const part = first.reduce((s, slot) => s + share[slot], 0);
  const lines = [shop, ...dates].map((d) => {
    const s = week.get(d);
    const shape = shapeOf(d);
    const race = s?.run === 'race' ? raceOn(d) : null;
    const training = race ? `RACE, ${race.name}` : [s?.lift && 'lifting', s?.run && `${s.run === 'quality' ? 'hard' : s.run} run`].filter(Boolean).join(' and ') || 'rest';
    const free = p.work?.days.includes(weekday(d)) ? `works ${clock(p.work.start)} to ${clock(p.work.end)}` : 'day off';
    return `- ${d} ${WEEKDAYS[weekday(d)]}: ${training}${race ? ` at ${clock(race.start)}` : shape.train !== null ? ` at ${clock(shape.train)}` : ''}; ${free}${d !== shop ? '' : first.length ? `; SHOPPING DAY, and today: plan only ${first.join(', ')}, see below` : '; SHOPPING DAY, no meals to plan'}`;
  });

  const prompt = `${describePerson(p, today)}

Targets for every day: ${want.kcal} kcal, ${want.protein} g protein, ${want.carbs} g carbohydrate, ${want.fat} g fat.${more.length ? ` On ${more.length === dates.length ? 'all of them' : more.join(', ')}, ${wantOn(more[0]!).kcal} kcal and ${wantOn(more[0]!).carbs} g carbohydrate instead: a bigger snack or side, not other recipes.` : ''} Calories within 4%, protein at or above.${describeNeeds(p, today)}

Plan these dates:
${lines.join('\n')}
${first.length ? `\nToday has no plan yet, so feed them from what is in the kitchen now: ${first.join(', ')}, about ${Math.round(want.kcal * part)} kcal and ${Math.round(want.protein * part)} g protein together. ${first.length > 1 ? 'Everything but dinner is eaten before the shop and can only use the kitchen. ' : ''}Dinner comes after the shop and can use the groceries too; make it quick. Simple is right: eggs on toast is a meal. Leave out a meal the kitchen cannot make.\n` : ''}
In the kitchen now:
${describeKitchen(today)}
${recent.length ? `\nLast period they ate: ${recent.join(', ')}. Keep about half, change the rest.` : ''}${reason ? `\nWhy you are planning now: ${reason}` : ''}${trip ? `\nThey are away from ${trip.leave} until ${trip.back}. Leave nothing behind that spoils: finish the fresh food before then, use what is in the kitchen first, and buy little.` : ''}`;

  const value = await askForPlan<Answer>({
    name: 'plan', system: SYSTEM, prompt, schema: PLAN, timeoutMs: 15 * 60_000,
    // Totals a little off are livable. A meal that cannot be made is not.
    check: (a) => problems(a, dates, wantOn, known, shop, first, new Map(pantry().map((s) => [s.key, s.amount]))), isLivable: (problem) => /adds up|protein/.test(problem),
  });
  set('plan', merge(old, value, shop, first.length ? shop : start, end, today, known));
}
