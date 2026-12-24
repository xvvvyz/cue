import type { Food, Ingredient, Macros, Plan, Recipe, ShopDetail, ShopItem } from './types.ts';
import { get, pantry, putStock, set, type Stock } from './db.ts';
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

/** Takes from the kitchen, and says what was really there to take. */
export function consume(use: Record<string, number>) {
  const stock = new Map(pantry().map((s) => [s.key, s]));
  const taken: Record<string, number> = {};
  for (const [key, n] of Object.entries(use)) {
    const s = stock.get(key);
    if (!s) continue;
    taken[key] = Math.min(n, s.amount);
    putStock({ ...s, amount: s.amount - n });
  }
  return taken;
}

/** Not gone off by a day. Frozen, it keeps. */
const isGood = (s: Stock, day: string) => !s.expires || s.expires >= day || s.location === 'freezer';

/** What there is of something that can still be eaten. New food takes the place of old that has gone off. */
export function goodOf(key: string, day: string) {
  const s = pantry().find((x) => x.key === key);
  return s && isGood(s, day) ? s.amount : 0;
}

export function buy(food: Food, packs: number, today: string) {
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

/** A sliver over a pack does not buy a second one. */
const packsFor = (f: Food, grams: number) => Math.max(1, Math.ceil(grams / f.packGrams - 0.07));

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
  const total = new Map<string, number>();
  const now = new Map<string, { grams: number; first: string }>();
  const next = new Map<string, number>();
  for (const need of [...needs].sort((a, b) => (a.day < b.day ? -1 : 1))) {
    for (const [key, grams] of Object.entries(need.use)) {
      if (recipeOfPortion(key) !== null || !plan.foods[key]) continue;
      total.set(key, (total.get(key) ?? 0) + grams);
      const s = left.get(key);
      const have = s && isGood(s, need.day) ? amounts.get(key) ?? 0 : 0;
      const short = grams - Math.min(have, grams);
      amounts.set(key, Math.max(0, (amounts.get(key) ?? 0) - grams));
      if (short < 0.5) continue;
      if (nextShop && need.day >= nextShop) next.set(key, (next.get(key) ?? 0) + short);
      else now.set(key, { grams: (now.get(key)?.grams ?? 0) + short, first: now.get(key)?.first ?? need.day });
    }
  }
  // Running a little short of something is not worth a trip.
  for (const [key, n] of now) if (n.grams < Math.max(8, (total.get(key) ?? 0) * 0.12)) now.delete(key);
  const items = (wanted: [string, number][]): ShopItem[] => wanted.flatMap(([key, grams]) => {
    const f = plan.foods[key]!;
    if (grams < Math.max(3, f.packGrams * 0.02)) return [];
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
