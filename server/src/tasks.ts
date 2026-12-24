import { db, dropTask, get, healthSince, pantry, putTask, taskById, tasksBetween, weighIns, workoutsSince } from './db.ts';
import { bedtime, readiness, type Readiness } from './body.ts';
import { AHEAD, dayShape, lastLift, nextDeload, trainingWeek } from './day.ts';
import { gramsOf, itemsOf, macrosOf, portionKey, shopList, shopping, some, type Need } from './kitchen.ts';
import { momentOf, now, today as dayNow } from './now.ts';
import { ahead as racesAhead, around, buildRun, raceDetail, raceOn, weekFor } from './races.ts';
import { stretchFor, stretchMinutes } from './stretch.ts';
import { addDays, clock, daysBetween, duration, range, weekday } from './time.ts';
import {
  afterBreak, assume, distance, easeBack, easyPace, liftMinutes, nextLift, runDetail, runMinutes, weeklyKm, type Ease,
} from './training.ts';
import { awayLift, easing, isAway, personOn, tripOn, trips } from './trips.ts';
import { plans, type DayHealth, type LiftDetail, type Plan, type PlannedMeal, type Prep, type Profile, type Race, type Recipe, type RunDetail, type RunType, type ShopItem, type Slot, type Task } from './types.ts';

/** `waits`: a dinner that needs the day's groceries. */
type Draft = Omit<Task, 'status' | 'doneAt' | 'pinned' | 'day'> & { waits?: boolean };

/** What a run is called. */
function runName(d: Pick<RunDetail, 'run' | 'steps'>) {
  if (d.run === 'long') return 'Long run';
  if (d.run === 'race') return 'Race';
  if (d.run === 'easy') return 'Easy run';
  return d.steps[0]?.kind === 'steady' ? 'Run with strides' : d.steps.some((s) => s.label.startsWith('Race pace')) ? 'Race pace run' : 'Intervals';
}

const SLOT_TITLE: Record<Slot, string> = { breakfast: 'Breakfast', lunch: 'Lunch', snack: 'Snack', dinner: 'Dinner' };

function mealDraft(plan: Plan, r: Recipe, meal: PlannedMeal, day: string, minute: number, until: number, note: string): Draft {
  if (r.out) {
    const n = meal.servings;
    const { kcal, protein, carbs, fat } = r.out.macros;
    return {
      id: `${day}:${meal.slot}`, minute, until, minutes: 30, kind: 'meal', title: r.name, note: [SLOT_TITLE[meal.slot], r.out.where].filter(Boolean).join(' · '),
      detail: {
        type: 'meal', slot: meal.slot, out: true, macros: { kcal: Math.round(kcal * n), protein: Math.round(protein * n), carbs: Math.round(carbs * n), fat: Math.round(fat * n) },
        items: r.out.items.map((name) => ({ name, amount: '' })), steps: r.steps, use: {},
      },
    };
  }
  return {
    id: `${day}:${meal.slot}`, minute, until, minutes: r.batch ? 5 : Math.max(2, r.minutes), kind: 'meal', title: r.name, note: note || SLOT_TITLE[meal.slot],
    detail: {
      type: 'meal', slot: meal.slot, macros: macrosOf(plan, r.ingredients, meal.servings),
      items: r.batch ? [{ name: r.name, amount: meal.servings === 1 ? '1 portion' : `${Number(meal.servings.toFixed(2))} portions` }] : itemsOf(plan, r, meal.servings),
      steps: r.batch ? [r.serve].filter(Boolean) : r.steps,
      use: r.batch ? { [portionKey(r.id)]: meal.servings } : gramsOf(r, meal.servings),
    },
  };
}

function shopDraft(plan: Plan, id: string, minute: number, items: ShopItem[], extra: boolean): Draft {
  return {
    id, minute, until: 21 * 60 + 30, minutes: extra ? 15 : 35, kind: 'shop',
    title: extra ? `Pick up ${items.length === 1 ? items[0]!.name.toLowerCase() : `${items.length} things`}` : 'Groceries',
    ...shopList({ store: plan.store.name, address: plan.store.address, why: plan.store.why, items, ...(plan.market && !extra && { market: plan.market }) }),
  };
}

/** The days being laid out, and what has gone into them so far. */
type Days = {
  p: Profile; today: string; minute: number; last: string;
  drafts: Map<string, Draft[]>;
  shapes: Map<string, ReturnType<typeof dayShape>>;
  /** Done or skipped already. */
  settled: (id: string) => boolean;
  /** Its time today was over before there was a plan. */
  missed: (id: string, day: string, at: number) => boolean;
};

/**
 * Lays out today and the days after it, from the plan, the program and what has
 * happened. It can run at any time: what is done or skipped stays, a time the
 * person chose stays, and everything else moves to fit.
 */
export const layOut = db.transaction(() => {
  const p = get('profile');
  if (!p) return;
  const { day: today, minute } = now();
  const last = addDays(today, AHEAD - 1);
  const existing = new Map(tasksBetween(today, last).map((t) => [t.id, t]));
  const days: Days = {
    p, today, minute, last, shapes: new Map(),
    drafts: new Map(range(today, last).map((d) => [d, []])),
    settled: (id) => ['done', 'skipped'].includes(existing.get(id)?.status ?? ''),
    missed: (id, day, at) => !existing.has(id) && day === today && at < minute - 20,
  };
  const health = healthSince(addDays(today, -31));
  const ready = readiness(p, health, today);
  addTraining(days, health, ready);
  addRest(days, health, ready);
  addPacking(days);
  const plan = get('plan');
  if (plan && plans(p, 'food')) { addMeals(days, plan); addShopping(days, plan); addFreezing(days); }

  for (const [day, list] of days.drafts) save(day, list, existing, days);
  // What the plan no longer has.
  const wanted = new Set([...days.drafts.values()].flat().map((d) => d.id));
  for (const t of existing.values()) if (t.status === 'todo' && !wanted.has(t.id)) dropTask(t.id);
});

/** Lifts and runs. How long they take gives each day its shape. */
function addTraining({ p, today, last, drafts, shapes, settled, missed }: Days, health: DayHealth[], ready: Readiness) {
  const program = get('program');
  const workouts = workoutsSince(addDays(today, -60));
  const week = trainingWeek(p, today);
  const lifted = workoutsSince(addDays(today, -120), 'lift');
  const easy = program && nextDeload(program, today);
  const pace = easyPace(workouts.filter((w) => w.day >= addDays(today, -28)));
  const toward = weekFor(p, workouts, today);
  const km = weeklyKm(p, workouts, today);
  // On record counts too, for a plan started over on a day already trained.
  const did = (day: string, kind: 'lift' | 'run') => settled(`${day}:${kind}`) || (day === today && workouts.some((w) => w.day === today && w.kind === kind));

  // A lift not yet done is the program's next; the ones after follow it.
  let ahead = program;
  let lately = lastLift(addDays(today, 1));
  const liftOn = (day: string, tired: string | null): { lift: LiftDetail; why: string } | null => {
    const trip = tripOn(day);
    if (trip && trip.gym !== 'full') {
      const sofar = range(today, day).filter((d) => d < day && d >= trip.leave && week.get(d)?.lift && !settled(`${d}:lift`)).length;
      const index = lifted.filter((w) => w.data.away && w.day >= trip.leave).length + sofar;
      return { lift: awayLift(trip.gym, index, program?.unit ?? (p.units === 'imperial' ? 'lb' : 'kg')), why: '' };
    }
    if (!ahead?.workouts.length) return null;
    const share = afterBreak(lately, day);
    const { left } = around(day);
    const tapers = left !== null && left <= 7;
    const ease: Ease = tapers || (easy && day >= easy.from && day <= easy.to) ? 'deload' : tired ? 'tired' : null;
    ahead = easeBack(ahead, share);
    const lift = nextLift(ahead, ease);
    ahead = assume(ahead, lift);
    lately = day;
    const why = tapers ? 'Race week, lighter on purpose' : ease === 'deload' ? 'Deload week, lighter on purpose' : ease ? `${tired}, so 10% lighter` : share < 1 ? `Back after a break, so ${Math.round((1 - share) * 100)}% lighter` : '';
    return { lift, why };
  };
  const runOn = (day: string, run: RunType, race: Race | null): RunDetail => {
    if (race) return raceDetail(race, p.units);
    const on = toward(day);
    if (on) return buildRun(run, p, on, pace);
    const { since, easy: after } = around(day);
    return runDetail(run, p, since !== null && since <= after ? km * 0.5 : km, pace);
  };

  for (const day of range(today, last)) {
    const session = week.get(day)!;
    const tired = day === today && ready?.level === 'low' ? ready.why : null;
    const before = { ahead, lately };
    const lifting = session.lift && !did(day, 'lift') ? liftOn(day, tired) : null;
    const eased = !!tired && session.run === 'quality';
    const run = eased ? 'easy' : session.run;
    const race = run === 'race' ? raceOn(day) : null;
    const detail = run && !did(day, 'run') ? runOn(day, run, race) : null;
    const liftTime = lifting ? liftMinutes(lifting.lift) : 0;
    const runTime = detail ? runMinutes(detail, pace) : 0;
    // Tonight is set by when tomorrow starts.
    const next = personOn(p, addDays(day, 1));
    const bed = day === today ? bedtime(next, health, today) : bedtime(next);
    const shape = dayShape(personOn(p, day), day, session, liftTime + runTime, bed, race?.start);
    shapes.set(day, shape);
    if (shape.train === null) continue;
    // Nobody will have done it, so it is still the next one.
    if (lifting && missed(`${day}:lift`, day, shape.train)) ({ ahead, lately } = before);
    if (lifting) {
      const { lift, why } = lifting;
      drafts.get(day)!.push({
        id: `${day}:lift`, minute: shape.train, until: bed - 60, minutes: liftTime, kind: 'lift', title: lift.workout,
        note: [why, `${why ? 'about' : 'About'} ${duration(liftTime)}`].filter(Boolean).join(' · '), detail: lift,
      });
    }
    if (detail) {
      // The long run is the one that says how far off the race is.
      const goal = run === 'long' ? racesAhead(day)[0] : undefined;
      const weeks = goal ? Math.round(daysBetween(day, goal.day) / 7) : 0;
      const togo = weeks ? ` · ${weeks} ${weeks === 1 ? 'week' : 'weeks'} to go` : '';
      drafts.get(day)!.push({
        id: `${day}:run`, minute: shape.train + liftTime, until: bed - 60, minutes: runTime, kind: 'run', title: race?.name ?? runName(detail),
        note: eased ? `Moved from a hard run. ${tired}, so keep it easy.` : `${distance(detail.meters, p.units, race ? 2 : 1)} · ${race ? `starts at ${clock(race.start)}` : `about ${duration(runTime)}`}${togo}`, detail,
      });
    }
  }
}

/** Getting up, the scale, stretching and going to bed. */
function addRest({ p, today, last, drafts, shapes }: Days, health: DayHealth[], ready: Readiness) {
  const week = trainingWeek(p, today);
  const weights = weighIns(addDays(today, -5));
  const slept = health.find((h) => h.day === today)?.sleepMinutes;
  for (const day of range(today, last)) {
    const { bed, wake } = shapes.get(day)!;
    const stretch = stretchFor(week.get(day));
    const shift = easing(day);
    if (plans(p, 'sleep')) drafts.get(day)!.push({
      id: `${day}:stretch`, minute: bed - 65, until: bed, minutes: stretchMinutes(stretch), kind: 'stretch', title: 'Stretch',
      note: `About ${stretchMinutes(stretch)} min`, detail: stretch,
    }, {
      id: `${day}:sleep`, minute: bed - 40, until: 1440 + 240, minutes: 40, kind: 'sleep', title: 'Wind down', note: `Lights out at ${clock(bed)}`,
      detail: { type: 'simple', steps: ['Screens away, lights low', `Bedroom cool, around ${p.units === 'imperial' ? '65°F' : '18°C'}`, 'Phone on its charger, out of reach'] },
    }, {
      id: `${day}:wake`, minute: wake, until: wake + 240, minutes: 10, kind: 'wake', title: 'Get up',
      note: day === today && slept ? `You slept ${duration(slept)}. ${ready?.line ?? ''}`.trim() : shift > 0 ? 'Your body clock is behind. Daylight now helps most.' : shift < 0 ? 'You’ll wake early for a few days. Get evening light.' : 'Water, then daylight',
      detail: { type: 'simple', steps: ['A big glass of water.', 'Ten minutes outside, or by the brightest window. It sets tonight’s sleep.'] },
    });
    const weighed = weights.some((w) => w.day > addDays(day, -5) && w.day <= day);
    // The scale is there to put the calories right.
    if (plans(p, 'food') && weekday(day) === 1 && !weighed && !tripOn(day)) {
      drafts.get(day)!.push({ id: `${day}:weigh`, minute: wake + 5, until: 12 * 60, minutes: 1, kind: 'weigh', title: 'Step on the scale', note: 'Before breakfast', detail: { type: 'weigh', last: p.weightKg } });
    }
  }
}

/** The evening before a trip. */
function addPacking({ p, today, last, drafts, shapes }: Days) {
  for (const trip of trips()) {
    const eve = addDays(trip.leave, -1);
    if (eve < today || eve > last) continue;
    const { bed } = shapes.get(eve)!;
    const spoils = pantry().filter((s) => s.location !== 'freezer' && s.location !== 'pantry' && s.expires && s.expires <= trip.back).map((s) => s.name.toLowerCase());
    drafts.get(eve)!.push({
      id: `${eve}:pack`, minute: bed - 135, until: bed, minutes: 20, kind: 'pack', title: 'Pack', note: trip.place,
      detail: {
        type: 'simple', steps: [
          p.runsPerWeek ? 'Running shoes and training clothes' : p.liftsPerWeek ? 'Training clothes' : 'Clothes and chargers',
          ...(plans(p, 'food') ? ['Something with protein for the journey'] : []),
          ...(spoils.length ? [`Freeze or finish what won’t keep: ${spoils.slice(0, 6).join(', ')}`] : []),
        ],
      },
    });
  }
}

/** What the plan has for a day, less what being away rules out. */
const mealsOn = (plan: Plan, day: string) => (plan.days[day] ?? []).flatMap((meal) => {
  const recipe = plan.recipes[meal.recipe];
  return recipe && !!recipe.out === !!tripOn(day) ? [{ meal, recipe }] : [];
});
const prepOn = (plan: Plan, day: string) => (isAway(day) ? [] : plan.prep.filter((x) => x.day === day));
const recipeOf = (plan: Plan, prep: Prep) => (prep.recipe ? plan.recipes[prep.recipe] : undefined);

function addMeals({ today, last, drafts, shapes, settled }: Days, plan: Plan) {
  const have = new Set(pantry().map((s) => s.key));
  for (const day of range(today, last)) {
    const shape = shapes.get(day)!;
    const out = drafts.get(day)!;
    for (const { meal, recipe } of mealsOn(plan, day)) {
      const at = shape[meal.slot];
      const next = { breakfast: shape.lunch, lunch: shape.snack, snack: shape.dinner, dinner: shape.bed }[meal.slot];
      const note = meal.slot === 'lunch' && shape.bed - 600 > at ? `Lunch · Last coffee by ${clock(shape.bed - 540)}` : '';
      // A dinner made of today's groceries waits for them.
      const waits = meal.slot === 'dinner' && plan.shops.includes(day) && !settled(`${day}:shop`) && recipe.ingredients.some((i) => !have.has(i.food));
      out.push({ ...mealDraft(plan, recipe, meal, day, at, Math.max(next, at + 60), note), waits });
    }
    let cook = shape.cook;
    for (const prep of prepOn(plan, day)) {
      const r = recipeOf(plan, prep);
      out.push({
        id: `prep:${prep.id}`, minute: cook, until: 21 * 60 + 30, minutes: prep.minutes, kind: 'prep', title: prep.title,
        note: r ? `Makes ${Math.round(prep.servings)} portions` : duration(prep.minutes),
        detail: {
          type: 'prep', items: r ? itemsOf(plan, r, prep.servings) : [], steps: r ? r.steps : prep.steps,
          use: r ? gramsOf(r, prep.servings) : {}, makes: r ? { recipe: r.id, servings: prep.servings } : null, storage: r?.storage ?? '',
        },
      });
      cook += prep.minutes;
    }
  }
}

/** The groceries, on the next shopping day, and sooner for what runs out before it. */
function addShopping({ today, minute, last, drafts, shapes, settled }: Days, plan: Plan) {
  const needs: Need[] = [];
  // To the end of the plan, which can be past the days laid out.
  for (const day of range(today, plan.end)) {
    for (const { meal, recipe } of mealsOn(plan, day)) if (!recipe.batch && !settled(`${day}:${meal.slot}`)) needs.push({ day, use: gramsOf(recipe, meal.servings) });
    for (const prep of prepOn(plan, day)) {
      const r = recipeOf(plan, prep);
      if (r && !settled(`prep:${prep.id}`)) needs.push({ day, use: gramsOf(r, prep.servings) });
    }
  }
  const canShop = (d: string) => !isAway(d) && !settled(`${d}:shop`) && !(d === today && minute > 20 * 60 + 30);
  const nextShop = plan.shops.find((d) => d >= today && canShop(d)) ?? null;
  const list = shopping(plan, needs, pantry(), nextShop, today);
  const put = (day: string, items: ShopItem[], isExtra: boolean) => {
    if (day <= last) drafts.get(day)!.push(shopDraft(plan, `${day}:shop`, shapes.get(day)!.shop, items, isExtra));
  };

  let soon = list.nowBy && list.nowBy > today ? list.nowBy : today;
  while (!canShop(soon) && soon <= last) soon = addDays(soon, 1);
  if (list.now.length && soon === nextShop) {
    // One trip for both.
    const items = [...list.next];
    for (const i of list.now) {
      const same = items.find((x) => x.food === i.food);
      if (same) same.packs = Math.max(same.packs, i.packs); else items.push(i);
    }
    put(nextShop, items, false);
    return;
  }
  if (nextShop && list.next.length) put(nextShop, list.next, false);
  if (list.now.length) put(soon, list.now, list.now.length <= 5);
}

/** From paying to standing in the kitchen. */
const HOME_AFTER = 45;

/** Fresh food for later in the week goes in the freezer, once they are home with it. */
function addFreezing({ today, minute, drafts, shapes }: Days) {
  // A list can be ticked off on the day before or after the one it was for.
  for (const shop of tasksBetween(addDays(today, -1), addDays(today, 1))) {
    if (shop.detail.type !== 'shop' || shop.status !== 'done' || !shop.doneAt) continue;
    const home = momentOf(shop.doneAt + HOME_AFTER * 60_000);
    if (home.day !== today) continue;
    const bought = new Set(shop.detail.items.map((i) => i.food));
    const names = pantry().filter((s) => bought.has(s.key) && s.location === 'freezer' && s.food && !/frozen/i.test(s.food.section)).map((s) => s.name);
    if (!names.length) continue;
    const id = `freeze:${shop.id}`;
    // It keeps its time. Heard of late, from a phone that had no connection, it is still to come.
    const at = taskById(id)?.task.minute ?? Math.max(home.minute, minute + 5);
    drafts.get(today)!.push({
      id, minute: at, until: shapes.get(today)!.bed, minutes: 5, kind: 'freeze',
      title: names.length > 2 ? `Freeze ${names.length} things` : `Freeze the ${some(names)}`,
      note: names.length > 2 ? some(names, names.length) : 'For later in the week',
      detail: { type: 'simple', steps: [] },
    });
  }
}

/** What goes where there is room for it. The rest have their times. */
const MOVES = new Set(['shop', 'prep']);

function save(day: string, drafts: Draft[], existing: Map<string, Task>, { minute: clockNow, missed }: Days) {
  const open = drafts.filter((d) => {
    const old = existing.get(d.id);
    return !old || old.status === 'todo';
  });
  const taken = open.filter((d) => d.kind === 'lift' || d.kind === 'run' || (d.kind === 'meal' && !d.waits)).map((d) => [d.minute, d.minute + Math.max(d.minutes, 15)] as [number, number]);
  const rank = (d: Draft) => (d.kind === 'shop' ? 0 : d.waits ? 1 : 2);
  let bought = 0;
  for (const d of open.filter((x) => x.waits || MOVES.has(x.kind)).sort((a, b) => rank(a) - rank(b) || a.minute - b.minute)) {
    if (d.waits) d.minute = Math.max(d.minute, bought);
    for (let moved = true, guard = 0; moved && guard < 20; guard++) {
      moved = false;
      for (const [s, e] of taken) if (d.minute < e && d.minute + d.minutes > s) { d.minute = e; moved = true; }
    }
    taken.push([d.minute, d.minute + d.minutes]);
    if (d.kind === 'shop') bought = d.minute + d.minutes + 10;
  }
  for (const d of open) {
    const old = existing.get(d.id);
    // The part of today that had passed before it was planned is left out, except a trip to the shop.
    if (missed(d.id, day, d.minute)) {
      if (d.kind === 'shop' || (d.kind === 'prep' && d.until > clockNow)) d.minute = Math.min(clockNow + 15, d.until - 30);
      else if (d.kind !== 'sleep') continue;
    }
    const minute = old?.pinned ? old.minute : Math.round(d.minute / 5) * 5;
    putTask({ ...d, day, minute, until: Math.max(d.until, minute + 60), status: 'todo', doneAt: null, pinned: old?.pinned ?? false });
  }
}

/** Moves what a past day left undone that still has to happen: cooking for meals to come. */
export function carryOver() {
  const plan = get('plan');
  if (!plan) return null;
  const today = dayNow();
  const late = plan.prep.filter((x) => x.day < today && (taskById(`prep:${x.id}`)?.task.status ?? 'todo') === 'todo');
  const useful = late.filter((x) => !x.recipe || range(today, plan.end).some((d) => plan.days[d]?.some((m) => m.recipe === x.recipe)));
  if (!late.length) return null;
  for (const x of late) dropTask(`prep:${x.id}`);
  return { ...plan, prep: [...plan.prep.filter((x) => !late.includes(x)), ...useful.map((x) => ({ ...x, day: today }))] };
}
