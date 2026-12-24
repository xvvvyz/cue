import {
  db, dropTask, dropWorkout, get, pantry, putStock, putTask, putWeight, putWorkout, set, setUndo, taskById, weighIns, workoutById, workoutsSince, type Undo,
} from './db.ts';
import { AHEAD, programOn } from './day.ts';
import { buy, consume, goodOf, portionKey, recipeOfPortion, shopItem, shopList } from './kitchen.ts';
import { fixLift, liftsAfter } from './lifts.ts';
import { dayOf, today } from './now.ts';
import { raceOn } from './races.ts';
import { saveRun, taskOf } from './runs.ts';
import { layOut } from './tasks.ts';
import { addDays, isDay } from './time.ts';
import { advance } from './training.ts';
import { Bad, STRENGTH, type Food, type LiftResult, type RunResult, type Task } from './types.ts';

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
  | { op: 'run'; run: RunResult }
  /** Deletes a run. */
  | { op: 'drop'; key: string }
  /** Corrects the numbers of a lifting workout. */
  | { op: 'fix'; key: string; lift: LiftResult }
  | { op: 'stock'; key: string; amount: number }
);

/** Applies one action. Returns what still needs Claude: things the store did not have. */
export const act = db.transaction((a: Action): { missing: string[] } => {
  if (db.query('SELECT 1 FROM applied WHERE id = ?').get(a.id)) return { missing: [] };
  db.query('INSERT INTO applied VALUES (?, ?)').run(a.id, Date.now());
  let missing: string[] = [];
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
    if (!found) return { missing };
    const { task, undo } = found;
    if (a.op === 'done' && task.status !== 'done') missing = complete(task, a);
    // The watch ticked it off before the phone had its say.
    else if (a.op === 'done' && a.run) saveRun(a.id, a.run, null);
    else if (a.op === 'skip' && task.status === 'todo') skip(task);
    else if (a.op === 'undo' && task.status !== 'todo') takeBack(task, undo);
    else if (a.op === 'move' && task.status === 'todo' && a.day && a.day !== task.day) moveTo(task, a.day, a.minute);
    else if (a.op === 'move' && task.status === 'todo') putTask({ ...task, minute: a.minute, until: Math.max(task.until, a.minute + 60), pinned: true });
  }
  layOut();
  return { missing };
});

function complete(task: Task, a: Extract<Action, { op: 'done' }>) {
  const undo: Undo = {};
  const plan = get('plan');
  const d = task.detail;
  let done: Pick<Task, 'note' | 'detail'> = task;
  let missing: string[] = [];
  if (d.type === 'meal' || d.type === 'prep') {
    undo.pantry = consume(d.use);
    if (d.type === 'prep' && d.makes && plan) {
      const r = plan.recipes[d.makes.recipe];
      const key = portionKey(d.makes.recipe);
      const had = goodOf(key, today());
      const frozen = /freez/i.test(r?.storage ?? '') && !/fridge/i.test(r?.storage ?? '');
      putStock({ key, name: r?.name ?? task.title, amount: had + d.makes.servings, location: frozen ? 'freezer' : 'fridge', expires: addDays(today(), frozen ? 60 : 4), food: null });
      undo.pantry[key] = -d.makes.servings;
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
      buy(food, item.packs, today());
      undo.pantry[item.food] = -item.packs * food.packGrams;
    }
  }
  if (d.type === 'weigh' && a.weightKg) {
    weigh(task.day, a.weightKg);
    undo.weight = task.day;
  }
  if (d.type === 'lift' && a.lift) {
    const program = get('program');
    const day = dayOf(a.lift.startedAt);
    const lift = { ...a.lift, deload: a.lift.deload ?? d.deload ?? false };
    if (program && !d.away) {
      undo.program = program;
      set('program', advance(programOn(program, day), lift));
    }
    undo.workout = a.id;
    // The watch was on for it, and knows less.
    for (const w of workoutsSince(day, 'other', day)) if (w.data.type === STRENGTH) dropWorkout(w.id);
    putWorkout({
      id: a.id, day, kind: 'lift', name: d.workout, startedAt: lift.startedAt, endedAt: lift.endedAt,
      data: { ...lift, away: d.away ?? false, unit: d.unit },
    });
  }
  if (d.type === 'run' && a.run) {
    saveRun(a.id, a.run, task);
    undo.workout = a.id;
  }
  putTask({ ...task, note: done.note, detail: done.detail, status: 'done', doneAt: a.at });
  setUndo(task.id, undo);
  return missing;
}

export type Bought = { food: Food; packs: number };

/** Puts what a receipt says was bought in the kitchen, and ends the shopping trip it settles, if any. */
export const checkIn = db.transaction((trip: Task | null, bought: Bought[]) => {
  const plan = get('plan');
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
  // The average of recent weigh-ins, so water does not move the targets.
  const recent = weighIns(addDays(day, -10)).map((w) => w.kg).slice(-4);
  set('profile', { ...p, weightKg: recent.reduce((x, y) => x + y, 0) / recent.length });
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
  const { kind, detail } = task;
  if (kind !== 'lift' && kind !== 'run') throw new Bad('Only workouts and runs can move to another day.');
  const now = today();
  if (!isDay(day) || day < now || day >= addDays(now, AHEAD)) throw new Bad('Training can only move to a day in the coming week.');
  if ((detail.type === 'run' && detail.run === 'race') || raceOn(day)) throw new Bad('A race keeps its day, and has it to itself.');
  const until = get('profile')?.restUntil;
  if (until && day <= until) throw new Bad('You’re resting that day. Tell me when you’re better, and I’ll move it.');
  const id = `${day}:${kind}`;
  if (taskById(id)?.task.status === 'done' || workoutsSince(day, kind, day).length) throw new Bad(`You already have a ${kind === 'lift' ? 'workout' : 'run'} done that day.`);
  const asked = Object.fromEntries(Object.entries(get('asked') ?? {}).filter(([d]) => d >= now));
  const [off, on] = detail.type === 'run' ? [{ run: null }, { run: detail.run }] : [{ lift: false }, { lift: true }];
  set('asked', { ...asked, [task.day]: { ...asked[task.day], ...off }, [day]: { ...asked[day], ...on } });
  dropTask(task.id);
  putTask({ ...task, id, day, minute, until: Math.max(task.until, minute + 60), pinned: true });
  setUndo(id, null);
}

function skip(task: Task) {
  putTask({ ...task, status: 'skipped', doneAt: Date.now() });
  setUndo(task.id, null);
  putOff(task, task.day, addDays(today(), 1), false);
}

function takeBack(task: Task, undo: Undo | null) {
  if (task.status === 'skipped') putOff(task, addDays(task.day, 1), task.day, true);
  if (undo?.pantry) {
    const stock = new Map(pantry().map((s) => [s.key, s]));
    const plan = get('plan');
    for (const [key, n] of Object.entries(undo.pantry)) {
      const s = stock.get(key);
      const food = plan?.foods[key];
      if (s) putStock({ ...s, amount: s.amount + n });
      else if (n > 0 && food) putStock({ key, name: food.name, amount: n, location: food.location, expires: null, food });
      else if (n > 0 && recipeOfPortion(key)) putStock({ key, name: plan?.recipes[recipeOfPortion(key)!]?.name ?? task.title, amount: n, location: 'fridge', expires: null, food: null });
    }
  }
  const workout = undo?.workout ? workoutById(undo.workout) : null;
  // Workouts since then have moved the weights on, and that stands.
  if (undo?.program && !(workout && liftsAfter(workout).length)) set('program', undo.program);
  if (workout) dropWorkout(workout.id);
  if (undo?.weight) putWeight(undo.weight, null);
  const detail = undo?.detail ?? task.detail;
  putTask({ ...task, title: undo?.title ?? task.title, ...(detail.type === 'shop' ? shopList(detail) : { detail }), status: 'todo', doneAt: null });
  setUndo(task.id, null);
}
