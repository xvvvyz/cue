import { randomUUID } from 'node:crypto';
import { fakeClock, setClock } from './clock.ts';
import type { Life, Planned } from './life.ts';
import { personBy } from './people.ts';

// One person using Cue for a few weeks, on a server of their own that is thrown
// away after. The server is the real one: only the clock is not, and what they do
// is written down in people.ts instead of tapped.
//   bun live.ts <person> <first day> <plans> <where to write it>

const [who = '', start = '', count = '2', out = ''] = process.argv.slice(2);
const person = personBy(who);
const wanted = Number(count);
process.env.TZ = person.tz;
fakeClock();

const { act } = await import('../src/actions.ts');
const { targets } = await import('../src/body.ts');
const { get, set, tasksBetween, weighIns } = await import('../src/db.ts');
const { readGoals } = await import('../src/goals.ts');
const { cookAround, current, startSay, startSetup, tick } = await import('../src/jobs.ts');
const { now, today } = await import('../src/now.ts');
const { addDays, daysBetween } = await import('../src/time.ts');
const { meter, noUsage } = await import('./claude.ts');
const take = await meter(() => (current().busy?.kind === 'plan' ? 'plan' : 'other'));
type Task = ReturnType<typeof tasksBetween>[number];

const plans: Planned[] = [];
const said: Life['said'] = [];
const days: Life['days'] = [];

/** Waits until nothing is being worked on, and keeps the plan if there is a new one. */
async function settle() {
  const before = get('plan');
  const { day, minute } = now();
  while (current().busy) await Bun.sleep(100);
  const planned = take('plan');
  if (!planned) return;
  const plan = get('plan') ?? null;
  const dates = Object.keys(plan?.days ?? {}).filter((d) => d >= day && JSON.stringify(plan!.days[d]) !== JSON.stringify(before?.days[d]));
  const p = get('profile')!;
  const error = get('planFailures')?.error ?? null;
  plans.push({ day, minute, asked: planned.prompts, answers: planned.answers, error, dates, want: Object.fromEntries(dates.map((d) => [d, targets(p, d)])), plan, usage: planned.usage });
  console.log(`${who}: plan ${plans.length} on ${day}, ${dates.length} days${error ? `, failed: ${error}` : ''}`);
}

const nth = () => daysBetween(start, today());
const missesNow = (kind: string) => !!person.misses?.some((m) => m.day === nth() && (m.what as string[]).includes(kind));

/** Does a task the way they would, or does not. */
function live(t: Task) {
  const at = Date.now(), id = randomUUID(), d = t.detail;
  if (missesNow(d.type === 'meal' ? d.slot : t.kind)) return act({ id, at, op: 'skip', task: t.id });
  const done = { id, at, op: 'done', task: t.id } as const;
  if (d.type === 'weigh') {
    const last = weighIns(addDays(today(), -60)).at(-1)?.kg ?? person.form.weightKg;
    return act({ ...done, weightKg: Math.round((last + (person.drift ?? 0)) * 10) / 10 });
  }
  if (d.type === 'lift') {
    const exercises = d.exercises.map((e) => ({ name: e.name, weight: e.weight, target: e.reps, reps: e.work?.map((s) => s.reps) ?? Array<number>(e.sets).fill(e.reps) }));
    return act({ ...done, lift: { startedAt: at - t.minutes * 60_000, endedAt: at, exercises } });
  }
  if (d.type === 'run') {
    const seconds = Math.round(t.minutes * 60);
    return act({ ...done, run: { startedAt: at - seconds * 1000, endedAt: at, meters: d.meters, seconds, points: [] } });
  }
  if (d.type === 'shop') {
    const none = person.soldOut?.find((s) => s.day === nth())?.what;
    return act({ ...done, missing: none ? d.items.filter((i) => none.test(i.name)).slice(0, 1).map((i) => i.food) : [] });
  }
  return act(done);
}

async function say(text: string) {
  const { day, minute } = now();
  set('reply', null);
  void startSay(text);
  await settle();
  said.push({ day, minute, text, reply: get('reply')?.text ?? null, error: current().error });
}

/** From getting up to going to bed. */
async function liveThrough(day: string) {
  const talks = (person.says ?? []).filter((s) => s.day === nth());
  // Each as it was when they came to it. Once something is done the app moves what is left.
  const seen = new Map<string, Task>();
  for (;;) {
    const next = tasksBetween(day, day).filter((t) => t.status === 'todo' && !seen.has(t.id)).sort((a, b) => a.minute - b.minute)[0];
    const talk = talks[0];
    if (talk && (!next || talk.minute <= next.minute)) {
      talks.shift();
      setClock(day, talk.minute, person.tz);
      await say(talk.text);
      continue;
    }
    if (!next) break;
    seen.set(next.id, next);
    setClock(day, Math.min(next.minute + next.minutes, 1650), person.tz);
    void cookAround(live(next));
    await settle();
  }
  days.push({ day, tasks: tasksBetween(day, day).map((t) => { const { minute, minutes, note } = seen.get(t.id) ?? t; return { ...t, minute, minutes, note }; }).sort((a, b) => a.minute - b.minute) });
}

set('tz', person.tz);
if (person.lang) set('lang', person.lang);
setClock(start, 10 * 60, person.tz);
const { form } = person;
const reading = () => readGoals({ ...form, aim: form.aim ?? '' });
// They would press the button again.
const goals = await reading().catch(reading);
void startSetup({ ...form, goals });
await settle();
const greeting = get('reply')?.text ?? null;
if (!get('profile')) throw new Error(`Setting up failed: ${current().error}`);

for (let day = start; ; day = addDays(day, 1)) {
  if (day !== start) { setClock(day, 6 * 60, person.tz); await tick(); await settle(); }
  // The last plan is looked at, not lived to its end.
  if (nth() >= 8 && (plans.filter((p) => !p.error).length >= wanted || nth() > wanted * 8)) break;
  await liveThrough(day);
}
for (let i = 0; i < 7; i++) { const day = addDays(today(), i); days.push({ day, tasks: tasksBetween(day, day) }); }

const life: Life = { person: who, model: process.env.CUE_MODEL!, start, profile: get('profile')!, greeting, plans, days, said, other: take('other')?.usage ?? noUsage() };
await Bun.write(out, JSON.stringify(life));
process.exit(0);
