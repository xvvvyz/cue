import {
  db, dropTask, dropWorkout, get, once, pantry, putStock, putTask, putWeight, putWorkout, set, setUndo, taskById, tasksBetween, weighIns, workoutById, workoutsSince, type Lot, type Undo, type Workout,
} from './db.ts';
import { AHEAD, programOn } from './day.ts';
import { buy, consume, dished, eatFrom, fillIn, goodLots, goodOf, isChilled, isFrozen, keepsFor, lotsOf, portionKey, putPortions, recipeOfPortion, shopItem, shopList, thaw, usedIn } from './kitchen.ts';
import { fixLift, liftsAfter } from './lifts.ts';
import { dayOf, today } from './now.ts';
import { raceOn } from './races.ts';
import { overlaps, saveRun, taskOf } from './runs.ts';
import { layOut } from './tasks.ts';
import { addDays, isDay } from './time.ts';
import { advance } from './training.ts';
import { moveTweaks, tweak } from './tweaks.ts';
import { Bad, STRENGTH, type Food, type LiftDetail, type LiftResult, type Plan, type Program, type RunResult, type Task, type Tweak } from './types.ts';
import { words } from './words.ts';

export type Action = {
  /** Made by the phone, so sending it twice does it once. */
  id: string;
  /** When it was done, in epoch milliseconds: it may have waited for a connection. */
  at: number;
} & (
  | { op: 'done'; task: string; missing?: string[]; weightKg?: number; lift?: LiftResult; run?: RunResult }
  | { op: 'skip' | 'undo'; task: string }
  /** To another time, and for training also to another day. */
  | { op: 'move'; task: string; minute: number; day?: string | null }
  /** Changes one exercise, hold or kind of part of a run for the day, or without a `key` takes all of that back. */
  | { op: 'tweak'; task: string; key?: string; tweak?: Tweak }
  | { op: 'run'; run: RunResult }
  /** Deletes a run. */
  | { op: 'drop'; key: string }
  /** Corrects the numbers of a lifting workout. */
  | { op: 'fix'; key: string; lift: LiftResult }
  | { op: 'stock'; key: string; amount: number }
);

/** What still needs Claude: things the store did not have, or that wait for a shop that was put off. */
export type Lacking = { missing: string[]; isLate?: boolean };

/** Applies one action. */
export const act = db.transaction((a: Action): Lacking => {
  if (!once(a.id)) return { missing: [] };
  let missing: string[] = [], isLate = false;
  if (a.op === 'run') {
    saveRun(a.id, a.run, null);
  } else if (a.op === 'drop') {
    const from = taskOf(a.key);
    if (from) takeBack(from.task, from.undo);
    else if (workoutById(a.key)?.kind === 'run') dropWorkout(a.key);
  } else if (a.op === 'fix') {
    fixLift(a.key, a.lift.exercises);
  } else if (a.op === 'stock') {
    const s = pantry().find((x) => x.key === a.key);
    if (s) putStock({ ...s, amount: Math.max(0, a.amount) });
  } else {
    const found = taskById(a.task);
    // What was trained counts, also when the day no longer has it, or it was ticked off before the phone had its say.
    if (a.op === 'done' && found?.task.status !== 'todo' && found?.task.status !== 'skipped') late(a, found);
    const last = get('late');
    if (!found && a.op === 'undo' && last?.task === a.task) { untrain(last.undo); set('late', null); }
    if (!found) { layOut(); return { missing }; }
    const { task, undo } = found;
    if (a.op === 'done' && task.status !== 'done') missing = complete(task, a);
    else if (a.op === 'skip' && task.status === 'todo') { skip(task); if (task.kind === 'shop') { missing = lackingTomorrow(); isLate = true; } }
    else if (a.op === 'undo' && task.status !== 'todo') takeBack(task, undo);
    else if (a.op === 'tweak' && task.status === 'todo') tweak(task.id, a.key, a.tweak);
    else if (a.op === 'move' && task.status === 'todo' && a.day && a.day !== task.day) moveTo(task, a.day, a.minute);
    else if (a.op === 'move' && task.status === 'todo') putTask({ ...task, minute: a.minute, until: Math.max(task.until, a.minute + 60), pinned: true });
  }
  layOut();
  return { missing, isLate };
});

/** What the meals before tomorrow's shop need that is not in the kitchen. */
function lackingTomorrow() {
  const plan = get('plan'), day = today(), next = addDays(day, 1);
  if (!plan) return [];
  const use = usedIn(tasksBetween(day, next).filter((t) => t.status === 'todo' && t.detail.type === 'meal' && !t.detail.out && (t.day === day || t.detail.slot !== 'dinner')));
  const lacks = (key: string, n: number) => n > 5 && goodOf(key, next) < n * 0.85;
  return Object.entries(use).flatMap(([key, n]) => {
    const id = recipeOfPortion(key);
    if (id === null) return lacks(key, n) ? [plan.foods[key]?.name ?? key] : [];
    // Neither cooked nor to be cooked without the shop.
    const r = plan.recipes[id];
    return r && goodOf(key, next) < n - 0.1 && r.ingredients.some((i) => lacks(i.food, i.grams * n)) ? [r.name] : [];
  });
}

/** Puts a workout on record, and the weights on that it led to. Without what was planned, the exercises say which one it was. */
function saveLift(id: string, raw: LiftResult, d: LiftDetail | null): Undo {
  const program = get('program'), day = dayOf(raw.startedAt), away = d?.away ?? false;
  const tweaked = new Set(d?.exercises.filter((e) => e.justToday).map((e) => e.name));
  const lift: LiftResult = { ...raw, deload: raw.deload ?? d?.deload ?? false, exercises: raw.exercises.map((e) => (tweaked.has(e.name) ? { ...e, justToday: true } : e)) };
  const name = d?.workout ?? program?.workouts.find((w) => w.exercises.some((e) => lift.exercises.some((x) => x.name === e.name)))?.name ?? words().lift.any;
  if (program && !away) set('program', advance(programOn(program, day), lift));
  // The watch was on for it, and knows less.
  for (const w of workoutsSince(day, 'other', day)) if (w.data.type === STRENGTH) dropWorkout(w.id);
  putWorkout({ id, day, kind: 'lift', name, startedAt: lift.startedAt, endedAt: lift.endedAt, data: { ...lift, away, unit: d?.unit ?? program?.unit ?? 'lb' } });
  return { workout: id, ...(program && !away && { program }) };
}

/** Training that comes in when there is nothing left to tick off. */
function late({ id, task, run, lift }: Extract<Action, { op: 'done' }>, found: ReturnType<typeof taskById>) {
  if (run) {
    saveRun(id, run, null);
    if (!found) set('late', { task, undo: { workout: id } });
  }
  if (!lift || workoutsSince(dayOf(lift.startedAt), 'lift').some((w) => overlaps(w, lift))) return;
  const undo = saveLift(id, lift, found?.task.detail.type === 'lift' ? found.task.detail : null);
  if (found) setUndo(task, { ...found.undo, ...undo }); else set('late', { task, undo });
}

/** Some in the fridge and some in the freezer: how much of what was just cooked is eaten after the fridge no longer keeps it. */
function eatenLater(plan: Plan, recipe: string, lots: Lot[], fresh: { n: number; until: string }, day: string) {
  const left = { ...fresh }, old = lots.map((l) => ({ ...l })), pool = [...old.filter((l) => l.until), left, ...old.filter((l) => !l.until)];
  let short = 0;
  for (const date of Object.keys(plan.days).filter((d) => d >= day).sort()) for (const m of plan.days[date]!) {
    if (m.recipe !== recipe || taskById(`${date}:${m.slot}`)?.task.status === 'done') continue;
    const { had } = eatFrom(pool, dished(m), date);
    if (date > fresh.until) short += dished(m) - had;
  }
  return Math.min(left.n, short);
}

function complete(task: Task, a: Extract<Action, { op: 'done' }>) {
  const undo: Undo = {};
  // It may have waited days for a connection.
  const now = today(), day = a.at && dayOf(a.at) < now ? dayOf(a.at) : now;
  const before = new Map(pantry().map((s) => [s.key, s])), opened = get('opened') ?? {}, thawed = get('thawed') ?? {};
  const plan = get('plan');
  const d = task.detail;
  let done: Pick<Task, 'note' | 'detail'> = task;
  let missing: string[] = [];
  if (d.type === 'meal' || d.type === 'prep') {
    undo.pantry = consume(d.use, day);
    if (d.type === 'prep' && d.makes && plan) {
      const r = plan.recipes[d.makes.recipe];
      const key = portionKey(d.makes.recipe);
      const old = pantry().find((s) => s.key === key);
      const lots = old ? goodLots(lotsOf(old), day) : [];
      const n = d.makes.servings, until = addDays(day, keepsFor(r?.storage));
      const frozen = !isFrozen(r?.storage) ? 0 : !isChilled(r?.storage) ? n : eatenLater(plan, d.makes.recipe, lots, { n, until }, day);
      undo.lots = { [key]: old ? lotsOf(old) : [] };
      putPortions(key, r?.name ?? task.title, [...lots, { n: n - frozen, until }, { n: frozen, until: null }]);
      undo.pantry[key] = -n;
    }
  }
  if (d.type === 'shop' && plan) {
    const items = d.items.filter((i) => !a.missing?.includes(i.food));
    missing = d.items.filter((i) => !items.includes(i)).map((i) => i.name);
    // The list becomes what was bought, as after a receipt.
    done = shopList({ ...d, items });
    undo.detail = d;
    undo.pantry = {};
    for (const item of items) {
      const food = plan.foods[item.food];
      if (!food) continue;
      buy(food, item.packs, day);
      undo.pantry[item.food] = -item.packs * food.packGrams;
    }
  }
  if (d.type === 'simple' && d.thaw) {
    undo.thawed = Object.fromEntries(Object.keys(d.thaw).map((key) => [key, thawed[key] ?? null]));
    undo.pantry = thaw(d.thaw, day);
  }
  // Portions into the freezer, or out of it.
  const moved = d.type === 'simple' ? d.melt ?? d.ice : undefined;
  if (d.type === 'simple' && moved) {
    undo.lots = {};
    for (const s of pantry()) if (moved[s.key]) {
      const lots = lotsOf(s), { had } = eatFrom(d.melt ? lots.filter((l) => !l.until) : lots, moved[s.key]!, day);
      undo.lots[s.key] = lotsOf(s);
      // Cooked food that was frozen keeps three days in the fridge.
      putPortions(s.key, s.name, [...lots, { n: had, until: d.melt ? addDays(day, 3) : null }]);
    }
  }
  if (d.type === 'weigh' && a.weightKg) {
    undo.weight = task.day;
    undo.weighed = { day: weighIns(task.day).find((w) => w.day === task.day)?.kg ?? null, usual: get('profile')?.weightKg ?? null };
    weigh(task.day, a.weightKg);
  }
  if (d.type === 'lift' && a.lift) Object.assign(undo, saveLift(a.id, a.lift, d));
  if (d.type === 'run' && a.run) {
    saveRun(a.id, a.run, task);
    undo.workout = a.id;
  }
  undo.kept = Object.fromEntries(Object.entries(undo.pantry ?? {}).flatMap(([key, n]) => {
    const s = before.get(key);
    return s && n > 0 ? [[key, { expires: s.expires, location: s.location, opened: opened[key], thawed: thawed[key] && { ...thawed[key], grams: Math.min(n, thawed[key].grams) } }]] : [];
  }));
  putTask({ ...task, note: done.note, detail: done.detail, status: 'done', doneAt: a.at });
  setUndo(task.id, undo);
  return missing;
}

export type Bought = { food: Food; packs: number };

/** Puts what a receipt says was bought in the kitchen, and ends the shopping trip it settles, if any. */
export const checkIn = db.transaction((trip: Task | null, bought: Bought[]) => {
  const plan = get('plan');
  bought = bought.map((b) => ({ ...b, food: fillIn(b.food) }));
  // From here on the plan knows the real product: its size, its macros and its price.
  if (plan) set('plan', { ...plan, foods: { ...plan.foods, ...Object.fromEntries(bought.map((b) => [b.food.key, b.food])) } });
  for (const b of bought) buy(b.food, b.packs, today());
  if (trip && trip.status !== 'todo') {
    // It was ticked off as bought in full. The receipt knows better, so that is taken back.
    // This comes after buying, so food already eaten from it stays eaten.
    const found = taskById(trip.id)!;
    takeBack(found.task, found.undo);
    trip = taskById(trip.id)!.task;
  }
  if (trip?.detail.type === 'shop') {
    const items = bought.map(({ food, packs }) => shopItem(food, packs));
    putTask({ ...trip, ...shopList({ ...trip.detail, items }), status: 'done', doneAt: Date.now() });
    setUndo(trip.id, { detail: trip.detail, pantry: Object.fromEntries(bought.map((b) => [b.food.key, -b.packs * b.food.packGrams])) });
  }
  layOut();
});

export const isWeight = (kg: number) => kg > 25 && kg < 350;

export function weigh(day: string, kg: number) {
  if (!isWeight(kg)) return;
  putWeight(day, kg);
  const p = get('profile');
  if (!p) return;
  set('profile', { ...p, weightKg: usualWeight(day) ?? kg });
}

/** The average of recent weigh-ins, so water does not move the targets. */
function usualWeight(day: string) {
  const recent = weighIns(addDays(day, -10)).map((w) => w.kg).slice(-4);
  return recent.length ? recent.reduce((x, y) => x + y, 0) / recent.length : null;
}

/** Moves a shop or a cooking session to another day. The food is still needed. */
function putOff(task: Task, from: string, to: string, isBack: boolean) {
  const plan = get('plan');
  if (!plan) return;
  if (task.kind === 'shop') set('plan', { ...plan, shops: [...new Set([...plan.shops.filter((d) => d !== from), to])].sort() });
  if (task.kind === 'prep') {
    const id = task.id.replace('prep:', '');
    const [old, next] = isBack ? [`${id}+`, id] : [id, `${id}+`];
    const moved = plan.prep.find((x) => x.id === old);
    if (moved) set('plan', { ...plan, prep: [...plan.prep.filter((x) => x.id !== old), { ...moved, id: next, day: to }] });
  }
}

/** Moves training to another day. The program keeps its order, so whatever is next is done first. */
function moveTo(task: Task, day: string, minute: number) {
  const { kind, detail } = task, { move: say } = words();
  if (kind !== 'lift' && kind !== 'run') throw new Bad(say.kind);
  const now = today();
  if (!isDay(day) || day < now || day >= addDays(now, AHEAD)) throw new Bad(say.week);
  if ((detail.type === 'run' && detail.run === 'race') || raceOn(day)) throw new Bad(say.race);
  const until = get('profile')?.restUntil;
  if (until && day <= until) throw new Bad(say.resting);
  const id = `${day}:${kind}`;
  if (taskById(id)?.task.status === 'done' || workoutsSince(day, kind, day).length) throw new Bad(kind === 'lift' ? say.liftDone : say.runDone);
  const asked = Object.fromEntries(Object.entries(get('asked') ?? {}).filter(([d]) => d >= now));
  const [off, on] = detail.type === 'run' ? [{ run: null }, { run: detail.run }] : [{ lift: false }, { lift: true }];
  set('asked', { ...asked, [task.day]: { ...asked[task.day], ...off }, [day]: { ...asked[day], ...on } });
  moveTweaks(task.id, id);
  dropTask(task.id);
  putTask({ ...task, id, day, minute, until: Math.max(task.until, minute + 60), pinned: true });
  setUndo(id, null);
}

function skip(task: Task) {
  putTask({ ...task, status: 'skipped', doneAt: Date.now() });
  // What was made that morning to take along is gone, eaten or not.
  const packed = taskById(`${task.day}:carry`)?.task, isMade = packed?.status === 'done' && packed.detail.type === 'prep' && packed.detail.meals?.includes(task.id);
  setUndo(task.id, isMade && task.detail.type === 'meal' ? { pantry: consume(task.detail.use) } : null);
  putOff(task, task.day, addDays(today(), 1), false);
}

/** Puts the weights back that a workout moved, and whose turn it is. What they changed about the program since stands. */
function unlift(was: Program, { day, data }: Workout) {
  const program = get('program');
  if (!program) return;
  const led = advance(programOn(was, day), data as LiftResult);
  const isSame = Bun.deepEquals(program.workouts, was.workouts);
  const lifts = Object.fromEntries(Object.entries(program.lifts).map(([name, l]) => [name, was.lifts[name] && led.lifts[name]?.weight === l.weight && led.lifts[name].fails === l.fails ? was.lifts[name] : l]));
  set('program', { ...program, lifts, next: isSame && program.next === led.next ? was.next : program.next });
}

function untrain(undo: Undo | null) {
  const workout = undo?.workout ? workoutById(undo.workout) : null;
  if (!workout) return;
  // Workouts since then have moved the weights on, and that stands.
  if (undo?.program && !liftsAfter(workout).length) unlift(undo.program, workout);
  dropWorkout(workout.id);
}

function takeBack(task: Task, undo: Undo | null) {
  if (task.status === 'skipped') putOff(task, addDays(task.day, 1), task.day, true);
  if (undo?.pantry) {
    const stock = new Map(pantry().map((s) => [s.key, s]));
    const plan = get('plan');
    for (const [key, n] of Object.entries(undo.pantry)) {
      const s = stock.get(key), was = undo.kept?.[key];
      const food = plan?.foods[key], recipe = plan?.recipes[recipeOfPortion(key) ?? ''];
      if (s) putStock({ ...s, amount: s.amount + n });
      else if (n > 0 && (food || recipeOfPortion(key))) putStock({ key, name: food?.name ?? recipe?.name ?? task.title, amount: n, location: was?.location ?? food?.location ?? 'fridge', expires: was?.expires ?? null, food: food ?? null });
      if (was?.opened) set('opened', { ...get('opened'), [key]: was.opened });
      if (was?.thawed) set('thawed', { ...get('thawed'), [key]: { ...was.thawed, grams: was.thawed.grams + (get('thawed')?.[key]?.grams ?? 0) } });
    }
  }
  untrain(undo);
  if (undo?.weight) {
    putWeight(undo.weight, undo.weighed?.day ?? null);
    // What the scale itself said that day was passed over. Now it counts.
    for (const { id } of db.query<{ id: string }, []>("SELECT id FROM applied WHERE id LIKE 'weight:%'").all()) if (dayOf(Number(id.slice(7))) === undo.weight) db.query('DELETE FROM applied WHERE id = ?').run(id);
    const p = get('profile');
    if (p) set('profile', { ...p, weightKg: usualWeight(undo.weight) ?? undo.weighed?.usual ?? p.weightKg });
  }
  if (undo?.thawed) set('thawed', Object.fromEntries(Object.entries({ ...get('thawed'), ...undo.thawed }).flatMap(([key, t]) => (t ? [[key, t]] : []))));
  for (const [key, lots] of Object.entries(undo?.lots ?? {})) {
    set('lots', { ...get('lots'), [key]: lots });
    const s = pantry().find((x) => x.key === key);
    // Without those that were eaten since.
    if (s) putPortions(key, s.name, lotsOf(s));
  }
  const detail = undo?.detail ?? task.detail;
  putTask({ ...task, title: undo?.title ?? task.title, ...(detail.type === 'shop' ? shopList(detail) : { detail }), status: 'todo', doneAt: null });
  setUndo(task.id, null);
}
