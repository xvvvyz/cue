import type { Lacking } from './actions.ts';
import { copyDb, db, get, reply, set } from './db.ts';
import { forgetBefore, stopAsking, type Image } from './ai.ts';
import { now, shoppingDay, today } from './now.ts';
import { planAhead } from './planner.ts';
import { dropSpoiled } from './kitchen.ts';
import { progress, tell } from './progress.ts';
import { readReceipt } from './receipt.ts';
import { say } from './say.ts';
import { setUp, type SetupForm } from './setup.ts';
import { carryOver, layOut, useUp } from './tasks.ts';
import { daysBetween } from './time.ts';
import { plans } from './types.ts';
import { words } from './words.ts';

// Work that takes Claude a while. One thing at a time: each changes the plan
// the next one reads. The phone sees `busy` and asks again until it clears.

/** `brief`: setting up without food, which is the part that takes minutes. */
type Busy = { kind: 'setup' | 'plan' | 'say' | 'receipt'; since: number; brief?: boolean };
let busy: Busy | null = null;
let error: string | null = null;
let queue: Promise<unknown> = Promise.resolve();
const waiting: Busy[] = [];
/** Counts how often they started over. What was asked before that is nobody's any more. */
let life = 0;

/** What a phone asked for. */
type Job =
  | { kind: 'setup'; form: SetupForm }
  | { kind: 'plan'; reason: string }
  | { kind: 'say'; text: string; images: Image[]; pdfs: Image[] }
  | { kind: 'receipt'; images: Image[]; task: string | null };

export const current = () => ({ busy: busy ? { ...busy, ...progress(), usual: busy.brief ? 30 : get('planTook') ?? 240 } : waiting[0] ?? null, error });
export const clearError = () => { error = null; };

function run(kind: Busy['kind'], work: () => Promise<unknown>, brief = false) {
  const job: Busy = { kind, since: Date.now(), brief }, mine = life;
  waiting.push(job);
  error = null;
  queue = queue.then(async () => {
    if (mine !== life) return;
    waiting.splice(waiting.indexOf(job), 1);
    busy = { ...job, since: Date.now() };
    tell(null);
    console.log(`${kind}: started`);
    try {
      await work();
      console.log(`${kind}: done in ${Math.round((Date.now() - busy.since) / 1000)} s`);
    } catch (e) {
      if (mine !== life) return;
      error = (e as Error).message;
      // The newest message is the one to show.
      set('reply', null);
      console.error(`${kind}: failed:`, error);
    } finally {
      if (mine === life) {
        tell(null);
        busy = null;
      }
    }
  });
  return queue;
}

/** Takes something on. It is on record until it is done, so a restart in the middle of it does not lose it. */
function take(job: Job, id = Number(db.query('INSERT INTO jobs (input) VALUES (?)').run(JSON.stringify(job)).lastInsertRowid)) {
  return run(job.kind, async () => {
    db.query('UPDATE jobs SET tries = tries + 1 WHERE id = ?').run(id);
    try { await work(job, id); } finally { db.query('DELETE FROM jobs WHERE id = ?').run(id); }
  }, job.kind === 'setup' && !job.form.parts.includes('food'));
}

async function work(job: Job, id: number) {
  if (job.kind === 'setup') {
    tell('read');
    await setUp(job.form);
    layOut();
    // The person is there now, and after a restart only the food is missing.
    db.query('UPDATE jobs SET input = ? WHERE id = ?').run(JSON.stringify({ kind: 'plan', reason: '' } satisfies Job), id);
    // Still one wait to them, so the clock runs on.
    busy = { kind: 'plan', since: busy!.since };
    await plan(shoppingDay());
  } else if (job.kind === 'plan') {
    await plan(shoppingDay(), job.reason);
    // The days at home before a trip can be few. The trip follows at once, so it is not left empty.
    if (runsOut()) await plan(nextShop());
  } else if (job.kind === 'say') {
    const { replan, receipt } = await say(job.text, job.images, job.pdfs);
    if (receipt) void startReceipt(job.images, null);
    if (replan) void startPlan(replan);
  } else {
    void cookAround({ missing: await readReceipt(job.images, job.task) });
  }
}

/** Goes on with what the last run of the server did not get to. What it was twice in the middle of may be what stopped it. */
export function pickUp() {
  for (const { id, input, tries } of db.query<{ id: number; input: string; tries: number }, []>('SELECT * FROM jobs ORDER BY id').all()) {
    if (tries < 2) { void take(JSON.parse(input), id); continue; }
    db.query('DELETE FROM jobs WHERE id = ?').run(id);
    reply(words().claude.cutOff);
  }
}

/** Drops everything taken on, for someone who starts over. */
export function dropJobs() {
  life++;
  db.exec('DELETE FROM jobs');
  stopAsking();
  forgetBefore(Infinity);
  tell(null);
  waiting.length = 0;
  busy = null;
  error = null;
  queue = Promise.resolve();
}

export const planning = () => busy?.kind === 'plan' || busy?.kind === 'setup' || waiting.some((w) => w.kind === 'plan' || w.kind === 'setup');

/** Whether there is food to plan at all. */
const eats = () => { const p = get('profile'); return !!p && plans(p, 'food'); };

async function plan(shop: string, reason = '') {
  if (!eats()) return;
  const from = busy?.since ?? Date.now(), before = get('plan')?.end, mine = life;
  const failed = (error: string) => set('planFailures', { count: (get('planFailures')?.count ?? 0) + 1, at: Date.now(), error });
  try {
    await planAhead(shop, reason);
    const less = useUp();
    if (less) set('plan', less);
    set('planTook', Math.round((Date.now() - from) / 1000));
    // One that ends as soon as the last would be asked for again at every tick.
    if (runsOut() && get('plan')?.end === before) failed(''); else set('planFailures', null);
  } catch (e) {
    if (mine === life) failed((e as Error).message);
    throw e;
  } finally {
    if (mine === life) layOut();
  }
}

/** What is planned ends today or tomorrow, so what follows is due. */
const runsOut = () => { const p = get('plan'); return !!p && daysBetween(today(), p.end) <= 1; };
const nextShop = () => { const p = get('plan'); return p && p.end >= shoppingDay() ? p.end : shoppingDay(); };

export const startSetup = (form: SetupForm) => take({ kind: 'setup', form });
export const startPlan = (reason = '') => take({ kind: 'plan', reason });
export const startSay = (text: string, images: Image[] = [], pdfs: Image[] = []) => take({ kind: 'say', text, images, pdfs });
export const startReceipt = (images: Image[], task: string | null) => take({ kind: 'receipt', images, task });

let lastDay = '';

/** Every few minutes: turn the day over, plan ahead, and pick up what the watch has. */
export async function tick() {
  if (!get('profile')) return;
  const { day, minute } = now();
  if (day !== lastDay) {
    // The day goes on without a backup.
    try { copyDb(); forgetBefore(Date.now() - 24 * 3_600_000); } catch (e) { console.error('backup:', e); }
    dropSpoiled(day);
    const moved = carryOver();
    if (moved) set('plan', moved);
    const less = useUp();
    if (less) set('plan', less);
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

/** What the store did not have, or what waits for a shop put off, handed to Claude to cook around. */
export function cookAround({ missing, isLate }: Lacking) {
  if (!missing.length) return;
  const list = missing.join(', ');
  return startSay(isLate
    ? `I can't get to the store today. I'll go tomorrow. Until then I don't have: ${list}. Swap the meals before that which need it for something I can make with what I have. Leave the shopping and the meals after it as they are.`
    : `I'm back from the store. They didn't have: ${list}. Swap the meals that need it for something I can make with what I have.`);
}
