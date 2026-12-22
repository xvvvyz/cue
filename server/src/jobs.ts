import { get, set } from './db.ts';
import type { Image } from './ai.ts';
import { now, today } from './now.ts';
import { planAhead } from './planner.ts';
import { progress, tell } from './progress.ts';
import { readReceipt } from './receipt.ts';
import { say } from './say.ts';
import { setUp, type SetupForm } from './setup.ts';
import { carryOver, layOut } from './tasks.ts';
import { addDays, daysBetween } from './time.ts';
import { plans } from './types.ts';

// Work that takes Claude a while. One thing at a time: each changes the plan
// the next one reads. The phone sees `busy` and asks again until it clears.

/** `brief`: setting up without food, which is the part that takes minutes. */
type Busy = { kind: 'setup' | 'plan' | 'say' | 'receipt'; since: number; brief?: boolean };
let busy: Busy | null = null;
let error: string | null = null;
let queue: Promise<unknown> = Promise.resolve();
const waiting: Busy[] = [];

export const current = () => ({ busy: busy ? { ...busy, ...progress(), usual: busy.brief ? 30 : get('planTook') ?? 240 } : waiting[0] ?? null, error });
export const clearError = () => { error = null; };

function run(kind: Busy['kind'], work: () => Promise<unknown>, brief = false) {
  const job: Busy = { kind, since: Date.now(), brief };
  waiting.push(job);
  error = null;
  queue = queue.then(async () => {
    waiting.splice(waiting.indexOf(job), 1);
    busy = { ...job, since: Date.now() };
    tell(null);
    console.log(`${kind}: started`);
    try {
      await work();
      console.log(`${kind}: done in ${Math.round((Date.now() - busy.since) / 1000)} s`);
    } catch (e) {
      error = (e as Error).message;
      // The newest message is the one to show.
      set('reply', null);
      console.error(`${kind}: failed:`, error);
    } finally {
      tell(null);
      busy = null;
    }
  });
  return queue;
}

export const planning = () => busy?.kind === 'plan' || busy?.kind === 'setup' || waiting.some((w) => w.kind === 'plan' || w.kind === 'setup');

/** Whether there is food to plan at all. */
const eats = () => { const p = get('profile'); return !!p && plans(p, 'food'); };

async function plan(shop: string, reason = '') {
  if (!eats()) return;
  const from = busy?.since ?? Date.now();
  try {
    await planAhead(shop, reason);
    set('planTook', Math.round((Date.now() - from) / 1000));
    set('planFailures', null);
  } catch (e) {
    set('planFailures', { count: (get('planFailures')?.count ?? 0) + 1, at: Date.now(), error: (e as Error).message });
    throw e;
  } finally {
    layOut();
  }
}

/** The first day there is still time to shop. */
function shoppingDay() {
  const { day, minute } = now();
  return minute < 18 * 60 ? day : addDays(day, 1);
}

export function startSetup(form: SetupForm) {
  // A setup that has the person but not the food only needs its second half again.
  return run('setup', async () => {
    tell('read');
    await setUp(form);
    layOut();
    // Still one wait to the person, so the clock runs on.
    busy = { kind: 'plan', since: busy!.since };
    await plan(shoppingDay());
  }, !form.parts.includes('food'));
}

/** What is planned ends today or tomorrow, so what follows is due. */
const runsOut = () => { const p = get('plan'); return !!p && daysBetween(today(), p.end) <= 1; };
const nextShop = () => { const p = get('plan'); return p && p.end >= shoppingDay() ? p.end : shoppingDay(); };

export const startPlan = (reason = '') => run('plan', async () => {
  await plan(shoppingDay(), reason);
  // The days at home before a trip can be few. The trip follows at once, so it is not left empty.
  if (runsOut()) await plan(nextShop());
});

export function startSay(text: string, images: Image[] = [], pdfs: Image[] = []) {
  return run('say', async () => {
    const { replan, receipt } = await say(text, images, pdfs);
    if (receipt) void startReceipt(images, null);
    if (replan) void startPlan(replan);
  });
}

export function startReceipt(images: Image[], task: string | null) {
  return run('receipt', async () => {
    const missing = await readReceipt(images, task);
    if (missing.length) void cookAround(missing);
  });
}

let lastDay = '';

/** Every few minutes: turn the day over, plan ahead, and pick up what the watch has. */
export async function tick() {
  if (!get('profile')) return;
  const { day, minute } = now();
  if (day !== lastDay) {
    const moved = carryOver();
    if (moved) set('plan', moved);
    layOut();
    lastDay = day;
  }
  const p = get('plan');
  const failed = get('planFailures');
  const wait = failed ? Math.min(6 * 3_600_000, 15 * 60_000 * 2 ** (failed.count - 1)) : 0;
  if (eats() && !planning() && minute > 5 * 60 && (!failed || Date.now() - failed.at > wait)) {
    // Two days ahead, so the next list is ready before the last day, which is the one to shop on.
    if (!p) void run('plan', () => plan(shoppingDay()));
    else if (runsOut()) void run('plan', () => plan(nextShop()));
  }
}

/** What the store did not have, handed to Claude to cook around. */
export function cookAround(missing: string[]) {
  return startSay(`I'm back from the store. They didn't have: ${missing.join(', ')}. Swap the meals that need it for something I can make with what I have.`);
}
