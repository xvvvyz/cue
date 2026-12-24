import { ask } from './ai.ts';
import { pantry } from './db.ts';
import { portionKey } from './kitchen.ts';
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
};

type Planning<T> = {
  name: string;
  system: string;
  prompt: string;
  schema: Record<string, unknown>;
  timeoutMs: number;
  /** What is wrong with an answer, in words Claude can act on. */
  check: (answer: T) => string[];
  /** Whether a problem that is still there in the end can be lived with. */
  isLivable: (problem: string) => boolean;
};

/** Asks Claude for a plan and has it put right, twice at most. Meanwhile the phone shows what is looked up and written. */
export async function askForPlan<T>({ name, system, prompt, schema, timeoutMs, check, isLivable }: Planning<T>): Promise<T> {
  const onWrite = (json: string) => tell('write', lastName(json));
  let { value, session } = await ask<T>({ system, prompt, schema, web: true, timeoutMs, onSearch: (query) => tell('search', subject(query)), onWrite });
  for (let round = 1; ; round++) {
    tell('check');
    const wrong = check(value);
    if (!wrong.length) return value;
    console.log(`${name}: ${wrong.length} problems, round ${round}`, wrong.slice(0, 4));
    if (round === 3) {
      const fatal = wrong.find((w) => !isLivable(w));
      if (fatal) throw new Error(words().claude.plan(fatal));
      return value;
    }
    ({ value, session } = await ask<T>({
      system, schema, resume: session, timeoutMs: timeoutMs / 2, onWrite,
      prompt: `Close. Fix these and give the whole plan again, changing nothing else:\n${wrong.slice(0, 30).map((w) => `- ${w}`).join('\n')}`,
    }));
  }
}

/** The new period after what is left of the old one. Ids are stamped with the period so the two never collide. */
export function merge(old: Plan | null, a: Answer, shop: string | null, start: string, end: string, today: string, known: Record<string, Food>): Plan {
  const stamp = start.slice(5).replace('-', '');
  const id = (r: string) => `${stamp}-${r}`;
  const keepDays = Object.fromEntries(Object.entries(old?.days ?? {}).filter(([d]) => d >= addDays(today, -1) && d < start));
  const inUse = new Set(Object.values(keepDays).flat().map((m) => m.recipe));
  const portions = new Set(pantry().map((s) => s.key));
  const keepPrep = (old?.prep ?? []).filter((x) => x.day >= today && x.day < start);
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
    foods: { ...known, ...(old?.foods ?? {}), ...Object.fromEntries(a.foods.map((f) => [f.key, f])) },
    recipes: {
      ...Object.fromEntries(Object.entries(old?.recipes ?? {}).filter(([k]) => inUse.has(k) || portions.has(portionKey(k)))),
      ...Object.fromEntries(a.recipes.map((r) => [id(r.id), { ...r, id: id(r.id) }])),
    },
    days: { ...keepDays, ...Object.fromEntries(a.days.filter((d) => d.date >= start && d.date <= end).map((d) => [d.date, d.meals.map((m) => ({ ...m, recipe: id(m.recipe) }))])) },
    prep: [...keepPrep, ...prep],
  };
}
