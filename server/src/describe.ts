import { age, ironFor } from './body.ts';
import { pantry } from './db.ts';
import { describeRaces } from './goals.ts';
import { plans, type Profile } from './types.ts';

// The person and their kitchen, in words for Claude.

export function describePerson(p: Profile, day: string) {
  return [
    `${age(p, day)}-year-old ${p.sex}, ${Math.round(p.heightCm)} cm${p.weightKg ? `, ${p.weightKg.toFixed(1)} kg` : ''}. Goal: ${{ lose: 'lose fat', recomp: 'lose fat slowly while gaining muscle', maintain: 'maintain', gain: 'gain muscle' }[p.goal]}.`,
    ...(p.aim ? [`In their words: ${p.aim}`] : []),
    ...describeRaces(p.units, day).map((r) => `Training for: ${r}.`),
    `Lives in ZIP ${p.zip || '(not given)'}. Uses ${p.units} units.`,
    ...(plans(p, 'food') ? [
      `Stores: ${p.stores || 'no preference'}.`,
      `Food they like, dislike and cannot eat: ${p.food || 'nothing said'}.`,
      `Kitchen and time to cook: ${p.kitchen || 'an ordinary kitchen, 20 minutes on a weeknight'}.`,
    ] : []),
    ...(p.notes.length ? [`Learned since:\n${p.notes.map((n) => `- ${n}`).join('\n')}`] : []),
  ].join('\n');
}

/** What someone needs more of than the usual plan has. */
export function describeNeeds(p: Profile, day: string) {
  const iron = ironFor(p, day);
  return iron === null ? '' : `\nIron: ${iron} mg a day. Every day has something rich in it (beef, mussels, sardines, lentils, beans, tofu, fortified oats), and what comes from plants goes with something rich in vitamin C.`;
}

export function describeKitchen(today: string) {
  const stock = pantry();
  if (!stock.length) return 'Nothing.';
  return stock.map((s) => s.key.startsWith('portion:')
    ? `- ${s.name}: ${s.amount.toFixed(1)} cooked portions (${s.key}), ${s.expires ? `good until ${s.expires}` : ''}`
    : `- ${s.key} (${s.name}): ${Math.round(s.amount)} g, ${s.location}${s.expires ? `, good until ${s.expires < today ? `${s.expires}, PAST` : s.expires}` : ''}${s.food ? `; per 100 g ${s.food.per100.kcal} kcal, ${s.food.per100.protein} P, ${s.food.per100.carbs} C, ${s.food.per100.fat} F; ${s.food.product}, ${s.food.packLabel}` : ''}`,
  ).join('\n');
}
