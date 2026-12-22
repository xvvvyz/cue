import { checkIn, type Bought } from './actions.ts';
import { ask, type Image } from './ai.ts';
import { get, pantry, reply, taskById, tasksBetween } from './db.ts';
import { describeKitchen } from './describe.ts';
import { some } from './kitchen.ts';
import { today } from './now.ts';
import { bool, FOOD, list, maybe, num, obj, str } from './schema.ts';
import { addDays } from './time.ts';
import type { Food, ShopItem, Task } from './types.ts';

// A receipt settles a shopping trip. Claude reads the lines and says which food
// each one is; what was bought, spent, extra or missing is worked out here.

const RECEIPT = obj({
  readable: { ...bool, description: 'False when this is not a receipt, or too little of it can be read to use.' },
  lines: {
    ...list(obj({
      food: { ...str, description: 'The key from the shopping list or the kitchen this line is. A new kebab-case key when it is neither.' },
      packs: { ...num, description: 'How many packs, a whole number. For food sold by weight, how many packages, with their average weight as the pack size.' },
      price: { ...maybe(num), description: 'What one pack cost, after discounts.' },
      other: { ...maybe(FOOD), description: 'Null when it is the listed product in the listed size. Otherwise what was really bought, with its real size and nutrition: another brand or size, food sold by weight, or something not on the list.' },
    })),
    description: 'One for every food or drink on the receipt, repeated lines added together. Leave out bags, deposits, tax and everything that is not food.',
  },
  total: { ...maybe(num), description: 'What was paid for everything.' },
});

type Receipt = { readable: boolean; lines: { food: string; packs: number; price: number | null; other: Food | null }[]; total: number | null };

const SYSTEM = `You read grocery receipts for an app that knows what is in someone's kitchen. Receipts abbreviate: "ORG BNLS SKNLS CHKN THGH" is organic chicken thighs. Match each line to the shopping list first, then to food in the kitchen, and only then call it something new. A stand-in for something on the list, such as another brand of yogurt, keeps the list's key. Never invent a line. Several photos may show parts of one receipt, and can overlap.`;

const listed = (d?: Task['detail']): ShopItem[] => (d?.type === 'shop' ? d.items : []);

/** What a trip's list asked for, even once a receipt has replaced it with what was bought. */
const asked = (t: Task | null) => listed((t?.status === 'done' ? taskById(t.id)?.undo?.detail : undefined) ?? t?.detail);

/** The trip a receipt belongs to: the one named, or the nearest one from yesterday to tomorrow. */
export function tripFor(id: string | null): Task | null {
  const named = id ? taskById(id)?.task : undefined;
  if (named?.detail.type === 'shop') return named;
  const day = today();
  const trips = tasksBetween(addDays(day, -1), addDays(day, 1)).filter((t) => t.kind === 'shop' && t.status !== 'skipped');
  return trips.find((t) => t.day === day && t.status === 'todo') ?? trips.find((t) => t.day === day) ?? trips.find((t) => t.status === 'todo') ?? null;
}

export async function readReceipt(images: Image[], taskId: string | null) {
  const trip = tripFor(taskId);
  const items = asked(trip).map((i) => `- ${i.food}: ${i.packs} × ${i.product}, ${i.packLabel}${i.price ? `, about $${i.price} each` : ''}`);
  const { value } = await ask<Receipt>({
    system: SYSTEM, schema: RECEIPT, images, effort: 'low',
    prompt: `Shopping list:\n${items.join('\n') || 'None.'}\n\nIn the kitchen:\n${describeKitchen(today())}`,
  });
  // Read again: the trip may have been ticked off while Claude was reading.
  return settle(value, trip && (taskById(trip.id)?.task ?? null));
}

/** Puts a read receipt into the kitchen. Returns what the store did not have. */
export function settle(r: Receipt, trip: Task | null) {
  const foods = { ...Object.fromEntries(pantry().flatMap((s) => (s.food ? [[s.key, s.food]] : []))), ...get('plan')?.foods };
  const bought = new Map<string, Bought>();
  for (const l of r.readable ? r.lines : []) {
    const base = l.other ?? foods[l.food];
    if (!base || !(base.packGrams > 0) || !(l.packs > 0)) continue;
    const packs = Math.max(1, Math.round(l.packs));
    const had = bought.get(l.food);
    bought.set(l.food, had ? { ...had, packs: had.packs + packs } : { food: { ...base, key: l.food, price: l.price ?? base.price }, packs });
  }
  if (!bought.size) throw new Error('That receipt couldn’t be read. Try again with it flat and in good light.');

  const wanted = asked(trip);
  const found = wanted.filter((i) => bought.has(i.food)).length;
  // A few things from the list do not end the trip: the rest stays on it. And once a trip
  // is over, a receipt for mostly other things is from another one.
  const settles = trip !== null && found * 2 >= (trip.status === 'done' ? bought.size : wanted.length);
  const extras = [...bought.values()].filter((b) => !wanted.some((i) => i.food === b.food.key)).map((b) => b.food.name);
  // A second photo of the same receipt has no news about what the first one already lacked.
  const had = new Set(listed(trip?.detail).map((i) => i.food));
  const missing = settles ? wanted.filter((i) => !bought.has(i.food) && had.has(i.food)).map((i) => i.name) : [];

  checkIn(settles ? trip : null, [...bought.values()]);
  reply([
    `${bought.size} ${bought.size === 1 ? 'thing is' : 'things are'} in your kitchen${r.total ? `, for $${r.total.toFixed(2)}` : ''}.`,
    settles && extras.length ? `Extra: ${some(extras)}.` : '',
    missing.length ? `No ${some(missing)}, so I’m changing the meals that need it.` : '',
    trip?.status === 'todo' && !settles ? 'The rest is still on your list.' : '',
  ].filter(Boolean).join(' '));
  return missing;
}
