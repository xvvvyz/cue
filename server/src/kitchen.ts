import type { Detail, Food, Ingredient, Macros, Plan, PlannedMeal, Prep, Profile, Recipe, ShopDetail, ShopItem, Slot } from './types.ts';
import { get, pantry, putStock, set, type Lot, type Stock } from './db.ts';
import { today as dayNow } from './now.ts';
import { addDays } from './time.ts';
import { words } from './words.ts';

// Everything about food that is arithmetic. Claude picks foods and recipes;
// the sums are done here.

const PORTION = 'portion:';
export const portionKey = (recipe: string) => PORTION + recipe;
/** The recipe a cooked portion is of, or null for plain food. */
export const recipeOfPortion = (key: string) => (key.startsWith(PORTION) ? key.slice(PORTION.length) : null);

export function macrosOf(plan: Pick<Plan, 'foods'>, ingredients: Ingredient[], servings = 1): Macros {
  const sum = { kcal: 0, protein: 0, carbs: 0, fat: 0 };
  for (const i of ingredients) {
    const f = plan.foods[i.food]?.per100;
    if (!f) continue;
    for (const k of Object.keys(sum) as (keyof Macros)[]) sum[k] += (f[k] * i.grams * servings) / 100;
  }
  return { kcal: Math.round(sum.kcal), protein: Math.round(sum.protein), carbs: Math.round(sum.carbs), fat: Math.round(sum.fat) };
}

export function addMacros(list: Macros[]): Macros {
  return list.reduce((a, b) => ({ kcal: a.kcal + b.kcal, protein: a.protein + b.protein, carbs: a.carbs + b.carbs, fat: a.fat + b.fat }), { kcal: 0, protein: 0, carbs: 0, fat: 0 });
}

const FRACTIONS: [number, string][] = [[0, ''], [0.25, '¼'], [1 / 3, '⅓'], [0.5, '½'], [2 / 3, '⅔'], [0.75, '¾'], [1, '']];

/** 1.5 as "1½". */
export function fraction(n: number) {
  const whole = Math.floor(n + 1e-9);
  if (n >= 10) return String(Math.round(n));
  const [value, sign] = FRACTIONS.reduce((best, f) => (Math.abs(f[0] - (n - whole)) < Math.abs(best[0] - (n - whole)) ? f : best));
  const w = whole + (value === 1 ? 1 : 0);
  return `${w || !sign ? w : ''}${sign}`;
}

export function amount(i: Ingredient, servings: number) {
  const grams = i.grams * servings;
  const g = `${grams >= 50 ? Math.round(grams / 5) * 5 : Math.round(grams)} g`;
  if (!i.unit || !i.qty || ['g', 'gram', 'grams'].includes(i.unit)) return g;
  const qty = i.qty * servings;
  if (grams < 1.5) return words().pinch;
  if (qty < 0.2) return g;
  // "2 whole eggs" reads better without the weight; a cup or a fillet wants it.
  const plural = qty > 1.1 && !['tsp', 'tbsp', 'oz', 'fl oz', 'lb', 'ml', 'kg'].includes(i.unit);
  const unit = i.unit === 'whole' || i.unit === 'x' ? '' : ` ${plural ? words().several(i.unit) : i.unit}`;
  if (!unit) return fraction(qty);
  return grams < 15 ? `${fraction(qty)}${unit}` : `${fraction(qty)}${unit} · ${g}`;
}

export const itemsOf = (plan: Plan, r: Recipe, servings: number) =>
  r.ingredients.map((i) => ({ name: plan.foods[i.food]?.name ?? i.food, amount: amount(i, servings) }));

export function gramsOf(r: Recipe, servings: number) {
  const use: Record<string, number> = {};
  for (const i of r.ingredients) use[i.food] = (use[i.food] ?? 0) + i.grams * servings;
  return use;
}

/** What is put on the table: theirs, and what they make for others. */
export const dished = (m: PlannedMeal) => m.servings + (m.others ?? 0);

/** The cooked portions a meal takes, by recipe. */
export const portionsOf = (r: Recipe, servings: number): Record<string, number> =>
  (r.batch ? { [r.id]: servings } : Object.fromEntries(Object.entries(r.out?.portions ?? {}).map(([id, n]) => [id, n * servings])));

/** Everything a meal takes from the kitchen. */
export const usedBy = (r: Recipe, servings: number) =>
  ({ ...(r.batch ? {} : gramsOf(r, servings)), ...Object.fromEntries(Object.entries(portionsOf(r, servings)).map(([id, n]) => [portionKey(id), n])) });

/** All that some tasks take from the kitchen. */
export function usedIn(tasks: { detail: Detail }[]) {
  const use: Record<string, number> = {};
  for (const { detail: d } of tasks) if (d.type === 'meal' || d.type === 'prep') for (const [key, n] of Object.entries(d.use)) use[key] = (use[key] ?? 0) + n;
  return use;
}

/** What is on a shopping list, and nothing for any other task. */
export const listed = (d?: Detail): ShopItem[] => (d?.type === 'shop' ? d.items : []);

/** Whether a cooking session is in time for a meal. Dinner can be of what is cooked that day. */
export const feeds = (x: Pick<Prep, 'day'>, day: string, slot: Slot) => x.day < day || (x.day === day && slot === 'dinner');

/** A weight they can read off their scale. */
export function mass(grams: number, units: Profile['units']) {
  if (units === 'metric') return `${Math.round(grams / 5) * 5} g`;
  return grams >= 450 ? `${fraction(Math.round(grams / 113.4) / 4)} lb` : `${fraction(Math.round(grams / 14.17) / 2)} oz`;
}

/** Days that cooked food keeps in the fridge: four, or fewer where the recipe says so. */
export const keepsFor = (storage = '') => Math.min(4, Number(/\b([1-9]) ?(?:days?|d[ií]as?)\b/i.exec(storage)?.[1] ?? 4));
/** What a recipe says of how to keep it, bit by bit, and whether a bit says no. */
const bits = (storage: string) => storage.split(/[.;,()]|\b(?:but|pero)\b/i).map((text) => ({ text, isNo: /\b(not|never|no|none|nothing|cannot|without|nunca|nada|sin|ninguna?)\b|n[’']t\b/i.test(text) }));
export const isFrozen = (storage = '') => bits(storage).some((x) => !x.isNo && /freez|congel/i.test(x.text));
/** It would come out of the freezer spoiled: salads and the like. */
export const isNeverFrozen = (storage = '') => !isFrozen(storage) && bits(storage).some((x) => x.isNo && /freez|congel/i.test(x.text) && !/need|nothing|necesit|falta|nada/i.test(x.text));
/** Also when it says to freeze only some of it. */
export const isChilled = (storage = '') => /fridge|refri|nevera|\b(freeze|congela) (\d|one|two|three|half|un[ao]?|dos|tres|la mitad|the (rest|others?|last)|el resto|las? (otras?|últimas?|demás))\b/i.test(storage);

/** Cooked portions, those that go off first in front, and the frozen ones last. The oldest are eaten first, so they are what is no longer there. */
export function lotsOf({ key, amount, location, expires }: Pick<Stock, 'key' | 'amount' | 'location' | 'expires'>): Lot[] {
  const known = get('lots')?.[key];
  const lots = (known?.length ? known : [{ n: 0, until: location === 'freezer' ? null : expires }]).map((l) => ({ ...l }));
  let gone = lots.reduce((s, l) => s + l.n, 0) - amount;
  if (gone < 0) lots[0]!.n -= gone;
  for (const l of lots) { const n = Math.min(l.n, Math.max(0, gone)); l.n -= n; gone -= n; }
  return lots.filter((l) => l.n > 0.01);
}

/** Those that are still good on a day. The frozen ones always are. */
export const goodLots = (lots: Lot[], day: string) => lots.filter((l) => !l.until || l.until >= day);

/** Takes portions that are still good on a day, and says how many there were, and how many of those are frozen. */
export function eatFrom(lots: Lot[], servings: number, day: string) {
  let left = servings, iced = 0;
  for (const l of goodLots(lots, day)) {
    const n = Math.min(l.n, left);
    l.n -= n; left -= n;
    if (!l.until) iced += n;
  }
  return { had: servings - left, iced };
}

/** Puts portions away. */
export function putPortions(key: string, name: string, lots: Lot[]) {
  const all = lots.filter((l) => l.n > 0.01).sort((a, b) => ((a.until ?? '9') < (b.until ?? '9') ? -1 : 1));
  const { [key]: _, ...others } = get('lots') ?? {};
  set('lots', all.length ? { ...others, [key]: all } : others);
  const until = all[0]?.until ?? null;
  putStock({ key, name, amount: all.reduce((s, l) => s + l.n, 0), location: until ? 'fridge' : 'freezer', expires: until, food: null });
}

/** Sold in a vacuum pack, in which it must not thaw. */
export const isFish = ({ name, section }: Pick<Food, 'name' | 'section'>) =>
  /^(fish|seafood|pescad|marisc)/i.test(section) || /\b(fish|salmon|cod|tilapia|trout|tuna|halibut|pollock|haddock|mahi|bass|snapper|catfish|swai|flounder|sole|mackerel|pescado|salm[oó]n|bacalao|trucha|at[uú]n|merluza)\b/i.test(name);

/** Raw, and so good for a day or two. */
export const isRaw = ({ name, section, location, shelfLifeDays }: Food) => location === 'fridge' && shelfLifeDays <= 2 && /meat|fish|seafood|poultry|carne|pescad|marisc/i.test(section) && !/cooked|rotisserie|roast|grilled|smoked|deli|(?<!thin[- ])sliced|cocid|asad|ahumad|rostizad/i.test(name);

export const isSoldFrozen = ({ name, product, section }: Pick<Food, 'name' | 'product' | 'section'>) => /(?<!previously )\bfrozen\b|congelad/i.test(`${section} ${name} ${product}`);

/** Days it keeps once open, also where nobody said: what is wet and comes in a can, a carton or a pouch goes off. */
const opensFor = ({ name, product, packLabel, location, per100, openDays }: Food) =>
  openDays ?? (['pantry', 'counter'].includes(location) && per100.kcal < 250 && /\b(cans?|canned|latas?|enlatad[oa]s?|pouch(es)?|cartons?|broth|stock|caldo|coconut milk|leche de coco|tomato (pur[eé]e|paste)|(tomato|basil|pasta|pizza) sauce|marinara|salsa(?! (de soy|inglesa|picante))|cooked|cocid[oa]s?|precocid[oa]s?|(?<!coffee )beans|chickpeas|lentils|frijoles|alubias|garbanzos|lentejas)\b/i.test(`${name} ${product} ${packLabel}`) ? 4 : null);

/** With what was not said of it: raw meat and fish have to be thawed, and opened cans go off. */
export const fillIn = (f: Food): Food => ({ ...f, thaw: f.thaw ?? /meat|fish|seafood|poultry|carne|pescad/i.test(f.section), openDays: opensFor(f) });

/** Days that raw meat and fish keep in the fridge after the evening they came out of the freezer. */
const THAWED_DAYS = 2;

/** Notes what came out of the freezer. It is still in the stock, but no longer keeps. What is left from before and off by tomorrow goes, and is what comes back. */
export function thaw(use: Record<string, number>, day: string) {
  const gone = consume(Object.fromEntries(Object.entries(get('thawed') ?? {}).filter(([key, t]) => key in use && t.until <= day).map(([key, t]) => [key, t.grams])));
  const thawed = get('thawed') ?? {};
  set('thawed', { ...thawed, ...Object.fromEntries(Object.entries(use).map(([key, n]) => [key, { grams: n + (thawed[key]?.grams ?? 0), until: addDays(day, THAWED_DAYS) }])) });
  return gone;
}

/** Changes how much of each food is thawed. */
function setThawed(left: (key: string, grams: number) => number) {
  const thawed = Object.entries(get('thawed') ?? {});
  if (thawed.length) set('thawed', Object.fromEntries(thawed.map(([key, t]) => [key, { ...t, grams: left(key, t.grams) }] as const).filter(([, t]) => t.grams > 1)));
}

/** What was taken back or is gone was not thawed either. */
export function capThawed() {
  const stock = new Map(pantry().map((s) => [s.key, s.amount]));
  setThawed((key, grams) => Math.min(grams, stock.get(key) ?? 0));
}

/** What is left of the pack that is open. */
export const restOf = ({ amount, food }: Pick<Stock, 'amount' | 'food'>) => {
  const rest = food ? amount % food.packGrams : 0;
  // A spoonful at the bottom of a jar is no opened jar.
  return rest < Math.max(1, food!.packGrams * 0.03) || food!.packGrams - rest < 1 ? 0 : rest;
};

/** Notes until when an opened can or carton is good. */
function open({ key, amount: before, food, location }: Stock, after: number, day: string) {
  if (!food?.openDays || location === 'freezer') return;
  const { [key]: until, ...others } = get('opened') ?? {};
  const packs = (n: number) => Math.ceil(n / food.packGrams - 0.03);
  const isNew = !until || packs(after) < packs(before);
  if (restOf({ amount: after, food })) set('opened', { ...others, [key]: isNew ? addDays(day, food.openDays) : until });
  else if (until) set('opened', others);
}

/** What was cooked, thawed or opened and never eaten is gone. */
export function dropSpoiled(day: string) {
  for (const s of pantry()) if (recipeOfPortion(s.key) !== null) {
    const lots = lotsOf(s), good = goodLots(lots, day);
    if (good.length < lots.length) putPortions(s.key, s.name, good);
  }
  const thawed = Object.entries(get('thawed') ?? {});
  const gone = thawed.filter(([, t]) => t.until < day).map(([key, t]) => [key, t.grams] as const);
  const opened = Object.entries(get('opened') ?? {}).filter(([, until]) => until < day).map(([key]) => key);
  const left = pantry().filter((s) => opened.includes(s.key)).map((s) => [s.key, restOf(s)] as const);
  if (!gone.length && !opened.length) return;
  consume(Object.fromEntries([...gone, ...left]));
  set('thawed', Object.fromEntries(thawed.filter(([, t]) => t.until >= day)));
  set('opened', Object.fromEntries(Object.entries(get('opened') ?? {}).filter(([key]) => !opened.includes(key))));
}

/** Takes from the kitchen, and says what was really there to take. */
export function consume(use: Record<string, number>, day = dayNow()) {
  // What is thawed goes first.
  setThawed((key, grams) => grams - (use[key] ?? 0));
  const stock = new Map(pantry().map((s) => [s.key, s]));
  const taken: Record<string, number> = {};
  for (const [key, n] of Object.entries(use)) {
    const s = stock.get(key);
    if (!s) continue;
    taken[key] = Math.min(n, s.amount);
    open(s, Math.max(0, s.amount - n), day);
    putStock({ ...s, amount: s.amount - n });
  }
  return taken;
}

/** Bread, bananas and avocados do not go off to the day, and are not worth a trip for it. */
const GRACE = 3;
/** Not gone off by a day. Frozen, it keeps. */
const isGood = (s: Stock, day: string) => !s.expires || addDays(s.expires, s.location === 'counter' ? GRACE : 0) >= day || s.location === 'freezer';

/** What there is of something that can still be eaten. New food takes the place of old that has gone off. */
export function goodOf(key: string, day: string) {
  const s = pantry().find((x) => x.key === key);
  if (s && recipeOfPortion(key) !== null) return goodLots(lotsOf(s), day).reduce((sum, l) => sum + l.n, 0);
  return s && isGood(s, day) ? s.amount : 0;
}

export function buy(food: Food, packs: number, today: string) {
  // The last plan may have had it go off once open, and this one not.
  const { [food.key]: old, ...others } = get('opened') ?? {};
  if (old && !food.openDays) set('opened', others);
  putStock({
    key: food.key, name: food.name, amount: goodOf(food.key, today) + packs * food.packGrams, location: food.location,
    expires: addDays(today, food.shelfLifeDays), food,
  });
}

/** Notes how much there is of a food, bought or found. */
export function keep(food: Food, grams: number, day: string) {
  const old = pantry().find((s) => s.key === food.key);
  putStock({ key: food.key, name: food.name, amount: grams, location: food.location, expires: old?.expires ?? addDays(day, food.shelfLifeDays), food });
  // The plan's prices and packs come from its own search, so its version stays.
  const plan = get('plan');
  if (plan && !plan.foods[food.key]) set('plan', { ...plan, foods: { ...plan.foods, [food.key]: food } });
}

/** This much of a pack is not worth buying another for. */
const SLIVER = 0.07;
const packsFor = (f: Food, grams: number) => Math.max(1, Math.ceil(grams / f.packGrams - SLIVER));

export const shopItem = (f: Food, packs: number): ShopItem =>
  ({ food: f.key, name: f.name, product: f.product, packs, packLabel: f.packLabel, price: f.price, section: f.section, store: '', ...(f.season && { season: true }) });

/** A list, and the line that sums it up. */
export function shopList(d: Omit<ShopDetail, 'type' | 'total'>): { note: string; detail: ShopDetail } {
  const total = Math.round(d.items.reduce((s, i) => s + (i.price ?? 0) * i.packs, 0));
  const { shop } = words();
  return {
    note: [d.store, shop.items(d.items.length), total && shop.total(total)].filter(Boolean).join(' · '),
    detail: { type: 'shop', store: d.store, address: d.address, why: d.why, total, items: d.items, ...(d.market && { market: d.market }) },
  };
}

/** Names in a sentence. Of more than `most`, the first two and how many are left. */
export function some(names: string[], most = 3) {
  const { list, more } = words();
  const n = names.map((x) => x.toLowerCase());
  return list(n.length > most ? [...n.slice(0, 2), more(n.length - 2)] : n);
}

/** What days need from the kitchen, day by day, in the order it is used. */
export type Need = { day: string; use: Record<string, number> };

/**
 * What to buy: `now` is what runs out before the next shopping day, `next` is
 * for that day's list. Stock is spent in date order. Raw food only: cooked
 * portions come from what a prep task uses.
 */
export function shopping(plan: Plan, needs: Need[], stock: Stock[], nextShop: string | null, today: string) {
  const left = new Map(stock.filter((s) => recipeOfPortion(s.key) === null).map((s) => [s.key, s]));
  const amounts = new Map([...left].map(([k, s]) => [k, s.amount]));
  const total = new Map<string, number>(), last = new Map<string, number>();
  const now = new Map<string, { grams: number; first: string }>();
  const next = new Map<string, number>();
  for (const need of [...needs].sort((a, b) => (a.day < b.day ? -1 : 1))) {
    for (const [key, grams] of Object.entries(need.use)) {
      if (recipeOfPortion(key) !== null || !plan.foods[key]) continue;
      total.set(key, (total.get(key) ?? 0) + grams);
      last.set(key, grams);
      const s = left.get(key);
      const have = s && isGood(s, need.day) ? amounts.get(key) ?? 0 : 0;
      const short = grams - Math.min(have, grams);
      amounts.set(key, Math.max(0, (amounts.get(key) ?? 0) - grams));
      // A pinch counts too when there is none.
      if (short < (s ? 0.5 : 0.01)) continue;
      if (nextShop && need.day >= nextShop) next.set(key, (next.get(key) ?? 0) + short);
      else now.set(key, { grams: (now.get(key)?.grams ?? 0) + short, first: now.get(key)?.first ?? need.day });
    }
  }
  // Running a little short of something is not worth a trip.
  for (const [key, n] of now) if (n.grams < Math.max(8, (total.get(key) ?? 0) * 0.12)) {
    now.delete(key);
    // Salt there is none of comes with the next one.
    if (nextShop && !left.has(key)) next.set(key, (next.get(key) ?? 0) + n.grams);
  }
  const items = (wanted: [string, number][]): ShopItem[] => wanted.flatMap(([key, grams]) => {
    const f = plan.foods[key]!;
    if (left.has(key) && grams < Math.max(3, Math.min(f.packGrams * SLIVER, last.get(key)! * 0.25))) return [];
    return [shopItem(f, packsFor(f, grams))];
  });
  // A purchase for now that lasts past the shopping day covers it too.
  for (const [key, n] of now) {
    const f = plan.foods[key]!;
    const spare = packsFor(f, n.grams) * f.packGrams - n.grams;
    const later = next.get(key);
    if (later && spare > 0) { if (later <= spare) next.delete(key); else next.set(key, later - spare); }
  }
  const first = [...now.values()].map((n) => n.first).sort()[0] ?? null;
  return {
    now: items([...now].map(([k, n]) => [k, n.grams])),
    nowBy: first && first > today ? addDays(first, -1) : first,
    next: items([...next]),
  };
}
