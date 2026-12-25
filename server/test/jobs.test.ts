import { afterAll, beforeEach, describe, expect, mock, setSystemTime, test } from 'bun:test';
process.env.NODE_ENV = 'test';
process.env.TZ = 'America/Los_Angeles';
const token = process.env.CLAUDE_CODE_OAUTH_TOKEN;
process.env.CLAUDE_CODE_OAUTH_TOKEN = 'a stand-in';

// What the server takes on for Claude, with a stand-in that answers what a test says.
let answer: (prompt: string) => unknown = () => ({});
let hold: Promise<void> | null = null;
const asked: string[] = [];
mock.module('@anthropic-ai/claude-agent-sdk', () => ({
  async *query({ prompt, options }: { prompt: AsyncIterable<{ message: { content: { text?: string }[] } }>; options: { abortController: AbortController } }) {
    let text = '';
    for await (const m of prompt) text = m.message.content.at(-1)!.text!;
    asked.push(text);
    const stop = new Promise<never>((_, no) => options.abortController.signal.addEventListener('abort', () => no(new Error('aborted'))));
    stop.catch(() => {});
    if (hold) await Promise.race([hold, stop]);
    yield { type: 'result', subtype: 'success', is_error: false, structured_output: answer(text), session_id: 's' };
  },
}));

const { db, get, pantry, putStock, set, taskById, tasksBetween } = await import('../src/db.ts');
const { act } = await import('../src/actions.ts');
const { planAway } = await import('../src/away.ts');
const { putPortions } = await import('../src/kitchen.ts');
const { layOut } = await import('../src/tasks.ts');
const { putTrip } = await import('../src/trips.ts');
const { current, pickUp, planning, startPlan, startSay, tick } = await import('../src/jobs.ts');
const { state, wipe } = await import('../src/state.ts');
const { defaultProgram } = await import('../src/training.ts');
import type { Plan, Profile, Trip } from '../src/types.ts';

const person: Profile = {
  sex: 'male', birthYear: 1992, heightCm: 180, weightKg: 80, units: 'imperial', goal: 'recomp', wake: 390, sleepNeed: 480,
  work: { days: [1, 2, 3, 4, 5], start: 540, end: 1020 }, train: 'evening', liftsPerWeek: 3, runsPerWeek: 0, weeklyRunKm: 0, shopDay: 0,
  zip: '12345', stores: '', food: '', kitchen: '', notes: [], restUntil: null, kcalOffset: 0,
};
const trip = (id: string, leave: string, back: string): Trip => ({ id, place: id, leave, back, gym: 'none', kitchen: false, forWork: false, notes: '' });
const SLOTS = ['breakfast', 'lunch', 'snack', 'dinner'];

/** Whatever dates are asked for, with four meals that add up. */
function plan(prompt: string) {
  const [kcal, protein, carbs, fat] = prompt.match(/([\d,]+) kcal, (\d+) g protein, (\d+) g carbohydrate, (\d+) g fat/)!.slice(1).map((n) => Number(n.replace(',', ''))) as [number, number, number, number];
  const lines = [...prompt.matchAll(/^- (\d{4}-\d\d-\d\d) \w+: (.*)$/gm)].map((m) => ({ date: m[1]!, line: m[2]! }));
  if (/away from/.test(prompt) && /staying in/.test(prompt)) {
    return { meals: lines.flatMap(({ date, line }) => SLOTS.filter((s) => line.includes(`${s} at`)).map((slot) => ({ date, slot, name: slot, where: 'Any', order: [], steps: [], macros: { kcal: kcal / 4, protein: protein / 4, carbs: carbs / 4, fat: fat / 4 } }))) };
  }
  return {
    store: { name: 'Store', address: '', why: '' }, market: null, weeknight: 60, dayOff: 60, extras: [], prep: [],
    foods: [{ key: 'mix', name: 'Mix', product: 'Mix', packGrams: 5000, packLabel: '5 kg', price: 5, section: 'Pantry', location: 'pantry', shelfLifeDays: 300, openDays: null, thaw: false, season: false, per100: { kcal: kcal / 10, protein: protein / 10, carbs: carbs / 10, fat: fat / 10 } }],
    recipes: SLOTS.map((id) => ({ id, name: id, minutes: 5, batch: false, ingredients: [{ food: 'mix', grams: 250, qty: 250, unit: 'g' }], steps: [], serve: '', storage: '' })),
    days: lines.filter(({ line }) => !line.includes('SHOPPING DAY')).map(({ date }) => ({ date, meals: SLOTS.map((s) => ({ slot: s, recipe: s, servings: 1 })) })),
  };
}
const settled = async () => { do await Bun.sleep(1); while (current().busy); };

beforeEach(() => {
  db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM pantry; DELETE FROM jobs');
  setSystemTime(new Date('2026-12-22T10:00:00-08:00'));
  asked.length = 0; hold = null; answer = plan;
  set('tz', 'America/Los_Angeles'); set('profile', person); set('program', defaultProgram('lb'));
});
afterAll(() => { process.env.CLAUDE_CODE_OAUTH_TOKEN = token; setSystemTime(); });

test('what they take along on a trip comes from the kitchen', async () => {
  const food = { key: 'nuts', name: 'Nuts', product: 'Nuts', packGrams: 500, packLabel: '500 g', price: 5, section: 'Pantry', location: 'pantry' as const, shelfLifeDays: 300, per100: { kcal: 600, protein: 20, carbs: 10, fat: 50 } };
  putStock({ key: 'nuts', name: 'Nuts', amount: 200, location: 'pantry', expires: null, food });
  putPortions('portion:bowl', 'Bowl', [{ n: 2, until: '2026-12-25' }]);
  const bowl = { id: 'bowl', name: 'Bowl', minutes: 40, batch: true, ingredients: [], steps: [], serve: '', storage: 'fridge' };
  set('plan', { start: '2026-12-22', end: '2026-12-22', store: { name: '', address: '', why: '' }, shops: [], foods: {}, recipes: { bowl }, days: {}, prep: [] });
  const away = { ...trip('Chicago', '2026-12-23', '2026-12-26'), kitchen: false };
  putTrip(away);
  answer = (prompt) => {
    const it = plan(prompt) as { meals: { date: string; slot: string; home?: object[] }[] };
    for (const m of it.meals) if (m.slot === 'lunch') m.home = [{ key: 'portion:bowl', amount: 1 }, { key: 'nuts', amount: 900 }, { key: 'gone', amount: 5 }];
    return it;
  };
  await planAway(away, '2026-12-23');
  layOut();
  const use = (id: string) => { const d = taskById(id)!.task.detail; return d.type === 'meal' ? d.use : null; };
  expect(use('2026-12-23:lunch')).toEqual({ 'portion:bowl': 1, nuts: 200 });
  expect(use('2026-12-24:lunch')).toEqual({});
  // One is eaten on the way, so only the other has to be frozen before they go.
  const left = tasksBetween('2026-12-22', '2026-12-22').find((t) => t.kind === 'freeze');
  expect(left!.detail).toMatchObject({ ice: { 'portion:bowl': 1 } });
  expect(tasksBetween('2026-12-22', '2026-12-29').some((t) => t.kind === 'shop')).toBe(false);
  act({ id: 'x1', at: Date.now(), op: 'done', task: '2026-12-23:lunch' });
  expect(pantry().map((s) => [s.key, s.amount])).toEqual([['portion:bowl', 1]]);
});

describe('work for Claude', () => {
  test('a week is planned and written down', async () => {
    void startPlan(); await settled();
    expect(current().error).toBeNull();
    expect(Object.keys(get('plan')!.days)).toContain('2026-12-23');
    expect(db.query('SELECT * FROM jobs').all()).toEqual([]);
  });

  test('cooking ahead for meals a new plan has dropped is dropped too', async () => {
    void startPlan(); await settled();
    const old = get('plan')!, box = { ...Object.values(old.recipes)[0]!, id: 'box', batch: true };
    const cook = (id: string, recipe: string | null) => ({ id, day: '2026-12-22', title: id, minutes: 10, recipe, servings: recipe ? 3 : 0, steps: [] });
    set('plan', { ...old, recipes: { ...old.recipes, box }, prep: [cook('batch', 'box'), cook('soak', null)], days: { ...old.days, '2026-12-24': [{ slot: 'lunch', recipe: 'box', servings: 1 }] } });
    // Too late to shop today, so today is still of the old one.
    setSystemTime(new Date('2026-12-22T19:00:00-08:00'));
    void startPlan('No more meal prep.'); await settled();
    expect(get('plan')!.prep.map((x) => x.id)).toEqual(['soak']);
  });

  test('with an empty kitchen the first meals are bought', async () => {
    void startPlan(); await settled();
    const first = get('plan')!;
    const day = '2026-12-22', dinner = [{ slot: 'dinner' as const, recipe: Object.keys(first.recipes)[0]!, servings: 1 }];
    const bought = () => tasksBetween(day, '2026-12-28').filter((t) => t.kind === 'meal' && t.title.startsWith('Buy ')).map((t) => t.id);
    set('plan', { ...first, start: day, days: { ...first.days, [day]: dinner } });
    layOut();
    // Breakfast was over before there was a plan.
    expect(bought()).toEqual([`${day}:lunch`, `${day}:snack`]);
    set('plan', { ...first, start: '2026-12-20', days: { ...first.days, [day]: dinner } });
    layOut();
    expect(bought()).toEqual([]);
  });

  test('what was changed while it was planned stays changed', async () => {
    void startPlan(); await settled();
    set('plan', { ...get('plan')!, days: { ...get('plan')!.days, '2026-12-22': [{ slot: 'dinner', recipe: Object.keys(get('plan')!.recipes)[0]!, servings: 1 }] } });
    let go = () => {};
    hold = new Promise((r) => { go = r; });
    void startPlan('Something else.'); await Bun.sleep(1);
    set('plan', { ...get('plan')!, shops: ['2026-12-22', '2026-12-26'], prep: [{ id: 'x+', day: '2026-12-22', title: 'Put off', minutes: 10, recipe: null, servings: 0, steps: [] }] });
    go(); await settled();
    expect(get('plan')!.prep.map((x) => x.title)).toContain('Put off');
  });

  test('starting over ends it, and nothing of it comes back', async () => {
    let go = () => {};
    hold = new Promise((r) => { go = r; });
    void startPlan(); void startSay('I had a burger.'); await Bun.sleep(1);
    expect(planning()).toBe(true);
    wipe();
    expect(planning()).toBe(false);
    go(); await settled();
    expect([get('plan'), get('planFailures'), current().error, current().busy]).toEqual([null, null, null, null]);
    expect(asked).toHaveLength(1);
    expect(state().ready).toBe(false);
  });

  test('a restart goes on with it, and gives up on what stopped it twice', async () => {
    const put = (tries: number) => db.query('INSERT INTO jobs (input, tries) VALUES (?, ?)').run(JSON.stringify({ kind: 'plan', reason: 'They are allergic to nuts.' }), tries);
    put(1);
    pickUp(); await settled();
    expect(asked[0]).toContain('allergic to nuts');
    expect(get('plan')).not.toBeNull();
    put(2); asked.length = 0;
    pickUp();
    expect(get('reply')!.text).toContain('stopped');
    expect([asked.length, db.query('SELECT * FROM jobs').all().length]).toEqual([0, 0]);
  });

  test('home from one trip on the eve of the next, the next one is planned, once', async () => {
    setSystemTime(new Date('2026-12-27T19:00:00-08:00'));
    set('trips', [trip('a', '2026-12-20', '2026-12-27'), trip('b', '2026-12-28', '2027-01-03')]);
    set('plan', { start: '2026-12-20', end: '2026-12-27', store: { name: '', address: '', why: '' }, shops: [], foods: {}, recipes: {}, days: {}, prep: [] } satisfies Plan);
    void startPlan('A new trip.'); await settled();
    expect(Object.keys(get('plan')!.days)).toContain('2026-12-28');
    const calls = asked.length;
    for (let i = 0; i < 5; i++) { await tick(); await settled(); }
    expect(asked).toHaveLength(calls);
  });

  test('a plan that gets nowhere is not asked for at every tick', async () => {
    setSystemTime(new Date('2026-12-26T19:00:00-08:00'));
    set('trips', [trip('a', '2026-12-20', '2026-12-27')]);
    set('plan', { start: '2026-12-20', end: '2026-12-27', store: { name: '', address: '', why: '' }, shops: [], foods: {}, recipes: {}, days: {}, prep: [] } satisfies Plan);
    for (let i = 0; i < 5; i++) { await tick(); await settled(); }
    expect(asked.length).toBeLessThan(3);
  });
});
