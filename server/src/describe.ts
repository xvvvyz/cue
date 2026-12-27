import { age, goalOf } from './body.ts';
import { get, pantry, type Stock } from './db.ts';
import { describeRaces } from './goals.ts';
import { describeLiftGoals } from './strength.ts';
import { lotsOf, macrosOf, recipeOfPortion, restOf } from './kitchen.ts';
import { plans, type Profile } from './types.ts';

// The person and their kitchen, in words for Claude.

export function describePerson(p: Profile, day: string) {
  return [
    `${age(p, day)}-year-old ${p.sex}, ${Math.round(p.heightCm)} cm${p.weightKg ? `, ${p.weightKg.toFixed(1)} kg` : ''}. Goal: ${{ lose: 'lose fat', recomp: 'lose fat slowly while gaining muscle', maintain: 'maintain', gain: 'gain muscle' }[goalOf(p, day)]}.`,
    ...(p.aim ? [`In their words: ${p.aim}`] : []),
    ...describeRaces(p.units, day).map((r) => `Training for: ${r}.`),
    ...describeLiftGoals().map((l) => `Wants to lift: ${l}.`),
    `Lives in ZIP ${p.zip || '(not given)'}. Uses ${p.units} units.`,
    ...(plans(p, 'food') ? [
      `Stores: ${p.stores || 'no preference'}.`,
      `Food they like, dislike and cannot eat: ${p.food || 'nothing said'}.`,
      `Kitchen and time to cook: ${p.kitchen || 'an ordinary kitchen'}.`,
    ] : []),
    ...(p.limits?.eatFirst ? ['Exercise can make their blood sugar fall dangerously. They eat before every session, and always have fast sugar at home and with them: glucose tablets or juice, from the first shop on.'] : []),
    ...(age(p, day) >= 65 ? ['At their age cold deli meat is heated until it steams, and nothing is eaten raw that can carry germs: fish, eggs, sprouts, frozen berries.'] : []),
    ...(p.limits?.noDeficit ? ['They must not eat less than they burn, for their health.'] : []),
    ...(p.limits?.maxProtein ? [`Protein is limited to ${p.limits.maxProtein} g a day, for their health. Do not go over it.`] : []),
    ...(p.limits?.maxCarbs ? [`Carbohydrate is limited to ${p.limits.maxCarbs} g a day.`] : []),
    ...(p.notes.length ? [`Learned since:\n${p.notes.map((n) => `- ${n}`).join('\n')}`] : []),
  ].join('\n');
}

/** `stock` where it is not what there is right now. */
export function describeKitchen(today: string, stock = pantry()) {
  const plan = get('plan');
  if (!stock.length) return 'Nothing.';
  const thawed = get('thawed') ?? {}, opened = get('opened') ?? {};
  const now = new Map(pantry().map((s) => [s.key, s.amount]));
  /** Thawed and not spoken for: what is eaten first is thawed first. */
  const outOf = (s: Stock) => Math.round((thawed[s.key]?.grams ?? 0) - (now.get(s.key) ?? 0) + s.amount);
  const each = (key: string) => {
    const recipe = plan?.recipes[recipeOfPortion(key) ?? ''];
    if (!plan || !recipe) return '';
    const m = macrosOf(plan, recipe.ingredients);
    return `, each ${m.kcal} kcal, ${m.protein} P, ${m.carbs} C, ${m.fat} F`;
  };
  return stock.map((s) => recipeOfPortion(s.key) !== null
    ? `- ${s.key} (${s.name}): ${s.amount.toFixed(1)} cooked portions, ${lotsOf(s).map((l) => `${l.n.toFixed(1)} ${l.until ? `good until ${l.until}` : 'frozen'}`).join(' and ')}${each(s.key)}`
    : `- ${s.key} (${s.name}): ${Math.round(s.amount)} g, ${s.location}${s.expires ? `, good until ${s.expires < today ? `${s.expires}, PAST` : s.expires}` : ''}${outOf(s) > 5 && thawed[s.key] ? `, but ${outOf(s)} g of it is thawed and has to be cooked by ${thawed[s.key]!.until}` : ''}${s.food ? `; per 100 g ${s.food.per100.kcal} kcal, ${s.food.per100.protein} P, ${s.food.per100.carbs} C, ${s.food.per100.fat} F; ${s.food.product}, ${s.food.packLabel}${s.food.price ? `, $${s.food.price}` : ''}${restOf(s) ? `; one is open${opened[s.key] ? `, in the fridge, good until ${opened[s.key]}` : ''}` : ''}` : ''}`,
  ).join('\n');
}
