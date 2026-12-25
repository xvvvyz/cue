import { ask } from './ai.ts';
import { get, pantry, set, tasksBetween } from './db.ts';
import { feeds, fillIn, macrosOf, portionKey, recipeOfPortion, restOf, usedIn } from './kitchen.ts';
import { today } from './now.ts';
import { clamp } from './numbers.ts';
import { lastName, subject, tell } from './progress.ts';
import { addDays } from './time.ts';
import type { Food, Plan, PlannedMeal, Prep, Recipe, Slot } from './types.ts';
import { words } from './words.ts';

// What planning a week at home and planning a trip have in common.

export const SLOTS: Slot[] = ['breakfast', 'lunch', 'snack', 'dinner'];

export type Answer = {
  store: Plan['store'];
  market?: Plan['market'];
  foods: Food[];
  recipes: Recipe[];
  days: { date: string; meals: PlannedMeal[] }[];
  prep: { date: string; title: string; minutes: number; recipe: string | null; servings: number; steps: string[] }[];
  extras?: string[];
};

type Planning<T> = {
  name: string;
  system: string;
  prompt: string;
  schema: Record<string, unknown>;
  timeoutMs: number;
  check: (answer: T) => Problems;
};

/** What is wrong with an answer, in words Claude can act on. What is `minor` can be lived with if it is still there in the end. */
export type Problems = { fatal: string[]; minor: string[] };

/** Asks Claude for a plan and has it put right, twice at most. Meanwhile the phone shows what is looked up and written. */
export async function askForPlan<T>({ name, system, prompt, schema, timeoutMs, check }: Planning<T>): Promise<T> {
  const onWrite = (json: string) => tell('write', lastName(json));
  let { value, session } = await ask<T>({ system, prompt, schema, web: true, timeoutMs, onSearch: (query) => tell('search', subject(query)), onWrite });
  for (let round = 1; ; round++) {
    tell('check');
    const { fatal, minor } = check(value), wrong = [...fatal, ...minor];
    if (!wrong.length) return value;
    console.log(`${name}: ${wrong.length} problems, round ${round}`, wrong.slice(0, 4));
    if (round === 3) {
      if (fatal[0]) throw new Error(words().claude.plan(fatal[0]));
      return value;
    }
    ({ value, session } = await ask<T>({
      system, schema, resume: session, timeoutMs: timeoutMs / 2, onWrite,
      prompt: `Close. Fix these and give the whole plan again, changing nothing else:\n${wrong.slice(0, 30).map((w) => `- ${w}`).join('\n')}`,
    }));
  }
}

/** The kitchen as a day will find it: what is still to be eaten and cooked before then is as good as gone. */
export function stockBy(day: string) {
  const spoken = usedIn(tasksBetween(today(), addDays(day, -1)).filter((t) => t.status === 'todo'));
  const opened = get('opened') ?? {};
  return pantry().map((s) => ({ ...s, amount: s.amount - Math.max(opened[s.key]! < day ? restOf(s) : 0, spoken[s.key] ?? 0) })).filter((s) => s.amount > (recipeOfPortion(s.key) === null ? 1 : 0.2));
}

/** Makes the meals from a day on bigger or smaller. There are only so many portions cooked, so for more it is the other meals that grow. */
export function resize(by: number, from: string) {
  const plan = get('plan');
  if (!plan || Math.abs(by - 1) < 0.01) return;
  const days = Object.fromEntries(Object.entries(plan.days).map(([day, meals]) => {
    const kcal = (m: PlannedMeal) => macrosOf(plan, plan.recipes[m.recipe]?.ingredients ?? [], m.servings).kcal;
    const isFree = (m: PlannedMeal) => !plan.recipes[m.recipe]?.out && (by < 1 || !plan.recipes[m.recipe]?.batch);
    const all = meals.reduce((s, m) => s + kcal(m), 0), free = meals.filter(isFree).reduce((s, m) => s + kcal(m), 0);
    const factor = free ? clamp(1 + ((by - 1) * all) / free, 0.6, 1.5) : 1;
    return [day, day < from ? meals : meals.map((m) => (isFree(m) ? { ...m, servings: Math.round(m.servings * factor * 100) / 100 } : m))];
  }));
  set('plan', { ...plan, days });
}

/** Hot water from the tap can bring lead along from the pipes, so it is not cooked with. */
const cold = (step: string) => step.replace(/\bhot (tap )?water from the tap\b|\bhot tap water\b/gi, 'cold water').replace(/agua (muy )?caliente (de la llave|del grifo|de la canilla)/gi, 'agua fría');

/** The new period after what is left of the old one. Ids are stamped with the period so the two never collide. A portion cooked already is of an old recipe. */
export function merge(old: Plan | null, a: Answer, shop: string | null, start: string, end: string, today: string, known: Record<string, Food>): Plan {
  const stamp = start.slice(5).replace('-', '');
  const id = (r: string) => recipeOfPortion(r) ?? `${stamp}-${r}`;
  const keepDays = Object.fromEntries(Object.entries(old?.days ?? {}).filter(([d]) => d >= addDays(today, -1) && d < start));
  const inUse = new Set(Object.values(keepDays).flat().map((m) => m.recipe));
  const portions = new Set(pantry().map((s) => s.key));
  // Cooking that no meal is left for goes with the plan it was in.
  const isWanted = (x: Prep) => !x.recipe || Object.entries(keepDays).some(([d, meals]) => meals.some((m) => m.recipe === x.recipe && feeds(x, d, m.slot))) || a.days.some((d) => d.meals.some((m) => id(m.recipe) === x.recipe));
  const keepPrep = (old?.prep ?? []).filter((x) => x.day >= today && x.day < start && isWanted(x));
  for (const x of keepPrep) if (x.recipe) inUse.add(x.recipe);
  const prep: Prep[] = a.prep.map((x, i) => ({
    id: `${stamp}-${i}`, day: x.date, title: x.title, minutes: Math.max(1, Math.round(x.minutes)), recipe: x.recipe ? id(x.recipe) : null, servings: x.servings, steps: x.steps,
  }));
  return {
    start: old && Object.keys(keepDays).length ? old.start : start,
    end,
    store: a.store,
    market: a.market?.name ? a.market : null,
    shops: [...new Set([...(old?.shops ?? []).filter((d) => d >= today && d < (shop ?? start)), ...(shop ? [shop] : [])])].sort(),
    foods: Object.fromEntries([...Object.values(known), ...Object.values(old?.foods ?? {}), ...a.foods].map((f) => [f.key, fillIn(f)])),
    recipes: {
      ...Object.fromEntries(Object.entries(old?.recipes ?? {}).filter(([k]) => inUse.has(k) || portions.has(portionKey(k)))),
      ...Object.fromEntries(a.recipes.map((r) => [id(r.id), { ...r, id: id(r.id), steps: r.steps.map(cold) }])),
    },
    days: { ...keepDays, ...Object.fromEntries(a.days.filter((d) => d.date >= start && d.date <= end).map((d) => [d.date, d.meals.map((m) => ({ ...m, recipe: id(m.recipe) }))])) },
    prep: [...keepPrep, ...prep],
    extras: a.extras ?? old?.extras ?? [],
  };
}
