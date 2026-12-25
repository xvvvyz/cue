import { planAway } from './away.ts';
import { adaptedOffset, bedtime, needs, SHARE, targets, weightTrend } from './body.ts';
import { trendDays } from './cycle.ts';
import { dayShape, isAtWork, trainingWeek } from './day.ts';
import { get, set, tasksBetween, weighIns, type Lot } from './db.ts';
import { describeKitchen, describePerson } from './describe.ts';
import { addMacros, dished, eatFrom, feeds, isFrozen, keepsFor, lotsOf, macrosOf, recipeOfPortion } from './kitchen.ts';
import { now, today as dayNow } from './now.ts';
import { askForPlan, merge, SLOTS, stockBy, type Answer, type Problems } from './plan.ts';
import { tell } from './progress.ts';
import { fedFor, raceOn } from './races.ts';
import { bool, FOOD, INGREDIENT, list, maybe, num, obj, pick, PLACE, str } from './schema.ts';
import { addDays, clock, daysBetween, isHoliday, range, weekday, WEEKDAYS } from './time.ts';
import { isAway, isHomeLate, personOn, tripOn, trips } from './trips.ts';
import type { Food, Limits, Macros, PlannedMeal, Profile, Recipe, Slot } from './types.ts';

// A week of food at home, from one shop.

const PLAN = obj({
  store: obj({ name: str, address: str, why: { ...str, description: 'Why this store, in under 12 words.' } }),
  market: {
    ...obj({
      name: str, address: str,
      when: { ...str, description: 'The day and the hours: "Saturday, 9 AM to 1 PM". A day that is still to come in these dates.' },
    }),
    type: ['object', 'null'], description: 'A farmers market near them that is open on these dates. Null if you could not confirm one.',
  },
  weeknight: { ...num, description: 'Minutes they have for all cooking on a day they work, dinner included. 20 if they did not say, 0 if they said none. For someone without work days: on a weekday, and if they did not say, 75.' },
  dayOff: { ...num, description: 'The same for a day off. If they gave one number for every day, that one; if they did not say, 75.' },
  foods: list(obj({
    ...FOOD.properties,
    price: { ...num, description: 'Dollars for one pack at that store: looked up, or else your best estimate. The total is made from it, so never 0 for something that costs money.' },
    location: { ...PLACE, description: 'Where it goes after the shop. fridge also for jars and bottles that have to be in there once opened, such as salsa and mayonnaise. freezer for frozen food, and for fresh meat and fish that is not all eaten or cooked within its shelf life.' },
    shelfLifeDays: { ...num, description: 'Days it keeps from the shop on, unopened, in that place. 1 or 2 for fresh meat and fish in the fridge.' },
    openDays: { ...maybe(num), description: 'Days it keeps in the fridge once open, for what then goes off: a can, a carton of broth or a pouch of cooked rice 4, a jar of pesto 7, an avocado 2. Null for dry goods, spices, oil and what keeps for weeks.' },
    thaw: { ...bool, description: 'True for raw meat and fish with the location "freezer". False for what is cooked from frozen, such as vegetables and shrimp, and for anything not in the freezer.' },
    season: { ...bool, description: 'True for produce, fish and the like that is in season near them on these dates. False for anything else.' },
  })),
  recipes: list(obj({
    id: { ...str, description: 'kebab-case' },
    name: { ...str, description: 'At most four words. No adjectives that sell.' },
    minutes: { ...num, description: 'From an empty counter to food on the plate, for someone who is no fast cook: heating the oven, chopping, cooking and waiting. Four portions from raw take 40 at least.' },
    batch: { ...bool, description: 'True when a cooking session makes it ahead and it is eaten from the fridge or freezer.' },
    ingredients: list(INGREDIENT),
    steps: { ...list(str), description: 'How to cook it. Every food that a step or serve names is an ingredient. What is eaten raw is cut before raw meat. Short imperative sentences with heat levels, times and doneness temperatures. Name ingredients without amounts, which are listed beside the steps and scaled. For a batch recipe, the steps of the cooking session, through to portioning; how to keep it is only said in storage.' },
    serve: { ...str, description: 'Batch only: how to serve one portion, one sentence. Otherwise empty.' },
    storage: { ...str, description: 'Batch only: the container, how soon it goes in the fridge or freezer, and how many days it keeps. Otherwise empty.' },
  })),
  days: list(obj({ date: str, meals: list(obj({ slot: pick(...SLOTS), recipe: str, servings: num, others: { ...num, description: 'Portions of it for other people they said they cook for. The app counts them when it buys and cooks, and a cooking session has to make them too. Usually 0.' } })) })),
  prep: {
    ...list(obj({
      date: str,
      title: { ...str, description: 'At most five words: "Cook chicken and rice".' },
      minutes: { ...num, description: 'All of it. For a cooking session no less than its recipe takes.' },
      recipe: { ...maybe(str), description: 'The batch recipe this makes, or null for a chore such as soaking beans.' },
      servings: { ...num, description: 'Portions made. 0 for a chore.' },
      steps: { ...list(str), description: 'For a chore only, with how much of each food it is about. Empty for a cooking session, which shows the steps of its recipe.' },
    })),
    description: 'Cooking sessions, and the rare chore. Every batch recipe needs one before its first meal.',
  },
  extras: { ...list(str), description: 'Keys of foods that no recipe uses and that still have to be in the house, such as glucose tablets for someone on insulin. The app puts them on the list when there are none. Usually empty.' },
});

/** Minutes there are in the morning for making food to take along. */
const PACKING = 12;

const SYSTEM = `You plan food for one person who wants excellent results for almost no effort. They will buy exactly what you list and eat exactly what you plan, without logging anything, so be precise.

How to plan
- What they like and ask for comes first, then simplicity: few ingredients, well seasoned, used across several meals and used up, from one shop. The same breakfast and snack every day is good, and so are two or three lunches and dinners on repeat. Give them variety only if they ask for it. But never the same dish twice in one day.
- Lunches come from cooking ahead: at most two sessions, on days off, the shopping day after the shop included. What has to be cooked ahead on a day they work is that evening's dinner too. A dinner that comes back the next day is cooked once, for both.
- Whole foods: vegetables or fruit at every meal, 30 g of fiber and enough calcium a day, oily fish low in mercury twice a week, little processed meat, protein spread evenly.
- More carbohydrate around hard training, with the daily calories the same. A snack an hour before it is easy to digest. A breakfast less than two hours before a run is small and plain, and the snack right after a long morning run is that day's big one.
- For a run of 90 minutes or more they carry 30 to 60 g of carbohydrate an hour: buy it, and say so in a step of the last meal before the run, which is the evening before when they run before breakfast.
- The evening before a race and its morning: food they know, plenty of carbohydrate, little fiber and fat.
- Eat what spoils first. Fresh fish and berries belong in the first three days; avocados are bought ripe for the first two and firm for later, and ripen on the counter. The app tells them what to freeze and thaw, so that is never a chore. Cooked food and opened cans keep four days in the fridge. Portions for later than that go in the freezer: the storage says how many.
- Use up the kitchen first, starting with what expires first. Where it falls a little short, use less instead of buying another pack. Cooked portions there are meals: put their key, "portion:" and all, as the recipe.
- Produce that is in season near their ZIP code on these dates; for the rest frozen is better than flown in.
- Meals are eaten at the times given. One at work is a batch recipe, or put together in ${PACKING} minutes that morning, and needs no more than a microwave there. What soaks or chills for hours is a batch recipe, made the evening before.
- Hours they rule out, such as a Sabbath, have no cooking, chores or shopping: that is done before, on Thursday for one that starts on Friday evening.
- Allergies and dislikes are absolute. For an allergy or coeliac disease that includes warnings of traces and shared equipment: look up what the maker says of everything processed, and if you cannot tell, take another food.

Products and store
- Choose one store: the one they name, or the best fit near them for price and quality. Say which location if you can tell. Foods are what it sells, never an order at a restaurant.
- Use web search to check that the main products exist at that store, and their size, price and nutrition label. Store brands are good. Do not search for more than a dozen things, allergies aside; common produce and staples you know.
- Look for one farmers market near them, open on the shopping day or soon after, with its hours for this year from its own page or the town's. If you cannot confirm them, market is null. Everything you list has to be at the store too.
- per100 comes from the label or USDA data for the food as it is sold. packGrams is the edible weight.
- Salt, pepper, oil and spices are foods like any other. List them unless the kitchen has them.

Every date gets breakfast, lunch, snack and dinner. The servings of a meal can be any number that makes the day's totals come out, but prefer 1 and set the grams in the recipe right. Check your sums: for each day add up grams × per100 / 100 before answering.`;

/** The days a new plan covers: up to and including the next shopping day at least three days on, or the one after for whoever shops every other week. */
export function period(p: Profile, first: string) {
  let end = first;
  for (let i = 0; i < 6 && weekday(end) !== p.shopDay; i++) end = addDays(end, 1);
  if (daysBetween(first, end) < 2) end = addDays(end, 7);
  if (p.shopsRarely && daysBetween(first, end) < 9) end = addDays(end, 7);
  // It ends on the day to shop, and stores are closed on a holiday.
  if (isHoliday(end)) end = addDays(end, daysBetween(first, end) > 2 ? -1 : 1);
  return { start: first, end };
}

type Asked = {
  dates: string[];
  wantOn: (date: string) => Macros;
  shop: string;
  /** Foods there are already, and how much. */
  known?: Record<string, Food>;
  stock?: Map<string, number>;
  /** What is left to eat on the shopping day, when nothing is planned for it yet, and which of it comes after the shop. */
  first?: Slot[];
  after?: Slot[];
  /** Not a day off, for how long they cook. Someone without a job has weekdays too. */
  isBusy?: (date: string) => boolean;
  /** What is eaten at work that day, away from the kitchen. */
  packed?: (date: string) => Slot[];
  limits?: Limits;
  /** Cooked already, by their key in the kitchen. */
  portions?: Map<string, { recipe: Recipe; lots: Lot[] }>;
};
type HomeAnswer = Answer & { /** Minutes for cooking on a day they work, and on a day off. */ weeknight: number; dayOff: number };

export function problems(a: HomeAnswer, { dates, wantOn, shop, known = {}, stock = new Map(), first = [], after = ['dinner'], isBusy = () => false, packed = () => [], portions = new Map(), limits }: Asked): Problems {
  // Totals a little off can be lived with, and so can a long evening. A meal that cannot be made cannot.
  const out: string[] = [], minor: string[] = [];
  const foods = { ...known, ...Object.fromEntries(a.foods.map((f) => [f.key, f])) };
  const recipes = new Map([...a.recipes.map((r) => [r.id, r] as const), ...[...portions].map(([key, { recipe }]) => [key, { ...recipe, id: key }] as const)]);
  for (const f of a.foods) {
    if (!(f.price! > 0) && !/water|agua/i.test(f.name)) minor.push(`${f.key} has no price. Give your best estimate for one pack.`);
    if (!(f.packGrams > 0)) out.push(`${f.key}: packGrams must be above 0.`);
    const { kcal, protein, carbs, fat } = f.per100;
    const energy = protein * 4 + carbs * 4 + fat * 9;
    if (kcal > 40 && (energy < kcal * 0.6 || energy > kcal * 1.45)) out.push(`${f.key}: ${kcal} kcal per 100 g does not match its macros (${Math.round(energy)} kcal).`);
  }
  for (const r of a.recipes) for (const i of r.ingredients) if (!foods[i.food]) out.push(`Recipe ${r.id} uses "${i.food}", which is not in foods.`);
  const made = new Map<string, { date: string; servings: number }[]>();
  for (const x of a.prep) {
    if (x.date < shop || x.date > dates.at(-1)!) out.push(`Prep "${x.title}" is on ${x.date}, outside the period.`);
    if (!x.recipe) continue;
    if (!recipes.get(x.recipe)?.batch) out.push(`Prep "${x.title}" makes "${x.recipe}", which is not a batch recipe.`);
    const { minutes } = recipes.get(x.recipe) ?? { minutes: 0 };
    if (x.minutes < minutes * 0.9) minor.push(`Prep "${x.title}" is given ${x.minutes} minutes, but its recipe takes ${minutes}. One of them is wrong.`);
    made.set(x.recipe, [...(made.get(x.recipe) ?? []), { date: x.date, servings: x.servings }]);
  }
  const mealsOn = (date: string) => a.days.find((d) => d.date === date)?.meals ?? [];
  // Portions, in the order they are eaten.
  const eaten = new Map<string, number>();
  const there = new Map([...portions].map(([key, { lots }]) => [key, lots.map((l) => ({ ...l }))]));
  const eat = (date: string, m: PlannedMeal, r: Recipe) => {
    const lots = there.get(r.id);
    if (lots) {
      const { had } = eatFrom(lots, dished(m), date);
      if (had + 0.01 < dished(m)) out.push(`${date} ${m.slot} takes ${dished(m)} of ${r.id}, but only ${had.toFixed(1)} are left and still good then.`);
      return;
    }
    const total = (eaten.get(r.id) ?? 0) + dished(m);
    eaten.set(r.id, total);
    const ready = (made.get(r.id) ?? []).filter((c) => feeds({ day: c.date }, date, m.slot)).reduce((s, c) => s + c.servings, 0);
    if (ready + 0.01 < total) out.push(`${date} ${m.slot} eats portion ${total} of ${r.id}, but only ${ready} are cooked before then.`);
    let sum = 0;
    const from = (made.get(r.id) ?? []).find((c) => (sum += c.servings) + 0.01 >= total), keeps = keepsFor(r.storage);
    if (from && !isFrozen(r.storage) && date > addDays(from.date, keeps)) minor.push(`${date} ${m.slot} eats ${r.id} from ${from.date}, but it keeps ${keeps} days in the fridge. Cook it later, eat it sooner, or freeze that portion and say so in its storage.`);
  };
  // Before the first shop there is only what the kitchen has.
  const left = new Map(stock);
  for (const m of first.length ? mealsOn(shop) : []) {
    const r = recipes.get(m.recipe);
    if (!first.includes(m.slot)) out.push(`${shop} ${m.slot} is already past.`);
    else if (mealsOn(shop).find((x) => x.slot === m.slot) !== m) out.push(`${shop} has more than one ${m.slot}. Make it one recipe, or leave one out.`);
    else if (!r) out.push(`${shop} ${m.slot}: no recipe "${m.recipe}".`);
    else if (r.batch) eat(shop, m, r);
    else if (!after.includes(m.slot)) for (const i of r.ingredients) {
      const has = (left.get(i.food) ?? 0) - i.grams * dished(m);
      if (has < -1) out.push(`${shop} ${m.slot} needs more ${i.food} than the kitchen has before the shop. Use less, something else, or leave the meal out.`);
      left.set(i.food, has);
    }
  }
  for (const date of dates) {
    const meals = mealsOn(date);
    for (const slot of SLOTS) if (meals.filter((m) => m.slot === slot).length !== 1) out.push(`${date} needs exactly one ${slot}.`);
    const parts: Macros[] = [];
    for (const m of meals) {
      const r = recipes.get(m.recipe);
      if (!r) { out.push(`${date} ${m.slot}: no recipe "${m.recipe}".`); continue; }
      parts.push(macrosOf({ foods }, r.ingredients, m.servings));
      if (!r.batch && r.minutes > PACKING && packed(date).includes(m.slot)) minor.push(`${date} ${m.slot} is eaten at work, and ${r.id} takes ${r.minutes} minutes that morning. Cook it ahead as a batch recipe, or have something put together in ${PACKING}.`);
      if (r.batch) eat(date, m, r);
    }
    const sum = addMacros(parts);
    const want = wantOn(date);
    if (Math.abs(sum.kcal - want.kcal) > want.kcal * 0.06) minor.push(`${date} adds up to ${sum.kcal} kcal (${sum.protein} P, ${sum.carbs} C, ${sum.fat} F). It should be ${want.kcal}.`);
    else if (sum.protein < want.protein * 0.92) minor.push(`${date} has ${sum.protein} g protein. It should be ${want.protein}.`);
    if (limits?.maxProtein && sum.protein > limits.maxProtein * 1.08) minor.push(`${date} has ${sum.protein} g protein. More than ${limits.maxProtein} harms them.`);
    if (limits?.maxCarbs && sum.carbs > limits.maxCarbs * 1.1) minor.push(`${date} has ${sum.carbs} g carbohydrate. ${limits.maxCarbs} is the most they eat.`);
  }
  if (limits?.eatFirst && ![...(a.extras ?? []), ...stock.keys()].some((key) => /gluc|dextro|juice|jugo/i.test(`${key} ${foods[key]?.name}`))) minor.push('They need fast sugar in the house. Put glucose tablets or juice in foods, and its key in extras.');
  for (const key of a.extras ?? []) if (!foods[key]) out.push(`extras has "${key}", which is not in foods.`);
  // Past its days in the fridge the app would have them buy it again.
  const late = new Map<string, string>();
  // So would what is left of a pack, some days after it was opened.
  const opened = new Map<string, { day: string; left: number }>(), stale = new Map<string, string>();
  const use = (date: string, r: Recipe | undefined, servings: number) => {
    for (const { food, grams } of r?.ingredients ?? []) {
      const f = foods[food];
      if (f?.location === 'fridge' && date > addDays(shop, f.shelfLifeDays)) late.set(food, date);
      if (!f?.openDays || f.location === 'freezer' || !(f.packGrams > 0)) continue;
      const { day, left } = opened.get(food) ?? { day: date, left: 0 };
      const need = grams * servings, more = need - left;
      if (left > 5 && date > addDays(day, f.openDays)) stale.set(food, `${food} is opened on ${day} and keeps ${f.openDays} days once open, but ${date} uses what is left. Use it up sooner, or use something else that day.`);
      opened.set(food, more > 1 ? { day: date, left: Math.ceil(more / f.packGrams) * f.packGrams - more } : { day, left: -more });
    }
  };
  for (const date of dates[0] === shop ? dates : [shop, ...dates]) {
    for (const x of a.prep) if (x.date === date && x.recipe) use(date, recipes.get(x.recipe), x.servings);
    for (const m of mealsOn(date)) { const r = recipes.get(m.recipe); if (!r?.batch) use(date, r, dished(m)); }
  }
  minor.push(...stale.values());
  for (const [key, date] of late) minor.push(`${key} keeps ${foods[key]!.shelfLifeDays} days in the fridge after ${shop}, but ${date} needs it. Use it sooner, use something else, or if it freezes well give it the location "freezer".`);
  for (const date of [...(first.length ? [shop] : []), ...dates]) {
    const dinner = recipes.get(mealsOn(date).find((m) => m.slot === 'dinner')?.recipe ?? '');
    const ahead = a.prep.filter((x) => x.date === date && x.recipe).reduce((s, x) => s + x.minutes, 0);
    const minutes = ahead + (dinner && !dinner.batch ? dinner.minutes : 0);
    const has = isBusy(date) ? a.weeknight : a.dayOff;
    if (minutes > Math.max(5, has * 1.2)) minor.push(`${date} is a ${isBusy(date) ? 'weekday' : 'day off'} and has ${minutes} minutes of cooking, dinner included. They have ${has}. Cook ahead on another day off, make what is cooked ahead that evening's dinner too, or cook something quicker.`);
  }
  return { fatal: out, minor };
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
    // Today too when it is the same trip, not the one they just came home from.
    const from = planned ? next : tripOn(today)?.id === tripOn(shop)!.id ? today : shop;
    return planAway(tripOn(from)!, from);
  }
  const trip = tripOn(next);
  return trip ? planAway(trip, next) : planFood(isHomeLate(shop) ? next : shop, reason);
}

/** Plans a week at home. Its first full day of meals is the day after the shop. */
async function planFood(shop: string, reason = '') {
  const p = get('profile')!;
  const { day: today, minute } = now();
  const old = get('plan');

  const span = trendDays(today);
  const trend = weightTrend(weighIns(addDays(today, -span)), today, span);
  if (trend !== null && (get('adaptedAt') ?? '') <= addDays(today, -6)) {
    p.kcalOffset = adaptedOffset({ ...p, goal: fedFor(p.goal, today) }, trend, today);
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
  const stock = stockBy(start);
  const portions = new Map(stock.flatMap((s) => {
    const recipe = old?.recipes[recipeOfPortion(s.key) ?? ''];
    return recipe ? [[s.key, { recipe, lots: lotsOf(s) }]] : [];
  }));
  const known: Record<string, Food> = Object.fromEntries([
    ...[...portions.values()].flatMap(({ recipe }) => recipe.ingredients.flatMap((i) => (old?.foods[i.food] ? [[i.food, old.foods[i.food]!]] : []))),
    ...stock.flatMap((s) => (s.food ? [[s.key, s.food]] : [])),
  ]);
  const recent = old ? [...new Set(Object.values(old.recipes).map((r) => r.name))].slice(0, 12) : [];

  // As long as it takes where that has been worked out, else an hour.
  const took = (d: string) => tasksBetween(d, d).filter((t) => t.kind === 'lift' || t.kind === 'run').reduce((s, t) => s + t.minutes, 0);
  const trains = (d: string) => took(d) || took(addDays(d, -7)) || 60;
  const shapeOf = (d: string) => dayShape(personOn(p, d), d, week.get(d), trains(d), bedtime(personOn(p, addDays(d, 1))));
  // With no plan behind it, the shopping day, or what is left of it, is fed from the kitchen as it is.
  const from = shop === today ? minute : 0;
  const first = old?.days[shop]?.length ? [] : SLOTS.filter((s) => shapeOf(shop)[s] + 60 > from);
  // Home from the shop, with everything put away.
  const home = Math.max(shapeOf(shop).shop, from + 15) + 60;
  const after = first.filter((s) => s === 'dinner' || shapeOf(shop)[s] + 30 >= home);
  const part = first.reduce((s, slot) => s + SHARE[slot], 0);
  const isBusy = (d: string) => (p.work ? !!personOn(p, d).work : ![0, 6].includes(weekday(d)));
  const packed = (d: string) => SLOTS.filter((s) => isAtWork(personOn(p, d), shapeOf(d), s));
  const lines = [shop, ...dates].map((d) => {
    const s = week.get(d);
    const shape = shapeOf(d);
    const race = s?.run === 'race' ? raceOn(d) : null;
    const training = race ? `RACE, ${race.name}` : [s?.lift && 'lifting', s?.run && `${s.run === 'quality' ? 'hard' : s.run} run`].filter(Boolean).join(' and ') || 'rest';
    const { work } = personOn(p, d);
    const free = work ? `works ${clock(work.start)} to ${clock(work.end)}` : isBusy(d) ? 'weekday' : 'day off';
    return `- ${d} ${WEEKDAYS[weekday(d)]}: ${training}${race ? ` at ${clock(race.start)}` : shape.train !== null ? ` at ${clock(shape.train)} for ${trains(d)} min` : ''}; ${free}${d === shop ? '' : `; eats at ${SLOTS.map((x) => clock(shape[x])).join(', ')}${packed(d).length ? `, ${packed(d).join(' and ')} at work` : ''}`}${d !== shop ? '' : first.length ? `; SHOPPING DAY: plan only ${first.join(', ')}, see below` : '; SHOPPING DAY, no meals to plan'}`;
  });

  const shopped = tasksBetween(addDays(shop, -2), shop).findLast((t) => t.kind === 'shop' && t.status === 'done' && t.minutes > 15);
  const prompt = `${describePerson(p, today)}

Targets for every day: ${want.kcal} kcal, ${want.protein} g protein, ${want.carbs} g carbohydrate, ${want.fat} g fat.${more.length ? ` On ${more.join(', ')}, ${wantOn(more[0]!).kcal} kcal and ${wantOn(more[0]!).carbs} g carbohydrate instead: a bigger snack or side, not other recipes.` : ''} Calories within 4%, protein ${p.limits?.maxProtein ? 'just under' : 'at or above'}.${needs(p, today, old).map((x) => `\n${x}`).join('')}

Plan these dates:
${lines.join('\n')}
${first.length ? `\nThe shopping day has no plan yet, so feed them from what is in the kitchen now: ${first.join(', ')}, about ${Math.round(want.kcal * part)} kcal and ${Math.round(want.protein * part)} g protein together. ${after.length < first.length ? `What they eat before the shop (${first.filter((s) => !after.includes(s)).join(', ')}) can only use the kitchen. ` : ''}After the shop (${after.join(', ')}) the groceries can be used too. Make dinner quick, or a batch recipe cooked that evening. Simple is right: eggs on toast is a meal. Leave out a meal the kitchen cannot make.\n` : ''}
In the kitchen now:
${describeKitchen(today, stock)}
${shopped ? `They did their big shop on ${shopped.day}. Plan from what is there, and list only what they cannot do without.\n` : ''}${recent.length ? `\nLast period they ate: ${recent.join(', ')}. Keep what still fits, unless they want more variety.` : ''}${reason ? `\nWhy you are planning now: ${reason}` : ''}${trip ? `\nThey are away from ${trip.leave} until ${trip.back}. Leave nothing behind that spoils: finish the fresh food before then, use what is in the kitchen first, and buy little.` : ''}`;

  const value = await askForPlan<HomeAnswer>({
    name: 'plan', system: SYSTEM, prompt, schema: PLAN, timeoutMs: 15 * 60_000,
    check: (a) => problems(a, { dates, wantOn, shop, known, stock: new Map(stock.map((s) => [s.key, s.amount])), first, after, portions, limits: p.limits, isBusy, packed }),
  });
  // What is planned already may have changed in the meantime: a session put off, a meal swapped.
  set('plan', merge(get('plan'), value, shop, first.length ? shop : start, end, today, known));
}
