import { afterEach, beforeEach, describe, expect, setSystemTime, test } from 'bun:test';
process.env.NODE_ENV = 'test';
process.env.TZ = 'America/Los_Angeles';
/** Always the same moment, so that nothing depends on when the tests are run. */
const clock = () => setSystemTime(new Date('2026-12-22T10:00:00-08:00'));
clock();
const { db, get, healthSince, pantry, putTask, putWeight, putWorkout, set, tasksBetween, weighIns, workoutsSince, taskById } = await import('../src/db.ts');
const { act } = await import('../src/actions.ts');
const { changeCycle, cycleNow, extraOn, hear, isRough, periods, phaseOn, trendDays } = await import('../src/cycle.ts');
const { lifting } = await import('../src/lifts.ts');
const gate = await import('../src/devices.ts');
const { changeProfile } = await import('../src/profile.ts');
const { cleanGoals } = await import('../src/goals.ts');
const { setUp } = await import('../src/setup.ts');
const { state, wipe } = await import('../src/state.ts');
const { targets, weightTrend, adaptedOffset, readiness, bedtime } = await import('../src/body.ts');
const { amount, buy, fraction, shopping, some } = await import('../src/kitchen.ts');
const { dayState, describeRewards, outline, rewards, streak } = await import('../src/rewards.ts');
const { dayShape } = await import('../src/day.ts');
const { now } = await import('../src/now.ts');
const { layOut } = await import('../src/tasks.ts');
const { merge } = await import('../src/plan.ts');
const { period, problems } = await import('../src/planner.ts');
const { settle, tripFor } = await import('../src/receipt.ts');
const { cleanProgram } = await import('../src/program.ts');
const { apply } = await import('../src/say.ts');
const { addDays, moment, range } = await import('../src/time.ts');
const { langOf, words } = await import('../src/words.ts');
const { advance, afterBreak, assume, deloadWeek, defaultProgram, easeBack, nextLift, planTraining, warmups, runDetail } = await import('../src/training.ts');
import type { Food, Plan, Profile } from '../src/types.ts';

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
    expect(adaptedOffset(person, trend)).toBe(-150);
    expect(weightTrend(weights.slice(-2), '2026-12-22')).toBeNull();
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
      ] }],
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
    expect(advance(p, result([5, 5, 5, 5, 5], 185)).lifts.Squat!.weight).toBe(195);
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
    expect(advance(p, result([5, 5, 5, 5, 5], 20)).lifts.Squat!.weight).toBe(30);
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
    expect(advance(p, result([5, 5, 5, 5, 5], 60)).lifts.Squat!.weight).toBe(65);
    // Someone who has the small ones goes by less.
    const small = { ...p, gear: { plates: [20, 10, 5, 2.5, 1.25].map((weight) => ({ weight, pairs: 10 })), dumbbells: null } };
    small.lifts['Bench Press'] = { weight: 40, increment: 2.5, fails: 0 };
    expect(advance(small, { startedAt: 0, endedAt: 0, exercises: [{ name: 'Bench Press', weight: 40, target: 5, reps: [5, 5, 5, 5, 5] }] }).lifts['Bench Press']!.weight).toBe(42.5);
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
  test('does not count on food past its date', () => {
    expect(shopping(plan, needs, [have('yogurt', 900, '2026-12-23'), have('oats', 900)], null, '2026-12-22').now.map((i) => i.food)).toEqual(['yogurt']);
  });
});

describe('plan', () => {
  test('covers up to the next shopping day', () => {
    expect(period(person, '2026-12-23')).toEqual({ start: '2026-12-23', end: '2026-12-27' });
    expect(period(person, '2026-12-26')).toEqual({ start: '2026-12-26', end: '2027-01-03' });
  });
});

/** A plan of one batch lunch and three made on the spot, for `days`. */
function answer(days: string[], shop: string) {
  const i = (f: string, grams: number) => ({ food: f, grams, qty: 1, unit: 'cup' });
  const r = (id: string, batch: boolean, f: string) => ({ id, name: id, minutes: 10, batch, ingredients: [i(f, 600)], steps: ['Cook.'], serve: batch ? 'Heat.' : '', storage: batch ? 'Fridge, four days.' : '' });
  return {
    store: { name: 'Shop', address: '', why: '' }, foods: [food('yogurt', 900, 100, 7), food('rice', 2000, 100, 7)],
    recipes: [r('bowl', false, 'yogurt'), r('box', true, 'rice')],
    days: days.map((date) => ({ date, meals: (['breakfast', 'lunch', 'snack', 'dinner'] as const).map((slot) => ({ slot, recipe: slot === 'lunch' ? 'box' : 'bowl', servings: 1 })) })),
    prep: [{ date: shop, title: 'Cook rice', minutes: 40, recipe: 'box', servings: days.length, steps: [] }],
  };
}

describe('a planned week', () => {
  const { day: today } = now();
  const dates = range(addDays(today, 1), addDays(today, 5));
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
    const want = { kcal: 2400, protein: 160, carbs: 200, fat: 60 };
    const a = answer(dates, today);
    a.days.unshift({ date: today, meals: [{ slot: 'snack', recipe: 'bowl', servings: 0.5 }, { slot: 'dinner', recipe: 'bowl', servings: 1 }] });
    expect(problems(a, dates, () => want, {}, today, ['snack', 'dinner'], new Map([['yogurt', 300]]))).toEqual([]);
    expect(problems(a, dates, () => want, {}, today, ['snack', 'dinner'], new Map([['yogurt', 100]])).join()).toContain('snack needs more yogurt');
    expect(problems(a, dates, () => want, {}, today, ['dinner'], new Map()).join()).toContain('snack is already past');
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
    const want = { kcal: 2400, protein: 160, carbs: 200, fat: 60 };
    expect(problems(answer(dates, today), dates, () => want, {}, today)).toEqual([]);
    const bad = answer(dates, today);
    bad.prep[0]!.servings = 2;
    bad.recipes[0]!.ingredients[0]!.grams = 300;
    bad.days[1]!.meals.pop();
    const wrong = problems(bad, dates, () => want, {}, today).join('\n');
    expect(wrong).toContain('only 2 are cooked');
    expect(wrong).toContain('adds up to');
    expect(wrong).toContain('needs exactly one dinner');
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
      read(line('rice', 1), line('yogurt', 1));
      expect(freezing().map((t) => t.title)).toEqual(['Freeze the rice']);
    });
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

test('every way of training fits the day', () => {
  for (const train of ['morning', 'midday', 'evening'] as const) for (const wake of [300, 390, 480]) for (const work of [person.work, null]) {
    const p = { ...person, train, wake, work };
    const bed = wake + 1440 - 495;
    const s = dayShape(p, '2026-12-22', { lift: true, run: null }, 60, bed);
    expect(s.breakfast).toBeLessThan(s.lunch);
    expect(s.lunch).toBeLessThan(s.snack);
    expect(s.snack).toBeLessThan(s.dinner);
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
  const { awayProblems } = await import('../src/away.ts');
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
  const { personOn } = await import('../src/trips.ts');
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
    set('profile', { ...runner, wake: 540 });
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
      if (week.phase === 'pace') expect(hard!.steps.some((s) => s.cue.includes('8:00 a mile'))).toBe(true);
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

describe('runs', async () => {
  const { fromScreen, runPage, running } = await import('../src/runs.ts');
  const { logRun } = await import('../src/watch.ts');
  const zone = 'America/Los_Angeles';
  const at = (minute: number) => Date.parse('2026-12-22T00:00:00-08:00') + minute * 60_000;
  const screen = { readable: true, distance: 3.1, unit: 'mi' as const, seconds: 1800, speed: null, incline: 1, hr: null, kcal: 320 };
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
    expect(targets({ ...idle, exerciseDays: 6 }, '2026-12-22')).toEqual(targets(person, '2026-12-22'));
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
