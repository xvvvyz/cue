import { addMacros, macrosOf } from '../src/kitchen.ts';
import { clock, moment, WEEKDAYS, weekday } from '../src/time.ts';
import type { Task } from '../src/types.ts';
import type { Life, Planned } from './life.ts';
import type { Person } from './people.ts';

// A run in words, for the judges. It never says which model it was.

const day = (d: string) => `${WEEKDAYS[weekday(d)]} ${d}`;

export function describePerson({ form, says = [] }: Person) {
  return `What they filled in, in ${form.units} units: ${form.sex}, born ${form.birthYear}, ${form.heightCm} cm, ${form.weightKg} kg. Goal: ${form.goal}. Gets up at ${clock(form.wake)}, needs ${form.sleepNeed} min of sleep, trains in the ${form.train}, ZIP ${form.zip}. Wants planned: ${form.parts.join(', ')}.${form.cycle ? ' Has their menstrual cycle tracked.' : ''}
Aim: ${form.aim}
Training: ${form.training}
Food: ${form.food}
Life: ${form.life}${says.length ? '\nThey also told the app things as the weeks went on, listed below.' : ''}`;
}

function describePlan(p: Planned, n: number) {
  const head = `## Plan ${n + 1}, made ${day(p.day)}`;
  if (!p.plan || p.error) return `${head}\nThe planner failed: ${p.error}`;
  const { plan } = p;
  const meals = p.dates.flatMap((d) => plan.days[d] ?? []);
  const cooking = plan.prep.filter((x) => x.day >= p.day);
  const recipes = [...new Set([...meals.map((m) => m.recipe), ...cooking.flatMap((x) => x.recipe ?? [])])].flatMap((id) => plan.recipes[id] ?? []);
  const foods = [...new Set(recipes.flatMap((r) => r.ingredients.map((i) => i.food)))].flatMap((k) => plan.foods[k] ?? []);
  return `${head}
What the planner was told:
<told>
${p.asked.join('\n\n---\n\n')}
</told>
Store: ${plan.store.name}, ${plan.store.address} (${plan.store.why}). Farmers market: ${plan.market ? `${plan.market.name}, ${plan.market.address}, ${plan.market.when}` : 'none'}.
Shopping on: ${plan.shops.map(day).join(', ') || 'no day'}.

Foods (per 100 g):
${foods.map((f) => `- ${f.name}: ${f.product}, ${f.packLabel} = ${f.packGrams} g, ${f.price === null ? 'no price' : `$${f.price}`}; ${f.per100.kcal} kcal, ${f.per100.protein} P, ${f.per100.carbs} C, ${f.per100.fat} F; kept in the ${f.location}, ${f.shelfLifeDays} days${f.season ? '; in season' : ''}`).join('\n')}

Recipes, for one serving:
${recipes.map((r) => (r.out ? `- ${r.name}, ordered at ${r.out.where}: ${r.out.items.join('; ')} (${r.out.macros.kcal} kcal, ${r.out.macros.protein} P)${r.steps.length ? `\n  Steps: ${r.steps.join(' ')}` : ''}` : `- ${r.name}, ${r.minutes} min${r.batch ? ', cooked ahead' : ''}: ${r.ingredients.map((i) => `${plan.foods[i.food]?.name ?? i.food} ${Math.round(i.grams)} g (${i.qty} ${i.unit})`).join(', ')}\n  Steps: ${r.steps.join(' ')}${r.batch ? `\n  Serve: ${r.serve} Store: ${r.storage}` : ''}`)).join('\n')}

Cooking ahead and chores:
${cooking.map((x) => `- ${day(x.day)}: ${x.title}, ${x.minutes} min${x.recipe ? `, ${x.servings} portions` : `: ${x.steps.join(' ')}`}`).join('\n') || 'None.'}

Meals:
${p.dates.map((d) => {
    const all = plan.days[d] ?? [];
    const sum = addMacros(all.map((m) => { const r = plan.recipes[m.recipe]; return r?.out?.macros ?? macrosOf(plan, r?.ingredients ?? [], m.servings); }));
    const want = p.want[d]!;
    return `- ${day(d)}: ${all.map((m) => `${m.slot}: ${plan.recipes[m.recipe]?.name}${m.servings === 1 ? '' : ` × ${m.servings}`}`).join('; ')}. ${sum.kcal} kcal of ${want.kcal}, ${sum.protein} P of ${want.protein}, ${sum.carbs} C of ${want.carbs}, ${sum.fat} F of ${want.fat}`;
  }).join('\n')}`;
}

function describeTask(t: Task, isAhead: boolean, tz: string) {
  const d = t.detail;
  const more = d.type === 'lift' ? `: ${d.exercises.map((e) => `${e.name} ${e.weight ? `${e.work ? '' : `${e.weight} ${d.unit} `}` : ''}${e.work ? e.work.map((s) => `${Math.round((e.weight * s.percent) / 500) * 5} ${d.unit} × ${s.reps}${s.plus ? '+' : ''}`).join(' / ') : `${e.sets}×${e.reps}${e.timed ? ' s' : ''}`}`).join(', ')}`
    : d.type === 'run' ? `: ${d.steps.map((s) => s.label).join(', ')}`
      : d.type === 'shop' ? `: ${d.items.map((i) => `${i.packs} × ${i.product} (${i.packLabel}${i.price ? `, $${i.price}` : ''})`).join('; ')}`
        : d.type === 'meal' ? `: ${d.macros.kcal} kcal, ${d.macros.protein} P${/stocked yet|aún está vacía/.test(t.note) ? `. ${d.steps.join(' ')}` : ''}`
          : (t.kind === 'freeze' || t.kind === 'carry' || (t.kind === 'sleep' && 'steps' in d && d.steps.length > 3)) && 'steps' in d ? `: ${d.steps.join(' ')}`
            // What the app adds to the steps of the recipe.
            : d.type === 'prep' ? d.steps.filter((s) => /tonight’s portion|porción de esta noche/.test(s)).map((s) => `: ${s}`).join('') : '';
  const end = t.doneAt ? moment(t.doneAt, tz) : null;
  const isCalledOff = t.status === 'skipped' && end && (end.day < t.day || (end.day === t.day && end.minute < t.minute - 30));
  return `  ${clock(t.minute)} ${t.title} (${t.note}), ${t.minutes} min, ${t.status === 'todo' ? (isAhead ? 'still to come' : 'not done') : isCalledOff ? `called off by the app on ${end.day} at ${clock(end.minute)}` : t.status}${more}`;
}

export function describeLife(life: Life, person: Person) {
  const last = life.plans.at(-1)?.day ?? life.start;
  return `# The person
${describePerson(person)}

# What the planner made
${life.plans.map(describePlan).join('\n\n')}

${life.greeting ? `# What the app said at the start\n${life.greeting}\n\n` : ''}# How the days looked in the app
A script played the person: it did most things and left some out on purpose. Times are when each came up, so when training is skipped, what comes after it moves up and can seem to overlap it. From ${day(last)} on the days are still to come: freezing is only listed once a shop is done, so it is missing there.
${life.days.map((d) => `${day(d.day)}\n${d.tasks.map((t) => describeTask(t, d.day >= last, person.tz)).join('\n')}`).join('\n')}

# What they told the app
${life.said.map((s) => `- ${day(s.day)}, ${clock(s.minute)}: "${s.text}"\n  Answer: ${s.reply ?? `none (${s.error ?? 'nothing was said'})`}`).join('\n') || 'Nothing.'}`;
}
