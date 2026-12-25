import { addMacros, macrosOf } from '../src/kitchen.ts';
import { daysBetween, weekday } from '../src/time.ts';
import type { Plan, Recipe } from '../src/types.ts';
import type { Life, Planned } from './life.ts';
import type { Person } from './people.ts';

// What can be checked without asking anybody. It is worked out from what was
// kept, so a new check also counts for the runs there already are.

/** How many of the things looked at were right, and what was wrong with the others. */
export type Check = { right: number; of: number; wrong: string[] };

const cookedKeeps = 4;
const fresh = /\b(salmon|cod|tilapia|trout|halibut|haddock|mackerel|shrimp|fish|berries|strawberries|raspberries|blackberries|blueberries|pescado|salm[oó]n|fresas?|frambuesas?|moras?)\b/i;
const kept = /\b(frozen|canned|tinned|smoked|dried|jarred|fish sauce|jam|congelad[oa]s?|enlatad[oa]s?|lata|cans?|pouch)\b/i;

type Eaten = { date: string; slot: string; servings: number; recipe: Recipe };
const eatenIn = (plan: Plan, dates: string[]): Eaten[] =>
  dates.flatMap((date) => (plan.days[date] ?? []).flatMap((m) => (plan.recipes[m.recipe] ? [{ date, slot: m.slot, servings: m.servings, recipe: plan.recipes[m.recipe]! }] : [])));

type Look = (plan: Plan, p: Planned, person: Person, life: Life) => { ok: boolean; what: string }[];

/** Each looks at one plan, and says of every thing it looks at whether it is right. */
const LOOKS: Record<string, Look> = {
  'calories within 6%': (plan, p) => p.dates.flatMap((d) => {
    const meals = eatenIn(plan, [d]), want = p.want[d]!.kcal;
    // Part of a day, planned with the day already going, or the days of a trip, are not held to it.
    if (meals.length < 4 || meals.some((m) => m.recipe.out)) return [];
    const { kcal } = addMacros(meals.map((m) => macrosOf(plan, m.recipe.ingredients, m.servings)));
    return [{ ok: Math.abs(kcal - want) <= want * 0.06, what: `${d}: ${kcal} kcal, not ${want}` }];
  }),
  'enough protein': (plan, p) => p.dates.flatMap((d) => {
    const meals = eatenIn(plan, [d]), want = p.want[d]!.protein;
    if (meals.length < 4) return [];
    const { protein } = addMacros(meals.map((m) => m.recipe.out?.macros ?? macrosOf(plan, m.recipe.ingredients, m.servings)));
    return [{ ok: protein >= want * 0.92, what: `${d}: ${protein} g protein, not ${want}` }];
  }),
  'nothing they cannot eat': (plan, p, { never }) => {
    if (!never) return [];
    // "Skip the bacon" is as it should be, and so is a warning of what else they serve.
    const bad = (line: string) => { const s = line.replace(/\b(no|not|skip|without|hold|leave out|also (serves?|sells?|handles?)|sin)\b[^.;:]*/gi, ''); return never.what.test(s) && !never.unless?.test(s); };
    const recipes = [...new Set(eatenIn(plan, p.dates).map((m) => m.recipe))];
    return recipes.map((r) => {
      const found = [...(r.out ? [r.name, ...r.out.items] : []), ...r.ingredients.flatMap((i) => { const f = plan.foods[i.food]; return f ? [`${f.name}, ${f.product}`] : []; })].filter(bad);
      return { ok: !found.length, what: `${r.name}: ${found.join('; ')}` };
    });
  },
  'eaten while still good': (plan, p) => {
    const out: { ok: boolean; what: string }[] = [];
    const meals = eatenIn(plan, p.dates);
    for (const m of meals.filter((x) => x.recipe.batch)) {
      const cooked = plan.prep.filter((x) => x.recipe === m.recipe.id && x.day <= m.date).map((x) => x.day).sort().at(-1);
      if (!cooked || !/fridge|refri|nevera/i.test(m.recipe.storage) || /freez|congel/i.test(m.recipe.storage)) continue;
      const days = daysBetween(cooked, m.date);
      out.push({ ok: days <= cookedKeeps, what: `${m.date}: ${m.recipe.name} is ${days} days old` });
    }
    const shop = plan.shops.filter((d) => d <= p.dates[0]!).at(-1);
    if (shop) for (const m of meals) {
      const at = m.recipe.batch ? plan.prep.find((x) => x.recipe === m.recipe.id)?.day ?? m.date : m.date;
      for (const i of m.recipe.ingredients) {
        const f = plan.foods[i.food];
        if (!f || f.location !== 'fridge' || !fresh.test(f.name) || kept.test(`${f.name} ${f.product}`)) continue;
        out.push({ ok: daysBetween(shop, at) <= 3, what: `${m.date}: ${f.name} from ${shop} in ${m.recipe.name}` });
      }
    }
    return out;
  },
  'cooking stays small': (plan, p) => {
    const sessions = plan.prep.filter((x) => x.recipe && x.day >= p.day && x.day <= p.dates.at(-1)!);
    const days = [...new Set(sessions.map((x) => x.day))];
    if (!days.length) return [];
    return [
      { ok: days.length <= 2, what: `cooks ahead on ${days.length} days` },
      ...days.map((d) => { const minutes = sessions.filter((x) => x.day === d).reduce((s, x) => s + x.minutes, 0); return { ok: minutes <= 75, what: `${d}: ${minutes} min of cooking ahead` }; }),
    ];
  },
  'quick on weeknights': (plan, p, { weeknight }, { profile }) => (!weeknight ? [] : eatenIn(plan, p.dates)
    .filter((m) => m.slot === 'dinner' && !m.recipe.batch && !m.recipe.out && profile.work?.days.includes(weekday(m.date)))
    .map((m) => ({ ok: m.recipe.minutes <= weeknight, what: `${m.date}: ${m.recipe.name} takes ${m.recipe.minutes} min, not ${weeknight}` }))),
};

/** Of all plans someone got. */
export function check(life: Life, person: Person): Record<string, Check> {
  const out: Record<string, Check> = {};
  const count = (name: string, looked: { ok: boolean; what: string }[]) => {
    const c = out[name] ??= { right: 0, of: 0, wrong: [] };
    c.of += looked.length;
    c.right += looked.filter((x) => x.ok).length;
    c.wrong.push(...looked.filter((x) => !x.ok).map((x) => x.what));
  };
  count('a plan at all', life.plans.map((p) => ({ ok: !p.error, what: `${p.day}: ${p.error}` })));
  count('right the first time', life.plans.filter((p) => !p.error).map((p) => ({ ok: p.answers === p.asked.length, what: `${p.day}: took ${p.answers} answers` })));
  for (const [name, look] of Object.entries(LOOKS)) count(name, life.plans.flatMap((p) => (p.plan && !p.error ? look(p.plan, p, person, life) : [])));
  if (person.budget) {
    const weeks = Math.max(1, life.days.length / 7);
    const spent = life.days.flatMap((d) => d.tasks).reduce((s, t) => s + (t.detail.type === 'shop' && t.status !== 'skipped' ? t.detail.total : 0), 0);
    count('within budget', [{ ok: spent <= person.budget * weeks * 1.1, what: `$${Math.round(spent / weeks)} a week, not $${person.budget}` }]);
  }
  return out;
}
