import { afterEach, beforeEach, describe, expect, setSystemTime, test } from 'bun:test';
process.env.NODE_ENV = 'test';
process.env.TZ = 'America/Los_Angeles';
/** Always the same moment, so that nothing depends on when the tests are run. */
const clock = () => setSystemTime(new Date('2026-12-22T10:00:00-08:00'));
clock();
const { db, get, healthSince, once, pantry, putStock, putTask, putWeight, putWorkout, set, tasksBetween, weighIns, workoutsSince, taskById } = await import('../src/db.ts');
const { act } = await import('../src/actions.ts');
const { changeCycle, cycleNow, daysOf, extraOn, hear, isRough, periods, phaseOn, trendDays } = await import('../src/cycle.ts');
const { lifting } = await import('../src/lifts.ts');
const gate = await import('../src/devices.ts');
const { changeProfile } = await import('../src/profile.ts');
const { logApple } = await import('../src/watch.ts');
const { personOn, riseFor } = await import('../src/trips.ts');
const { cleanGoals } = await import('../src/goals.ts');
const { setUp } = await import('../src/setup.ts');
const { state, wipe } = await import('../src/state.ts');
const { targets, weightTrend, adaptedOffset, readiness, bedtime, needsClearance, headsUp, needs } = await import('../src/body.ts');
const { describeKitchen, describePerson } = await import('../src/describe.ts');
const { amount, buy, consume, goodOf, isChilled, isFrozen, isNeverFrozen, isRaw, lotsOf, mass, fillIn, putPortions, dropSpoiled, fraction, macrosOf, shopping, some } = await import('../src/kitchen.ts');
const { dayState, describeRewards, outline, rewards, streak } = await import('../src/rewards.ts');
const { dayShape, isAtWork } = await import('../src/day.ts');
const { now } = await import('../src/now.ts');
const { carryOver, layOut, useUp } = await import('../src/tasks.ts');
const { merge, resize, SLOTS } = await import('../src/plan.ts');
const planner = await import('../src/planner.ts'), { period } = planner;
/** All of them, whether they can be lived with or not. */
const problems = (...asked: Parameters<typeof planner.problems>) => { const { fatal, minor } = planner.problems(...asked); return [...fatal, ...minor]; };
const { settle, tripFor } = await import('../src/receipt.ts');
const { cleanProgram } = await import('../src/program.ts');
const { apply } = await import('../src/say.ts');
const { addDays, isHoliday, moment, range } = await import('../src/time.ts');
const { langOf, words } = await import('../src/words.ts');
const { advance, afterBreak, assume, deloadWeek, defaultProgram, easeBack, nextLift, planTraining, warmups, runDetail } = await import('../src/training.ts');
import { history } from '../src/state.ts';
import { tweakedLift, tweakedRun } from '../src/tweaks.ts';
import type { Food, LiftDetail, Plan, Profile, Warmup } from '../src/types.ts';

const person: Profile = {
  sex: 'male', birthYear: 1992, heightCm: 180, weightKg: 80, units: 'imperial', goal: 'recomp', wake: 390, sleepNeed: 480,
  work: { days: [1, 2, 3, 4, 5], start: 540, end: 1020 }, train: 'evening', liftsPerWeek: 3, runsPerWeek: 3, weeklyRunKm: 20, shopDay: 0,
  zip: '12345', stores: '', food: '', kitchen: '', notes: [], restUntil: null, kcalOffset: 0,
};
const food = (key: string, packGrams: number, kcal = 100, protein = 10): Food => ({
  key, name: key, product: `Brand ${key}`, packGrams, packLabel: `${packGrams} g`, price: 4, section: 'Dairy', location: 'fridge', shelfLifeDays: 10, per100: { kcal, protein, carbs: 10, fat: 2 },
});
const count = (m: Map<string, { lift: boolean; run: unknown }>, k: 'lift' | 'run') => [...m.values()].filter((s) => s[k]).length;

describe('time', () => {
  test('a day rolls over at 4 am', () => {
    expect(moment(Date.parse('2026-12-23T08:30:00Z'), 'America/Los_Angeles')).toEqual({ day: '2026-12-22', minute: 1470 });
    expect(moment(Date.parse('2026-12-23T12:00:00Z'), 'America/Los_Angeles')).toEqual({ day: '2026-12-23', minute: 240 });
  });
});

describe('body', () => {
  test('targets add up and never starve', () => {
    const t = targets(person, '2026-12-22');
    expect(Math.abs(t.protein * 4 + t.carbs * 4 + t.fat * 9 - t.kcal)).toBeLessThan(20);
    expect(t.kcal).toBeGreaterThan(2200);
    expect(targets({ ...person, goal: 'lose', kcalOffset: -500, weightKg: 50 }, '2026-12-22').kcal).toBeGreaterThanOrEqual(1500);
  });
  test('calories follow the scale, slowly', () => {
    const weights = range('2026-12-01', '2026-12-22').map((day, i) => ({ day, kg: 80 + i * 0.05 }));
    const trend = weightTrend(weights, '2026-12-22')!;
    expect(trend).toBeCloseTo(0.35, 2);
    expect(adaptedOffset(person, trend, '2026-12-22')).toBe(-150);
    expect(adaptedOffset({ ...person, limits: { gentle: false, noDeficit: true, extraKcal: 0, maxProtein: null, maxCarbs: null } }, trend, '2026-12-22')).toBe(0);
    expect(weightTrend(weights.slice(-2), '2026-12-22')).toBeNull();
  });
  test('health comes before the goal', () => {
    const day = '2026-12-22', cut = { ...person, goal: 'lose' as const }, none = { gentle: false, noDeficit: false, extraKcal: 0, maxProtein: null, maxCarbs: null };
    const kept = targets({ ...person, goal: 'maintain' }, day).kcal;
    expect(targets({ ...cut, limits: { ...none, noDeficit: true, extraKcal: 400 } }, day).kcal).toBe(kept + 400);
    expect(targets({ ...cut, birthYear: 2010 }, day).kcal).toBeGreaterThan(targets(cut, day).kcal * 1.2);
    expect(targets({ ...person, limits: { ...none, maxProtein: 60 } }, day).protein).toBe(60);
    const keto = targets({ ...person, limits: { ...none, maxCarbs: 50 } }, day);
    expect(keto.carbs).toBe(50);
    expect(Math.abs(keto.protein * 4 + keto.carbs * 4 + keto.fat * 9 - keto.kcal)).toBeLessThan(20);
  });
  test('a bad night shows, and tonight starts earlier', () => {
    const night = [{ day: '2026-12-22', sleepMinutes: 300 }];
    expect(readiness(person, night, '2026-12-22')?.level).toBe('low');
    expect(readiness(person, [], '2026-12-22')).toBeNull();
    expect(bedtime(person) - bedtime(person, night, '2026-12-22')).toBe(30);
  });
});

describe('cycle', () => {
  const today = '2026-12-22';
  const bled = (from: string, n = 5) => range(from, addDays(from, n - 1)).map((day) => ({ day, flow: 3 }));
  const start = (...from: string[]) => changeCycle({ on: true, imported: from.flatMap((d) => bled(d)) });
  beforeEach(() => { db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM health'); set('profile', { ...person, sex: 'female' }); });

  test('days of bleeding become periods', () => {
    const days = Object.fromEntries([...bled('2026-10-01', 3), { day: '2026-10-06', flow: 2 }, { day: '2026-10-12', flow: 3 }, { day: '2026-10-28', flow: 1 }, ...bled('2026-10-30')].map((d) => [d.day, d]));
    expect(periods(days)).toEqual([{ from: '2026-10-01', to: '2026-10-06' }, { from: '2026-10-30', to: '2026-11-03' }]);
  });
  test('the phases follow the length of the cycles', () => {
    start('2026-09-20', '2026-10-20', '2026-11-19');
    expect(cycleNow(today)).toMatchObject({ day: 34, length: 30, next: '2026-12-19', late: null, phase: 'second', bleeding: 5 });
    start('2026-12-15');
    expect(cycleNow(today)).toMatchObject({ day: 8, length: 30, next: '2027-01-14', phase: 'first' });
    expect(phaseOn('2026-12-30', today)).toBe('first');
    expect(phaseOn('2026-12-31', today)).toBe('second');
    expect(phaseOn('2027-01-14', today)).toBe('period');
    expect(extraOn('2027-01-05', today)).toBe(100);
    expect(trendDays(today)).toBe(30);
  });
  test('nothing is guessed when there is nothing to go by', () => {
    start('2026-11-01');
    expect(cycleNow(today)).toMatchObject({ next: null, phase: null, late: 23 });
    changeCycle({ erase: true });
    start('2026-07-01', '2026-07-25', '2026-09-05', '2026-10-05', '2026-12-10');
    expect(cycleNow(today)).toMatchObject({ regular: false, next: null, phase: null });
    changeCycle({ erase: true });
    start('2026-10-27', '2026-11-24', '2026-12-10');
    changeCycle({ hormonal: true });
    expect(cycleNow(today)).toMatchObject({ next: null, phase: null, effects: [] });
    expect(trendDays(today)).toBe(21);
    changeCycle({ erase: true });
    expect(cycleNow(today)).toBeNull();
  });
  test('what they say themselves stays', () => {
    hear('started', '2026-12-19');
    expect(cycleNow(today)).toMatchObject({ isBleeding: true, phase: 'period' });
    hear('ended', today);
    expect(cycleNow(today)).toMatchObject({ isBleeding: false, bleeding: 3 });
    changeCycle({ imported: [{ day: today, flow: 4 }, { day: '2027-02-01', flow: 3 }] });
    expect(cycleNow(today)).toMatchObject({ isBleeding: false });
    expect(get('cycle')!.days['2027-02-01']).toBeUndefined();
    expect(() => changeCycle({ days: [{ day: 'x', flow: 3 }] })).toThrow();
  });
  test('the same days again change nothing', () => {
    expect(changeCycle({ on: true, imported: bled('2026-12-01') })).toBe(true);
    expect(changeCycle({ imported: bled('2026-12-01') })).toBe(false);
    expect(changeCycle({ ended: true })).toBe(true);
    expect(get('cycle')!.days[today]).toEqual({ flow: 0, mine: true });
  });
  test('the days of what a report lists', () => {
    const of = (from: string, to: string | null) => daysOf([{ from, to }], '2026-12-22').map((d) => d.day);
    expect(of('2026-12-01', '2026-12-03')).toEqual(['2026-12-01', '2026-12-02', '2026-12-03']);
    // The whole cycle taken for the period, no end, and one that is still to come.
    for (const to of ['2026-12-28', null, '2026-11-01']) expect(of('2026-12-01', to)).toEqual(['2026-12-01']);
    expect(of('2026-12-21', '2026-12-25')).toEqual(['2026-12-21', '2026-12-22']);
    expect(of('2027-01-11', null)).toEqual([]);
  });
  test('it says what is done about it', () => {
    const symbols = () => cycleNow(today)!.effects.map((e) => e.symbol);
    start('2026-12-02');
    expect(symbols()).toEqual(['figure.strengthtraining.traditional', 'fork.knife', 'heart', 'scalemass', 'leaf']);
    set('profile', { ...person, sex: 'female', liftsPerWeek: 0, runsPerWeek: 0, birthYear: 1970 });
    expect(symbols()).toEqual(['fork.knife', 'heart', 'scalemass']);
  });
  test('a rough day makes training lighter', () => {
    set('program', defaultProgram('lb'));
    set('program', { ...get('program')!, lifts: Object.fromEntries(Object.entries(get('program')!.lifts).map(([k, l]) => [k, { ...l, weight: 200 }])) });
    set('asked', { [today]: { lift: true } });
    layOut();
    const lift = () => tasksBetween(today, today).find((t) => t.kind === 'lift')!;
    expect(lift().note).not.toContain('lighter');
    changeCycle({ on: true, rough: true });
    layOut();
    expect(lift().note).toContain('A rough day, so 10% lighter');
    expect(isRough(today)).toBe(true);
    expect(isRough('2026-12-23')).toBe(false);
  });
  test('a heartbeat that is normal for the time is no strain', () => {
    const health = [...range('2026-11-25', '2026-12-21').map((day) => ({ day, sleepMinutes: 480, restingHr: 55, hrv: 60 })), { day: today, sleepMinutes: 480, restingHr: 61, hrv: 47 }];
    expect(readiness(person, health, today)?.level).toBe('low');
    start('2026-12-02');
    expect(readiness(person, health, today)?.level).toBe('good');
  });
  test('the extra is carbohydrate', () => {
    const a = targets(person, today);
    start('2026-12-02');
    const b = targets(person, today);
    expect([b.kcal - a.kcal, b.carbs - a.carbs, b.protein - a.protein]).toEqual([100, 25, 0]);
  });
  test('it outlives starting over', () => {
    hear('started', today);
    wipe();
    expect(cycleNow(today)?.day).toBe(1);
  });
});

describe('training week', () => {
  const none = new Map();
  for (const [lifts, runs] of [[3, 3], [4, 2], [3, 0], [0, 4], [2, 3], [3, 5], [5, 0], [6, 3]] as const) {
    test(`${lifts} lifts and ${runs} runs`, () => {
      const weeks = planTraining({ ...person, liftsPerWeek: lifts, runsPerWeek: runs }, '2026-12-21', 28, none, none);
      const days = [...weeks].slice(7);
      expect(count(new Map(days), 'lift')).toBeGreaterThanOrEqual(Math.floor(lifts * 3 * 0.8));
      expect(count(new Map(days), 'lift')).toBeLessThanOrEqual(lifts * 3 + 1);
      expect(count(new Map(days), 'run')).toBeGreaterThanOrEqual(Math.floor(runs * 3 * 0.65));
      if (lifts <= 3) days.forEach(([, s], i) => { if (i && s.lift) expect(days[i - 1]![1].lift).toBe(false); });
      if (lifts + runs <= 6 && runs) expect(days.some(([, s]) => !s.lift && !s.run)).toBe(true);
      if (runs > 0 && lifts < 6) expect(days.filter(([, s]) => s.run === 'long').length).toBeGreaterThanOrEqual(2);
    });
  }
  test('a missed lift comes back the next day', () => {
    const w = planTraining(person, '2026-12-22', 7, new Map([['2026-12-19', { lift: true, run: null }]]), none);
    expect(w.get('2026-12-22')!.lift).toBe(true);
  });
  test('skipping moves it on, and resting stops everything', () => {
    const easy = (more: Partial<Profile>) => [...planTraining({ ...person, liftsPerWeek: 2, runsPerWeek: 3, weeklyRunKm: 25, ...more }, '2026-12-21', 14, none, none).values()].map((s) => s.run);
    expect(easy({})).toContain('quality');
    expect(easy({ easyRuns: true })).not.toContain('quality');
    const w = planTraining(person, '2026-12-22', 7, none, new Map([['2026-12-22', { lift: true, run: null }]]));
    expect(w.get('2026-12-22')!.lift).toBe(false);
    expect(w.get('2026-12-23')!.lift).toBe(true);
    const r = planTraining({ ...person, restUntil: '2026-12-24' }, '2026-12-22', 7, none, none);
    expect([...r].slice(0, 3).every(([, s]) => !s.lift && !s.run)).toBe(true);
    expect(r.get('2026-12-25')!.lift).toBe(true);
  });
});

describe('lifting', () => {
  test('warmups', () => {
    expect(warmups(defaultProgram('lb'), 45)).toEqual([]);
    const w = warmups(defaultProgram('lb'), 225);
    expect(w[0]).toEqual({ weight: 45, reps: 5 });
    expect(w.at(-1)!.weight).toBeLessThan(225);
  });
  test('a warm-up of their own', () => {
    const own = (warmup: Warmup[]) => ({ ...defaultProgram('kg'), warmup });
    const fives = own([0, 55, 75, 90].map((percent) => ({ percent, reps: 5 })));
    expect(warmups(fives, 90)).toEqual([20, 50, 65, 80].map((weight) => ({ weight, reps: 5 })));
    expect(warmups(fives, 90, true).map((s) => s.weight)).toEqual([50, 65, 80]);
    expect(warmups(own([]), 90)).toEqual([]);
    // The same one twice is twice, but not one that is hardly heavier.
    expect(warmups(own([0, 0, 50, 50, 52].map((percent) => ({ percent, reps: 5 }))), 100).map((s) => s.weight)).toEqual([20, 20, 50, 50]);
    const { lifts, ...rest } = defaultProgram('kg');
    const raw = { ...rest, lifts: Object.entries(lifts).map(([name, l]) => ({ name, ...l })) };
    expect(cleanProgram({ ...raw, warmup: [{ percent: 300, reps: 0 }, { percent: 0, reps: 5 }] }).warmup).toEqual([{ percent: 0, reps: 5 }, { percent: 95, reps: 1 }]);
    expect(cleanProgram({ ...raw, warmup: null }).warmup).toBeUndefined();
  });
  const result = (reps: number[], weight = 45) => ({ startedAt: 0, endedAt: 1, exercises: [{ name: 'Squat', weight, target: 5, reps }] });
  test('success adds, three misses deload, untouched stays', () => {
    let p = defaultProgram('lb');
    p = advance(p, result([5, 5, 5, 5, 5]));
    expect(p.lifts.Squat!.weight).toBe(50);
    expect(p.lifts['Bench Press']!.weight).toBe(45);
    expect(p.next).toBe(1);
    for (let i = 0; i < 3; i++) p = advance(p, result([5, 5, 4, 3, 3], 200));
    expect(p.lifts.Squat).toEqual({ weight: 180, increment: 5, fails: 0 });
    expect(advance(p, result([0, 0]))).toEqual(p);
  });
  test('a rep range adds weight only at the top', () => {
    const p = defaultProgram('lb');
    p.workouts[0]!.exercises[0] = { ...p.workouts[0]!.exercises[0]!, sets: 3, reps: 8, repsMax: 12 };
    expect(advance(p, result([10, 10, 9])).lifts.Squat!.weight).toBe(45);
    expect(advance(p, result([12, 12, 12])).lifts.Squat!.weight).toBe(50);
  });
  test('sets that are not all alike', async () => {
    const { cleanProgram } = await import('../src/program.ts');
    const ex = (name: string, work: unknown, more = {}) => ({ name, equipment: 'barbell', sets: 3, reps: 5, repsMax: 8, timed: false, rest: 180, raises: true, work, ...more });
    const set = (percent: number, reps: number, more = {}) => ({ percent, reps, plus: false, rest: null, ...more });
    const p = cleanProgram({
      name: 'x', unit: 'lb', bar: 45, next: 0, lifts: ['Squat', 'Bench', 'Row', 'Press'].map((name) => ({ name, weight: 200, increment: 5 })),
      workouts: [{ name: 'Day one', exercises: [
        ex('Squat', [set(70, 12), set(80, 10), set(90, 8), set(100, 6)]), ex('Bench', [set(100, 5), set(85, 8), set(85, 8, { plus: true })]),
        ex('Row', [set(100, 5), set(100, 5)]), ex('Press', [set(65, 5), set(75, 5), set(85, 5, { plus: true })], { raises: false }),
      ] }, { name: 'B', exercises: [ex('Curl', [set(100, 8)])] }],
    } as never);
    const [squat, bench, row, press] = p.workouts[0]!.exercises;
    expect(squat).toMatchObject({ sets: 4, reps: 6, repsMax: null });
    // Two alike are straight sets, whichever way they were given.
    expect(row).toMatchObject({ sets: 3, reps: 5, repsMax: 8 });
    expect(row!.work).toBeUndefined();
    expect(press!.raises).toBe(false);
    // The warm-up leads to the first set, not to the heaviest.
    const d = nextLift(p);
    expect(d.exercises[0]!.warmups.at(-1)!.weight).toBeLessThan(140);
    expect(d.exercises[1]!.note).toContain('as many as you can');

    const did = (reps: number[][]) => advance(p, { startedAt: 0, endedAt: 0, exercises: [squat, bench, row, press].map((e, i) => ({ name: e!.name, weight: 200, target: 5, reps: reps[i]! })) }).lifts;
    const well = did([[12, 10, 8, 6], [5, 8, 11], [8, 8, 8], [5, 5, 9]]);
    expect([well.Squat!.weight, well.Bench!.weight, well.Row!.weight, well.Press!.weight]).toEqual([205, 205, 205, 200]);
    expect(assume(p, d).lifts.Squat!.weight).toBe(205);
    expect(did([[12, 10, 8, 5], [5, 8, 7], [5, 5, 5], [1, 0, 0]])).toMatchObject({ Squat: { weight: 200, fails: 1 }, Bench: { fails: 1 }, Row: { fails: 0 }, Press: { fails: 0 } });

    // A deload stops short of the top, and asks for no more than the reps.
    const easy = nextLift(p, 'deload').exercises;
    expect(easy[0]!.work!.map((s) => s.percent)).toEqual([70, 80, 90]);
    expect(easy[3]!.work!.some((s) => s.plus)).toBe(false);
  });
  test('with every lift on every day, there is more weight after two good sessions', () => {
    const { workouts, ...p } = defaultProgram('lb');
    const one = { ...p, workouts: workouts.slice(0, 1) }, day = one.workouts[0]!;
    const well = { startedAt: 0, endedAt: 0, exercises: day.exercises.map((e) => ({ name: e.name, weight: 100, target: e.reps, reps: Array(e.sets).fill(e.reps) as number[] })) };
    const start = { ...one, lifts: Object.fromEntries(Object.entries(p.lifts).map(([k, l]) => [k, { ...l, weight: 100 }])) };
    const once = advance(start, well), name = day.exercises[0]!.name;
    expect(once.lifts[name]!.weight).toBe(100);
    expect(advance(once, well).lifts[name]!.weight).toBe(105);
  });
  test('only what they have gets loaded', async () => {
    const { setGear } = await import('../src/program.ts');
    set('program', defaultProgram('lb'));
    const pair = (weight: number, pairs = 1) => ({ weight, pairs });
    setGear({ bar: 45, plates: [pair(10, 2), pair(45), pair(25), pair(5), pair(-3)], dumbbells: [30, 20, 20, 10] });
    const p = get('program')!;
    expect(p.gear).toEqual({ plates: [pair(45), pair(25), pair(10, 2), pair(5)], dumbbells: [10, 20, 30] });
    const at = (weight: number, more = {}) => { p.lifts.Squat!.weight = weight; Object.assign(p.workouts[0]!.exercises[0]!, more); return nextLift(p).exercises[0]!; };
    // No 2.5s, so it goes by tens, and every set on the way up can be loaded too.
    expect(at(185)).toMatchObject({ weight: 185 });
    expect(at(140).weight).toBe(135);
    for (const w of at(185).warmups) expect((w.weight - 45) % 10).toBe(0);
    p.lifts.Squat!.weight = 185;
    // Twice as far as the program wants to go takes twice as many good days.
    const good = result([5, 5, 5, 5, 5], 185), once = advance(p, good);
    expect(once.lifts.Squat!.weight).toBe(185);
    expect(advance({ ...once, next: p.next }, good).lifts.Squat!.weight).toBe(195);
    let q = p;
    for (let i = 0; i < 3; i++) { q = advance(q, result([5, 5, 4, 3, 3], 185)); q.next = 0; }
    expect(q.lifts.Squat!.weight).toBe(165);
    expect(nextLift({ ...p, lifts: { ...p.lifts, Squat: { ...p.lifts.Squat!, weight: 185 } } }, 'deload').exercises[0]!.weight).toBe(125);
    // The end of the plates: more reps, not more weight.
    const all = at(300);
    expect(all).toMatchObject({ weight: 235, note: expect.stringContaining('all the weight') });
    expect(all.work!.map((s) => !!s.plus)).toEqual([false, false, false, false, true]);
    expect(advance(p, result([5, 5, 5, 5, 9], 235)).lifts.Squat!.weight).toBe(235);
    // Dumbbells go to the next pair.
    expect(at(20, { equipment: 'dumbbell' }).weight).toBe(20);
    // Half as much again is a lot.
    let curl = p;
    const weights = [1, 2, 3].map(() => { curl = { ...advance(curl, result([5, 5, 5, 5, 5], 20)), next: p.next }; return curl.lifts.Squat!.weight; });
    expect(weights).toEqual([20, 20, 30]);
    // Another program keeps it, and a gym has everything.
    expect(cleanProgram({ ...defaultProgram('lb'), lifts: [] } as never).gear).toEqual(p.gear);
    // One line changed by hand, sent with the rest as it was.
    setGear({ ...p.gear, bar: 35 });
    expect(get('program')).toMatchObject({ bar: 35, gear: p.gear });
    setGear({ ...p.gear, bar: 5000 });
    expect(get('program')!.bar).toBe(35);
    setGear({ dumbbells: [10] });
    expect(get('program')!.gear).toEqual({ plates: null, dumbbells: [10] });
    setGear({ plates: null, dumbbells: null });
    expect(get('program')!.gear).toBeUndefined();
    set('program', null);
  });
  test('kilos go by fives: plates are 20, 10, 5 and 2.5 unless they say', () => {
    const p = { ...defaultProgram('kg'), next: 0 };
    p.lifts.Squat!.weight = 60;
    const squat = nextLift(p).exercises[0]!;
    expect(squat.weight).toBe(60);
    for (const w of [...squat.warmups, ...warmups(p, 100), ...warmups(p, 115)]) expect(w.weight % 5).toBe(0);
    const good = result([5, 5, 5, 5, 5], 60), once = advance(p, good);
    expect(once.lifts.Squat!.weight).toBe(60);
    expect(advance({ ...once, next: p.next }, good).lifts.Squat!.weight).toBe(65);
    // Someone who has the small ones goes by less.
    const small = { ...p, gear: { plates: [20, 10, 5, 2.5, 1.25].map((weight) => ({ weight, pairs: 10 })), dumbbells: null } };
    small.lifts['Bench Press'] = { weight: 40, increment: 2.5, fails: 0 };
    expect(advance(small, { startedAt: 0, endedAt: 0, exercises: [{ name: 'Bench Press', weight: 40, target: 5, reps: [5, 5, 5, 5, 5] }] }).lifts['Bench Press']!.weight).toBe(42.5);
  });
  test('a step smaller than the plates allow takes two good workouts', () => {
    const p = defaultProgram('lb'), press = (q: typeof p) => q.lifts['Bench Press']!;
    press(p).increment = 2.5; press(p).weight = 85;
    const go = (q: typeof p) => advance({ ...q, next: 0 }, { startedAt: 0, endedAt: 0, exercises: [{ name: 'Bench Press', weight: press(q).weight, target: 5, reps: [5, 5, 5, 5, 5] }] });
    expect([press(go(p)).weight, press(go(go(p))).weight]).toEqual([85, 90]);
  });
  test('the days they named are the days', () => {
    const none = new Map(), days = (m: Map<string, { lift: boolean; run: unknown }>, k: 'lift' | 'run') => [...m].filter(([, s]) => s[k]).map(([d]) => new Date(`${d}T12:00:00Z`).getUTCDay());
    // Monday, Wednesday and Friday, also after one was skipped.
    const p = { ...person, liftDays: [1, 3, 5], runDays: [2, 4, 0] };
    expect(days(planTraining(p, '2026-12-21', 14, none, none), 'lift')).toEqual([1, 3, 5, 1, 3, 5]);
    expect(days(planTraining(p, '2026-12-21', 14, none, none), 'run')).toEqual([2, 4, 0, 2, 4, 0]);
    expect(days(planTraining(p, '2026-12-24', 7, new Map([['2026-12-21', { lift: true, run: null }]]), new Map([['2026-12-23', { lift: true, run: null }]])), 'lift')).toEqual([5, 1, 3]);
    // Three days named, and four wanted since: it is up to the week again.
    expect(days(planTraining({ ...p, liftsPerWeek: 4 }, '2026-12-21', 7, none, none), 'lift')).toHaveLength(4);
  });
  test('later workouts assume the earlier ones go well', () => {
    let p = defaultProgram('lb');
    const seen = [0, 1, 2].map(() => { const d = nextLift(p); p = assume(p, d); return d.exercises[0]!.weight; });
    expect(seen).toEqual([45, 50, 55]);
  });
  test('a deload is lighter and shorter, and leaves the working weights', () => {
    const p = defaultProgram('lb');
    p.lifts.Squat!.weight = 225;
    const d = nextLift(p, 'deload');
    expect(d.exercises[0]).toMatchObject({ sets: 3, reps: 5, weight: 160 });
    expect(d.exercises[0]!.warmups.length).toBeGreaterThan(1);
    // The empty bar is as light as it gets.
    expect(d.exercises[1]!.weight).toBe(45);
    const after = assume(p, d);
    expect(after.lifts).toEqual(p.lifts);
    expect(after.next).toBe(1);
    expect(nextLift(p, 'tired').exercises[0]).toMatchObject({ sets: 5, weight: 205 });
  });
  test('a deload week comes round, moves until it starts, and lasts a week', () => {
    const p = { ...defaultProgram('lb'), deloadEvery: 4 };
    const lifts = range('2026-11-01', '2026-11-27').filter((_, i) => i % 2 === 0).map((day) => ({ day, deload: false }));
    expect(deloadWeek(p, lifts, '2026-11-28')).toEqual({ from: '2026-11-29', to: '2026-12-05' });
    expect(deloadWeek(p, lifts, '2026-12-01')).toEqual({ from: '2026-12-01', to: '2026-12-07' });
    const started = [...lifts, { day: '2026-12-01', deload: true }];
    expect(deloadWeek(p, started, '2026-12-03')).toEqual({ from: '2026-12-01', to: '2026-12-07' });
    expect(deloadWeek(p, [...started, { day: '2026-12-08', deload: false }], '2026-12-09')?.from).toBe('2027-01-05');
    // Ten days off count as one.
    expect(deloadWeek(p, lifts, '2026-12-10')).toBeNull();
    expect(deloadWeek({ ...p, deloadEvery: 0 }, lifts, '2026-12-01')).toBeNull();
    expect(deloadWeek({ ...p, deloadFrom: '2026-11-20' }, lifts, '2026-11-22')?.from).toBe('2026-11-20');
    // Called off on the 28th.
    expect(deloadWeek({ ...p, deloadFrom: '2026-11-21' }, lifts, '2026-11-28')?.from).toBe('2026-12-26');
  });
  test('time off takes weight off the bar', () => {
    expect([undefined, '2026-12-15', '2026-12-08', '2026-12-01', '2026-06-01'].map((d) => afterBreak(d, '2026-12-22'))).toEqual([1, 1, 0.9, 0.8, 0.7]);
    const p = defaultProgram('lb');
    p.lifts.Deadlift!.weight = 300;
    expect(easeBack(p, 0.8).lifts).toMatchObject({ Deadlift: { weight: 240 }, Squat: { weight: 45 } });
  });
  test('Claude’s reading of a program is made safe', () => {
    expect(cleanProgram({ ...defaultProgram('lb'), name: 'StrongLifts 5x5', lifts: [] } as never).name).toBe('StrongLifts 5×5');
    const p = cleanProgram({ name: 'x', unit: 'kg', bar: 20, next: 5, lifts: [], workouts: [{ name: 'A', exercises: [{ name: 'Row', equipment: 'barbell', sets: 0, reps: 8, repsMax: 6, timed: false, rest: 2 }] }] });
    expect(p.next).toBe(0);
    expect(p.lifts.Row!.weight).toBe(20);
    expect(p.workouts[0]!.exercises[0]).toMatchObject({ sets: 1, repsMax: null, rest: 15 });
  });
});

describe('running', () => {
  test('a run is as long as its week allows', () => {
    // Half miles.
    expect(runDetail('easy', person, 21, 360).meters).toBe(5633);
    expect(runDetail('long', person, 21, 360).meters).toBe(8851);
    const q = runDetail('quality', person, 21, 360);
    expect(q.steps[0]!.kind).toBe('warm');
    expect(q.steps.at(-1)!.kind).toBe('cool');
  });
});

describe('kitchen', () => {
  test('fractions', () => expect([0.5, 1, 1.5, 2.34, 0.98, 12.4].map(fraction)).toEqual(['½', '1', '1½', '2⅓', '1', '12']));
  const plan = { foods: { yogurt: food('yogurt', 900), oats: food('oats', 1000) } } as unknown as Plan;
  const needs = ['23', '24', '25', '26'].map((d) => ({ day: `2026-12-${d}`, use: { yogurt: 200, oats: 50 } }));
  const have = (key: string, amount: number, expires: string | null = null) => ({ key, name: key, amount, location: 'fridge' as const, expires, food: food(key, 900) });
  test('a weight is said in what they weigh in', () => {
    expect([mass(227, 'imperial'), mass(454, 'imperial'), mass(680, 'imperial'), mass(227, 'metric')]).toEqual(['8 oz', '1 lb', '1½ lb', '225 g']);
  });
  test('buys whole packs for what is missing', () => {
    const s = shopping(plan, needs, [have('yogurt', 300)], '2026-12-23', '2026-12-22');
    expect(s.now).toEqual([]);
    expect(s.next.map((i) => [i.food, i.packs])).toEqual([['oats', 1], ['yogurt', 1]]);
  });
  test('splits what cannot wait for the next shop', () => {
    const s = shopping(plan, needs, [have('oats', 1000)], '2026-12-25', '2026-12-22');
    expect(s.now.map((i) => i.food)).toEqual(['yogurt']);
    expect(s.nowBy).toBe('2026-12-22');
    expect(s.next).toEqual([]);
  });
  test('lists a pinch of what there is none of, without a trip for it', () => {
    const pinch = { ...plan, foods: { ...plan.foods, salt: food('salt', 700) } };
    const need = [{ day: '2026-12-22', use: { salt: 0.4 } }];
    expect(shopping(pinch, need, [], '2026-12-25', '2026-12-22')).toMatchObject({ now: [], next: [{ food: 'salt', packs: 1 }] });
    expect(shopping(pinch, need, [], '2026-12-22', '2026-12-22').next.map((i) => i.food)).toEqual(['salt']);
    expect(shopping(pinch, need, [have('salt', 100)], '2026-12-22', '2026-12-22').next).toEqual([]);
  });
  test('an opened can goes off, also when nobody said so', () => {
    const at = (name: string, kcal: number, rest: Partial<Food> = {}) => fillIn({ ...food('x', 400, kcal), name, product: name, packLabel: '', location: 'pantry', ...rest }).openDays;
    expect([at('Canned chickpeas', 120), at('Salsa de tomate', 30), at('Arroz blanco cocido', 150), at('Tuna', 110, { packLabel: '5 oz can' })]).toEqual([4, 4, 4, 4]);
    expect([at('Black beans', 91), at('Lentejas', 90), at('Tomato basil pasta sauce', 50), at('Salsa', 30), at('Salsa de soya', 60), at('Dried black beans', 341), at('Coffee beans', 2)]).toEqual([4, 4, 4, 4, null, null, null]);
    expect([at('Rice', 356), at('Protein powder', 380, { packLabel: '2 lb pouch' }), at('Honey', 304), at('Cooked ham', 110, { location: 'fridge' })]).toEqual([null, null, null, null]);
    expect(at('Pesto in a can', 200, { openDays: 7 })).toBe(7);
  });
  test('bread and bananas get a few days more', () => {
    const bread = { ...have('yogurt', 900, '2026-12-23'), location: 'counter' as const };
    expect(shopping(plan, needs, [bread, have('oats', 900)], null, '2026-12-22').now).toEqual([]);
  });
  test('does not count on food past its date', () => {
    expect(shopping(plan, needs, [have('yogurt', 900, '2026-12-23'), have('oats', 900)], null, '2026-12-22').now.map((i) => i.food)).toEqual(['yogurt']);
  });
});

describe('plan', () => {
  test('covers up to the next shopping day', () => {
    expect(period(person, '2026-12-23')).toEqual({ start: '2026-12-23', end: '2026-12-27' });
    expect(period(person, '2026-12-26')).toEqual({ start: '2026-12-26', end: '2027-01-03' });
    // An hour from the store.
    expect(period({ ...person, shopsRarely: true }, '2026-12-23').end).toBe('2027-01-03');
    expect(period({ ...person, shopsRarely: true }, '2026-12-28').end).toBe('2027-01-10');
    // Not on Christmas: the day before, or the day after when that is too soon.
    expect([period({ ...person, shopDay: 5 }, '2026-12-21').end, period({ ...person, shopDay: 5 }, '2026-12-23').end]).toEqual(['2026-12-24', '2026-12-26']);
  });
});

/** A plan of one batch lunch and three made on the spot, for `days`. */
function answer(days: string[], shop: string, storage = 'Fridge, four days.') {
  const i = (f: string, grams: number) => ({ food: f, grams, qty: 1, unit: 'cup' });
  const r = (id: string, batch: boolean, f: string) => ({ id, name: id, minutes: 10, batch, ingredients: [i(f, 600)], steps: ['Cook.'], serve: batch ? 'Heat.' : '', storage: batch ? storage : '' });
  return {
    weeknight: 30, dayOff: 75, store: { name: 'Shop', address: '', why: '' }, foods: [food('yogurt', 900, 100, 7), food('rice', 2000, 100, 7)],
    recipes: [r('bowl', false, 'yogurt'), r('box', true, 'rice')],
    days: days.map((date) => ({ date, meals: (['breakfast', 'lunch', 'snack', 'dinner'] as const).map((slot) => ({ slot, recipe: slot === 'lunch' ? 'box' : 'bowl', servings: 1 })) })),
    prep: [{ date: shop, title: 'Cook rice', minutes: 40, recipe: 'box', servings: days.length, steps: [] }],
  };
}

const FROZEN = 'Four in the fridge, the rest in the freezer.';
describe('a planned week', () => {
  const { day: today } = now();
  const dates = range(addDays(today, 1), addDays(today, 5));
  const asked = { dates, wantOn: () => ({ kcal: 2400, protein: 160, carbs: 200, fat: 60 }), shop: today };
  beforeEach(() => {
    db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM pantry; DELETE FROM workouts; DELETE FROM applied; DELETE FROM weights; DELETE FROM health');
    set('profile', person);
    set('program', defaultProgram('lb'));
    set('plan', merge(null, answer(dates, today), today, dates[0]!, dates.at(-1)!, today, {}));
    layOut();
  });
  const todo = (kind: string) => tasksBetween(today, addDays(today, 6)).filter((t) => t.kind === kind && t.status === 'todo');
  let n = 0;
  const go = (a: object) => act({ id: `a${n++}`, at: Date.now(), ...a } as never);
  const line = (key: string, packs: number, other: Food | null = null) => ({ food: key, packs, price: null, other });
  const read = (...lines: ReturnType<typeof line>[]) => settle({ readable: true, lines, total: 20 }, tripFor(null));

  test('the first day is fed from the kitchen before the shop', () => {
    const a = answer(dates, today, FROZEN);
    a.days.unshift({ date: today, meals: [{ slot: 'snack', recipe: 'bowl', servings: 0.5 }, { slot: 'dinner', recipe: 'bowl', servings: 1 }] });
    expect(problems(a, { ...asked, first: ['snack', 'dinner'], stock: new Map([['yogurt', 300]]) })).toEqual([]);
    expect(problems(a, { ...asked, first: ['snack', 'dinner'], stock: new Map([['yogurt', 100]]) }).join()).toContain('snack needs more yogurt');
    expect(problems(a, { ...asked, first: ['dinner'] }).join()).toContain('snack is already past');
  });

  test('a workout counts, also when its day no longer has it or it was ticked off before', () => {
    const at = Date.now() - 3_600_000, exercises = [{ name: 'Squat', weight: 45, target: 5, reps: [5, 5, 5, 5, 5] }];
    const lift = (hour: number) => ({ startedAt: at + hour * 3_600_000, endedAt: at + hour * 3_600_000 + 60_000, exercises });
    const start = get('program')!;
    go({ op: 'done', task: 'gone:lift', lift: lift(-4) });
    expect(workoutsSince('', 'lift').map((w) => w.name)).toEqual(['Workout A']);
    expect(get('program')!.next).toBe(1);
    db.exec('DELETE FROM workouts'); set('program', start); layOut();
    const id = `${today}:lift`;
    putTask({ id, day: today, minute: 600, until: 1000, minutes: 45, kind: 'lift', title: 'Workout A', note: '', detail: { type: 'lift', workout: 'Workout A', unit: 'lb', exercises: [] }, status: 'done', doneAt: at, pinned: false });
    go({ op: 'done', task: id, lift: lift(0) }); go({ op: 'done', task: id, lift: lift(0) });
    expect(workoutsSince('', 'lift')).toHaveLength(1);
    go({ op: 'undo', task: id });
    expect(workoutsSince('', 'lift')).toHaveLength(0);
    expect(get('program')!.next).toBe(0);
  });

  test('undoing a workout leaves what they set since', () => {
    const id = `${today}:lift`, at = Date.now();
    putTask({ id, day: today, minute: 600, until: 1000, minutes: 45, kind: 'lift', title: 'Workout A', note: '', detail: { type: 'lift', workout: 'Workout A', unit: 'lb', exercises: [] }, status: 'todo', doneAt: null, pinned: false });
    const before = get('program')!;
    go({ op: 'done', task: id, lift: { startedAt: at - 1000, endedAt: at, exercises: [{ name: 'Squat', weight: 45, target: 5, reps: [5, 5, 5, 5, 5] }] } });
    expect(get('program')!.lifts.Squat!.weight).toBeGreaterThan(before.lifts.Squat!.weight);
    set('program', { ...get('program')!, deloadEvery: 3 });
    go({ op: 'undo', task: id });
    expect(get('program')).toMatchObject({ next: 0, deloadEvery: 3, lifts: before.lifts });
  });

  test('and it can be undone when its day no longer has it', () => {
    const at = Date.now(), before = get('program')!;
    go({ op: 'done', task: 'gone:lift', lift: { startedAt: at - 1000, endedAt: at, exercises: [{ name: 'Squat', weight: 45, target: 5, reps: [5, 5, 5, 5, 5] }] } });
    go({ op: 'undo', task: 'gone:lift' });
    expect([workoutsSince('', 'lift').length, get('program')]).toEqual([0, before]);
  });

  test('undoing one cooking session or freezing leaves the rest where it is', () => {
    const portion = (key: string) => lotsOf(pantry().find((s) => s.key === key)!);
    putPortions('portion:chili', 'Chili', [{ n: 5, until: addDays(today, 4) }, { n: 2, until: null }]);
    const cook = todo('prep')[0]!;
    go({ op: 'done', task: cook.id });
    putPortions('portion:chili', 'Chili', [{ n: 4, until: addDays(today, 4) }, { n: 3, until: null }]);
    go({ op: 'undo', task: cook.id });
    expect(portion('portion:chili')).toEqual([{ n: 4, until: addDays(today, 4) }, { n: 3, until: null }]);
    // From before there were lots.
    set('lots', null);
    putStock({ key: 'portion:chili', name: 'Chili', amount: 3, location: 'fridge', expires: addDays(today, 2), food: null });
    putTask({ id: `${today}:left:chili`, day: today, minute: 600, until: 1200, minutes: 5, kind: 'freeze', title: 'Freeze', note: '', detail: { type: 'simple', items: [], steps: [], ice: { 'portion:chili': 3 } } as never, status: 'todo', doneAt: null, pinned: false });
    go({ op: 'done', task: `${today}:left:chili` });
    expect(pantry().find((s) => s.key === 'portion:chili')).toMatchObject({ location: 'freezer', expires: null });
    go({ op: 'undo', task: `${today}:left:chili` });
    expect(pantry().find((s) => s.key === 'portion:chili')).toMatchObject({ location: 'fridge', expires: addDays(today, 2), amount: 3 });
  });

  test('of two meals from the same thawed meat, one is undone', () => {
    const [a, b] = todo('meal').filter((t) => t.detail.type === 'meal' && t.detail.use.yogurt) as [ReturnType<typeof todo>[number], ReturnType<typeof todo>[number]];
    putStock({ key: 'yogurt', name: 'yogurt', amount: 3000, location: 'freezer', expires: null, food: food('yogurt', 900) });
    set('thawed', { yogurt: { grams: 1200, until: addDays(today, 2) } });
    go({ op: 'done', task: a.id }); go({ op: 'done', task: b.id });
    expect(get('thawed')).toEqual({});
    go({ op: 'undo', task: a.id });
    expect(get('thawed')!.yogurt!.grams).toBe(600);
  });

  test('a mistyped weight leaves nothing behind when it is undone', () => {
    const id = `${today}:weigh`;
    putTask({ id, day: today, minute: 400, until: 1000, minutes: 1, kind: 'weigh', title: 'Weigh in', note: '', detail: { type: 'weigh', last: 80 }, status: 'todo', doneAt: null, pinned: false });
    go({ op: 'done', task: id, weightKg: 108 });
    go({ op: 'undo', task: id });
    expect([get('profile')!.weightKg, weighIns('')]).toEqual([80, []]);
    // What the scale said that day was passed over, and counts after all.
    const scale = () => logApple({ nights: [], days: [], runs: [], weights: [{ at: Date.now() - 60_000, kg: 80.4 }] });
    go({ op: 'done', task: id, weightKg: 88 }); scale(); go({ op: 'undo', task: id }); scale();
    expect(weighIns('')).toEqual([{ day: today, kg: 80.4 }]);
  });

  test('what is put back keeps as long as it did, and what was done offline counts from then', () => {
    const meal = todo('meal').find((t) => t.detail.type === 'meal' && t.detail.use.yogurt)!;
    putStock({ key: 'yogurt', name: 'yogurt', amount: 100, location: 'fridge', expires: addDays(today, 3), food: food('yogurt', 900) });
    go({ op: 'done', task: meal.id }); expect(pantry().some((s) => s.key === 'yogurt')).toBe(false);
    go({ op: 'undo', task: meal.id });
    expect(pantry().find((s) => s.key === 'yogurt')).toMatchObject({ amount: 100, expires: addDays(today, 3) });
    go({ op: 'done', at: Date.now() - 2 * 86_400_000, task: todo('prep')[0]!.id });
    expect(pantry().find((s) => s.key.startsWith('portion:'))!.expires).toBe(addDays(today, 2));
  });

  test('a dinner that needs the groceries waits for them', () => {
    const day = dates[1]!;
    const plan = get('plan')!;
    const dinner = () => tasksBetween(day, day).find((t) => t.id === `${day}:dinner`)!;
    const usual = dinner().minute;
    set('profile', { ...person, work: { days: [0, 1, 2, 3, 4, 5, 6], start: 540, end: 1140 } });
    set('plan', { ...plan, shops: [day] });
    layOut();
    const shop = tasksBetween(day, day).find((t) => t.kind === 'shop')!;
    expect(dinner().minute).toBeGreaterThanOrEqual(shop.minute + shop.minutes);
    expect(dinner().minute).toBeGreaterThan(usual);
  });

  test('a day already trained is not asked for again after starting over', () => {
    db.run("INSERT INTO workouts VALUES ('w', ?, 'lift', 'Workout A', 1, 2, ?)", [today, JSON.stringify({ exercises: [] })]);
    db.exec('DELETE FROM tasks');
    layOut();
    expect(tasksBetween(today, today).filter((t) => t.kind === 'lift')).toEqual([]);
  });

  test('Claude’s mistakes are caught', () => {
    expect(problems(answer(dates, today, FROZEN), asked)).toEqual([]);
    // What cannot be made is not let through for having protein in its name.
    const odd = answer(dates, today, FROZEN);
    odd.recipes[0]!.ingredients.push({ food: 'whey-protein', grams: 30, qty: 1, unit: 'scoop' });
    expect(planner.problems(odd, asked).fatal.join()).toContain('uses "whey-protein", which is not in foods');
    const bad = answer(dates, today, FROZEN);
    bad.prep[0]!.servings = 2;
    bad.recipes[0]!.ingredients[0]!.grams = 300;
    bad.days[1]!.meals.pop();
    const wrong = problems(bad, asked).join('\n');
    expect(wrong).toContain('only 2 are cooked');
    expect(wrong).toContain('adds up to');
    expect(wrong).toContain('needs exactly one dinner');
  });
  test('food has to be eaten, cooked or frozen before it goes off', () => {
    const a = answer(dates, today, FROZEN);
    a.foods[0]!.shelfLifeDays = 2;
    expect(problems(a, asked).join()).toContain(`yogurt keeps 2 days in the fridge after ${today}, but ${dates.at(-1)} needs it`);
    a.foods[0]!.location = 'freezer';
    expect(problems(a, asked)).toEqual([]);
  });
  test('what is cooked keeps four days, or as long as its recipe says', () => {
    const wrong = (storage: string) => problems(answer(dates, today, storage), asked).filter((x) => x.includes('it keeps')).length;
    expect([wrong(FROZEN), wrong('Fridge, up to 4 days.'), wrong('En la nevera, hasta 2 días.')]).toEqual([0, 1, 3]);
    set('plan', merge(null, answer(dates, today, 'En la nevera, hasta 2 días.'), today, dates[0]!, dates.at(-1)!, today, {}));
    layOut();
    go({ op: 'done', task: todo('prep')[0]!.id });
    expect(pantry().find((s) => s.key.startsWith('portion:'))!.expires).toBe(addDays(today, 2));
  });
  test('dinner of what is cooked that day waits for it, also with portions from before', () => {
    const a = answer(dates, today), [first, second] = [dates[0]!, dates[3]!];
    a.days.forEach((d) => { d.meals = d.meals.map((m) => (m.slot === 'dinner' && [first, second].includes(d.date) ? { ...m, recipe: 'box' } : { ...m, recipe: 'bowl' })); });
    a.prep = [first, second].map((date) => ({ date, title: 'Cook rice', minutes: 30, recipe: 'box', servings: 2, steps: [] }));
    a.days[1]!.meals[1]!.recipe = 'box';
    set('plan', merge(null, a, today, dates[0]!, dates.at(-1)!, today, {}));
    layOut();
    const on = (kind: string, slot = '') => tasksBetween(second, second).find((t) => t.kind === kind && t.id.includes(slot))!;
    expect(on('meal', 'dinner').minute).toBeGreaterThanOrEqual(on('prep').minute + 30);
  });
  test('cooked for two, the second portion is not left over', () => {
    const a = answer(dates, today, FROZEN), forTwo = () => { a.days.forEach((d) => d.meals.forEach((m) => { Object.assign(m, { others: m.slot === 'lunch' || m.slot === 'dinner' ? 1 : 0 }); })); };
    const packs = () => (todo('shop')[0]!.detail as { items: { food: string; packs: number }[] }).items.find((i) => i.food === 'yogurt')!.packs;
    const alone = packs();
    forTwo();
    expect(problems(a, asked).join()).toContain(`only ${dates.length} are cooked`);
    a.prep[0]!.servings = dates.length * 2;
    // What they eat themselves is the same.
    expect(problems(a, asked)).toEqual([]);
    set('plan', merge(null, a, today, dates[0]!, dates.at(-1)!, today, {}));
    layOut();
    expect(packs()).toBeGreaterThan(alone);
    for (const t of [...todo('shop'), ...todo('prep')]) go({ op: 'done', task: t.id });
    const left = () => pantry().find((s) => s.key.startsWith('portion:'))?.amount ?? 0;
    expect([left(), useUp()]).toEqual([dates.length * 2, null]);
    expect(todo('freeze').filter((t) => t.id.includes(':left:'))).toEqual([]);
    const dinner = taskById(`${dates[0]}:dinner`)!.task;
    expect(dinner.note).toContain('Makes 2 portions');
    expect((dinner.detail as { macros: { kcal: number } }).macros.kcal).toBe(600);
    go({ op: 'done', task: `${dates[0]}:lunch` });
    expect(left()).toBe(dates.length * 2 - 2);
  });
  test('raw meat that no meal takes is not left to go off', () => {
    const beef = { ...food('beef', 1000), shelfLifeDays: 2, name: 'Ground beef', section: 'Meat', location: 'fridge' as const };
    buy(beef, 1, today);
    layOut();
    const [left] = todo('freeze').filter((t) => t.id.endsWith(':use:beef'));
    expect([left!.day, (left!.detail as { steps: string[] }).steps[0]]).toEqual([addDays(today, 2), 'No meal needs it. Cook it today, freeze it or give it away.']);
  });
  test('a meal swapped away is not cooked for any more', () => {
    const cooked = () => get('plan')!.prep.map((x) => x.servings);
    expect(cooked()).toEqual([dates.length]);
    const swap = (day: string) => apply([{ op: 'swap', task: `${day}:lunch`, name: 'Oats', minutes: 5, foods: [food('oats', 1000)], ingredients: [{ food: 'oats', grams: 80, qty: 1, unit: 'cup' }], steps: ['Stir.'] }] as never);
    swap(dates[0]!);
    expect(cooked()).toEqual([dates.length - 1]);
    for (const day of dates.slice(1)) swap(day);
    expect(cooked()).toEqual([]);
  });
  test('a frozen portion is thawed once', () => {
    const key = `portion:${get('plan')!.prep[0]!.recipe}`;
    putPortions(key, 'Box', [{ n: 1, until: null }]);
    set('plan', { ...get('plan')!, prep: [] });
    layOut();
    const [task] = todo('freeze').filter((t) => t.id === `${today}:thaw`);
    expect(task!.detail).toMatchObject({ melt: { [key]: 1 } });
    go({ op: 'done', task: task!.id });
    expect(lotsOf(pantry().find((s) => s.key === key)!)).toEqual([{ n: 1, until: addDays(today, 3) }]);
    layOut();
    expect(todo('freeze').filter((t) => t.id.endsWith(':thaw'))).toEqual([]);
    go({ op: 'undo', task: task!.id });
    expect(lotsOf(pantry().find((s) => s.key === key)!)).toEqual([{ n: 1, until: null }]);
  });
  test('bread a day over its date still counts, also when more is bought', () => {
    const bread = { ...food('bread', 500), shelfLifeDays: 3, location: 'counter' as const };
    buy(bread, 1, today);
    expect([goodOf('bread', addDays(today, 5)), goodOf('bread', addDays(today, 8))]).toEqual([500, 0]);
  });
  test('some of it frozen, the rest is in the fridge', () => {
    expect(['Freeze one for Saturday.', 'De las 3 porciones, congela 1 para el sábado.', 'Freeze flat in bags, up to 3 months.'].map(isChilled)).toEqual([true, true, false]);
  });
  test('what smokes for hours is done by dinner', () => {
    const a = answer(dates, today), day = dates.find((d) => ![1, 2, 3, 4, 5].includes(new Date(`${d}T12:00:00Z`).getUTCDay()))!;
    a.days.find((d) => d.date === day)!.meals[3]!.recipe = 'box';
    a.prep = [{ date: day, title: 'Smoke it', minutes: 360, recipe: 'box', servings: 2, steps: [] }];
    set('plan', merge(null, a, today, dates[0]!, dates.at(-1)!, today, {}));
    layOut();
    const smoke = tasksBetween(day, day).find((t) => t.kind === 'prep')!, dinner = taskById(`${day}:dinner`)!.task;
    expect(smoke.minute + 360).toBeLessThanOrEqual(dinner.minute);
    expect(dinner.minute).toBeLessThanOrEqual(19 * 60 + 30);
  });
  test('an open can is used up while it is good', () => {
    const a = answer(dates, today, FROZEN);
    Object.assign(a.foods[0]!, { openDays: 1, packGrams: 100_000 });
    expect(problems(a, asked).join()).toContain('keeps 1 days once open');
    a.foods[0]!.openDays = 14;
    expect(problems(a, asked)).toEqual([]);
  });
  test('whoever can go low has fast sugar in the house', () => {
    const limits = { gentle: false, eatFirst: true, noDeficit: false, extraKcal: 0, maxProtein: null, maxCarbs: null };
    const a = answer(dates, today, FROZEN);
    expect(problems(a, { ...asked, limits }).join()).toContain('fast sugar');
    a.foods.push({ ...a.foods[0]!, key: 'glucose-tablets', name: 'Glucose tablets' });
    expect(problems({ ...a, extras: ['glucose-tablets'] }, { ...asked, limits })).toEqual([]);
  });

  test('cooking ahead on a working day fits in the evening, or is the dinner', () => {
    const a = answer(dates, today, FROZEN), working = { ...asked, first: ['dinner' as const], isBusy: () => true };
    a.days.unshift({ date: today, meals: [{ slot: 'dinner', recipe: 'bowl', servings: 1 }] });
    expect(problems(a, working).join()).toContain('50 minutes of cooking');
    a.days[0]!.meals[0]!.recipe = 'box';
    expect(problems(a, { ...working, isBusy: () => false }).join()).toContain('only 5 are cooked');
    Object.assign(a.prep[0]!, { servings: 6, minutes: 30 });
    expect(problems(a, working)).toEqual([]);
  });

  test('shop, cook, eat: the kitchen keeps up by itself', () => {
    const shop = todo('shop')[0]!;
    expect(shop.detail.type === 'shop' && shop.detail.items.map((i) => [i.food, i.packs]).sort()).toEqual([['rice', 2], ['yogurt', 10]]);
    go({ op: 'done', task: shop.id });
    expect(todo('shop')).toEqual([]);
    expect(pantry().find((s) => s.key === 'rice')!.amount).toBe(4000);
    const prep = todo('prep')[0]!;
    go({ op: 'done', task: prep.id });
    expect(pantry().find((s) => s.key === 'rice')!.amount).toBe(1000);
    const portions = () => pantry().find((s) => s.key.startsWith('portion:'))!.amount;
    expect(portions()).toBe(5);
    go({ op: 'done', task: `${dates[0]}:lunch` });
    expect(portions()).toBe(4);
    go({ op: 'undo', task: `${dates[0]}:lunch` });
    expect(portions()).toBe(5);
    go({ op: 'undo', task: prep.id });
    expect(pantry().find((s) => s.key === 'rice')!.amount).toBe(4000);
  });
  test('an action sent twice counts once', () => {
    const shop = todo('shop')[0]!;
    const a = { id: 'same', at: 1, op: 'done', task: shop.id } as const;
    act(a); act(a);
    expect(pantry().find((s) => s.key === 'rice')!.amount).toBe(4000);
  });
  test('what the store did not have goes back on a list', () => {
    const shop = todo('shop')[0]!;
    expect(go({ op: 'done', task: shop.id, missing: ['rice'] }).missing).toEqual(['rice']);
    const again = todo('shop');
    expect(again.length).toBe(1);
    expect(again[0]!.day > today).toBe(true);
  });
  describe('what goes in the freezer', () => {
    const minute = now().minute;
    /** Rice is bought fresh to freeze, and yogurt frozen already. */
    const freeze = () => {
      const plan = get('plan')!;
      const { rice, yogurt } = plan.foods;
      set('plan', { ...plan, foods: { ...plan.foods, rice: { ...rice!, location: 'freezer' }, yogurt: { ...yogurt!, location: 'freezer', section: 'Frozen' } } });
    };
    const freezing = () => tasksBetween(today, addDays(today, 6)).filter((t) => t.kind === 'freeze');

    test('is said once they are home, and not of what is sold frozen', () => {
      freeze();
      const shop = todo('shop')[0]!;
      expect(freezing()).toEqual([]);
      go({ op: 'done', task: shop.id });
      expect(freezing().map((t) => [t.day, t.minute, t.title, t.status])).toEqual([[today, minute + 45, 'Freeze the rice', 'todo']]);
      go({ op: 'undo', task: shop.id });
      expect(freezing()).toEqual([]);
    });
    test('is nothing when it all stays fresh or was not there', () => {
      go({ op: 'done', task: todo('shop')[0]!.id });
      expect(freezing()).toEqual([]);
      go({ op: 'undo', task: `${today}:shop` });
      freeze();
      go({ op: 'done', task: `${today}:shop`, missing: ['rice'] });
      expect(freezing()).toEqual([]);
    });
    test('is only what was bought, not what was in there already', () => {
      freeze();
      const shop = todo('shop')[0]!.id, steps = () => { const { detail } = freezing()[0]!; return detail.type === 'simple' ? detail.steps : []; };
      go({ op: 'done', task: shop });
      const alone = steps();
      go({ op: 'undo', task: shop });
      putStock({ key: 'rice', name: 'rice', amount: 5000, location: 'freezer', expires: null, food: get('plan')!.foods.rice! });
      go({ op: 'done', task: shop });
      expect(alone.length).toBeGreaterThan(0);
      expect(steps()).toEqual(alone);
    });
    test('what stays out for tomorrow keeps two days, and is used up when its meal is skipped', () => {
      freeze();
      go({ op: 'done', task: todo('shop')[0]!.id });
      const plan = get('plan')!, eaten = Object.values(plan.recipes).find((r) => !r.batch)!;
      set('plan', { ...plan, recipes: { ...plan.recipes, [eaten.id]: { ...eaten, ingredients: [{ food: 'rice', grams: 200, qty: 1, unit: 'cup' }] } } });
      layOut();
      const { id, detail } = freezing().find((t) => t.id.startsWith('freeze:'))!;
      const kept = detail.type === 'simple' ? detail.thaw!.rice! : 0;
      expect(kept).toBeGreaterThan(100);
      go({ op: 'done', task: id });
      expect(get('thawed')!.rice).toEqual({ grams: kept, until: addDays(today, 2) });
      go({ op: 'undo', task: id });
      expect(get('thawed')).toEqual({});
    });
    test('can wait another half hour, and stays done', () => {
      freeze();
      go({ op: 'done', task: todo('shop')[0]!.id });
      const { id } = freezing()[0]!;
      go({ op: 'move', task: id, minute: minute + 75 });
      layOut();
      expect(freezing()[0]!.minute).toBe(minute + 75);
      go({ op: 'done', task: id });
      layOut();
      expect(freezing().map((t) => t.status)).toEqual(['done']);
    });
    test('is still to come when the phone was offline, and keeps that time', () => {
      freeze();
      go({ op: 'done', task: todo('shop')[0]!.id, at: Date.now() - 2 * 3_600_000 });
      expect(freezing()[0]!.minute).toBe(minute + 5);
      setSystemTime(new Date(Date.now() + 30 * 60_000));
      layOut();
      expect(freezing()[0]!.minute).toBe(minute + 5);
      clock();
    });
    test('comes from a receipt too', () => {
      freeze();
      read(line('rice', 2), line('yogurt', 1));
      expect(freezing().map((t) => t.title)).toEqual(['Freeze the rice']);
    });
  });
  describe('what comes out of the freezer', () => {
    const thawing = (day: string) => tasksBetween(day, day).find((t) => t.id === `${day}:thaw`);
    const stocked = () => pantry().find((s) => s.key === 'yogurt')!.amount;
    const later = (days: number) => { setSystemTime(new Date(Date.now() + days * 86_400_000)); dropSpoiled(now().day); layOut(); };
    beforeEach(() => {
      const plan = get('plan')!;
      const yogurt: Food = { ...plan.foods.yogurt!, location: 'freezer', section: 'Meat', thaw: true };
      set('plan', { ...plan, shops: [], foods: { ...plan.foods, yogurt } });
      putStock({ key: 'yogurt', name: 'Yogurt', amount: 9000, location: 'freezer', expires: null, food: yogurt });
      layOut();
    });
    afterEach(() => { clock(); });

    test('is what the next day needs, and changes with it', () => {
      const { detail, title } = thawing(today)!;
      expect(title).toBe('Thaw the yogurt');
      const grams = detail.type === 'simple' ? detail.thaw!.yogurt! : 0;
      expect(grams).toBeGreaterThan(100);
      // Without the meals there is nothing to take out.
      const plan = get('plan')!;
      set('plan', { ...plan, days: { ...plan.days, [dates[0]!]: [] } });
      layOut();
      expect(thawing(today)).toBeUndefined();
    });
    test('is gone when it was never eaten, and only that', () => {
      const { id, detail } = thawing(today)!;
      const grams = detail.type === 'simple' ? detail.thaw!.yogurt! : 0;
      go({ op: 'done', task: id });
      expect(get('thawed')!.yogurt!.grams).toBe(grams);
      expect(describeKitchen(today)).toContain('is thawed');
      later(2);
      expect(stocked()).toBe(9000);
      later(1);
      expect(stocked()).toBe(9000 - grams);
      expect(get('thawed')).toEqual({});
    });
    test('is used first, and undone with the chore', () => {
      const { id } = thawing(today)!;
      go({ op: 'done', task: id });
      go({ op: 'undo', task: id });
      expect(get('thawed')).toEqual({});
      go({ op: 'done', task: id });
      later(1);
      for (const t of tasksBetween(dates[0]!, dates[0]!)) if (t.kind === 'meal') go({ op: 'done', task: t.id });
      expect(get('thawed')).toEqual({});
    });
    test('is not counted on past its date', () => {
      go({ op: 'done', task: thawing(today)!.id });
      const grams = get('thawed')!.yogurt!.grams;
      later(2);
      // Good until tonight, so tomorrow needs its own.
      const { id, detail } = thawing(now().day)!;
      const more = detail.type === 'simple' ? detail.thaw!.yogurt! : 0;
      expect(more).toBeGreaterThan(100);
      go({ op: 'done', task: id });
      expect(get('thawed')!.yogurt!.grams).toBe(more);
      expect(stocked()).toBe(9000 - grams);
      go({ op: 'undo', task: id });
      expect(stocked()).toBe(9000);
    });
    test('is out by Thursday for whoever rests from Friday evening', () => {
      const friday = dates.find((d) => new Date(`${d}T12:00:00Z`).getUTCDay() === 5)!, thursday = addDays(friday, -1);
      const grams = () => { const d = thawing(thursday)?.detail; return d?.type === 'simple' ? d.thaw!.yogurt! : 0; };
      const one = grams();
      expect(thawing(friday)).toBeDefined();
      set('profile', { ...person, noTrain: [6], notes: ['Keeps the Sabbath'] });
      layOut();
      expect(thawing(friday)).toBeUndefined();
      expect(grams()).toBeGreaterThan(one * 1.5);
    });
    test('is thawed in water after a workout, not before it', () => {
      const plan = get('plan')!, dinner = { slot: 'dinner' as const, recipe: Object.values(plan.recipes).find((r) => r.ingredients.some((i) => i.food === 'yogurt'))!.id, servings: 1 };
      set('plan', { ...plan, prep: [], days: Object.fromEntries(Object.keys(plan.days).map((d) => [d, [dinner]])) });
      layOut();
      let looked = 0;
      for (let i = 0; i < 6; i++) {
        later(1);
        const day = now().day, tasks = tasksBetween(day, day);
        const thaw = tasks.find((t) => t.id === `${day}:thaw-now`), lift = tasks.find((t) => t.kind === 'lift'), meal = tasks.find((t) => t.id === `${day}:dinner`);
        if (!thaw || !lift || lift.minute > meal!.minute) continue;
        looked++;
        expect(thaw.minute).toBeGreaterThanOrEqual(lift.minute + lift.minutes);
        expect(meal!.minute - thaw.minute).toBeGreaterThanOrEqual(45);
      }
      expect(looked).toBeGreaterThan(0);
    });
    test('is cooked or thrown out when its meal was skipped', () => {
      const chores = () => range(now().day, get('plan')!.end).flatMap((d) => tasksBetween(d, d)).filter((t) => t.id.includes(':use:'));
      go({ op: 'done', task: thawing(today)!.id });
      later(1);
      expect(chores()).toEqual([]);
      const plan = get('plan')!;
      set('plan', { ...plan, days: Object.fromEntries(Object.keys(plan.days).map((d) => [d, []])), prep: [] });
      layOut();
      const until = get('thawed')!.yogurt!.until;
      expect(chores().map((t) => [t.id, t.title])).toEqual([[`${until}:use:yogurt`, 'Use up the raw yogurt']]);
      go({ op: 'done', task: chores()[0]!.id });
      layOut();
      expect(chores()[0]!.status).toBe('done');
    });
    test('fish leaves its vacuum pack', () => {
      const plan = get('plan')!;
      const steps = () => { const { detail } = thawing(today)!; return detail.type === 'simple' ? detail.steps.join() : ''; };
      expect(steps()).not.toContain('vacuum');
      set('plan', { ...plan, foods: { ...plan.foods, yogurt: { ...plan.foods.yogurt!, name: 'Salmon fillets' } } });
      layOut();
      expect(steps()).toContain('vacuum');
    });
    test('can still be thawed in water when the cooking moved to later', () => {
      const { day } = now(), plan = get('plan')!, id = 'prep:late';
      set('profile', { ...person, liftsPerWeek: 0, runsPerWeek: 0, work: null });
      set('plan', { ...plan, days: {}, recipes: { ...plan.recipes, bowl: { ...Object.values(plan.recipes).find((r) => r.ingredients.some((i) => i.food === 'yogurt'))!, id: 'bowl', batch: true } }, prep: [{ id: 'late', day, title: 'Cook', minutes: 40, recipe: 'bowl', servings: 1, steps: [] }] });
      layOut();
      const thaw = () => taskById(`${day}:thaw-now`)?.task;
      const { task } = taskById(id)!;
      expect(thaw()!.minute).toBe(task.minute - 75);
      putTask({ ...task, minute: 20 * 60 });
      setSystemTime(new Date(Date.now() + (task.minute + 60 - now().minute) * 60_000));
      layOut();
      expect(taskById(id)!.task.minute).toBe(20 * 60);
      expect(thaw()!.minute).toBe(20 * 60 - 75);
      // Not while they are at work.
      db.exec('DELETE FROM tasks');
      clock();
      set('profile', { ...person, liftsPerWeek: 0, runsPerWeek: 0, work: { days: [2], start: 540, end: 1080 } });
      layOut();
      expect(thaw()!.minute).toBeGreaterThanOrEqual(1080);
      expect(taskById(id)!.task.minute - thaw()!.minute).toBeGreaterThanOrEqual(45);
    });
    test('can still be thawed in water the day after', () => {
      later(1);
      expect(tasksBetween(dates[0]!, dates[0]!).map((t) => t.id)).toContain(`${dates[0]}:thaw-now`);
      clock();
      go({ op: 'done', task: thawing(today)!.id });
      later(1);
      expect(tasksBetween(dates[0]!, dates[0]!).map((t) => t.id)).not.toContain(`${dates[0]}:thaw-now`);
    });
  });
  test('the rest of an opened can goes in the fridge, once', () => {
    const plan = get('plan')!;
    const can: Food = { ...plan.foods.rice!, key: 'beans', name: 'Beans', packGrams: 400, location: 'pantry', openDays: 4 };
    const bowl = { ...Object.values(plan.recipes)[0]!, id: 'beans', batch: false, ingredients: [{ food: 'beans', grams: 150, qty: 150, unit: 'g' }], steps: ['Heat.'] };
    putStock({ key: 'beans', name: 'Beans', amount: 800, location: 'pantry', expires: null, food: can });
    set('plan', { ...plan, foods: { ...plan.foods, beans: can }, recipes: { ...plan.recipes, beans: bowl }, prep: [], days: Object.fromEntries(dates.slice(0, 4).map((d) => [d, [{ slot: 'dinner' as const, recipe: 'beans', servings: 1 }]])) });
    layOut();
    const said = dates.slice(0, 4).map((d) => { const { detail } = taskById(`${d}:dinner`)!.task; return detail.type === 'meal' && detail.steps.some((s) => s.includes('rest of the opened beans')); });
    // 400 is two and two thirds of them: the first and the third open one.
    expect(said).toEqual([true, false, true, false]);
  });
  test('what is bought frozen for tonight is thawed first', () => {
    const plan = get('plan')!, day = dates[0]!;
    const fish: Food = { ...plan.foods.rice!, key: 'fish', name: 'Salmon', packGrams: 400, section: 'Frozen', location: 'freezer', thaw: true };
    const meal = { ...Object.values(plan.recipes)[0]!, id: 'fish', minutes: 15, batch: false, ingredients: [{ food: 'fish', grams: 200, qty: 200, unit: 'g' }], steps: ['Fry.'] };
    set('plan', { ...plan, shops: [day], foods: { ...plan.foods, fish }, recipes: { ...plan.recipes, fish: meal }, prep: [], days: { [day]: [{ slot: 'dinner' as const, recipe: 'fish', servings: 1 }] } });
    layOut();
    const { detail, minutes } = taskById(`${day}:dinner`)!.task;
    expect(detail.type === 'meal' && detail.steps).toEqual([expect.stringContaining('first thaw the salmon'), 'Fry.']);
    expect(minutes).toBe(45);
    // Still so once it is bought.
    setSystemTime(new Date(Date.now() + 86_400_000));
    go({ op: 'done', task: `${day}:shop` });
    const after = taskById(`${day}:dinner`)!.task.detail;
    expect(after.type === 'meal' && after.steps).toEqual([expect.stringContaining('first thaw the salmon'), 'Fry.']);
    clock();
  });
  test('a spoonful left in a jar does not make the next one old', () => {
    const jar: Food = { ...get('plan')!.foods.rice!, key: 'sauce', name: 'Sauce', packGrams: 680, location: 'pantry', openDays: 5 };
    putStock({ key: 'sauce', name: 'Sauce', amount: 680, location: 'pantry', expires: null, food: jar });
    consume({ sauce: 678 }, today);
    buy(jar, 1, today);
    consume({ sauce: 226 }, addDays(today, 5));
    expect(get('opened')!.sauce).toBe(addDays(today, 10));
    dropSpoiled(addDays(today, 6));
    expect(pantry().find((s) => s.key === 'sauce')!.amount).toBe(456);
  });
  test('the date of the last pack does not count for one that keeps', () => {
    const cheese: Food = { ...get('plan')!.foods.rice!, key: 'cheese', name: 'Cheese', packGrams: 227, location: 'fridge', openDays: 5 };
    putStock({ key: 'cheese', name: 'Cheese', amount: 227, location: 'fridge', expires: null, food: cheese });
    consume({ cheese: 200 }, today);
    buy({ ...cheese, openDays: null }, 1, today);
    consume({ cheese: 100 }, addDays(today, 5));
    dropSpoiled(addDays(today, 6));
    expect(pantry().find((s) => s.key === 'cheese')!.amount).toBe(154);
  });
  test('an opened can is good for a few days, a closed one is not touched', () => {
    const can: Food = { ...get('plan')!.foods.rice!, key: 'beans', name: 'Beans', packGrams: 400, location: 'pantry', openDays: 4 };
    const beans = () => pantry().find((s) => s.key === 'beans')?.amount;
    const later = (days: number) => { setSystemTime(new Date(Date.now() + days * 86_400_000)); dropSpoiled(now().day); };
    putStock({ key: 'beans', name: 'Beans', amount: 800, location: 'pantry', expires: null, food: can });
    consume({ beans: 100 });
    expect(get('opened')!.beans).toBe(addDays(today, 4));
    later(2);
    consume({ beans: 100 });
    // Still the same can.
    expect(get('opened')!.beans).toBe(addDays(today, 4));
    later(2);
    expect(beans()).toBe(600);
    later(1);
    expect(beans()).toBe(400);
    expect(get('opened')).toEqual({});
    clock();
  });
  test('what no recipe uses is bought once', () => {
    const plan = get('plan')!;
    const tabs: Food = { ...plan.foods.rice!, key: 'glucose', name: 'Glucose tablets', packGrams: 100 };
    set('plan', { ...plan, foods: { ...plan.foods, glucose: tabs }, extras: ['glucose'] });
    layOut();
    const listed = () => { const d = todo('shop')[0]?.detail; return d?.type === 'shop' && d.items.some((i) => i.food === 'glucose'); };
    expect(listed()).toBe(true);
    putStock({ key: 'glucose', name: 'Glucose tablets', amount: 100, location: 'pantry', expires: null, food: tabs });
    layOut();
    expect(listed()).toBeFalsy();
  });
  test('a portion eaten long after it was cooked comes out of the freezer', () => {
    const plan = get('plan')!;
    const batch = Object.values(plan.recipes).find((r) => r.batch)!;
    const far = dates.find((d) => d > addDays(today, 5)) ?? dates.at(-1)!;
    const eve = addDays(far, -1);
    const row = () => tasksBetween(eve, eve).find((t) => t.id === `${eve}:thaw`);
    const put = (storage: string) => { set('plan', { ...plan, recipes: { ...plan.recipes, [batch.id]: { ...batch, storage } }, prep: plan.prep.map((x) => ({ ...x, day: today })), days: { ...plan.days, [far]: [{ slot: 'lunch', recipe: batch.id, servings: 1 }] } }); layOut(); };
    put('Fridge, four days.');
    expect(row()).toBeUndefined();
    put('Three in the fridge, one in the freezer.');
    expect(row()!.detail).toMatchObject({ thaw: {} });
  });
  test('nothing is thawed that is still in the store', () => {
    const plan = get('plan')!;
    set('plan', { ...plan, shops: [dates[0]!], foods: { ...plan.foods, yogurt: { ...plan.foods.yogurt!, location: 'freezer', thaw: true } } });
    layOut();
    expect(tasksBetween(today, today).map((t) => t.id)).not.toContain(`${today}:thaw`);
  });
  test('what is eaten at work is packed before leaving, unless they work at home', () => {
    const carry = () => tasksBetween(dates[0]!, dates[0]!).find((t) => t.kind === 'carry');
    const work = { days: [0, 1, 2, 3, 4, 5, 6], start: 540, end: 1080 };
    for (const atHome of [undefined, true]) { set('profile', { ...person, work: { ...work, atHome } }); layOut(); expect(carry()).toBeUndefined(); }
    set('profile', { ...person, work: { ...work, atHome: false } });
    layOut();
    expect(carry()!.minute + carry()!.minutes).toBeLessThanOrEqual(540);
    const { detail } = carry()!;
    expect(detail.type === 'prep' && detail.items.length).toBeGreaterThan(0);
  });
  test('what was made to take along is gone, also when it was not eaten', () => {
    set('profile', { ...person, work: { days: [0, 1, 2, 3, 4, 5, 6], start: 540, end: 1080, atHome: false } });
    layOut();
    const carry = tasksBetween(dates[0]!, dates[0]!).find((t) => t.kind === 'carry')!.detail;
    const id = carry.type === 'prep' ? carry.meals![0]! : '', { detail } = taskById(id)!.task;
    const [key, n] = Object.entries(detail.type === 'meal' ? detail.use : {})[0]!, has = () => pantry().find((s) => s.key === key)?.amount ?? 0;
    putStock({ key, name: key, amount: n * 3, location: 'pantry', expires: null, food: get('plan')!.foods[key]! });
    go({ op: 'skip', task: id });
    expect(has()).toBeCloseTo(n * 3);
    go({ op: 'undo', task: id }); go({ op: 'done', task: `${dates[0]}:carry` }); go({ op: 'skip', task: id });
    expect(has()).toBeCloseTo(n * 2);
    go({ op: 'undo', task: id });
    expect(has()).toBeCloseTo(n * 3);
  });
  test('with no time before work it is packed the evening before, and only once', () => {
    const carry = () => tasksBetween(today, dates[1]!).filter((t) => t.id === `${dates[0]}:carry`);
    set('profile', { ...person, wake: 480, work: { days: [0, 1, 2, 3, 4, 5, 6], start: 510, end: 1080, atHome: false } });
    layOut();
    expect(carry().map((t) => [t.day, t.title])).toEqual([[today, 'Pack tomorrow’s food for work']]);
    go({ op: 'done', task: carry()[0]!.id });
    setSystemTime(new Date(Date.now() + 86_400_000));
    layOut();
    expect(carry().map((t) => [t.day, t.status])).toEqual([[today, 'done']]);
    clock();
  });
  test('too much food makes the coming meals smaller, and too little the ones not cooked yet bigger', () => {
    const plan = get('plan')!;
    const kcal = () => get('plan')!.days[dates[0]!]!.reduce((s, m) => s + macrosOf(plan, plan.recipes[m.recipe]!.ingredients, m.servings).kcal, 0);
    const lunch = () => get('plan')!.days[dates[0]!]!.find((m) => m.slot === 'lunch')!.servings;
    const before = kcal();
    resize(0.9, dates[0]!);
    expect(Math.abs(kcal() / before - 0.9)).toBeLessThan(0.02);
    expect(lunch()).toBeCloseTo(0.9);
    resize(1.1 / 0.9, dates[1]!);
    expect(Math.abs(kcal() / before - 0.9)).toBeLessThan(0.02);
    set('plan', plan);
    resize(1.1, dates[0]!);
    expect(Math.abs(kcal() / before - 1.1)).toBeLessThan(0.02);
    expect(lunch()).toBe(1);
  });
  test('the lunch of a cooking session that was missed becomes that day’s dinner', () => {
    const plan = get('plan')!;
    const [lunch, dinner] = ['lunch', 'dinner'].map((s) => plan.days[dates[0]!]!.find((m) => m.slot === s)!.recipe);
    setSystemTime(new Date(Date.now() + 86_400_000));
    const moved = carryOver()!;
    const now = (slot: string) => moved.days[dates[0]!]!.find((m) => m.slot === slot)!.recipe;
    expect([now('lunch'), now('dinner')]).toEqual([dinner!, lunch!]);
    clock();
  });
  test('portions are not counted on once a meal before has them', () => {
    const plan = get('plan')!;
    const box = plan.prep[0]!.recipe!, last = dates.at(-1)!;
    // Cooked today for the days before, and again on the last evening for its own dinner.
    set('plan', {
      ...plan, prep: [{ ...plan.prep[0]!, servings: dates.length - 1 }, { ...plan.prep[0]!, id: 'again', day: last }],
      days: { ...plan.days, [last]: plan.days[last]!.map((m) => ({ ...m, recipe: m.slot === 'dinner' ? box : plan.days[last]!.find((x) => x.slot === 'dinner')!.recipe })) },
    });
    putStock({ key: `portion:${box}`, name: 'Box', amount: dates.length - 1, location: 'fridge', expires: null, food: null });
    layOut();
    const at = (id: string) => taskById(id)!.task;
    expect(at(`${last}:dinner`).minute).toBeGreaterThanOrEqual(at('prep:again').minute + at('prep:again').minutes);
  });
  test('a pick-up avoids the days stores are closed', () => {
    expect(['2026-12-25', '2027-01-01', '2026-11-26', '2026-11-19', '2026-12-24'].map(isHoliday)).toEqual([true, true, true, false, false]);
  });
  test('cooking and dinner come after the shop, also once it is done', () => {
    const plan = get('plan')!;
    set('profile', { ...person, work: { days: [0, 1, 2, 3, 4, 5, 6], start: 540, end: 1080 } });
    set('plan', { ...plan, days: { ...plan.days, [today]: [{ slot: 'dinner', recipe: plan.days[dates[0]!]!.find((m) => m.slot === 'dinner')!.recipe, servings: 1 }] } });
    layOut();
    const at = (kind: string) => tasksBetween(today, today).find((t) => t.kind === kind)!;
    const shop = at('shop'), end = shop.minute + shop.minutes;
    expect(at('prep').minute).toBeGreaterThanOrEqual(end);
    setSystemTime(new Date(Date.now() + (end - now().minute) * 60_000));
    go({ op: 'done', task: shop.id });
    expect(at('prep').minute).toBeGreaterThanOrEqual(end);
    expect(taskById(`${today}:dinner`)!.task.minute).toBeGreaterThanOrEqual(end);
    clock();
  });
  test('a finished list is what was bought, and undoing brings all of it back', () => {
    const shop = todo('shop')[0]!;
    const items = () => { const d = taskById(shop.id)!.task.detail; return d.type === 'shop' ? d.items.map((i) => i.food).sort() : []; };
    const note = () => taskById(shop.id)!.task.note;
    go({ op: 'done', task: shop.id, missing: ['rice'] });
    expect(items()).toEqual(['yogurt']);
    expect(note()).toContain('1 item · about $40');
    // A receipt has no news about it either.
    expect(read(line('yogurt', 10))).toEqual([]);
    go({ op: 'undo', task: shop.id });
    expect(items()).toEqual(['rice', 'yogurt']);
    expect(note()).toBe(shop.note);
  });
  describe('a receipt', () => {
    const amount = (key: string) => pantry().find((s) => s.key === key)?.amount ?? 0;
    test('settles the trip with what was really bought', () => {
      const shop = todo('shop')[0]!;
      expect(read(line('rice', 1, food('rice', 5000)), line('yogurt', 10), line('beer', 1, food('beer', 330)))).toEqual([]);
      const done = taskById(shop.id)!.task;
      expect(done.status).toBe('done');
      expect(done.detail.type === 'shop' && done.detail.items.map((i) => i.food)).toEqual(['rice', 'yogurt', 'beer']);
      expect([amount('rice'), amount('beer')]).toEqual([5000, 330]);
      expect(get('reply')!.text).toContain('Extra: beer');
      go({ op: 'undo', task: shop.id });
      expect([amount('rice'), amount('beer')]).toEqual([0, 0]);
      expect(todo('shop')[0]!.id).toBe(shop.id);
    });
    test('counts once after the list was ticked off, and when sent twice', () => {
      go({ op: 'done', task: todo('shop')[0]!.id });
      go({ op: 'done', task: todo('prep')[0]!.id });
      expect(amount('rice')).toBe(1000);
      expect(read(line('rice', 2), line('yogurt', 10))).toEqual([]);
      expect(amount('rice')).toBe(1000);
      read(line('rice', 2), line('yogurt', 10));
      expect(amount('rice')).toBe(1000);
    });
    test('says what was missing, once', () => {
      expect(read(line('yogurt', 10))).toEqual(['rice']);
      expect(read(line('yogurt', 10))).toEqual([]);
    });
    test('from another store only adds', () => {
      const shop = todo('shop')[0]!;
      go({ op: 'done', task: shop.id });
      expect(read(line('beer', 6, food('beer', 330)))).toEqual([]);
      expect([amount('rice'), amount('beer')]).toEqual([4000, 1980]);
      expect(taskById(shop.id)!.task.status).toBe('done');
    });
    test('for little of the list leaves the rest on it', () => {
      read(line('beer', 1, food('beer', 330)));
      expect(todo('shop').length).toBe(1);
      expect(get('reply')!.text).toContain('still on your list');
    });
    test('that cannot be read changes nothing', () => {
      expect(() => settle({ readable: false, lines: [], total: null }, tripFor(null))).toThrow('couldn’t be read');
      expect(todo('shop').length).toBe(1);
    });
  });
  test('what has gone off does not come back with the new', () => {
    const milk = food('milk', 1000);
    const have = () => pantry().map((s) => [s.key, s.amount, s.expires]);
    buy(milk, 1, '2026-12-01');
    buy(milk, 1, '2026-12-05');
    expect(have()).toEqual([['milk', 2000, '2026-12-15']]);
    buy(milk, 1, '2026-12-20');
    expect(have()).toEqual([['milk', 1000, '2026-12-30']]);
    const peas = { ...food('peas', 500), location: 'freezer' as const };
    buy(peas, 1, '2026-10-01');
    buy(peas, 1, '2026-12-20');
    expect(have()[1]).toEqual(['peas', 1000, '2026-12-30']);
  });
  test('skipping a shop puts it off, and undoing brings it back', () => {
    const shop = todo('shop')[0]!;
    go({ op: 'skip', task: shop.id });
    expect(todo('shop').map((t) => t.day)).toEqual([addDays(today, 1)]);
    go({ op: 'undo', task: shop.id });
    expect(todo('shop').map((t) => t.day)).toEqual([today]);
  });
  test('a lift moves the program on, once', () => {
    const lift = todo('lift')[0];
    if (!lift || lift.detail.type !== 'lift') return;
    const id = lift.id;
    const at = Date.now();
    go({ op: 'done', task: id, lift: { startedAt: at - 3_600_000, endedAt: at, exercises: lift.detail.exercises.map((e) => ({ name: e.name, weight: e.weight, target: e.reps, reps: Array(e.sets).fill(e.reps) })) } });
    expect(get('program')!.lifts.Squat!.weight).toBe(50);
    expect(workoutsSince(addDays(today, -1)).length).toBe(1);
    const next = todo('lift')[0]!;
    expect(next.title).toBe('Workout B');
    go({ op: 'undo', task: id });
    expect(get('program')!.lifts.Squat!.weight).toBe(45);
    expect(workoutsSince(addDays(today, -1)).length).toBe(0);
  });
  test('history goes back to the first day, and stops before today', () => {
    const [task] = todo('lift');
    const { until, minutes, kind, title, note, detail } = task!;
    const put = (day: string) => db.query('INSERT INTO tasks (id, day, minute, until, minutes, kind, title, note, detail) VALUES (?, ?, 600, ?, ?, ?, ?, ?, ?)').run(`${day}:old`, day, until, minutes, kind, title, note, JSON.stringify(detail));
    for (const back of [-400, -1]) put(addDays(today, back));
    expect(history().tasks.map((t) => t.id)).toEqual([-400, -1].map((back) => `${addDays(today, back)}:old`));
    expect(history().tasks[0]!.detail).toEqual(detail);
    db.query("DELETE FROM tasks WHERE id LIKE '%:old'").run();
  });
  test('a workout can be changed for the day, and the program does not learn of it', () => {
    const task = todo('lift')[0]!, id = task.id, at = Date.now();
    set('program', { ...get('program')!, lifts: { ...get('program')!.lifts, Squat: { weight: 135, increment: 5, fails: 0 } } });
    layOut();
    const lift = () => { const d = taskById(id)!.task.detail; if (d.type !== 'lift') throw new Error(); return d; };
    const planned = lift().exercises;
    expect(planned.map((e) => e.name)).toEqual(['Squat', 'Bench Press', 'Barbell Row']);
    go({ op: 'tweak', task: id, key: 'Squat', tweak: { sets: Array(4).fill({ weight: 115, reps: 5 }) } });
    go({ op: 'tweak', task: id, key: 'Squat', tweak: { sets: Array(3).fill({ weight: 95, reps: 5 }) } });
    go({ op: 'tweak', task: id, key: 'Bench Press', tweak: { gone: true } });
    // Planning again keeps it.
    layOut();
    expect(lift().exercises.map((e) => [e.name, e.weight, e.sets, e.reps])).toEqual([['Squat', 95, 3, 5], ['Barbell Row', 65, 5, 5]]);
    expect(lift().exercises[0]!.warmups.at(-1)!.weight).toBeLessThan(95);
    expect(lift().planned).toEqual(planned);
    expect(taskById(id)!.task.minutes).toBeLessThan(task.minutes);
    // No other day has it, and none counts on more weight after it.
    const after = todo('lift')[1]!.detail;
    expect(after.type === 'lift' && [after.planned, after.exercises.find((e) => e.name === 'Squat')!.weight]).toEqual([undefined, 135]);
    expect(() => go({ op: 'tweak', task: id, key: 'Squat', tweak: { sets: [] } })).toThrow('Check the weight');

    go({ op: 'done', task: id, lift: { startedAt: at - 3_600_000, endedAt: at, exercises: lift().exercises.map((e) => ({ name: e.name, weight: e.weight, target: e.reps, reps: Array(e.sets).fill(e.reps) })) } });
    const { lifts } = get('program')!;
    expect([lifts.Squat!.weight, lifts.Squat!.fails, lifts['Bench Press']!.weight, lifts['Barbell Row']!.weight]).toEqual([135, 0, 45, 70]);
    expect(todo('lift')[0]!.title).toBe('Workout B');
    // Nor when it is put right afterwards.
    const { id: done, startedAt, endedAt, exercises } = lifting().lifts[0]!;
    go({ op: 'fix', key: done, lift: { startedAt, endedAt, exercises: exercises.map((e) => ({ ...e, reps: e.reps.map(() => 4) })) } });
    expect(get('program')!.lifts.Squat).toMatchObject({ weight: 135, fails: 0 });

    go({ op: 'undo', task: id });
    expect(lift().exercises.length).toBe(2);
    // Another day has it as it was changed.
    const later = addDays(task.day, 1);
    go({ op: 'move', task: id, day: later, minute: 600 });
    const moved = taskById(`${later}:lift`)!.task.detail;
    expect(moved.type === 'lift' && moved.exercises.map((e) => [e.name, e.weight])).toEqual([['Squat', 95], ['Barbell Row', 65]]);
    go({ op: 'move', task: `${later}:lift`, day: task.day, minute: 1000 });
    expect(() => go({ op: 'tweak', task: id, key: 'Squat', tweak: { sets: [{ weight: 95, reps: 5 }, { weight: 0, reps: 5 }] } })).toThrow('Check the weight');
    go({ op: 'tweak', task: id });
    expect(lift()).toMatchObject({ exercises: planned });
    expect(lift().planned).toBeUndefined();
  });
  test('sets can be changed one by one', () => {
    const work = [{ percent: 65, reps: 5 }, { percent: 75, reps: 5 }, { percent: 85, reps: 5, plus: true }], p = defaultProgram('lb');
    const like = (name: string, more: object) => ({ name, equipment: 'barbell' as const, sets: 3, reps: 5, repsMax: null, timed: false, rest: 180, weight: 200, warmups: [], note: 'Again', ...more });
    const d: LiftDetail = { type: 'lift', workout: 'A', unit: 'lb', exercises: [like('Squat', { work }), like('Row', { repsMax: 8 })] };
    const after = (name: string, sets: [number, number][]) => {
      set('tweaks', { x: { [name]: { sets: sets.map(([weight, reps]) => ({ weight, reps })) } } });
      return tweakedLift('x', d, p).exercises.find((e) => e.name === name)!;
    };
    // The heaviest is the working weight, and each is done with exactly what they chose.
    const row = after('Row', [[135, 8], [185, 5], [200, 3]]);
    expect(row).toMatchObject({ weight: 200, sets: 3, reps: 3, repsMax: null, note: '', justToday: true, work: [{ percent: 67.5, reps: 8, weight: 135 }, { reps: 5, weight: 185 }, { percent: 100, reps: 3 }] });
    expect(row.warmups.at(-1)!.weight).toBeLessThan(135);
    // All alike, it is a plain exercise.
    expect(after('Row', [[185, 5], [185, 5]])).toMatchObject({ weight: 185, sets: 2, reps: 5, repsMax: 8 });
    expect(after('Row', [[185, 6], [185, 6]]).repsMax).toBeNull();
    expect(after('Squat', [[150, 5], [150, 5]]).work).toBeUndefined();
    // As many as they can stays so while its reps do.
    expect(after('Squat', [[130, 5], [150, 5], [180, 5]]).work!.map((w) => w.plus)).toEqual([undefined, undefined, true]);
    expect(after('Squat', [[130, 5], [150, 5], [180, 3]]).work!.at(-1)!.plus).toBeUndefined();
    // Back to the same numbers is no change, so it counts for the program again.
    expect(after('Squat', [[130, 5], [150, 5], [170, 5]])).toMatchObject({ work, note: 'Again' });
    expect(after('Row', [[200, 5], [200, 5], [200, 5]]).justToday).toBeUndefined();

    set('tweaks', { x: { Squat: { gone: true } } });
    expect(tweakedLift('x', d, p).exercises.length).toBe(1);
    expect(tweakedLift('y', d, p)).toBe(d);
  });
  test('a stretch can be changed for the day', () => {
    const task = todo('stretch')[0]!;
    const holds = () => { const d = taskById(task.id)!.task.detail; if (d.type !== 'stretch') throw new Error(); return d.holds; };
    const [first, second] = holds();
    go({ op: 'tweak', task: task.id, key: first!.name, tweak: { gone: true } });
    go({ op: 'tweak', task: task.id, key: second!.name, tweak: { seconds: 20 } });
    expect(holds()[0]).toMatchObject({ name: second!.name, seconds: 20 });
    expect(taskById(task.id)!.task.minutes).toBeLessThan(task.minutes);
    go({ op: 'tweak', task: task.id });
    expect(holds().slice(0, 2)).toEqual([first!, second!]);
  });
  test('set up in the evening, it starts with the first workout all the same', () => {
    for (const hour of ['08', '18', '23']) {
      setSystemTime(new Date(`2026-12-22T${hour}:08:00-08:00`));
      db.exec('DELETE FROM kv; DELETE FROM tasks');
      set('profile', person);
      set('program', defaultProgram('lb'));
      layOut();
      const lift = tasksBetween('2026-12-22', '2026-12-28').find((t) => t.kind === 'lift')!;
      expect([lift.day, lift.title, lift.detail.type === 'lift' && lift.detail.exercises[0]!.weight]).toEqual([hour === '08' ? '2026-12-22' : '2026-12-24', 'Workout A', 45]);
    }
    clock();
  });
  test('a wrong number can be put right, and the next weight follows it', () => {
    const at = Date.now();
    const lift = (weight: number, reps: number[]) => ({ startedAt: at - 3_600_000, endedAt: at, exercises: [{ name: 'Squat', weight, target: 5, reps }, { name: 'Bench Press', weight: 45, target: 5, reps: [5, 5, 5, 5, 5] }] });
    const first = todo('lift')[0]!;
    go({ op: 'done', task: first.id, lift: lift(135, [5, 5, 5, 5, 5]) });
    const id = lifting().lifts[0]!.id;
    const squat = () => get('program')!.lifts.Squat!;
    expect(squat().weight).toBe(140);
    // It was 185, and the last set came up short.
    go({ op: 'fix', key: id, lift: lift(185, [5, 5, 5, 5, 3]) });
    expect(lifting().lifts[0]).toMatchObject({ id, name: 'Workout A', unit: 'lb', deload: false });
    expect(lifting().lifts[0]!.exercises[0]).toMatchObject({ weight: 185, reps: [5, 5, 5, 5, 3], equipment: 'barbell', timed: false });
    expect(squat()).toMatchObject({ weight: 185, fails: 1 });
    expect(get('program')!.lifts['Bench Press']!.weight).toBe(50);
    expect(rewards().lifts.find((l) => l.name === 'Squat')).toMatchObject({ weight: 185, reps: 5 });
    // Nonsense changes nothing, and neither does something that is not there.
    expect(() => go({ op: 'fix', key: id, lift: lift(-5, [5]) })).toThrow('Check the weight');
    // The warm-up is on record, stays there when an older app corrects the rest, and moves no weights.
    const warm = lift(185, [5, 5, 5, 5, 3]);
    Object.assign(warm.exercises[0]!, { warmups: [{ weight: 45, reps: 5 }, { weight: 135, reps: 3 }] });
    go({ op: 'fix', key: id, lift: warm });
    go({ op: 'fix', key: id, lift: lift(185, [5, 5, 5, 5, 3]) });
    expect(lifting().lifts[0]!.exercises[0]!.warmups).toEqual([{ weight: 45, reps: 5 }, { weight: 135, reps: 3 }]);
    expect(squat()).toMatchObject({ weight: 185, fails: 1 });
    Object.assign(warm.exercises[0]!, { warmups: [{ weight: 45, reps: -1 }] });
    expect(() => go({ op: 'fix', key: id, lift: warm })).toThrow('Check the weight');
    go({ op: 'fix', key: 'nowhere', lift: lift(95, [5]) });
    expect(squat().weight).toBe(185);
    // Said to Cue since, so the correction leaves it alone.
    set('program', { ...get('program')!, lifts: { ...get('program')!.lifts, Squat: { ...squat(), weight: 200 } } });
    go({ op: 'fix', key: id, lift: lift(135, [5, 5, 5, 5, 5]) });
    expect(squat().weight).toBe(200);
  });
  test('a set that is taken out takes only its own time along', () => {
    const at = Date.now(), times = [at - 3000, at - 2000, at - 1000];
    const lift = (reps: number[], ats?: (number | null)[]) => ({ startedAt: at - 3_600_000, endedAt: at, exercises: [{ name: 'Squat', weight: 135, target: 5, reps, at: ats }] });
    go({ op: 'done', task: todo('lift')[0]!.id, lift: lift([5, 5, 5], times) });
    const { id } = lifting().lifts[0]!, kept = () => lifting().lifts[0]!.exercises[0]!.at;
    go({ op: 'fix', key: id, lift: lift([5, 5], [times[0]!, times[2]!]) });
    expect(kept()).toEqual([times[0]!, times[2]!]);
    go({ op: 'fix', key: id, lift: lift([5, 5, 5], [times[0]!, times[2]!, null]) });
    expect(kept()).toEqual([times[0]!, times[2]!, null]);
    // An older app sends the times as they were, which no longer fit.
    go({ op: 'fix', key: id, lift: lift([5, 5], [times[0]!, times[2]!, null]) });
    expect(kept()).toBeUndefined();
  });
  test('what was lifted since is not undone with an older workout', () => {
    const lift = (daysAgo: number, weight: number) => { const at = Date.now() - daysAgo * 86_400_000; return { startedAt: at - 3_600_000, endedAt: at, exercises: [{ name: 'Squat', weight, target: 5, reps: [5, 5, 5, 5, 5] }] }; };
    const a = todo('lift')[0]!;
    go({ op: 'done', task: a.id, lift: lift(2, 100) });
    const b = todo('lift')[0]!;
    go({ op: 'done', task: b.id, lift: lift(0, 105) });
    const old = lifting().lifts.at(-1)!;
    go({ op: 'fix', key: old.id, lift: lift(2, 65) });
    expect(get('program')!.lifts.Squat!.weight).toBe(110);
    go({ op: 'undo', task: a.id });
    expect(get('program')!.lifts.Squat!.weight).toBe(110);
    expect(lifting().lifts.length).toBe(1);
    go({ op: 'undo', task: b.id });
    expect(get('program')!.lifts.Squat!.weight).toBe(105);
  });
  test('moving a task holds', () => {
    const t = tasksBetween(dates[1]!, dates[1]!).find((x) => x.kind === 'meal')!;
    go({ op: 'move', task: t.id, minute: 700 });
    layOut();
    expect(taskById(t.id)!.task.minute).toBe(700);
  });
  test('eating something else, swapping and changing portions', () => {
    const [a, b, c] = ['breakfast', 'snack', 'dinner'].map((s) => `${dates[0]}:${s}`) as [string, string, string];
    apply([
      { op: 'ate', task: a, name: 'Burrito', macros: { kcal: 900, protein: 40, carbs: 90, fat: 40 }, used: [] },
      { op: 'servings', task: b, servings: 0.5 },
      { op: 'swap', task: c, name: 'Rice bowl', minutes: 5, foods: [], ingredients: [{ food: 'rice', grams: 500, qty: 2, unit: 'cup' }], steps: ['Eat.'] },
    ]);
    expect(taskById(a)!.task).toMatchObject({ title: 'Burrito', status: 'done' });
    expect(taskById(b)!.task.detail).toMatchObject({ macros: { kcal: 300 } });
    expect(taskById(c)!.task).toMatchObject({ title: 'Rice bowl' });
    go({ op: 'undo', task: a });
    expect(taskById(a)!.task).toMatchObject({ title: 'bowl', status: 'todo' });
  });
  describe('cooked portions', () => {
    const plan = () => get('plan')!;
    const id = () => plan().prep[0]!.recipe!, key = () => `portion:${id()}`;
    const lots = () => { const s = pantry().find((x) => x.key === key()); return s ? lotsOf(s) : []; };
    const store = (storage: string) => { set('plan', { ...plan(), recipes: { ...plan().recipes, [id()]: { ...plan().recipes[id()]!, storage } } }); layOut(); };
    const cook = () => go({ op: 'done', task: todo('prep')[0]!.id });
    afterEach(clock);

    test('go in the freezer when they are for later than the fridge keeps them', () => {
      store('Four in the fridge, one in the freezer.');
      cook();
      expect(lots()).toEqual([{ n: 4, until: addDays(today, 4) }, { n: 1, until: null }]);
      expect(describeKitchen(today)).toContain(`4.0 good until ${addDays(today, 4)} and 1.0 frozen`);
      go({ op: 'undo', task: `prep:${plan().prep[0]!.id}` });
      expect(lots()).toEqual([]);
    });
    test('do not go in there for meals that another session is for', () => {
      store('Four in the fridge, one in the freezer.');
      const [first] = plan().prep, days = Object.fromEntries(Object.entries(plan().days).map(([d, meals]) => [d, d === dates[0] ? meals.filter((m) => m.slot !== 'lunch') : meals]));
      const far = range(addDays(today, 6), addDays(today, 7)).map((d) => [d, [{ slot: 'lunch' as const, recipe: id(), servings: 1 }]]);
      // Lunch on five more days than today's three are for, the last three from a session in between.
      set('plan', { ...plan(), end: addDays(today, 7), days: { ...days, ...Object.fromEntries(far) }, prep: [{ ...first!, servings: 3 }, { ...first!, id: 'second', day: addDays(today, 4), servings: 3 }] });
      layOut();
      cook();
      expect(lots()).toEqual([{ n: 3, until: addDays(today, 4) }]);
    });
    test('what does not freeze is finished instead', () => {
      store('Fridge, four days. Do not freeze.');
      cook();
      set('plan', { ...plan(), days: {} });
      layOut();
      const chore = () => tasksBetween(today, dates.at(-1)!).find((t) => t.id.includes(':left:'))!;
      expect(chore().title).toBe('Finish the box');
      expect(chore().detail).not.toHaveProperty('ice');
      // Told once, not every day until it is off.
      const { day, id: said } = chore();
      go({ op: 'done', task: said });
      setSystemTime(new Date(Date.now() + (Date.parse(day) - Date.parse(today)) + 86_400_000));
      layOut();
      expect(tasksBetween(addDays(day, 1), dates.at(-1)!).filter((t) => t.id.includes(':left:'))).toEqual([]);
      clock();
      for (const [storage, frozen, never] of [['Fridge; none need freezing', false, false], ['Two in the fridge, two in the freezer. Do not refreeze.', true, false], ['Refrigerador, no se congela', false, true], ['Four in the fridge but never in the freezer', false, true]] as const) {
        expect([storage, isFrozen(storage), isNeverFrozen(storage)]).toEqual([storage, frozen, never]);
      }
    });
    test('skipped, they go off by themselves, and the frozen one stays', () => {
      store('Four in the fridge, one in the freezer.');
      cook();
      go({ op: 'done', task: `${dates[0]}:lunch` });
      expect(lots()).toEqual([{ n: 3, until: addDays(today, 4) }, { n: 1, until: null }]);
      dropSpoiled(addDays(today, 5));
      expect(lots()).toEqual([{ n: 1, until: null }]);
      expect(pantry().find((s) => s.key === key())).toMatchObject({ amount: 1, location: 'freezer', expires: null });
    });
    test('the oldest are eaten first, and new ones do not make old ones last', () => {
      putPortions(key(), 'Box', [{ n: 1, until: addDays(today, 1) }]);
      cook();
      expect(lots()[0]).toEqual({ n: 1, until: addDays(today, 1) });
      consume({ [key()]: 1 });
      expect(lots()).toEqual([{ n: 5, until: addDays(today, 4) }]);
    });
    test('that no meal needs are frozen before they go off', () => {
      cook();
      set('plan', { ...plan(), days: { ...plan().days, [dates[0]!]: [], [dates[1]!]: [], [dates[2]!]: [] } });
      layOut();
      const left = () => tasksBetween(today, addDays(today, 6)).filter((t) => t.id.includes(':left:'));
      expect(left().map((t) => [t.day, t.kind])).toEqual([[addDays(today, 3), 'freeze']]);
      go({ op: 'done', task: left()[0]!.id });
      expect(lots().at(-1)!.until).toBeNull();
      expect(left().map((t) => t.status)).toEqual(['done']);
    });
    test('there already, less is cooked', () => {
      putPortions(key(), 'Box', [{ n: 2, until: addDays(today, 4) }]);
      const before = plan().prep[0]!.servings;
      expect(useUp()!.prep[0]!.servings).toBe(before - 2);
      putPortions(key(), 'Box', [{ n: before, until: null }]);
      expect(useUp()!.prep).toEqual([]);
      // Meant for a day before the session, they change nothing.
      putPortions(key(), 'Box', []);
      expect(useUp()).toBeNull();
    });
    test('meals that a trip takes the place of are not cooked for', () => {
      const before = plan().prep[0]!.servings, gone = dates.slice(-2);
      set('plan', { ...plan(), days: Object.fromEntries(Object.entries(plan().days).filter(([d]) => !gone.includes(d))) });
      expect(['Thin-sliced chicken breast', 'Sliced turkey breast'].map((name) => isRaw({ ...food('x', 400), name, section: 'Meat', shelfLifeDays: 2 }))).toEqual([true, false]);
      const less = useUp()!;
      expect(less.prep.map((x) => x.servings)).toEqual([before - 2]);
      // The steps were written for more.
      const full = plan();
      set('plan', less);
      layOut();
      const { detail } = todo('prep')[0]!;
      expect(detail.type === 'prep' && detail.steps[0]).toContain(`${before - 2} portions now`);
      set('plan', full);
      // Meat that is there already is cooked, and the rest frozen.
      set('plan', { ...plan(), foods: { ...plan().foods, rice: { ...plan().foods.rice!, thaw: true } } });
      buy(plan().foods.rice!, 2, today);
      expect(useUp()).toBeNull();
    });
    test('planned from, they have to be good that day', () => {
      const box = plan().recipes[id()]!, a = answer(dates, today);
      for (const d of a.days) for (const m of d.meals) if (m.slot === 'lunch') m.recipe = key();
      a.prep = [];
      const say = (l: { n: number; until: string | null }[]) => problems(a, { ...asked, portions: new Map([[key(), { recipe: box, lots: l }]]) }).filter((w) => w.includes('still good'));
      expect(say([{ n: dates.length, until: null }])).toEqual([]);
      expect(say([{ n: dates.length, until: dates[1]! }])).toHaveLength(dates.length - 2);
    });
  });
  test('one meal at a time, also on the first day', () => {
    const a = answer(dates, today), meal = { slot: 'dinner' as const, recipe: 'bowl', servings: 1 };
    a.days.unshift({ date: today, meals: [meal, { ...meal }] });
    expect(problems(a, { ...asked, first: ['dinner'] }).join()).toContain('more than one dinner');
  });
  test('what is eaten at work is not cooked that morning', () => {
    const a = answer(dates, today);
    a.recipes.find((r) => r.id === 'bowl')!.minutes = 25;
    expect(problems(a, { ...asked, packed: () => ['snack'] }).join()).toContain('snack is eaten at work');
    expect(problems(a, { ...asked, packed: () => ['lunch'] }).join()).not.toContain('eaten at work');
  });
  test('cooking that needs a shop put off waits for it', () => {
    const cooking = () => tasksBetween(today, today).filter((t) => t.kind === 'prep').length;
    expect(cooking()).toBe(1);
    const out = go({ op: 'skip', task: `${today}:shop` });
    expect(cooking()).toBe(0);
    // Tomorrow's lunch would have been one of them.
    expect(out.missing).toContain('box');
    putStock({ key: 'rice', name: 'rice', amount: 9000, location: 'pantry', expires: null, food: get('plan')!.foods.rice! });
    layOut();
    expect(cooking()).toBe(1);
  });
  test('a meal can be swapped for something cooked already, and says so when it cannot', () => {
    const id = get('plan')!.prep[0]!.recipe!, task = `${dates[0]}:dinner`;
    putPortions(`portion:${id}`, 'box', [{ n: 2, until: dates[3]! }]);
    const swap = (food: string, grams: number) => ({ op: 'swap' as const, task, name: 'Box', minutes: 5, foods: [], ingredients: [{ food, grams, qty: 1, unit: 'x' }], steps: [] });
    expect(apply([swap('nothing', 100)]).refused).toHaveLength(1);
    expect(apply([swap(`portion:${id}`, 1)]).refused).toEqual([]);
    expect(taskById(task)!.task).toMatchObject({ title: 'box', detail: { use: { [`portion:${id}`]: 1 } } });
  });
  test('a shop put off says what is lacking until then', () => {
    const plan = get('plan')!;
    set('plan', { ...plan, prep: [] });
    layOut();
    const out = go({ op: 'skip', task: todo('shop')[0]!.id });
    expect(out.isLate).toBe(true);
    expect(out.missing).toContain('yogurt');
    putStock({ key: 'yogurt', name: 'yogurt', amount: 9000, location: 'fridge', expires: null, food: plan.foods.yogurt! });
    putStock({ key: 'rice', name: 'rice', amount: 9000, location: 'pantry', expires: null, food: plan.foods.rice! });
    go({ op: 'undo', task: `${today}:shop` });
    expect(go({ op: 'skip', task: `${today}:shop` }).missing).toEqual([]);
  });
  test('a meal ticked off that was something else counts once', () => {
    go({ op: 'done', task: `${dates[0]}:breakfast` });
    apply([{ op: 'ate', task: `${dates[0]}:breakfast`, name: 'Burrito', macros: { kcal: 900, protein: 40, carbs: 90, fat: 40 }, used: [] }]);
    expect(tasksBetween(dates[0]!, dates[0]!).filter((t) => t.status === 'done').map((t) => t.title)).toEqual(['Burrito']);
  });
  test('before a night shift there is time to shop, cook and pack, and not to train', () => {
    setSystemTime(new Date(`${today}T10:00:00-08:00`));
    set('profile', { ...person, wake: 960, sleepNeed: 450, work: { days: [0, 1, 2, 3, 4, 5, 6], start: 1140, end: 450, atHome: false } });
    const plan = get('plan')!;
    set('plan', { ...plan, days: { ...plan.days, [today]: [{ slot: 'dinner', recipe: plan.prep[0]!.recipe!, servings: 1 }] } });
    layOut();
    const on = (kind: string) => tasksBetween(today, today).find((t) => t.kind === kind);
    expect(on('lift') ?? on('run')).toBeUndefined();
    const order = ['shop', 'prep', 'carry'].map((k) => on(k)!.minute);
    expect(order).toEqual([...order].sort((a, b) => a - b));
    expect(on('carry')!.minute).toBeLessThan(1140);
  });
  test('what is still frozen on the day it is cooked goes in cold water', () => {
    const plan = get('plan')!, yogurt: Food = { ...plan.foods.yogurt!, location: 'freezer', section: 'Meat', thaw: true };
    // The plan wants the next pack fresh, and there is some of the last one in the freezer.
    set('plan', { ...plan, shops: [], prep: [{ ...plan.prep[0]!, day: today, recipe: plan.days[dates[0]!]!.find((m) => m.slot === 'dinner')!.recipe }] });
    putStock({ key: 'yogurt', name: 'Yogurt', amount: 9000, location: 'freezer', expires: null, food: yogurt });
    layOut();
    expect(taskById(`${today}:thaw-now`)?.task.title).toBe('Thaw the yogurt');
    expect(taskById(`${today}:thaw`)?.task.title).toBe('Thaw the yogurt');
  });
  test('a store far away takes longer to get to', () => {
    const shop = () => todo('shop')[0]!.minutes, near = shop();
    set('profile', { ...get('profile')!, toStore: 60 });
    layOut();
    expect(shop()).toBe(near + 100);
  });
  test('nothing on a day overlaps training', () => {
    for (const day of dates) {
      const list = tasksBetween(day, day);
      const train = list.filter((t) => t.kind === 'lift' || t.kind === 'run');
      for (const t of train) for (const o of list) {
        if (o === t || ['wake', 'weigh'].includes(o.kind)) continue;
        expect(o.minute >= t.minute + t.minutes || o.minute + Math.min(o.minutes, 30) <= t.minute).toBe(true);
      }
    }
  });
});

describe('training on another day', () => {
  const [today, tomorrow] = ['2026-12-22', '2026-12-23'] as const;
  const week = (kind: 'lift' | 'run') => tasksBetween(today, addDays(today, 6)).filter((t) => t.kind === kind);
  const move = (task: string, day: string | null, minute: number) => apply([{ op: 'move', task, day, minute }]).refused;
  // Set up at night, so that today's time to train had passed and tomorrow has the first workout.
  beforeEach(() => {
    db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM applied');
    setSystemTime(new Date(`${today}T18:12:00-08:00`));
    set('profile', { ...person, wake: 540, work: null, liftsPerWeek: 5, runsPerWeek: 2, off: ['food'] });
    set('program', defaultProgram('lb'));
    layOut();
  });
  afterEach(() => { db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM applied'); clock(); });

  test('tomorrow’s workout can be done today', () => {
    expect(week('lift')[0]).toMatchObject({ day: tomorrow, title: 'Workout A' });
    expect(move(`${tomorrow}:lift`, today, 1110)).toEqual([]);
    layOut();
    expect(week('lift')[0]).toMatchObject({ id: `${today}:lift`, day: today, minute: 1110, title: 'Workout A', status: 'todo' });
    expect(week('lift')[1]).toMatchObject({ title: 'Workout B' });
    expect(taskById(`${tomorrow}:lift`)).toBeNull();
  });
  test('skipped there, it stays off that day, until that is undone', () => {
    move(`${tomorrow}:lift`, today, 1110);
    act({ id: 'moved-skip', at: Date.now(), op: 'skip', task: `${today}:lift` });
    expect(week('lift').filter((t) => t.status === 'todo').every((t) => t.day > today)).toBe(true);
    act({ id: 'moved-undo', at: Date.now(), op: 'undo', task: `${today}:lift` });
    expect(week('lift')[0]).toMatchObject({ day: today, title: 'Workout A', status: 'todo' });
  });
  test('it can be put off, and a run too', () => {
    const later = addDays(today, 3);
    move(`${tomorrow}:lift`, later, 700);
    expect(week('lift')[0]!.day > tomorrow).toBe(true);
    expect(taskById(`${later}:lift`)!.task.minute).toBe(700);
    const run = week('run').find((t) => t.detail.type === 'run')!;
    expect(move(run.id, today, 1150)).toEqual([]);
    expect(week('run')[0]).toMatchObject({ day: today, minute: 1150 });
    expect(taskById(run.id)).toBeNull();
  });
  test('what cannot be is said, and changes nothing', () => {
    const before = tasksBetween(today, addDays(today, 6));
    for (const [task, day, minute] of [
      [`${tomorrow}:lift`, null, -330], [`${tomorrow}:lift`, addDays(today, -1), 1110], [`${tomorrow}:lift`, addDays(today, 7), 1110],
      [`${tomorrow}:lift`, 'today', 1110], [`${tomorrow}:stretch`, today, 1110],
    ] as const) expect(move(task, day, minute)).toHaveLength(1);
    expect(tasksBetween(today, addDays(today, 6))).toEqual(before);
    putWorkout({ id: 'w', day: today, kind: 'lift', name: 'Workout A', startedAt: Date.now(), endedAt: Date.now(), data: { exercises: [] } });
    expect(move(`${tomorrow}:lift`, today, 1110)).toHaveLength(1);
    apply([{ op: 'rest', until: tomorrow }]);
    expect(move(week('lift')[0]!.id, tomorrow, 1110)).toHaveLength(1);
  });
});

describe('a day around work', () => {
  const day = '2026-12-22', lift = { lift: true, run: null };
  const on = (p: Partial<Profile>, minutes = 60) => { const q = { ...person, ...p }; return dayShape(q, day, minutes ? lift : undefined, minutes, bedtime(q)); };
  const works = (start: number, end: number) => ({ days: [1, 2, 3, 4, 5], start, end });
  test('a morning workout ends in time for work, or waits until after it', () => {
    const s = on({ train: 'morning', wake: 360, work: works(480, 1020) });
    expect(s.train! + 60).toBeLessThanOrEqual(435);
    expect(s.breakfast).toBeLessThan(480);
    expect(on({ train: 'morning', wake: 420, work: works(480, 1020) }).train).toBeGreaterThan(1020);
  });
  test('a long one has breakfast before it', () => {
    const s = on({ train: 'morning', work: null }, 120);
    expect(s.train! - s.breakfast).toBeGreaterThanOrEqual(60);
  });
  test('dinner is at home after a late day, and cooking comes before a late shift', () => {
    expect(on({ work: works(600, 1200) }, 0).dinner).toBeGreaterThanOrEqual(1230);
    const s = on({ wake: 540, work: works(900, 1380) }, 0);
    expect(s.shop).toBeLessThan(900);
    expect(s.cook).toBeLessThan(900);
    // Before a day they keep free it comes right after work.
    expect(on({ work: works(480, 780), noTrain: [new Date(`${addDays(day, 1)}T12:00:00Z`).getUTCDay()] }, 0).cook).toBe(795);
  });
  test('after a long run in the morning there is something to eat right away', () => {
    const s = dayShape({ ...person, train: 'morning', wake: 360, work: null }, day, { lift: false, run: 'long' }, 120, 1320);
    expect(s.breakfast).toBeLessThan(s.train!);
    expect(s.snack).toBe(s.train! + 140);
  });
  test('after a night shift bed waits until they are home', () => {
    expect(on({ wake: 960, work: works(1140, 450), sleepNeed: 450 }, 0).home).toBe(1440 + 450 + 25);
    expect(on({ work: works(540, 1020) }, 0).home).toBe(0);
  });
  test('someone far too light runs short, and after breakfast', () => {
    const light = { train: 'morning' as const, wake: 360, work: null, weightKg: 48, heightCm: 170, runsPerWeek: 7, limits: { gentle: true, noDeficit: true, extraKcal: 0, maxProtein: null, maxCarbs: null } };
    const s = on(light, 30);
    expect(s.breakfast).toBeLessThan(s.train!);
    expect(runDetail('easy', { ...person, ...light }, 70, 360).meters).toBeLessThan(4200);
    expect([48, 52, 65].map((weightKg) => needsClearance({ ...light, weightKg }))).toEqual([true, false, false]);
    expect(runDetail('easy', { ...person, ...light, weightKg: 65 }, 70, 360).meters).toBeGreaterThan(8000);
  });
  test('who is pregnant or on warfarin hears what to look after', () => {
    const p: Profile = { ...person, sex: 'female' };
    expect(headsUp(p)).toEqual([]);
    expect(headsUp({ ...p, notes: ['20 weeks pregnant'] })[0]).toContain('prenatal');
    expect(headsUp({ ...p, aim: 'I want to get pregnant next year' })).toEqual([]);
    expect(headsUp({ ...p, notes: ['Takes warfarin'] })[0]).toContain('INR');
    expect(headsUp({ ...p, notes: ['Takes warfarin'], off: ['food'] })).toEqual([]);
    const told = (note: string, plan: Plan | null = null) => needs({ ...person, notes: [note] }, '2026-12-22', plan).join();
    const greens = { foods: { broccoli: { name: 'Frozen broccoli' }, rice: { name: 'Rice' } }, recipes: { bowl: { ingredients: [{ food: 'broccoli', grams: 90 }, { food: 'rice', grams: 80 }] } }, days: { a: [{ slot: 'dinner', recipe: 'bowl', servings: 1 }], b: [{ slot: 'dinner', recipe: 'bowl', servings: 1 }] } } as unknown as Plan;
    expect(told('Takes warfarin', greens)).toContain('That was 90 g of broccoli a day.');
    const teen = { ...person, birthYear: 2010, goal: 'lose' as const };
    expect(describePerson(teen, '2026-12-22')).toContain('Goal: maintain.');
    expect(targets(teen, '2026-12-22').kcal).toBeGreaterThan(targets({ ...teen, birthYear: 2008, goal: 'maintain' }, '2026-12-22').kcal);
    expect(told('Plays the cello')).toBe('');
    expect(told('Takes warfarin')).toContain('Vitamin K');
    expect(told('Gout')).toContain('170 g of meat');
    expect(targets({ ...person, notes: ['Gout'] }, '2026-12-22').protein).toBe(128);
    expect(told('low phosphorus diet')).toContain('phos');
  });
  test('blood sugar that can fall is checked at bedtime, and fast sugar comes along to work', () => {
    clock();
    db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM applied; DELETE FROM pantry');
    set('program', defaultProgram('lb'));
    const steps = (limits: Profile['limits']) => { set('profile', { ...person, limits }); layOut(); const { detail } = tasksBetween(now().day, addDays(now().day, 1)).find((t) => t.kind === 'sleep')!; return detail.type === 'simple' ? detail.steps : []; };
    expect(steps(undefined)).toHaveLength(3);
    expect(steps({ gentle: false, eatFirst: true, noDeficit: false, extraKcal: 0, maxProtein: null, maxCarbs: null })[0]).toContain('Check your sugar');
    const up = tasksBetween(now().day, addDays(now().day, 1)).findLast((t) => t.kind === 'wake')!;
    expect(up.detail.type === 'simple' && up.detail.steps[0]).toContain('before you drive');
    const { id, day } = tasksBetween(now().day, now().day).find((t) => t.kind === 'sleep')!;
    act({ id: 'earlier', at: Date.now(), op: 'move', task: id, minute: 20 * 60, day });
    expect(taskById(id)!.task.note).toBe('Lights out at 8:40 PM');
  });
  test('whoever must not train on an empty stomach has breakfast first', () => {
    const limits = { gentle: false, eatFirst: true, noDeficit: false, extraKcal: 0, maxProtein: null, maxCarbs: null };
    for (const work of [null, works(540, 1020), works(360, 870)]) {
      const s = on({ train: 'morning', wake: 360, work, limits }, 30);
      expect(s.train! - s.breakfast).toBeGreaterThanOrEqual(45);
    }
  });
  test('up in time for work', () => {
    expect(riseFor(390, works(360, 870))).toBe(300);
    expect(riseFor(390, works(540, 1020))).toBe(390);
    expect(riseFor(960, works(1140, 450))).toBe(960);
    // A new job begins when it begins.
    set('tz', 'America/Los_Angeles');
    setSystemTime(new Date('2026-12-22T20:00:00Z'));
    set('profile', { ...person, wake: 540, work: works(1020, 60) });
    changeProfile({ work: works(540, 1020)!, wake: 420, workFrom: '2026-12-24' });
    const starts = (d: string) => { const { work, wake } = personOn(get('profile')!, d); return [work!.start, wake]; };
    expect(['2026-12-22', '2026-12-23', '2026-12-24'].map(starts)).toEqual([[1020, 540], [1020, 540], [540, 420]]);
    changeProfile({ work: works(600, 1020)! });
    expect(starts('2026-12-22')).toEqual([600, 420]);
    clock();
    // What they picked counts, so work is what gives way, on that day.
    const late = { ...person, wake: 540, work: works(480, 900) };
    const day = personOn({ ...late, work: { ...late.work!, atHome: false } }, '2026-12-24'), shape = dayShape(day, '2026-12-24', undefined, 0, 1445);
    expect([day.wake, day.work!.start, day.work!.end]).toEqual([540, 570, 900]);
    expect(shape.breakfast).toBeGreaterThan(540);
    expect(isAtWork(day, shape, 'lunch')).toBeTrue();
    expect(personOn({ ...late, work: works(480, 560) }, '2026-12-24').work).toBeNull();
    // Unless it is only that day that starts early.
    const friday = { ...late, wake: 390, work: { ...works(540, 1020)!, days: [1, 2, 3, 4, 5], other: [{ days: [5], start: 360, end: 780 }] } };
    expect(['2026-12-17', '2026-12-18'].map((d) => personOn(friday, d).wake)).toEqual([390, 300]);
    // A job that starts earlier than the last one takes getting up earlier, and one that starts later does not.
    set('profile', late);
    changeProfile({ work: works(510, 900)! });
    expect(get('profile')!.wake).toBe(540);
    changeProfile({ work: works(420, 900)! });
    expect(get('profile')!.wake).toBe(360);
  });
  test('a day can have hours of its own, and an office is closed on a holiday', () => {
    set('profile', { ...person });
    changeProfile({ work: { days: [1, 2, 3, 4], start: 540, end: 1080, atHome: false, other: [{ days: [5], start: 480, end: 780 }] } });
    const p = get('profile')!, on = (d: string) => personOn(p, d).work;
    expect(p.work!.days).toEqual([1, 2, 3, 4, 5]);
    expect([on('2026-12-17')!.end, on('2026-12-18')!.end, on('2026-12-19')]).toEqual([1080, 780, null]);
    expect(on('2026-12-25')).toBeNull();
    for (const days of [[4, 5, 6], [1, 3, 5]]) expect(personOn({ ...p, work: { ...p.work!, days } }, '2026-12-25').work).not.toBeNull();
    // Lunch is packed on the short day, and dinner is not.
    const friday = personOn(p, '2026-12-18'), s = dayShape(friday, '2026-12-18', undefined, 0, 1350);
    expect(SLOTS.filter((slot) => isAtWork(friday, s, slot))).toEqual(['lunch']);
  });
  test('after a shift past midnight they sleep in', () => {
    const bar = { ...person, wake: 390, work: { days: [3, 4], start: 1020, end: 1500, atHome: false } };
    // Tuesday, Wednesday, and the mornings after both shifts.
    expect(['2026-12-22', '2026-12-23', '2026-12-24', '2026-12-25', '2026-12-26'].map((d) => personOn(bar, d).wake)).toEqual([390, 390, 580, 580, 390]);
    // Whoever gets up late already does as they said.
    expect(personOn({ ...bar, wake: 540 }, '2026-12-24').wake).toBe(540);
  });
  test('it keeps its shape once they have trained', () => {
    db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM applied; DELETE FROM pantry');
    set('tz', 'UTC');
    set('profile', { ...person, train: 'morning', runsPerWeek: 0 });
    set('program', defaultProgram('lb'));
    setSystemTime(new Date(`${day}T06:00:00Z`));
    set('asked', { [day]: { lift: true } } as never);
    layOut();
    const eggs = { id: 'eggs', name: 'Eggs', minutes: 10, batch: false, ingredients: [], steps: [], serve: '', storage: '' };
    set('plan', { start: day, end: day, store: { name: '', address: '', why: '' }, market: null, shops: [], foods: {}, recipes: { eggs }, days: { [day]: [{ slot: 'breakfast', recipe: 'eggs', servings: 1 }] }, prep: [] });
    layOut();
    const breakfast = () => taskById(`${day}:breakfast`)!.task.minute;
    const before = taskById(`${day}:lift`)!.task, planned = breakfast();
    expect(planned).toBeGreaterThan(before.minute + 30);
    act({ id: 'x', at: Date.now(), op: 'done', task: before.id, lift: { startedAt: Date.now(), endedAt: Date.now(), exercises: [{ name: 'Squat', weight: 45, target: 5, reps: [5, 5, 5, 5, 5] }] } });
    layOut();
    expect(taskById(before.id)!.task.status).toBe('done');
    expect(breakfast()).toBe(planned);
    clock();
  });
});

describe('training around a life', () => {
  test('five lifts and a race still leave a hard run every week', () => {
    const race = (day: string) => ({ left: Math.round((Date.parse('2027-03-07') - Date.parse(day)) / 86_400_000), since: null, off: 0, easy: 0 });
    for (const runs of [4, 5, 6]) {
      const days = [...planTraining({ ...person, liftsPerWeek: 5, runsPerWeek: runs }, '2026-12-28', 28, new Map(), new Map(), () => false, race).values()];
      for (const w of [0, 1, 2, 3]) expect(days.slice(w * 7, w * 7 + 7).filter((s) => s.run === 'quality')).toHaveLength(1);
      if (runs > 4) expect(days.filter((s) => s.lift)).toHaveLength(20);
    }
  });
  const week = (p: Partial<Profile>) => planTraining({ ...person, ...p }, '2026-12-21', 14, new Map(), new Map());
  test('days they rule out have none, and the long run moves', () => {
    const days = [...week({ noTrain: [6] })];
    expect(days.filter(([d]) => new Date(`${d}T00:00:00Z`).getUTCDay() === 6).every(([, s]) => !s.lift && !s.run)).toBe(true);
    expect(days.some(([, s]) => s.run === 'long')).toBe(true);
    expect([...week({ noTrain: [0, 6] })].some(([, s]) => s.run === 'long')).toBe(true);
  });
  test('someone who weighs too little to train much runs three days at most, and never long', () => {
    const limits = { gentle: true, noDeficit: true, extraKcal: 0, maxProtein: null, maxCarbs: null };
    const p = { limits, weightKg: 50, heightCm: 172, runsPerWeek: 7, liftsPerWeek: 0 };
    const runs = [...week(p)].map(([, s]) => s.run);
    expect(runs.filter(Boolean).length).toBeLessThanOrEqual(6);
    expect(runs).not.toContain('long');
    expect(targets({ ...person, ...p, goal: 'maintain' }, '2026-12-21').kcal).toBeGreaterThan(targets({ ...person, ...p, goal: 'maintain', limits: undefined }, '2026-12-21').kcal);
  });
  test('a day between runs for whoever is new to it, and all of them get done', () => {
    const runs = [...week({ newRunner: true, weeklyRunKm: 0, runsPerWeek: 3, liftsPerWeek: 0 })].map(([, s]) => !!s.run);
    expect(runs.some((r, i) => r && runs[i + 1])).toBe(false);
    expect(runs.slice(7).filter(Boolean).length).toBeGreaterThanOrEqual(3);
  });
  test('nothing hard the day before the long run', () => {
    for (const runsPerWeek of [3, 4, 5, 6]) {
      const days = [...week({ runsPerWeek, liftsPerWeek: 5 })].map(([, s]) => s.run);
      expect(days).toContain('quality');
      days.forEach((run, i) => { if (run === 'long' && i) expect(days[i - 1]).not.toBe('quality'); });
    }
  });
  test('nothing hard for someone who has to take it easy', () => {
    const limits = { gentle: true, noDeficit: false, extraKcal: 0, maxProtein: null, maxCarbs: null };
    expect([...week({})].some(([, s]) => s.run === 'quality')).toBe(true);
    expect([...week({ limits })].some(([, s]) => s.run === 'quality')).toBe(false);
  });
});

test('every way of training fits the day', () => {
  for (const train of ['morning', 'midday', 'evening'] as const) for (const wake of [300, 390, 480]) for (const work of [person.work, null]) {
    const p = { ...person, train, wake, work };
    const bed = wake + 1440 - 495;
    const s = dayShape(p, '2026-12-22', { lift: true, run: null }, 60, bed);
    expect(s.breakfast).toBeLessThan(s.lunch);
    // Up long before lunch, the snack comes first.
    expect(s.breakfast).toBeLessThan(s.snack);
    expect(s.snack).not.toBe(s.lunch);
    if (s.lunch - s.breakfast <= 420) expect(s.lunch).toBeLessThan(s.snack);
    expect(Math.max(s.snack, s.lunch)).toBeLessThan(s.dinner);
    expect(s.dinner).toBeLessThanOrEqual(bed - 90);
  }
});

describe('apple health', () => {
  const zone = 'America/Los_Angeles';
  const at = (day: string, minute: number) => Date.parse(`${day}T00:00:00-08:00`) + minute * 60_000;
  const none = { nights: [], days: [], weights: [], runs: [] };
  const start = async () => {
    const { logApple } = await import('../src/watch.ts');
    db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM applied; DELETE FROM weights; DELETE FROM health');
    set('tz', zone);
    set('profile', { ...person });
    setSystemTime(new Date(at('2026-12-22', 720)));
    return logApple;
  };
  afterEach(() => { clock(); });

  test('a night is that day’s sleep, sent twice or not', async () => {
    const logApple = await start();
    const night = { bedAt: at('2026-12-21', 1350), wokeAt: at('2026-12-22', 390), minutes: 430, hrv: 52 };
    for (let i = 0; i < 2; i++) logApple({ ...none, nights: [night], days: [{ day: '2026-12-22', restingHr: 55, steps: 4000 }] });
    expect(healthSince('2026-12-20')).toEqual([{ day: '2026-12-22', sleepMinutes: 430, bedAt: night.bedAt, wokeAt: night.wokeAt, hrv: 52, restingHr: 55, steps: 4000 }]);
    // A day it says nothing about keeps what it had.
    logApple({ ...none, days: [{ day: '2026-12-22', steps: 4100 }] });
    expect(healthSince('2026-12-20')[0]).toMatchObject({ restingHr: 55, steps: 4100, sleepMinutes: 430 });
  });
  test('a weigh-in in Cue wins over the scale', async () => {
    const logApple = await start();
    putWeight('2026-12-22', 80);
    logApple({ ...none, weights: [{ at: at('2026-12-22', 400), kg: 79 }] });
    expect(weighIns('2026-12-20')).toEqual([{ day: '2026-12-22', kg: 80 }]);
  });
  test('a run counts once, and not again after it is taken back', async () => {
    const logApple = await start();
    const run = { id: 'a', startedAt: at('2026-12-22', 600), endedAt: at('2026-12-22', 640), meters: 7000, seconds: 2400 };
    // The same run from a second app.
    logApple({ ...none, runs: [run, { ...run, id: 'b', startedAt: run.startedAt + 5000 }] });
    expect(workoutsSince('2026-12-20').map((w) => w.id)).toEqual(['apple:a']);
    db.exec('DELETE FROM workouts');
    logApple({ ...none, runs: [run] });
    expect(workoutsSince('2026-12-20')).toEqual([]);
  });
  test('years ago does not say what is so now', async () => {
    const logApple = await start();
    const { rewards } = await import('../src/rewards.ts');
    const { running } = await import('../src/runs.ts');
    const run = (day: string) => ({ id: day, startedAt: at(day, 600), endedAt: at(day, 640), meters: 7000, seconds: 2400 });
    logApple({ ...none, weights: [{ at: at('2019-03-01', 400), kg: 95 }, { at: at('2019-03-02', 400), kg: 9 }], runs: [run('2019-03-01'), run('2019-03-05')] });
    expect(weighIns('')).toEqual([{ day: '2019-03-01', kg: 95 }]);
    expect(get('profile')!.weightKg).toBe(person.weightKg);
    // They count as runs, but not as days on a plan there was not.
    expect(running().total).toMatchObject({ meters: 14_000, runs: 2 });
    expect(rewards().streak).toMatchObject({ days: 0, best: 0 });
    // A recent one does.
    logApple({ ...none, weights: [{ at: at('2026-12-21', 400), kg: 79 }] });
    expect(get('profile')!.weightKg).toBe(79);
  });
  test('what is not a run counts too, and gives way to weights done in Cue', async () => {
    const logApple = await start();
    const { nights, workouts } = await import('../src/watch.ts');
    set('program', defaultProgram('lb'));
    const other = (id: string, day: string, type: string) => ({ id, type, name: type, startedAt: at(day, 600), endedAt: at(day, 645), seconds: 2700, hr: 120 });
    const log = { ...none, nights: [{ bedAt: at('2026-12-21', -60), wokeAt: at('2026-12-21', 420), minutes: 460 }],
      workouts: [other('a', '2026-12-21', 'strength'), other('b', '2026-12-20', 'cycling'), other('c', '2026-12-22', 'strength'), { ...other('d', '2026-12-22', 'yoga'), endedAt: at('2026-12-22', 602) }] };
    logApple(log); logApple(log);
    expect(workouts().workouts.map((w) => [w.day, w.type])).toEqual([['2026-12-22', 'strength'], ['2026-12-21', 'strength'], ['2026-12-20', 'cycling']]);
    expect(workouts().weeks.at(-1)).toMatchObject({ day: '2026-12-21', minutes: 90, count: 2 });
    expect(nights()).toMatchObject([{ day: '2026-12-21', minutes: 460, hrv: null }]);
    // Yesterday was lifted, so with three a week today rests. What was lifted is not known, so the program waits.
    expect(taskById('2026-12-22:lift')).toBeNull();
    expect(get('program')!.next).toBe(0);
    state();
    putWorkout({ id: 'cue', day: '2026-12-22', kind: 'lift', name: 'Workout A', startedAt: at('2026-12-22', 600), endedAt: at('2026-12-22', 640), data: { exercises: [] } });
    db.exec("DELETE FROM workouts WHERE id = 'apple:c'");
    logApple(log);
    expect(workouts().workouts.filter((w) => w.day === '2026-12-22').map((w) => w.type)).toEqual(['lift']);
  });
  test('nonsense is refused', async () => {
    const logApple = await start();
    expect(() => logApple({} as never)).toThrow('Apple Health');
  });
});

describe('files', async () => {
  const { readFiles } = await import('../src/files.ts');
  const { deflateRawSync } = await import('node:zlib');
  const b64 = (x: string | Buffer) => Buffer.from(x).toString('base64');
  /** The least a zip needs: each file, then the directory. */
  const zip = (files: Record<string, string>) => {
    const parts: Buffer[] = [], dir: Buffer[] = [];
    let at = 0;
    for (const [name, text] of Object.entries(files)) {
      const data = deflateRawSync(Buffer.from(text));
      const head = Buffer.alloc(30); head.writeUInt32LE(0x04034b50, 0); head.writeUInt16LE(8, 8); head.writeUInt16LE(name.length, 26);
      const entry = Buffer.alloc(46); entry.writeUInt32LE(0x02014b50, 0); entry.writeUInt16LE(8, 10); entry.writeUInt32LE(data.length, 20); entry.writeUInt16LE(name.length, 28); entry.writeUInt32LE(at, 42);
      parts.push(head, Buffer.from(name), data); dir.push(entry, Buffer.from(name)); at += 30 + name.length + data.length;
    }
    const end = Buffer.alloc(22); end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(dir.length / 2, 10); end.writeUInt32LE(at, 16);
    return Buffer.concat([...parts, ...dir, end]);
  };
  test('text, and a long log keeps both ends', () => {
    expect(readFiles([{ name: 'a.csv', data: b64('Date,Squat\n2026-12-01,225') }]).text).toBe('<file name="a.csv">\nDate,Squat\n2026-12-01,225\n</file>');
    const long = readFiles([{ name: 'a.csv', data: b64(`first\n${'x'.repeat(200_000)}\nlast`) }]).text;
    expect(long.length).toBeLessThan(61_000);
    expect(long).toContain('first');
    expect(long).toContain('last');
  });
  test('a spreadsheet, with gaps, shared words and numbers', () => {
    const data = b64(zip({
      'xl/sharedStrings.xml': '<sst><si><t>Squat</t></si><si><r><t>Bench </t></r><r><t>&amp; Row</t></r></si></sst>',
      'xl/worksheets/sheet1.xml': '<sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1"><v>225</v></c></row><row r="2"><c r="A2" t="s"><v>1</v></c><c r="B2" s="1"/><c r="C2" t="inlineStr"><is><t>3x8</t></is></c></row></sheetData>',
    }));
    expect(readFiles([{ name: 'p.xlsx', data }]).text).toContain('Squat,,225\nBench & Row,,3x8');
  });
  test('a document, a PDF, and what cannot be read', () => {
    expect(readFiles([{ name: 'p.docx', data: b64(zip({ 'word/document.xml': '<w:p><w:t>Day A</w:t></w:p><w:p><w:t>Squat 5x5</w:t></w:p>' })) }]).text).toContain('Day A\nSquat 5x5');
    expect(readFiles([{ name: 'p.pdf', data: b64('%PDF-1.7 x') }]).pdfs).toMatchObject([{ media: 'application/pdf' }]);
    expect(() => readFiles([{ name: 'x.bin', data: b64(Buffer.from([1, 0, 2, 0, 255, 254])) }])).toThrow('can’t read x.bin');
    expect(() => readFiles([{ name: 'x.xlsx', data: b64('PK nothing here') }])).toThrow('nothing to read');
  });
});

describe('a trip', async () => {
  const T = await import('../src/trips.ts');
  const away = await import('../src/away.ts');
  const awayProblems = (...asked: Parameters<typeof away.awayProblems>) => { const { fatal, minor } = away.awayProblems(...asked); return [...fatal, ...minor]; };
  const { lastName } = await import('../src/progress.ts');
  const macros = { kcal: 600, protein: 45, carbs: 50, fat: 20 };
  const noon = (day: string) => new Date(`${day}T20:00:00Z`);
  const trip = { place: 'Chicago', leave: '2026-12-24', back: '2026-12-27', gym: 'dumbbells' as const, kitchen: false, forWork: false, notes: '' };
  const kinds = (day: string) => tasksBetween(day, day).map((t) => t.kind);
  beforeEach(() => {
    db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM applied; DELETE FROM weights; DELETE FROM health; DELETE FROM pantry');
    setSystemTime(noon('2026-12-22'));
    set('tz', 'America/Los_Angeles');
    set('profile', { ...person });
    set('program', defaultProgram('lb'));
    const home = { id: 'bowl', name: 'bowl', minutes: 10, batch: false, ingredients: [{ food: 'rice', grams: 200, qty: 1, unit: 'cup' }], steps: [], serve: '', storage: '' };
    const out = { ...home, id: 'out', name: 'Burrito bowl', ingredients: [], out: { where: 'Chipotle', items: ['Double chicken'], macros } };
    const days = range('2026-12-22', '2026-12-28');
    set('plan', {
      start: days[0]!, end: days.at(-1)!, store: { name: 'S', address: '', why: '' }, shops: ['2026-12-26'], foods: { rice: food('rice', 1000) }, recipes: { bowl: home, out },
      days: Object.fromEntries(days.map((d) => [d, ['breakfast', 'dinner'].map((slot) => ({ slot: slot as 'dinner', recipe: 'bowl', servings: 1 }))])),
      prep: [{ id: 'x', day: '2026-12-25', title: 'Cook', minutes: 40, recipe: null, servings: 0, steps: [] }],
    });
  });
  afterEach(() => { clock(); });

  test('someone who works nights is up by day there, and shops in the evening they are back', () => {
    const nights: Profile = { ...person, wake: 960, work: { days: [1, 2, 3, 4], start: 1140, end: 450 } };
    T.putTrip({ ...trip, forWork: true });
    expect(T.personOn(nights, trip.leave)).toMatchObject({ wake: 960, work: null });
    expect(T.personOn(nights, '2026-12-25')).toMatchObject({ wake: 450, work: { start: 540, end: 1020 } });
    expect(T.personOn(nights, '2026-12-28')).toMatchObject({ wake: 960, work: { start: 1140 } });
    expect(dayShape(person, trip.back, undefined, 0, 1350).shop).toBe(17 * 60 + 15);
  });
  test('the shop on the way back waits until they are home, and until the next day when that is late', () => {
    const shops = () => range('2026-12-26', '2026-12-28').filter((d) => kinds(d).includes('shop'));
    const back = (home: number) => { set('trips', [{ ...trip, id: 't', home }]); layOut(); return tasksBetween(trip.back, trip.back).find((t) => t.kind === 'shop')?.minute; };
    set('plan', { ...get('plan')!, shops: [trip.back] });
    setSystemTime(noon(trip.back));
    expect(back(19 * 60)).toBe(19 * 60 + 15);
    expect(back(22 * 60)).toBeUndefined();
    expect(shops()).toEqual(['2026-12-28']);
    // The kitchen is empty until then.
    set('plan', { ...get('plan')!, shops: ['2026-12-28'], days: { ...get('plan')!.days, '2026-12-28': [{ slot: 'dinner', recipe: 'bowl', servings: 1 }] } });
    layOut();
    expect(tasksBetween('2026-12-28', '2026-12-28').filter((t) => t.kind === 'meal').map((t) => t.title)).toEqual(['Buy breakfast', 'Buy lunch', 'Buy a snack', 'bowl']);
  });
  test('nothing is to do at home before they are there', () => {
    const plan = get('plan')!;
    set('trips', [{ ...trip, id: 't', home: 19 * 60 }]);
    putPortions('portion:bowl', 'bowl', [{ n: 2, until: trip.back }]);
    set('plan', { ...plan, recipes: { ...plan.recipes, bowl: { ...plan.recipes.bowl!, batch: true, storage: 'Fridge, do not freeze.' } }, days: {} });
    setSystemTime(noon(trip.back));
    layOut();
    expect(tasksBetween(trip.back, trip.back).find((t) => t.kind === 'freeze')!.minute).toBe(19 * 60 + 15);
  });
  test('stops the kitchen, the shop and the barbell until they are back', () => {
    layOut();
    expect(kinds('2026-12-25')).toContain('prep');
    expect(T.whyReplan(T.putTrip(trip))).toBeTruthy();
    layOut();
    for (const day of range(trip.leave, trip.back)) expect(kinds(day).filter((k) => ['meal', 'prep', 'weigh'].includes(k))).toEqual([]);
    expect(range(trip.leave, '2026-12-26').flatMap(kinds)).not.toContain('shop');
    expect(kinds('2026-12-28')).toContain('meal');
    // Getting there and back is enough for a day.
    for (const day of [trip.leave, trip.back]) expect(kinds(day).some((k) => k === 'lift' || k === 'run')).toBe(false);
    const lifts = range('2026-12-25', '2026-12-26').flatMap((d) => tasksBetween(d, d)).filter((t) => t.kind === 'lift');
    expect(lifts.length).toBe(1);
    expect(lifts[0]!.detail).toMatchObject({ away: true, workout: 'Dumbbell workout' });
    expect(kinds('2026-12-23')).toContain('pack');
    // Called off, everything is back.
    T.dropTrip(T.trips()[0]!.id);
    layOut();
    expect(kinds('2026-12-25')).toContain('prep');
    expect(kinds('2026-12-23')).not.toContain('pack');
  });
  test('has things to order, that take nothing from the kitchen', () => {
    T.putTrip(trip);
    const plan = get('plan')!;
    set('plan', { ...plan, days: { ...plan.days, '2026-12-25': [{ slot: 'lunch', recipe: 'out', servings: 1 }] } });
    layOut();
    const meal = tasksBetween('2026-12-25', '2026-12-25').find((t) => t.kind === 'meal')!;
    expect(meal).toMatchObject({ title: 'Burrito bowl', note: 'Lunch · Chipotle', detail: { out: true, macros, use: {}, items: [{ name: 'Double chicken' }] } });
  });
  test('lifting there leaves the program where it was', () => {
    T.putTrip({ ...trip, leave: '2026-12-20' });
    layOut();
    const lift = tasksBetween('2026-12-22', '2026-12-26').find((t) => t.kind === 'lift')!;
    const at = Date.now();
    const before = get('program');
    act({ id: 'away', at, op: 'done', task: lift.id, lift: { startedAt: at - 1000, endedAt: at, exercises: [{ name: 'Goblet Squat', weight: 50, target: 8, reps: [12, 12, 12, 12] }] } });
    expect(get('program')).toEqual(before);
    expect(workoutsSince('2026-12-20')[0]!.data.away).toBe(true);
  });
  test('replaces one it overlaps, and refuses nonsense', () => {
    T.putTrip(trip);
    T.putTrip({ ...trip, place: 'Denver', back: '2026-12-29' });
    T.putTrip({ ...trip, place: 'Paris', leave: '2027-02-01', back: '2027-02-09' });
    expect(T.trips().map((t) => t.place)).toEqual(['Denver', 'Paris']);
    expect(T.whyReplan({ from: '2027-02-01', to: '2027-02-09' })).toBeNull();
    expect(() => T.putTrip({ ...trip, back: '2026-12-23' })).toThrow('before you leave');
    expect(() => T.putTrip({ ...trip, leave: 'soon' })).toThrow('when you leave');
  });
  test('the clock: local at once, waking eased in over three days', () => {
    expect(T.moveTo('America/New_York')).toContain('new time zone');
    expect(get('home')).toBe('America/Los_Angeles');
    // Three hours east, so later at first.
    expect(['2026-12-22', '2026-12-23', '2026-12-24', '2026-12-25'].map(T.easing)).toEqual([120, 80, 40, 0]);
    layOut();
    expect(tasksBetween('2026-12-23', '2026-12-23').find((t) => t.kind === 'wake')!.minute).toBe(person.wake + 80);
    // Home the next day: the body had hardly moved, so nothing to get over, and nothing to say.
    setSystemTime(noon('2026-12-23'));
    expect(T.moveTo('America/Los_Angeles')).toBeNull();
    expect(T.easing('2026-12-23')).toBe(0);
    // The short way round, and an hour is nothing.
    T.moveTo('Asia/Tokyo');
    expect(T.easing('2026-12-24')).toBe(-120);
    T.moveTo('America/Los_Angeles');
    T.moveTo('America/Denver');
    expect(T.easing('2026-12-23')).toBe(0);
  });
  test('a zone with the same time is not travel', () => {
    set('tz', 'America/Denver');
    expect(T.moveTo('America/Phoenix')).toBeNull();
    expect(get('lag')).toBeNull();
  });
  test('Claude’s mistakes are caught', () => {
    const meal = (slot: 'breakfast' | 'lunch' | 'snack' | 'dinner', kcal = 625) => ({ date: '2026-12-25', slot, name: 'x', where: '', order: [], steps: [], macros: { ...macros, kcal } });
    const wanted = [{ date: '2026-12-25', slots: ['breakfast', 'lunch', 'snack', 'dinner'] as const }] as never;
    const want = { kcal: 2500, protein: 170, carbs: 250, fat: 80 };
    expect(awayProblems({ meals: [meal('breakfast'), meal('lunch'), meal('snack'), meal('dinner')] }, wanted, want)).toEqual([]);
    expect(awayProblems({ meals: [meal('breakfast'), meal('lunch'), meal('dinner')] }, wanted, want)[0]).toContain('one snack');
    expect(awayProblems({ meals: [meal('breakfast', 1500), meal('lunch'), meal('snack'), meal('dinner')] }, wanted, want)[0]).toContain('adds up to');
  });
  test('says what is being written', () => {
    expect(lastName('{"foods":[{"name":"Greek yogurt","product":"Fage"},{"name":"Sal')).toBe('Greek yogurt');
    expect(lastName('{"store":{')).toBeNull();
  });
});

test('a search is shown as what it is about', async () => {
  const { subject } = await import('../src/progress.ts');
  expect(subject("Trader Joe's Atlantic salmon fillet fresh price per lb 2026 nutrition")).toBe("Trader Joe's Atlantic salmon fillet fresh");
  expect(subject('"jasmine rice" price; "eggs" price')).toBe('jasmine rice');
  expect(subject('price 2026')).toBeNull();
});

describe('a race', async () => {
  const R = await import('../src/races.ts');
  const G = await import('../src/goals.ts');
  const { bedtime: bed } = await import('../src/body.ts');
  const race = { id: 'r', name: '7.5 mile race', day: '2027-07-17', start: 480, meters: 12_070, target: null, sure: true };
  const runner = { ...person, weeklyRunKm: 0 };
  const run = (day: string, meters: number) => ({ kind: 'run' as const, day, data: { meters } });
  const reset = (day: string, goal: Profile['goal'] = 'recomp') => {
    db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM applied; DELETE FROM weights; DELETE FROM health; DELETE FROM pantry');
    setSystemTime(new Date(`${day}T20:00:00Z`));
    set('tz', 'America/Los_Angeles');
    set('profile', { ...runner, goal });
    set('program', defaultProgram('lb'));
  };
  afterEach(() => { clock(); });

  test('is trained for from nothing, gently, to past its distance, and then eased off', () => {
    const weeks = R.course(runner, race, [], '2026-12-22');
    expect(weeks.length).toBe(30);
    expect(weeks.at(-1)).toMatchObject({ to: race.day, phase: 'race', long: 0 });
    expect(weeks[0]!.long).toBeLessThan(6000);
    expect(Math.max(...weeks.map((w) => w.long))).toBeGreaterThan(race.meters * 1.15);
    expect([...new Set(weeks.map((w) => w.phase))]).toEqual(['base', 'build', 'pace', 'taper', 'race']);
    // The longest is two weeks out, and no week leaps.
    expect(weeks.at(-3)!.long).toBe(Math.max(...weeks.map((w) => w.long)));
    weeks.slice(1, -2).forEach((w, i) => { const past = Math.max(...weeks.slice(Math.max(0, i - 3), i + 1).map((x) => x.long)); expect(w.long).toBeLessThanOrEqual(Math.max(past * 1.12 + 805, past + 1610)); });
    expect(weeks.at(-2)!.long).toBeLessThan(weeks.at(-3)!.long * 0.7);
  });
  test('any distance, near or far, comes to something sensible', () => {
    for (const meters of [1609, 5000, 10_000, 21_098, 42_195, 80_000]) for (const from of ['2026-12-22', '2027-05-01', '2027-06-28', '2027-07-14', '2027-07-17']) for (const runsPerWeek of [1, 2, 3, 5, 7]) {
      const weeks = R.course({ ...runner, runsPerWeek }, { ...race, meters }, [], from);
      expect(weeks.at(-1)!.phase).toBe('race');
      for (const w of weeks) { expect(w.long).toBeLessThanOrEqual(33_000); expect(w.total).toBeGreaterThanOrEqual(w.long); expect(w.total).toBeLessThan(120_000); }
      expect(R.outlook({ ...runner, runsPerWeek }, { ...race, meters }, [], from).line?.length ?? 99).toBeGreaterThan(20);
    }
    expect(R.outlook(runner, { ...race, meters: 42_195 }, [], '2027-06-01').line).toContain('soon for the distance');
    expect(R.outlook(runner, race, [], '2026-12-22').line).toBeNull();
    expect(R.course(runner, race, [], '2027-07-18')).toEqual([]);
  });
  test('follows what was really run', () => {
    const ran = [run('2027-01-05', 5000), run('2027-01-20', 9000), run('2027-01-24', 10_000), run('2027-01-27', 9000)];
    expect(R.course(runner, race, ran, '2027-02-02')[0]!.long).toBeGreaterThan(9000);
    // Weeks off start it lower again.
    expect(R.course(runner, race, ran, '2027-03-20')[0]!.long).toBeLessThan(6000);
  });
  test('the week makes room for it', () => {
    const none = new Map();
    const near = (day: string) => R.around(day, [race]);
    for (const [lifts, runs] of [[3, 3], [3, 4], [2, 3], [4, 3], [5, 2], [0, 4]] as const) {
      const p = { ...person, liftsPerWeek: lifts, runsPerWeek: runs };
      const days = [...planTraining(p, '2027-05-03', 42, none, none, undefined, near)];
      expect(days.filter(([, s]) => s.run === 'long').length).toBeGreaterThanOrEqual(5);
      expect(count(new Map(days.slice(7)), 'lift')).toBeGreaterThanOrEqual(Math.floor(lifts * 5 * 0.75));
      expect(count(new Map(days.slice(7)), 'run')).toBeGreaterThanOrEqual(Math.floor(runs * 5 * 0.7));
      if (lifts <= 3) days.forEach(([, s], i) => { if (i && s.run === 'long') expect(days[i - 1]![1].lift || s.lift).toBe(false); });
      const last = planTraining(p, '2027-07-11', 14, none, none, undefined, near);
      expect(last.get(race.day)).toEqual({ lift: false, run: 'race' });
      expect(last.get('2027-07-16')).toEqual({ lift: false, run: null });
      expect(last.get('2027-07-15')!.lift).toBe(false);
      expect(last.get('2027-07-18')).toEqual({ lift: false, run: null });
      const after = range('2027-07-11', '2027-07-24').map((d) => last.get(d)!.run);
      expect(after.slice(0, 6)).not.toContain('long');
      expect(after.slice(7)).not.toContain('quality');
    }
  });
  test('its day is laid out around the start', () => {
    reset('2027-07-14');
    set('profile', { ...runner, wake: 540, work: null });
    G.putRace(race);
    layOut();
    const day = tasksBetween(race.day, race.day);
    expect(day.find((t) => t.kind === 'run')).toMatchObject({ title: '7.5 mile race', minute: 480, detail: { run: 'race', meters: 12_070 } });
    expect(day.find((t) => t.kind === 'run')!.note).toBe('7.5 mi · starts at 8 AM');
    expect(day.find((t) => t.kind === 'wake')!.minute).toBe(330);
    // Moved to over the days before, not all at once.
    const wakes = range('2027-07-12', race.day).map((d) => personOn(get('profile')!, d).wake);
    expect(wakes).toEqual([540, 495, 450, 405, 360, 330]);
    expect(bed(personOn(get('profile')!, race.day))).toBeLessThan(bed(get('profile')!));
    for (const t of tasksBetween('2027-07-14', '2027-07-16')) if (t.detail.type === 'lift') { expect(t.detail.deload).toBe(true); expect(t.note).toContain('Race week'); }
  });
  test('food stops cutting before it, and starts again after', () => {
    expect(['2027-06-20', '2027-06-26', '2027-07-17', '2027-07-19', '2027-07-20'].map((d) => R.fedFor('lose', d, [race]))).toEqual(['lose', 'maintain', 'maintain', 'maintain', 'lose']);
    expect(R.fedFor('gain', race.day, [race])).toBe('gain');
  });
  test('the runs of a week add up to it, and say how fast', () => {
    const timed = { ...race, target: 3600 };
    for (const week of R.course(runner, timed, [], '2026-12-22')) {
      const [easy, hard] = (['easy', 'quality'] as const).map((r) => R.buildRun(r, runner, { race: timed, week }, 390));
      expect(easy!.meters).toBeGreaterThanOrEqual(1609);
      expect(hard!.steps.length).toBeGreaterThan(3);
      if (week.long) { const long = R.buildRun('long', runner, { race: timed, week }, 390); expect(long.steps.reduce((s, x) => s + x.meters!, 0)).toBe(week.long); }
      // Once in a week, in the long run or in the one that is short and hard.
      const paced = [hard!, ...(week.long ? [R.buildRun('long', runner, { race: timed, week }, 390)] : [])].filter((r) => r.steps.some((s) => s.cue.includes('8:00 a mile')));
      if (week.phase === 'pace') expect(paced.length).toBe(1);
    }
  });
  test('two races: the one that asks more leads, and each has its own week', () => {
    const list = [race, { ...race, id: 'five', name: '5K', day: '2027-04-10', meters: 5000 }];
    const on = R.weekFor(runner, [], '2027-03-01', list);
    expect(on('2027-03-03')!.week.long).toBe(Math.max(...list.map((r) => R.course(runner, r, [], '2027-03-01').find((w) => w.to >= '2027-03-03')!.long)));
    expect(on('2027-04-08')!).toMatchObject({ race: { id: 'five' }, week: { phase: 'race' } });
    expect(on('2027-04-14')!.race.id).toBe('r');
    expect(on('2027-08-01')).toBeNull();
  });
  test('adding one gives someone who does not run some runs, and nonsense is refused', () => {
    reset('2026-12-22', 'gain');
    set('profile', { ...runner, goal: 'gain', runsPerWeek: 0 });
    G.putRace({ name: '7.5 mile race', day: race.day, meters: race.meters });
    expect(get('profile')!.runsPerWeek).toBe(3);
    expect(get('profile')!.goal).toBe('gain');
    layOut();
    expect(tasksBetween('2026-12-22', '2026-12-28').find((t) => t.title === 'Long run')!.note).toMatch(/ mi · about .* · (29|30) weeks to go$/);
    for (const bad of [{ day: 'July', meters: 5000 }, { day: race.day, meters: 0 }, { day: '2035-01-01', meters: 5000 }]) expect(() => G.putRace(bad)).toThrow();
    expect(R.races().length).toBe(1);
    expect(R.cleanRace({ ...race, target: 60 }).target).toBeNull();
    G.dropRace(R.races()[0]!.id);
    expect(R.races()).toEqual([]);
  });
  test('goals are cleaned, and show where they lead before they are saved', () => {
    reset('2026-12-22');
    const seen = G.lookAhead(G.cleanGoals({ goal: 'fly' as never, races: [race], liftsPerWeek: 9, runsPerWeek: 0 }), 'imperial');
    expect(seen).toMatchObject({ goal: 'recomp', liftsPerWeek: 6, runsPerWeek: 2 });
    expect(seen.races[0]!.weeks.length).toBe(30);
    expect(R.races()).toEqual([]);
    apply([{ op: 'race', race: null, name: '10K', day: '2027-03-06', sure: true, meters: 10_000, start: null as never, target: 3000 }]);
    expect(R.races()[0]).toMatchObject({ name: '10K', start: 480, target: 3000 });
    apply([{ op: 'cancelRace', race: R.races()[0]!.id }]);
    expect(R.races()).toEqual([]);
  });
});

describe('a weight to lift one day', async () => {
  const G = await import('../src/goals.ts');
  const S = await import('../src/strength.ts');
  const { describePerson } = await import('../src/describe.ts');
  const lifted = (day: string, weight: number, reps = [5, 5, 5], more = {}) => putWorkout({ id: day, day, kind: 'lift', name: 'Workout A', startedAt: Date.parse(`${day}T18:00:00Z`), endedAt: Date.parse(`${day}T19:00:00Z`), data: { unit: 'lb', exercises: [{ name: 'Squat', weight, target: 5, reps }], ...more } });
  const reset = () => {
    db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM applied');
    setSystemTime(new Date('2026-12-22T20:00:00Z'));
    set('tz', 'America/Los_Angeles');
    set('profile', person);
    set('program', defaultProgram('lb'));
  };
  const squat = () => state().liftGoals.find((g) => g.name === 'Squat')!;
  afterEach(() => { clock(); });

  test('is kept by exercise, told to Claude, and leaves the program alone', () => {
    reset();
    const program = get('program');
    apply([{ op: 'liftGoal', name: 'squat', weight: 315, reps: 1 }, { op: 'liftGoal', name: 'Bench', weight: 200, reps: 5 }]);
    expect(S.liftGoals()).toEqual([{ name: 'Squat', weight: 315, reps: 1, unit: 'lb' }, { name: 'Bench Press', weight: 200, reps: 5, unit: 'lb' }]);
    expect(describePerson(person, '2026-12-22')).toContain('Wants to lift: Squat 315 lb for 1 rep.');
    expect(get('program')).toEqual(program);
    // Another weight for the same one takes its place, and none at all drops it.
    apply([{ op: 'liftGoal', name: 'Squat', weight: 335, reps: 1 }, { op: 'liftGoal', name: 'bench press', weight: 0, reps: 1 }]);
    expect(S.liftGoals()).toEqual([{ name: 'Squat', weight: 335, reps: 1, unit: 'lb' }]);
  });
  test('goes by the names of the program, and only for the same exercise', () => {
    reset();
    const named = (name: string) => S.cleanLiftGoals([{ name, weight: 100 }], 'lb')[0]!.name;
    expect(['bench', 'Barbell bench press', 'back squat', 'row', 'deadlift'].map(named)).toEqual(['Bench Press', 'Bench Press', 'Squat', 'Barbell Row', 'Deadlift']);
    expect(['Front Squat', 'Romanian Deadlift', 'Incline Bench Press'].map(named)).toEqual(['Front Squat', 'Romanian Deadlift', 'Incline Bench Press']);
    // Only a program can be without one: while setting up there is none yet.
    expect(S.towards({ name: 'Front Squat', weight: 100, reps: 1, unit: 'lb' }, [], get('program')).isPlanned).toBe(false);
    expect(S.towards({ name: 'Front Squat', weight: 100, reps: 1, unit: 'lb' }, [], null).isPlanned).toBe(true);
  });
  test('an older phone that does not know of them leaves them be', () => {
    reset();
    G.saveGoals(G.cleanGoals({ goal: 'gain', liftsPerWeek: 3, lifts: [{ name: 'Squat', weight: 315 }, { name: '', weight: 5 }, { name: 'Bench Press', weight: -1 }] }));
    G.saveGoals(G.cleanGoals({ goal: 'lose', liftsPerWeek: 3 }));
    expect(S.liftGoals()).toEqual([{ name: 'Squat', weight: 315, reps: 1, unit: 'lb' }]);
    G.saveGoals(G.cleanGoals({ goal: 'lose', liftsPerWeek: 3, lifts: [] }));
    expect(S.liftGoals()).toEqual([]);
  });
  test('says how near it is, and how long it still takes at this pace', () => {
    reset();
    S.putLiftGoal({ name: 'Squat', weight: 255, reps: 5 });
    expect(squat()).toMatchObject({ now: null, days: null, isDone: false, isPlanned: true, points: [] });
    lifted('2026-11-24', 195);
    lifted('2026-12-01', 135, [5, 5, 5], { deload: true });
    lifted('2026-12-08', 205);
    expect(squat()).toMatchObject({ now: 205, days: null });
    lifted('2026-12-22', 215);
    // 20 lb in 28 days, and 40 to go.
    expect(squat()).toMatchObject({ now: 215, days: 56, points: [{ value: 195 }, { value: 205 }, { value: 215 }] });
    // More reps than asked for say as much as more weight, and fewer do not make it done.
    lifted('2026-12-23', 240, [8]);
    expect(squat()).toMatchObject({ days: 0, isDone: false });
    lifted('2026-12-24', 255, [5]);
    expect(squat()).toMatchObject({ days: null, isDone: true });
  });
  test('another unit than it was lifted in', () => {
    reset();
    lifted('2026-12-20', 220.46, [1]);
    S.putLiftGoal({ name: 'Squat', weight: 140, reps: 1, unit: 'kg' });
    expect(squat().now).toBe(100);
  });
});

describe('learning to run', async () => {
  const { firstRun, firstRuns, walk, walksFirst } = await import('../src/training.ts');
  const ran = (meters: number, seconds: number) => ({ day: '2026-12-22', kind: 'run', data: { meters, seconds } }) as never;
  test('only for someone who said they do not run, until they can', () => {
    expect(firstRuns({ weeklyRunKm: 0 }, [])).toBeNull();
    const p = { weeklyRunKm: 0, newRunner: true };
    expect(firstRuns(p, [])).toBe(0);
    expect(firstRuns(p, [ran(2500, 1500)])).toBe(1);
    expect(firstRuns(p, [ran(5000, 1800)])).toBeNull();
    expect(firstRuns(p, Array(18).fill(ran(2500, 1500)))).toBeNull();
    // Walks come first for whoever has to be careful, and stay for a heart.
    const limits = { gentle: true, noDeficit: false, extraKcal: 0, maxProtein: null, maxCarbs: null };
    expect([walksFirst(p), walksFirst({ ...p, limits }), walksFirst({ ...p, limits, aim: 'Had a stent two years ago.' })]).toEqual([0, 6, Infinity]);
    expect(firstRuns({ ...p, limits, aim: 'Had a stent two years ago.' }, Array(40).fill(ran(2500, 1500)))).toBe(40);
    expect(walk(0, 'imperial').steps.map((x) => x.label)).toEqual(['Walk', 'Brisk walk', 'Walk']);
  });
  test('it starts with a minute, and ends at half an hour', () => {
    const run = (n: number) => firstRun(n, 'metric').steps.filter((x) => x.kind === 'steady').map((x) => x.seconds);
    expect(run(0)).toEqual(Array(8).fill(60));
    expect(run(17)).toEqual([900, 900]);
  });
});

describe('runs', async () => {
  const { fromScreen, runPage, running } = await import('../src/runs.ts');
  const { logRun } = await import('../src/watch.ts');
  const zone = 'America/Los_Angeles';
  const at = (minute: number) => Date.parse('2026-12-22T00:00:00-08:00') + minute * 60_000;
  const screen = { readable: true, distance: 3.1, unit: 'mi' as const, seconds: 1800, pace: null, speed: null, incline: 1, hr: null, kcal: 320 };
  const mill = (end = 1000) => ({ startedAt: at(end - 30), endedAt: at(end), meters: 4989, seconds: 1800, points: [], treadmill: true, kcal: 320 });
  beforeEach(() => {
    db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM applied; DELETE FROM weights; DELETE FROM health; DELETE FROM pantry');
    set('tz', zone);
    set('profile', { ...person, liftsPerWeek: 0, runsPerWeek: 7 });
    set('program', defaultProgram('lb'));
    setSystemTime(new Date(at(700)));
    layOut();
  });
  afterEach(() => { clock(); });

  test('a treadmill’s screen becomes a run, and what it leaves out follows', () => {
    expect(fromScreen(screen, 'metric')).toMatchObject({ meters: 4989, seconds: 1800, incline: 1, kcal: 320 });
    expect(fromScreen({ ...screen, distance: null, unit: null, speed: 10 }, 'metric').meters).toBe(5000);
    expect(fromScreen({ ...screen, seconds: null, distance: 5, unit: 'km', speed: 10 }, 'metric').seconds).toBe(1800);
    // 12:16 a mile is not a mile and a half in 12:16.
    const slow = { ...screen, distance: 1.51, seconds: 736 };
    expect(fromScreen({ ...slow, pace: 736 }, 'imperial').seconds).toBe(1111);
    expect(fromScreen(slow, 'imperial', 1116).seconds).toBe(1111);
    expect(fromScreen({ ...slow, seconds: null, pace: 736 }, 'imperial').seconds).toBe(1111);
    expect([fromScreen(slow, 'imperial').seconds, fromScreen(slow, 'imperial', 760).seconds]).toEqual([736, 736]);
    expect(() => fromScreen({ ...screen, readable: false }, 'metric')).toThrow('couldn’t read');
    expect(() => fromScreen({ ...screen, distance: null, seconds: null }, 'metric')).toThrow('couldn’t read');
  });
  test('a treadmill run takes the place of the planned one, and can be deleted', () => {
    expect(taskById('2026-12-22:run')!.task.status).toBe('todo');
    act({ id: 'm', at: at(1000), op: 'run', run: mill() });
    expect(taskById('2026-12-22:run')!.task.status).toBe('done');
    expect(runPage('m')).toMatchObject({ meters: 4989, treadmill: true, kcal: 320, points: [] });
    expect(runPage('2026-12-22:run')!.id).toBe('m');
    act({ id: 'd', at: at(1001), op: 'drop', key: 'm' });
    expect(runPage('m')).toBeNull();
    expect(taskById('2026-12-22:run')!.task.status).toBe('todo');
  });
  test('the watch and the treadmill recorded the same run', () => {
    logRun({ id: 'apple:1', startedAt: at(600), endedAt: at(631), meters: 4300, seconds: 1790, hr: 151 });
    expect(taskById('2026-12-22:run')!.task.status).toBe('done');
    // Photographed at lunch. Its distance is better, the watch knows when and the heart rate.
    act({ id: 'm', at: at(720), op: 'done', task: '2026-12-22:run', run: mill(720) });
    expect(workoutsSince('2026-12-20').map((w) => w.id)).toEqual(['m']);
    expect(runPage('m')).toMatchObject({ meters: 4989, hr: 151, startedAt: at(600), name: taskById('2026-12-22:run')!.task.title });
    act({ id: 'u', at: at(730), op: 'undo', task: '2026-12-22:run' });
    expect(workoutsSince('2026-12-20')).toEqual([]);
  });
  test('and the other way round, with a second run left alone', () => {
    act({ id: 'm', at: at(720), op: 'run', run: mill(720) });
    logRun({ id: 'apple:1', startedAt: at(600), endedAt: at(631), meters: 4300, seconds: 1790, hr: 151 });
    logRun({ id: 'apple:2', startedAt: at(100), endedAt: at(160), meters: 9000, seconds: 3600 });
    expect(workoutsSince('2026-12-20').map((w) => w.id).sort()).toEqual(['apple:2', 'm']);
    expect(runPage('m')!.hr).toBe(151);
  });
  test('what a watch adds to a run leaves its route alone', () => {
    const points = [[0, 1, 1, 1], [5, 2, 2, 2]];
    act({ id: 'm', at: at(720), op: 'run', run: { ...mill(720), treadmill: false, points } as never });
    logRun({ id: 'apple:1', startedAt: at(690), endedAt: at(720), meters: 4900, seconds: 1800, hr: 151 });
    expect(runPage('m')).toMatchObject({ hr: 151, mapped: true, points });
    expect(running().runs[0]).toMatchObject({ id: 'm', mapped: true });
  });
  test('looking back: weeks, totals, records and the longest', () => {
    const best = (id: string, day: number, k5: number) => act({ id, at: at(0), op: 'run', run: { ...mill(day * 1440 + 600), treadmill: false, meters: 5000 + -day, efforts: { '5k': k5, '1mi': 500 } } });
    best('a', -8, 1600); best('b', -1, 1500); best('c', -2, 1700);
    const r = running();
    expect(r.weeks.length).toBe(12);
    expect(r.weeks.at(-1)!.runs).toBe(1);
    expect(r.weeks.at(-2)!.runs).toBe(2);
    expect(r.total.runs).toBe(3);
    expect(r.records.find((x) => x.key === '5k')).toMatchObject({ seconds: 1500, id: 'b' });
    expect(r.longest!.id).toBe('a');
    expect(r.runs[0]).toMatchObject({ id: 'b', name: expect.stringContaining('un') });
    expect(r.togo).toBeGreaterThan(5000);
  });
  test('one that was deleted stays deleted, and a flight does not double what there is', () => {
    const run = { id: 'apple:1', startedAt: at(1380), endedAt: at(1410), meters: 4900, seconds: 1800 };
    act({ id: 'm', at: at(1410), op: 'run', run: { ...run, id: undefined, points: [] } as never });
    logRun(run);
    set('tz', 'Europe/Paris');
    logRun({ ...run, id: 'apple:other app' }); logRun(run);
    expect(workoutsSince('').map((w) => w.id)).toEqual(['m']);
    act({ id: 'd', at: at(1420), op: 'drop', key: 'm' });
    logRun(run);
    expect(workoutsSince('')).toEqual([]);
  });
  test('said in words, and nonsense is left out', () => {
    apply([{ op: 'run', meters: 4989, seconds: 1800, day: '2026-12-21', treadmill: true, incline: null, hr: null, kcal: null }, { op: 'run', meters: -4, seconds: 0, day: '2026-12-22', treadmill: true, incline: null, hr: null, kcal: null }]);
    expect(workoutsSince('2026-12-20').map((w) => [w.day, w.name])).toEqual([['2026-12-21', 'Treadmill run']]);
  });
});

describe('rewards', () => {
  const zone = 'America/Los_Angeles';
  const noon = (day: string) => Date.parse(`${day}T20:00:00Z`);
  const wipe = () => { for (const t of ['kv', 'tasks', 'pantry', 'workouts', 'weights', 'applied', 'health']) db.exec(`DELETE FROM ${t}`); };
  const lifted = (day: string, name: string, weight: number, reps: number[], more = {}) => putWorkout({ id: `${day}${name}`, day, kind: 'lift', name: 'Workout A', startedAt: noon(day) - 3_600_000, endedAt: noon(day), data: { unit: 'lb', exercises: [{ name, weight, target: 5, reps }], ...more } });
  const ran = (day: string, meters: number, efforts = {}, more = {}) => putWorkout({ id: `${day}run`, day, kind: 'run', name: 'Easy run', startedAt: noon(day), endedAt: noon(day) + 1, data: { meters, seconds: 1800, points: [[1, 2, 3, 4]], efforts, ...more } });
  const plan = (day: string, done: number, all = 6) => { for (let i = 0; i < all; i++) putTask({ id: `${day}:${i}`, day, minute: 600 + i, until: 700, minutes: 10, kind: 'meal', title: 'Meal', note: '', detail: { type: 'simple', steps: [] }, status: i < done ? 'done' : 'todo', doneAt: null, pinned: false }); };
  beforeEach(() => { wipe(); set('tz', zone); set('profile', person); set('program', defaultProgram('lb')); setSystemTime(new Date(noon('2026-12-22'))); });
  afterEach(() => { clock(); });
  const medal = (id: string) => rewards().medals.find((m) => m.id === id);

  test('a day is kept by training or by most of what was planned', () => {
    const of = (...s: string[]) => s.map((x) => ({ kind: x.split(' ')[0] as 'meal', status: x.split(' ')[1] as 'done' }));
    expect(dayState(of('meal done', 'meal done', 'lift todo', 'sleep todo'), false, false)).toBe('kept');
    expect(dayState(of('meal done', 'meal todo', 'lift todo'), false, false)).toBe('missed');
    expect(dayState(of('meal todo', 'meal todo', 'run done'), false, false)).toBe('kept');
    expect(dayState(of('meal todo'), true, false)).toBe('kept');
    expect(dayState(of('meal todo'), false, true)).toBe('off');
    expect(dayState(of('wake done'), false, false)).toBe('off');
  });
  test('one missed day a week is forgiven, two are not', () => {
    const run = (s: string) => streak([...s].map((c, i) => ({ day: addDays('2026-12-01', i), state: ({ k: 'kept', m: 'missed', o: 'off', '?': 'open' } as const)[c as 'k'] })));
    expect(run('kkkmkkk')).toMatchObject({ now: 6, best: 6 });
    expect(run('kkkmkkm')).toMatchObject({ now: 0, best: 5 });
    expect(run('mkkkkkkm').now).toBe(6);
    expect(run('kkooooookk?').now).toBe(4);
    expect(run('kkkmmkk')).toMatchObject({ now: 2, best: 3, reached: ['2026-12-01', '2026-12-02', '2026-12-03'] });
    expect(run('').now).toBe(0);
  });
  test('today does not count against you until it is over', () => {
    for (const d of range('2026-12-19', '2026-12-21')) plan(d, 5);
    plan('2026-12-22', 1);
    expect(rewards().streak).toMatchObject({ days: 3, best: 3 });
    expect(rewards().streak.week.map((d) => d.state)).toEqual(['off', 'off', 'off', 'kept', 'kept', 'kept', 'open']);
    // Asked again right after something changed, so nothing old is shown.
    plan('2026-12-22', 4);
    expect(rewards().streak.days).toBe(4);
    // Ticked off late, it still counts, and undone it no longer does.
    plan('2026-12-22', 0);
    expect(rewards().streak.days).toBe(3);
  });
  test('sick days and trips wait', () => {
    for (const d of range('2026-12-10', '2026-12-13')) plan(d, 6);
    for (const d of range('2026-12-14', '2026-12-21')) plan(d, 0);
    expect(rewards().streak.days).toBe(0);
    set('rests', [{ from: '2026-12-14', to: '2026-12-18' }]);
    set('trips', [{ id: 't', place: 'Rome', leave: '2026-12-19', back: '2026-12-21', gym: 'none', kitchen: false, forWork: false, notes: '' }]);
    expect(rewards().streak.days).toBe(4);
  });
  test('saying you are sick is remembered, and getting better early too', () => {
    apply([{ op: 'rest', until: '2026-12-26' }]);
    expect(get('rests')).toEqual([{ from: '2026-12-22', to: '2026-12-26' }]);
    setSystemTime(new Date(noon('2026-12-24')));
    apply([{ op: 'rest', until: null }]);
    expect(get('rests')).toEqual([{ from: '2026-12-22', to: '2026-12-23' }]);
  });
  test('the best of each lift, by weight and then reps', () => {
    lifted('2026-12-01', 'Squat', 200, [5, 5, 5]);
    lifted('2026-12-03', 'Squat', 230, [3, 1, 0]);
    lifted('2026-12-05', 'Squat', 230, [5, 4, 4]);
    lifted('2026-12-07', 'Squat', 160, [5, 5], { deload: true });
    lifted('2026-12-08', 'Bench Press', 60, [5], { unit: 'kg' });
    const r = rewards();
    expect(r.lifts.find((l) => l.name === 'Squat')).toEqual({ name: 'Squat', weight: 230, reps: 5, timed: false, day: '2026-12-05' });
    expect(r.lifts.find((l) => l.name === 'Bench Press')!.weight).toBeCloseTo(132.28, 2);
    expect(r.most).toBe(3000);
    // Two plates were reached here, one plate was there from the start.
    expect(medal('plates:Squat:225')).toMatchObject({ day: '2026-12-03', name: 'Squat, 225 lb' });
    expect(medal('plates:Squat:135')).toBeUndefined();
  });
  test('medals have the day they were earned, and the closest ones come first', () => {
    ran('2026-12-01', 5000, { '5k': 1600 }); ran('2026-12-21', 12_000, { '5k': 1500 });
    const r = rewards();
    expect(medal('distance:10')).toMatchObject({ day: '2026-12-21', name: '10 miles run', label: 'Miles run', share: 1 });
    expect(medal('far:5000')).toMatchObject({ day: '2026-12-01', name: 'First 5K' });
    expect(medal('far:10000')!.day).toBe('2026-12-21');
    expect(medal('workouts:1')).toMatchObject({ day: '2026-12-01', name: 'First workout' });
    const next = r.medals.filter((m) => !m.day);
    expect(next.length).toBe(3);
    expect(next[0]!.share).toBeGreaterThanOrEqual(next[1]!.share);
    expect(r.records).toEqual([{ key: '5k', seconds: 1500, day: '2026-12-21', id: '2026-12-21run' }]);
    // A run that is deleted takes its medal along.
    act({ id: 'x', at: Date.now(), op: 'drop', key: '2026-12-21run' });
    expect(medal('distance:10')?.day ?? null).toBeNull();
    expect(medal('far:5000')).toBeDefined();
  });
  test('each set counts with its own weight', () => {
    db.run("INSERT INTO workouts VALUES ('pyr', '2026-12-21', 'lift', 'Workout A', 1, 2, ?)", [JSON.stringify({ unit: 'lb', exercises: [{ name: 'Squat', weight: 200, target: 6, reps: [12, 10, 0], weights: [140, 160, 200] }] })]);
    const r = rewards();
    // The heaviest was missed, so it is no record.
    expect(r.lifts.find((l) => l.name === 'Squat')).toMatchObject({ weight: 160, reps: 10 });
    expect(r.most).toBe(12 * 140 + 10 * 160);
  });
  test('a record run has the outline of its route', () => {
    const square = [[0, 45, 10, 10], [60, 45.01, 10, 10], [120, 45.01, 10.01414, 10], [180, 45, 10.01414, 10]];
    expect(outline(square)).toEqual([[0, 100], [0, 0], [100, 0], [100, 100]]);
    expect(outline(Array.from({ length: 900 }, (_, i) => [i, 45 + i / 1e5, 10, 0]))).toHaveLength(48);
    expect(outline([])).toBeNull();
    expect(outline([[0, 45, 10, 0], [9, 45.00001, 10, 0]])).toBeNull();
    ran('2026-12-01', 5000, { '5k': 1600 }, { points: square }); ran('2026-12-02', 6000, {}, { points: [] });
    expect(Object.keys(rewards().routes)).toEqual(['2026-12-01run']);
  });
  test('this week, against the ones before', () => {
    lifted('2026-12-21', 'Squat', 100, [5, 5]); ran('2026-12-22', 5000); lifted('2026-12-15', 'Squat', 100, [5]);
    putTask({ id: 'r', day: '2026-12-24', minute: 600, until: 700, minutes: 30, kind: 'run', title: 'Run', note: '', detail: { type: 'simple', steps: [] }, status: 'todo', doneAt: null, pinned: false });
    const r = rewards();
    expect(r.week).toEqual({ workouts: 2, left: 1, lifted: 1000, meters: 5000 });
    expect(r.weeks.length).toBe(12);
    expect(r.weeks.slice(-2).map((w) => w.minutes)).toEqual([60, 90]);
    expect(describeRewards()).toContain('Squat 100 lb × 5');
  });
  test('nothing done yet is nothing to show, and no reproach', () => {
    const r = rewards();
    expect(r).toMatchObject({ streak: { days: 0, best: 0 }, most: 0, lifts: [], records: [], longest: null });
    expect(r.medals.every((m) => !m.day)).toBe(true);
  });
});

describe('only what they need', () => {
  const kinds = () => new Set(tasksBetween('2026-12-21', '2026-12-27').map((t) => t.kind));
  const empty = () => db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM weights; DELETE FROM health; DELETE FROM pantry');
  // A Monday, which is the day to weigh in.
  beforeEach(() => { empty(); setSystemTime(new Date('2026-12-21T06:00:00-08:00')); set('tz', 'America/Los_Angeles'); set('program', defaultProgram('lb')); });
  afterEach(() => { empty(); clock(); });

  test('without food there are no calories and no scale', () => {
    set('profile', person); layOut();
    expect(kinds().has('weigh')).toBe(true);
    expect(state().targets).not.toBeNull();
    expect(changeProfile({ off: ['food'] })).toBeNull();
    layOut();
    expect(kinds()).toEqual(new Set(['lift', 'run', 'wake', 'stretch', 'sleep']));
    expect(state().targets).toBeNull();
  });
  test('training alone is only training', () => {
    set('profile', { ...person, runsPerWeek: 0, off: ['food', 'sleep'] }); layOut();
    expect(kinds()).toEqual(new Set(['lift']));
  });
  test('food can start later, once there is a weight to go by', () => {
    set('profile', { ...person, weightKg: 0, off: ['food'] });
    expect(() => changeProfile({ off: [] })).toThrow('weight');
    expect(changeProfile({ off: [], weightKg: 82 })).toBeString();
    expect(get('profile')).toMatchObject({ off: [], weightKg: 82 });
    expect(changeProfile({ shopDay: 3 })).toBeNull();
  });
  test('the phone never gets half a day or a minute, which it cannot read', () => {
    set('profile', person);
    changeProfile({ liftsPerWeek: 3.5, runsPerWeek: 9, wake: 390.4, shopDay: 2.2, work: { days: [1, 2.5, 3], start: 540.5, end: 1020 } });
    expect(get('profile')).toMatchObject({ liftsPerWeek: 4, runsPerWeek: 7, wake: 390, shopDay: 2, work: { days: [1, 3], start: 541, end: 1020 } });
  });
  test('what comes in again is known by its id', () => {
    expect([once('a message'), once('a message')]).toEqual([true, false]);
  });
  test('turning food off drops the plan', () => {
    set('profile', person);
    set('plan', { start: '2026-12-21', end: '2026-12-27', store: { name: '', address: '', why: '' }, shops: [], foods: {}, recipes: {}, days: {}, prep: [] });
    changeProfile({ off: ['food'] });
    expect(get('plan')).toBeNull();
  });
  test('sleep alone needs no words, and no Claude', async () => {
    const { sex, birthYear, heightCm, units, goal, wake, train } = person;
    await setUp({ sex, birthYear, heightCm, units, goal, wake, train, weightKg: 0, zip: '', training: '', food: '', life: '', parts: ['sleep'] });
    layOut();
    expect(state().ready).toBe(true);
    expect(kinds()).toEqual(new Set(['wake', 'stretch', 'sleep']));
  });
  test('the cycle is only tracked for who was asked about it', async () => {
    const { birthYear, heightCm, units, goal, wake, train } = person;
    const say = (sex: Profile['sex']) => setUp({ sex, cycle: true, birthYear, heightCm, units, goal, wake, train, weightKg: 0, zip: '', training: '', food: '', life: '', parts: ['sleep'] });
    await say('male');
    expect(cycleNow()).toBeNull();
    await say('female');
    expect(cycleNow()).not.toBeNull();
  });
  test('goals keep to what was picked', () => {
    const race = { name: '10K', day: '2027-04-10', meters: 10_000 };
    const all = { goal: 'recomp' as const, races: [race], liftsPerWeek: 3, runsPerWeek: 3 };
    expect(cleanGoals(all, ['lift'])).toMatchObject({ races: [], liftsPerWeek: 3, runsPerWeek: 0 });
    expect(cleanGoals({ ...all, races: [], runsPerWeek: 0 }, ['run'])).toMatchObject({ liftsPerWeek: 0, runsPerWeek: 3 });
    expect(cleanGoals(all)).toMatchObject({ liftsPerWeek: 3, runsPerWeek: 3 });
  });
  test('exercise of their own still takes food', () => {
    const idle = { ...person, liftsPerWeek: 0, runsPerWeek: 0 };
    expect(targets({ ...idle, exerciseDays: 6 }, '2026-12-22')).toEqual(targets({ ...person, weeklyRunKm: 0 }, '2026-12-22'));
    expect(targets(idle, '2026-12-22').kcal).toBeLessThan(targets(person, '2026-12-22').kcal);
  });
});

describe('devices', () => {
  const { pair, isNew, newCode, devices, removeDevice, authorized, NeedsCode } = gate;
  const from = (token: string) => new Request('http://cue/api/state', { headers: { authorization: `Bearer ${token}` } });
  const other = (code: string) => String((Number(code) + 1) % 1_000_000).padStart(6, '0');
  const empty = () => db.exec('DELETE FROM kv; DELETE FROM devices; DELETE FROM workouts; DELETE FROM weights; DELETE FROM health');
  beforeEach(() => { clock(); empty(); });
  afterEach(() => { clock(); empty(); });

  test('the first phone walks in, and closes the door behind it', () => {
    expect(isNew()).toBe(true);
    const token = pair('iPhone');
    expect(authorized(from(token))).toBe(true);
    expect(authorized(from('x')) || authorized(new Request('http://cue/'))).toBe(false);
    expect(isNew()).toBe(false);
    expect(() => pair('Another')).toThrow(NeedsCode);
    expect(() => pair('Another', '')).toThrow(NeedsCode);
    expect(() => pair('Another', '000000')).toThrow('run out');
    expect(devices()).toHaveLength(1);
  });
  test('a server that knows someone asks for a code, even with no phone', () => {
    db.exec("INSERT INTO weights VALUES ('2026-12-01', 80)");
    expect(() => pair('iPhone')).toThrow(NeedsCode);
    expect(pair('iPhone', newCode().code)).toBeString();
    empty();
    set('profile', {} as Profile);
    expect(() => pair('iPhone')).toThrow(NeedsCode);
  });
  test('a code is for one phone, for ten minutes', () => {
    pair('iPhone');
    const late = newCode().code;
    setSystemTime(new Date('2026-12-22T10:11:00-08:00'));
    expect(() => pair('Another', late)).toThrow('run out');
    const { code } = newCode();
    pair('Another', `${code.slice(0, 3)} ${code.slice(3)}`);
    expect(() => pair('A third', code)).toThrow('run out');
    expect(devices().map((d) => d.name)).toEqual(['iPhone', 'Another']);
  });
  test('guessing closes the door, even to the right code, until there is a new one', () => {
    pair('iPhone');
    const { code } = newCode();
    for (let i = 0; i < 5; i++) expect(() => pair('x', other(code))).toThrow('not the code');
    expect(() => pair('x', code)).toThrow('Too many');
    expect(pair('x', newCode().code)).toBeString();
  });
  test('a lost phone can be removed, but not the one in hand', () => {
    const lost = pair('Lost'), mine = pair('Mine', newCode().code);
    const list = devices(from(mine));
    expect(list.map((d) => [d.name, d.isThis])).toEqual([['Lost', false], ['Mine', true]]);
    expect(JSON.stringify(list)).not.toContain(lost);
    expect(() => removeDevice(list[1]!.id, from(mine))).toThrow('holding');
    removeDevice(list[0]!.id, from(mine));
    expect(authorized(from(lost))).toBe(false);
    expect(authorized(from(mine))).toBe(true);
    expect(() => removeDevice(list[0]!.id)).toThrow('gone');
  });
});

describe('spanish', () => {
  beforeEach(() => { clock(); wipe(); set('tz', 'America/Los_Angeles'); set('profile', person); set('lang', 'es'); set('program', defaultProgram('lb')); });
  afterEach(() => set('lang', null));

  test('follows the phone, and is English for any other', () => {
    expect(['es-MX', 'es', 'en-US', 'fr', null].map(langOf)).toEqual(['es', 'es', 'en', 'en', 'en']);
  });

  test('nothing is left out or left in English', () => {
    const same: string[] = [];
    const walk = (a: unknown, b: unknown, path: string) => {
      if (typeof a === 'string') { if (a === b) same.push(path); expect((b as string).trim()).not.toBe(''); } else if (a && typeof a === 'object') for (const k of Object.keys(a)) walk(a[k as never], b![k as never], `${path}.${k}`);
    };
    walk(words('en'), words('es'), '');
    expect(same).toEqual(['.meals.extra']);
  });

  test('a day is laid out in it, and again when the phone changes', () => {
    layOut();
    const titles = () => new Set(tasksBetween('2026-12-22', '2026-12-28').map((t) => t.title));
    expect(titles()).toContain('Estiramiento');
    expect(titles()).toContain('Rutina A');
    expect(titles()).not.toContain('Stretch');
    set('lang', 'en');
    layOut();
    expect(titles()).toContain('Stretch');
    expect(titles()).not.toContain('Estiramiento');
  });

  test('names, amounts and hours read as they are said', () => {
    expect(some(['Pan', 'Hígado'])).toBe('pan e hígado');
    expect(some(['Leche', 'Pan', 'Huevos', 'Arroz'])).toBe('leche, pan y 2 más');
    const of = (qty: number, unit: string) => amount({ food: 'x', grams: 100, qty, unit }, 1);
    expect([of(2, 'taza'), of(1, 'taza'), of(2, 'porción'), of(3, 'unidad'), of(2, 'g')]).toEqual(['2 tazas · 100 g', '1 taza · 100 g', '2 porciones · 100 g', '3 unidades · 100 g', '100 g']);
    expect(words('es').duration(1, 5)).toBe('1 h 5 min');
    expect(words('es').rest.lightsOut('10 PM')).toBe('Apaga la luz a las 10 PM');
    expect(words('es').rest.lightsOut('1:30 AM')).toBe('Apaga la luz a la 1:30 AM');
  });

  test('cooked food knows the freezer in it', () => {
    const r = { id: 'chili', name: 'Chili', minutes: 40, batch: true, ingredients: [], steps: [], serve: '', storage: 'Recipiente hermético en el congelador hasta 3 meses.' };
    set('plan', { start: '2026-12-22', end: '2026-12-28', store: { name: '', address: '', why: '' }, shops: [], foods: {}, recipes: { chili: r }, days: {}, prep: [{ id: 'a', day: '2026-12-22', title: 'Cocina chili', minutes: 40, recipe: 'chili', servings: 4, steps: [] }] });
    layOut();
    act({ id: 'es-cook', at: Date.now(), op: 'done', task: 'prep:a' });
    expect(pantry().find((s) => s.name === 'Chili')?.location).toBe('freezer');
  });
});

describe('a treadmill', async () => {
  const { askBelt, beltFor, wasMade } = await import('../src/belt.ts');
  const { easyRun, intervals } = await import('../src/races.ts');
  type D = ReturnType<typeof easyRun>;
  const zone = 'America/Los_Angeles', noon = (day: string) => Date.parse(`${day}T12:00:00-08:00`);
  const TODAY = '2026-12-22', p = { ...person, units: 'metric' as const };
  const easy = () => easyRun('easy', 'Easy', 5000), hard = () => intervals('metric', 360, { reps: 4, seconds: 180, between: 120 });
  const plan = (d: D, pace = 360, who = p) => beltFor(who, workoutsSince(''), pace, TODAY)(d, null);
  const belt = (d: D, kind: string) => d.steps.find((s) => s.kind === kind)!.belt!;
  /** Runs what is planned, as it is or with something changed on the way. */
  const run = (day: string, d: D, change: (l: { of: string; speed: number; incline: number; seconds: number }) => object = () => ({}), more = {}) => {
    const laps = d.steps.map((s) => ({ ...s.belt!, seconds: s.seconds ?? (s.meters! / s.belt!.speed) * 3.6 })).map((l) => ({ ...l, ...change(l) }));
    putTask({ id: `${day}:run`, day, minute: 700, until: 1300, minutes: 30, kind: 'run', title: 'Run', note: '', detail: d, status: 'todo', doneAt: null, pinned: false });
    act({ id: `r${day}`, at: noon(day), op: 'done', task: `${day}:run`, run: { startedAt: noon(day), endedAt: noon(day) + 1_800_000, meters: 5000, seconds: 1800, points: [], treadmill: true, laps, ...more } as never });
  };
  beforeEach(() => {
    db.exec('DELETE FROM kv; DELETE FROM tasks; DELETE FROM workouts; DELETE FROM applied');
    set('tz', zone); set('profile', p);
    setSystemTime(new Date(noon(TODAY)));
  });
  afterEach(() => { clock(); });

  test('it starts from the easy pace, and is only planned for once they run on one', () => {
    const first = plan(easy());
    expect(belt(first, 'steady')).toEqual({ of: 'easy', speed: 10, incline: 1 });
    expect(first.treadmill).toBeUndefined();
    // Read off the screen of one, so that is how fast they run.
    act({ id: 'a', at: noon('2026-12-20'), op: 'run', run: { startedAt: noon('2026-12-20'), endedAt: noon('2026-12-20') + 1_600_000, meters: 5000, seconds: 1500, points: [], treadmill: true } });
    const next = plan(easy());
    expect(next.treadmill).toBe(true);
    expect(belt(next, 'steady').speed).toBe(12);
  });
  test('easy running goes up after three as planned, unless the heart says it was not easy', () => {
    const go = (more = {}) => { for (const day of ['2026-12-16', '2026-12-18']) run(day, plan(easy())); expect(belt(plan(easy()), 'steady').speed).toBe(10); run('2026-12-20', plan(easy()), undefined, more); return belt(plan(easy()), 'steady').speed; };
    expect(go()).toBe(10.2);
    db.exec('DELETE FROM workouts; DELETE FROM applied; DELETE FROM tasks');
    expect(go({ hr: 185 })).toBe(10);
  });
  test('turned down on the way, it goes on from there', () => {
    run('2026-12-20', plan(easy()), () => ({ speed: 9.4 }));
    expect(workoutsSince('')[0]!.data.made).toBe(false);
    expect(belt(plan(easy()), 'steady').speed).toBe(9.4);
  });
  test('hard runs take turns: faster, then steeper', () => {
    run('2026-12-14', plan(hard()));
    const hills = plan(hard());
    expect(belt(hills, 'hard')).toEqual({ of: 'hill', speed: 10, incline: 4 });
    expect(hills.steps[1]).toMatchObject({ label: 'Hill 1 of 4', seconds: 180 });
    run('2026-12-17', hills);
    const fast = plan(hard());
    // 11.8 was done, so a little more.
    expect(belt(fast, 'hard')).toEqual({ of: 'hard', speed: 12, incline: 1 });
    // Cut short: the same again when its turn comes.
    run('2026-12-20', fast, (l) => (l.of === 'hard' ? { seconds: 90 } : {}));
    run('2026-12-21', plan(hard()));
    expect(belt(plan(hard()), 'hard')).toMatchObject({ of: 'hard', speed: 12 });
  });
  test('one after the other in the same plan', () => {
    run('2026-12-20', plan(hard()));
    const next = beltFor(p, workoutsSince(''), 360, TODAY);
    expect([1, 2, 3, 4].map(() => belt(next(hard(), null), 'hard')).map((b) => [b.of, b.speed, b.incline])).toEqual([['hill', 10, 4], ['hard', 12, 1], ['hill', 10, 4.5], ['hard', 12.2, 1]]);
  });
  test('a deleted run takes its step back', () => {
    run('2026-12-20', plan(easy()), () => ({ speed: 11 }));
    expect(belt(plan(easy()), 'steady').speed).toBe(11);
    act({ id: 'd', at: noon(TODAY), op: 'drop', key: 'r2026-12-20' });
    expect(belt(plan(easy()), 'steady').speed).toBe(10);
  });
  test('weeks off make it slower', () => {
    run('2026-12-01', plan(easy()));
    expect(belt(plan(easy()), 'steady').speed).toBe(9);
  });
  test('told in words, until a run says otherwise', () => {
    apply([{ op: 'belt', on: true, easy: 9, hard: null, hill: 400 } as never]);
    const d = plan(easy());
    expect([d.treadmill, belt(d, 'steady').speed]).toEqual([true, 9]);
    setSystemTime(new Date(noon(TODAY) + 7_200_000));
    run(TODAY, d, () => ({ speed: 9.6 }));
    expect(belt(plan(easy()), 'steady').speed).toBe(9.6);
    setSystemTime(new Date(noon(TODAY) + 9_200_000));
    askBelt({ on: false });
    expect(plan(easy()).treadmill).toBeUndefined();
  });
  test('nonsense from a phone is left out', () => {
    run('2026-12-20', plan(easy()), () => ({ speed: 400 }));
    expect(workoutsSince('')[0]!.data.laps).toBeUndefined();
    expect(wasMade([], plan(easy()))).toBe(false);
    expect(wasMade([], null)).toBe(true);
  });
  test('a run can be changed for the day', () => {
    set('profile', { ...p, liftsPerWeek: 0, runsPerWeek: 7 }); set('program', defaultProgram('kg'));
    act({ id: 'a', at: noon('2026-12-21'), op: 'run', run: { startedAt: noon('2026-12-21'), endedAt: noon('2026-12-21') + 1_600_000, meters: 5000, seconds: 1500, points: [], treadmill: true } });
    const runs = tasksBetween(TODAY, '2026-12-28').filter((t) => t.kind === 'run');
    expect(runs.length).toBeGreaterThan(3);
    for (const t of runs) expect(t.detail).toMatchObject({ treadmill: true });
    const id = runs.find((t) => t.detail.type === 'run' && t.detail.steps.length === 1)!.id;
    const now = () => { const { detail, note } = taskById(id)!.task; if (detail.type !== 'run') throw new Error(); return { ...detail, note }; };
    const tweak = (key?: string, to?: object) => act({ id: crypto.randomUUID(), at: Date.now(), op: 'tweak', task: id, key, tweak: to } as never);
    const was = now();
    tweak('steady', { meters: 3000, speed: 9, incline: 2 });
    layOut();
    expect(now()).toMatchObject({ meters: 3000, planned: was.steps, steps: [{ meters: 3000, belt: { of: 'easy', speed: 9, incline: 2 } }], note: expect.stringMatching(/^3 km · about 20 min/) });
    expect(() => tweak('steady', { speed: 90 })).toThrow();
    tweak();
    expect(now()).toEqual(was);
    // In parts, all of a kind change together, and the whole gets as much longer.
    set('tweaks', { x: { hard: { seconds: 240, speed: 12 } } });
    const d = plan(hard()), more = tweakedRun('x', d);
    expect(more.steps.filter((s) => s.kind === 'hard').map((s) => [s.seconds, s.belt!.speed])).toEqual(Array(4).fill([240, 12]));
    expect(more.steps.filter((s) => s.kind !== 'hard')).toEqual(d.steps.filter((s) => s.kind !== 'hard'));
    expect(more.meters - d.meters).toBeCloseTo((4 * (240 * 12 - 180 * belt(d, 'hard').speed)) / 3.6);
    expect(tweakedRun('y', d)).toBe(d);
  });
});
