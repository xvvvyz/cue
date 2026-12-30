import { db, dropTask, get, healthSince, pantry, putTask, taskById, tasksBetween, weighIns, workoutsSince, type Lot, type Stock } from './db.ts';
import { age, bedtime, keepsSabbath, readiness, SHARE, targetsOn, type Readiness } from './body.ts';
import { AHEAD, dayShape, LONG, isAtWork, lastLift, nextDeload, trainingWeek } from './day.ts';
import { addMacros, amount, capThawed, dished, eatFrom, feeds, gramsOf, isChilled, isFish, isFrozen, isNeverFrozen, isRaw, isSoldFrozen, itemsOf, keepsFor, listed, lotsOf, macrosOf, mass, portionKey, portionsOf, recipeOfPortion, shopList, shopping, some, usedBy, usedIn, type Need } from './kitchen.ts';
import { momentOf, now, today as dayNow } from './now.ts';
import { beltFor, beltSeconds } from './belt.ts';
import { SLOTS } from './plan.ts';
import { clamp } from './numbers.ts';
import { ahead as racesAhead, around, buildRun, raceDetail, raceOn, weekFor } from './races.ts';
import { stretchFor, stretchMinutes } from './stretch.ts';
import { addDays, clock, closesEarly, daysBetween, duration, isHoliday, range, weekday } from './time.ts';
import {
  afterBreak, assume, defaultProgram, distance, easeBack, easyPace, firstRun, firstRuns, liftMinutes, nextLift, runDetail, runMinutes, walk, walksFirst, weeklyKm, type Ease,
} from './training.ts';
import { tweakedLift, tweakedRun, tweakedStretch } from './tweaks.ts';
import { awayLift, easing, homeAt, isAway, isHomeLate, personOn, shiftEnd, tripOn, trips } from './trips.ts';
import { plans, type DayHealth, type LiftDetail, type Macros, type Plan, type PlannedMeal, type Prep, type Profile, type Race, type Recipe, type RunDetail, type RunType, type ShopItem, type Task } from './types.ts';
import { words } from './words.ts';

/** `waits`: what comes after the day's groceries, or after what is cooked ahead that day. */
type Draft = Omit<Task, 'status' | 'doneAt' | 'pinned' | 'day'> & { waits?: 'shop' | 'cook' | null };

/** What a run is called. */
function runName(d: Pick<RunDetail, 'run' | 'steps'>) {
  const { run, step } = words();
  if (d.steps[1]?.label === step.brisk) return run.walk;
  if (d.steps[0]?.label === step.walk) return run.first;
  if (d.run !== 'quality') return run[d.run];
  if (d.steps.some((s) => s.belt?.of === 'hill')) return run.hills;
  return d.steps[0]?.kind === 'steady' ? run.strides : d.steps.some((s) => s.label.startsWith(step.racePace)) ? run.atRacePace : run.intervals;
}

function mealDraft(plan: Plan, r: Recipe, meal: PlannedMeal, day: string, minute: number, until: number, note: string): Draft {
  const { meals } = words();
  if (r.out) {
    const n = meal.servings;
    const { kcal, protein, carbs, fat } = r.out.macros;
    return {
      id: `${day}:${meal.slot}`, minute, until, minutes: 30, kind: 'meal', title: r.name, note: [meals[meal.slot], r.out.where].filter(Boolean).join(' · '),
      detail: {
        type: 'meal', slot: meal.slot, out: true, macros: { kcal: Math.round(kcal * n), protein: Math.round(protein * n), carbs: Math.round(carbs * n), fat: Math.round(fat * n) },
        items: r.out.items.map((name) => ({ name, amount: '' })), steps: Object.keys(usedBy(r, n)).some((key) => recipeOfPortion(key) !== null || ['fridge', 'freezer'].includes(plan.foods[key]?.location ?? '')) ? [...r.steps, words().carry.ice] : r.steps, use: usedBy(r, n),
      },
    };
  }
  return {
    id: `${day}:${meal.slot}`, minute, until, minutes: r.batch ? 5 : Math.max(2, r.minutes), kind: 'meal', title: r.name, note: [meals[meal.slot], !r.batch && !!meal.others && words().makes(Number(dished(meal).toFixed(1))), note].filter(Boolean).join(' · '),
    detail: {
      type: 'meal', slot: meal.slot, macros: macrosOf(plan, r.ingredients, meal.servings),
      items: dishItems(plan, r, meal),
      steps: r.batch ? [r.serve].filter(Boolean) : r.steps,
      use: usedBy(r, dished(meal)),
    },
  };
}

/** Minutes to the store that a shop has room for. */
const NEAR = 10;

function shopDraft(plan: Plan, id: string, minute: number, items: ShopItem[], extra: boolean, toStore = NEAR): Draft {
  const { shop } = words();
  return {
    id, minute, until: 21 * 60 + 30, kind: 'shop',
    minutes: (extra ? 15 : Math.min(60, Math.max(35, Math.round((20 + items.length * 0.8) / 5) * 5))) + 2 * Math.max(0, toStore - NEAR),
    title: extra ? shop.pickUp(items.length === 1 ? items[0]!.name.toLowerCase() : shop.things(items.length)) : shop.title,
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
  /** How long something took that is done, or 0. */
  took: (id: string) => number;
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
  capThawed();
  const { day: today, minute } = now();
  const last = addDays(today, AHEAD - 1);
  const existing = new Map(tasksBetween(today, last).map((t) => [t.id, t]));
  const days: Days = {
    p, today, minute, last, shapes: new Map(),
    drafts: new Map(range(today, last).map((d) => [d, []])),
    settled: (id) => ['done', 'skipped'].includes(existing.get(id)?.status ?? ''),
    took: (id) => { const t = existing.get(id); return t?.status === 'done' ? t.minutes : 0; },
    missed: (id, day, at) => !existing.has(id) && day === today && at < minute - 20,
  };
  const health = healthSince(addDays(today, -31));
  const ready = readiness(p, health, today);
  addTraining(days, health, ready);
  addRest(days, health, ready);
  addPacking(days);
  const plan = get('plan');
  if (plan && plans(p, 'food')) { addMeals(days, plan); addShopping(days, plan); addFreezing(days, plan); addThawing(days, plan); addUsingUp(days, plan); addLeftovers(days, plan); addKeeping(days, plan); }

  for (const [day, list] of days.drafts) save(day, list, existing, days);
  // What the plan no longer has.
  const wanted = new Set([...days.drafts.values()].flat().map((d) => d.id));
  for (const t of existing.values()) if (t.status === 'todo' && !wanted.has(t.id)) dropTask(t.id);
});

/** Lifts and runs. How long they take gives each day its shape. */
function addTraining({ p, today, last, drafts, shapes, settled, took, missed }: Days, health: DayHealth[], ready: Readiness) {
  const { lift: say, run: sayRun } = words();
  const program = get('program');
  const workouts = workoutsSince(addDays(today, -90));
  const week = trainingWeek(p, today);
  const lifted = workoutsSince(addDays(today, -120), 'lift');
  const easy = program && nextDeload(program, today);
  const pace = easyPace(workouts.filter((w) => w.day >= addDays(today, -28)), p, racesAhead(today));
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
      const bars = program ?? defaultProgram(p.units === 'imperial' ? 'lb' : 'kg');
      return { lift: tweakedLift(`${day}:lift`, awayLift(trip.gym, index, bars.unit), bars), why: '' };
    }
    if (!ahead?.workouts.length) return null;
    const share = afterBreak(lately, day);
    const { left } = around(day);
    const tapers = left !== null && left <= 7;
    const ease: Ease = tapers || (easy && day >= easy.from && day <= easy.to) ? 'deload' : tired ? 'tired' : null;
    ahead = easeBack(ahead, share);
    const lift = tweakedLift(`${day}:lift`, nextLift(ahead, ease), ahead);
    ahead = assume(ahead, lift);
    lately = day;
    const why = tapers ? say.raceWeek : ease === 'deload' ? say.deload : ease ? say.tired(tired!) : share < 1 ? say.back(Math.round((1 - share) * 100)) : '';
    return { lift, why };
  };
  let begun = firstRuns(p, workouts);
  const onBelt = beltFor(p, workouts, pace, today, begun !== null);
  /** Told at the start to whoever has to take it easy. */
  const careful = (d: RunDetail): RunDetail => (p.limits?.gentle ? { ...d, steps: d.steps.map((s, i) => (i ? s : { ...s, cue: sayRun.careful })) } : d);
  const runOn = (day: string, run: RunType, race: Race | null): RunDetail => {
    if (race) return raceDetail(race, p.units);
    if (begun !== null) {
      const walks = walksFirst(p), done = begun++;
      return done < walks ? walk(done, p.units) : careful(firstRun(done - walks, p.units));
    }
    const on = toward(day);
    if (on) return buildRun(run, p, on, pace);
    const { since, easy: after } = around(day);
    return careful(runDetail(run, p, since !== null && since <= after ? km * 0.5 : km, pace));
  };

  for (const day of range(today, last)) {
    const session = week.get(day)!;
    const tired = day === today && ready?.level === 'low' ? ready.why : null;
    const before = { ahead, lately };
    const lifting = session.lift && !did(day, 'lift') ? liftOn(day, tired) : null;
    const eased = !!tired && session.run === 'quality';
    const run = eased ? 'easy' : session.run;
    const race = run === 'race' ? raceOn(day) : null;
    const detail = run && !did(day, 'run') ? tweakedRun(`${day}:run`, onBelt(runOn(day, run, race), toward(day)?.race ?? null)) : null;
    // The day keeps its shape once they have trained.
    const liftTime = lifting ? liftMinutes(lifting.lift) : took(`${day}:lift`);
    const runTime = detail ? runMinutes(detail, pace, detail.treadmill ? beltSeconds(detail) : undefined) : took(`${day}:run`);
    // Tonight is set by when tomorrow starts.
    const next = personOn(p, addDays(day, 1));
    const bed = day === today ? bedtime(next, health, today) : bedtime(next);
    const shape = dayShape(personOn(p, day), day, session, liftTime + runTime, bed, race?.start);
    shapes.set(day, shape);
    if (shape.train === null) continue;
    // Nobody will have done it, so it is still the next one.
    if (lifting && missed(`${day}:lift`, day, shape.train)) ({ ahead, lately } = before);
    // With no time for breakfast before a long one.
    const snack = plans(p, 'food') && !p.limits?.maxCarbs && shape.train < shape.breakfast && liftTime + runTime >= LONG - 10 ? sayRun.snack : null;
    // A hard run is done on fresh legs.
    const runsFirst = run === 'quality' && !!detail && !!lifting;
    if (lifting) {
      const { lift, why } = lifting;
      drafts.get(day)!.push({
        id: `${day}:lift`, minute: shape.train + (runsFirst ? runTime : 0), until: bed - 60, minutes: liftTime, kind: 'lift', title: lift.workout,
        note: [why ? `${why} · ${say.aboutToo(duration(liftTime))}` : say.about(duration(liftTime)), !runsFirst && snack].filter(Boolean).join(' · '), detail: lift,
      });
    }
    if (detail) {
      // The long run is the one that says how far off the race is.
      const goal = detail.run === 'long' ? racesAhead(day)[0] : undefined;
      const weeks = goal ? Math.round(daysBetween(day, goal.day) / 7) : 0;
      drafts.get(day)!.push({
        id: `${day}:run`, minute: shape.train + (runsFirst ? 0 : liftTime), until: bed - 60, minutes: runTime, kind: 'run', title: race?.name ?? runName(detail),
        detail,
        note: eased ? sayRun.eased(tired!) : [distance(detail.meters, p.units, race ? 2 : 1), race ? sayRun.startsAt(clock(race.start)) : say.aboutToo(duration(runTime)), p.limits?.eatFirst && sayRun.sugar, (!lifting || runsFirst) && snack, weeks && sayRun.togo(weeks)].filter(Boolean).join(' · '),
      });
    }
  }
}

/** Getting up, the scale, stretching and going to bed. */
function addRest({ p, today, last, drafts, shapes }: Days, health: DayHealth[], ready: Readiness) {
  const { rest: say } = words();
  const week = trainingWeek(p, today);
  const weights = weighIns(addDays(today, -5));
  const slept = health.find((h) => h.day === today)?.sleepMinutes;
  for (const day of range(today, last)) {
    const { bed, wake, home } = shapes.get(day)!;
    const stretch = tweakedStretch(`${day}:stretch`, stretchFor(week.get(day)));
    const shift = easing(day);
    if (plans(p, 'sleep')) drafts.get(day)!.push({
      id: `${day}:stretch`, minute: home > bed - 65 ? wake + 20 : bed - 65, until: bed, minutes: stretchMinutes(stretch), kind: 'stretch', title: say.stretch,
      note: say.minutes(stretchMinutes(stretch)), detail: stretch,
    }, {
      id: `${day}:sleep`, minute: Math.max(bed - 40, home), until: 1440 + 240, minutes: 40, kind: 'sleep', title: say.windDown, note: say.lightsOut(clock(Math.max(bed, home + 40))),
      detail: { type: 'simple', steps: [...(p.limits?.eatFirst ? [say.sugar] : []), ...say.evening(p.units === 'imperial' ? '65°F' : '18°C')] },
    }, {
      id: `${day}:wake`, minute: wake, until: wake + 240, minutes: 10, kind: 'wake', title: say.getUp,
      note: day === today && slept ? `${say.slept(duration(slept))} ${ready?.line ?? ''}`.trim() : shift > 0 ? say.late : shift < 0 ? say.early : p.limits?.eatFirst ? say.sugarNote : say.daylight,
      detail: { type: 'simple', steps: [...(p.limits?.eatFirst ? [say.sugarUp] : []), ...say.morning] },
    });
    const weighed = weights.some((w) => w.day > addDays(day, -5) && w.day <= day);
    // The scale is there to put the calories right. Someone who must not lose has better things to look at.
    if (plans(p, 'food') && !p.limits?.noDeficit && age(p, day) >= 18 && weekday(day) === 1 && !weighed && !tripOn(day)) {
      drafts.get(day)!.push({ id: `${day}:weigh`, minute: wake + 5, until: 12 * 60, minutes: 1, kind: 'weigh', title: say.scale, note: say.fasted, detail: { type: 'weigh', last: p.weightKg } });
    }
  }
}

/** The evening before a trip. */
function addPacking({ p, today, last, drafts, shapes }: Days) {
  const { pack } = words();
  for (const trip of trips()) {
    const eve = addDays(trip.leave, -1);
    if (eve < today || eve > last) continue;
    const { bed } = shapes.get(eve)!;
    const spoils = pantry().filter((s) => s.location !== 'freezer' && s.location !== 'pantry' && s.expires && s.expires <= trip.back).map((s) => s.name.toLowerCase());
    drafts.get(eve)!.push({
      id: `${eve}:pack`, minute: bed - 135, until: bed, minutes: 20, kind: 'pack', title: pack.title, note: trip.place,
      detail: {
        type: 'simple', steps: [
          p.runsPerWeek ? pack.runner : p.liftsPerWeek ? pack.lifter : pack.other,
          ...(plans(p, 'food') ? [pack.food] : []),
          ...(spoils.length ? [pack.spoils(spoils.slice(0, 6).join(', '))] : []),
        ],
      },
    });
  }
}

/** What a meal is made of, or how much of what is cooked already. */
const dishItems = (plan: Plan, r: Recipe, meal: PlannedMeal) => (r.batch ? [{ name: r.name, amount: words().portions(Number(dished(meal).toFixed(2))) }] : itemsOf(plan, r, dished(meal)));

/** What the plan has for a day, less what being away rules out. */
const mealsOn = (plan: Plan, day: string) => (plan.days[day] ?? []).flatMap((meal) => {
  const recipe = plan.recipes[meal.recipe];
  return recipe && !!recipe.out === !!tripOn(day) ? [{ meal, recipe }] : [];
});
const prepOn = (plan: Plan, day: string) => (isAway(day) ? [] : plan.prep.filter((x) => x.day === day));
const recipeOf = (plan: Plan, prep: Prep) => (prep.recipe ? plan.recipes[prep.recipe] : undefined);

/** What is cooked on a day from raw food: its meals and its sessions, less what is settled. */
const cookedOn = (plan: Plan, day: string, settled: Days['settled'] = () => false) => [
  ...mealsOn(plan, day).flatMap(({ meal, recipe }) => (recipe.batch || settled(`${day}:${meal.slot}`) ? [] : [{ recipe, servings: dished(meal) }])),
  ...prepOn(plan, day).flatMap((x) => { const recipe = recipeOf(plan, x); return !recipe || settled(`prep:${x.id}`) ? [] : [{ recipe, servings: x.servings }]; }),
];

/** What is eaten at work, away from the kitchen. */
function mealsAtWork(p: Profile, plan: Plan, day: string, shape: ReturnType<typeof dayShape>) {
  const who = personOn(p, day), meals = mealsOn(plan, day).filter(({ meal, recipe }) => !recipe.out && isAtWork(who, shape, meal.slot));
  return meals.length ? { from: who.work!.start, meals } : null;
}

/** It is made and packed before leaving. */
function carryDraft(p: Profile, day: string, plan: Plan, wake: number, from: number, meals: ReturnType<typeof mealsOn>): Draft {
  const { carry } = words();
  const made = meals.filter(({ recipe }) => !recipe.batch);
  const minutes = 5 + made.reduce((s, { recipe }) => s + recipe.minutes, 0);
  return {
    id: `${day}:carry`, minute: Math.max(wake + 10, from - 30 - minutes), until: from, minutes, kind: 'carry', title: carry.title, note: some(meals.map(({ recipe }) => recipe.name)),
    detail: {
      type: 'prep', items: meals.flatMap(({ meal, recipe }) => dishItems(plan, recipe, meal)),
      steps: [...made.flatMap(({ recipe }) => recipe.steps.map((s, i) => (i || made.length < 2 ? s : `${recipe.name}: ${s}`))), ...meals.filter(({ recipe }) => recipe.batch).flatMap(({ recipe }) => [carry.from(recipe.name), recipe.serve].filter(Boolean)), meals.some(({ recipe }) => /thermos|termo\b/i.test([recipe.serve, ...recipe.steps].join())) ? carry.thermos : carry.cold, ...(p.limits?.eatFirst ? [carry.sugar] : [])],
      use: {}, makes: null, storage: '', meals: made.map(({ meal }) => `${day}:${meal.slot}`),
    },
  };
}

function addMeals({ p, today, last, drafts, shapes, settled }: Days, plan: Plan) {
  const { buy, carry, fewer, lastCoffee, makes, portions, tonight } = words();
  const have = new Map(pantry().map((s) => [s.key, s.amount]));
  const missing = (r: Recipe) => r.ingredients.some((i) => !have.has(i.food));
  for (const day of range(today, last)) {
    const shape = shapes.get(day)!;
    const out = drafts.get(day)!;
    // Without the groceries it waits for the next day, which takes over what was left undone.
    const isPutOff = (x: Prep) => day === today && taskById(`${day}:shop`)?.task.status === 'skipped' && !!recipeOf(plan, x)?.ingredients.some((i) => (have.get(i.food) ?? 0) < i.grams * x.servings * 0.5);
    const preps = prepOn(plan, day).filter((x) => !isPutOff(x)), sessions = preps.filter((x) => !settled(`prep:${x.id}`));
    /** Cooked this very day, and not there yet. */
    const cooking = (recipe: Recipe, n: number) => recipe.batch && (have.get(portionKey(recipe.id)) ?? 0) < n && sessions.some((x) => x.recipe === recipe.id);
    let cook = shape.cook;
    const isOff = !personOn(p, day).work;
    const work = mealsAtWork(p, plan, day, shape), packed = new Set(work?.meals.map(({ meal }) => meal.slot));
    // What is still in the store that morning cannot be packed. Before a late shift they shop first.
    const isShopDay = plan.shops.includes(day) && !settled(`${day}:shop`), unbought = isShopDay && !shape.isLate;
    const toPack = work?.meals.filter(({ meal, recipe }) => !settled(`${day}:${meal.slot}`) && !(unbought && !recipe.batch && missing(recipe))) ?? [];
    const packing = taskById(`${day}:carry`)?.task;
    if (toPack.length && !(packing && packing.status !== 'todo')) {
      const draft = carryDraft(p, day, plan, shape.wake, work!.from, toPack);
      // Up, dressed, trained and fed before it, and time to get to work after it.
      const breakfast = mealsOn(plan, day).find(({ meal }) => meal.slot === 'breakfast')?.recipe;
      const ready = Math.max(shape.wake + 15, shape.breakfast + (breakfast && !packed.has('breakfast') ? breakfast.minutes : 0), ...out.filter((d) => isTraining(d.kind) && d.minute < work!.from).map((d) => d.minute + d.minutes + AROUND_TRAINING));
      const eve = addDays(day, -1), before = shapes.get(eve);
      if (ready + draft.minutes > work!.from - 30 && !(isShopDay && shape.isLate) && before && drafts.has(eve)) drafts.get(eve)!.push({ ...draft, title: carry.eve, minute: before.isLate ? before.home : before.dinner + 45, until: before.bed, waits: 'cook' });
      else out.push({ ...draft, waits: shape.isLate && (isShopDay || toPack.some(({ meal, recipe }) => cooking(recipe, dished(meal)))) ? 'cook' : null });
    }
    for (const { meal, recipe } of mealsOn(plan, day)) {
      // What takes long to cook is started sooner, to be eaten on time.
      const at = shape[meal.slot] - (meal.slot === 'dinner' && !recipe.batch && !recipe.out ? Math.max(0, recipe.minutes - 30) : 0);
      const next = { breakfast: shape.lunch, lunch: shape.snack, snack: shape.dinner, dinner: shape.bed }[meal.slot];
      const note = meal.slot === 'lunch' && shape.bed - 600 > at ? lastCoffee(clock(shape.bed - 540)) : '';
      // Dinner made of today's groceries waits for them, and so does what comes before it when they shop in the morning.
      const isAfter = meal.slot === 'dinner' || (shape.shop < 15 * 60 && at > shape.shop - 60);
      const waits = !isAfter ? null : meal.slot === 'dinner' && cooking(recipe, dished(meal)) ? 'cook' : !recipe.batch && isShopDay && missing(recipe) ? 'shop' : null;
      // A session put off to today comes before the lunch it is for, if they are home.
      if (meal.slot === 'lunch' && isOff && cooking(recipe, dished(meal)) && !settled(`${day}:lunch`)) cook = Math.min(cook, at - sessions.reduce((s, x) => s + x.minutes, 0));
      const draft = mealDraft(plan, recipe, meal, day, at, Math.max(next, at + 60), note);
      out.push({ ...draft, minutes: packed.has(meal.slot) ? Math.min(5, draft.minutes) : draft.minutes, waits });
    }
    // On the very first day, and after a late flight home, the kitchen can be empty until they have shopped.
    const isFirst = day === plan.start || isHomeLate(addDays(day, -1));
    const want = isFirst && plan.shops.includes(day) && plan.days[day]?.length && !tripOn(day) ? targetsOn(p, day) : null;
    const empty = want ? SLOTS.filter((slot) => !plan.days[day]!.some((m) => m.slot === slot)) : [], share = empty.reduce((s, slot) => s + SHARE[slot], 0);
    const eaten = addMacros(mealsOn(plan, day).map(({ meal, recipe }) => macrosOf(plan, recipe.ingredients, meal.servings)));
    if (want) for (const slot of empty) {
      // What the planned meals leave of the day, within what is a meal.
      const part = (k: keyof Macros) => Math.round((clamp((want[k] - eaten[k]) / share, want[k] * 0.4, want[k] * 1.4) * SHARE[slot]) / 5) * 5;
      const macros = { kcal: part('kcal'), protein: part('protein'), carbs: part('carbs'), fat: part('fat') };
      out.push({
        id: `${day}:${slot}`, minute: shape[slot], until: shape[slot] + 120, minutes: 15, kind: 'meal', title: buy[slot], note: buy.note(macros.kcal, macros.protein),
        detail: { type: 'meal', slot, out: true, macros, items: [{ name: buy.what, amount: '' }], steps: [buy.check], use: {} },
      });
    }
    for (const prep of preps) {
      const r = recipeOf(plan, prep);
      // Done as the groceries are put away.
      const isQuick = prep.minutes <= 25 && plan.shops.includes(day);
      // What smokes or simmers for hours starts early enough to be dinner.
      const isSlow = prep.minutes >= SLOW && isOff;
      // Its steps were written for more.
      const steps = !r ? prep.steps : (prep.planned ?? 0) - prep.servings > 0.5 ? [fewer(portions(Number(prep.servings.toFixed(1)))), ...r.steps] : r.steps;
      out.push({
        id: `prep:${prep.id}`, minute: isQuick ? shape.shop : isSlow ? Math.max(shape.wake + 30, Math.min(cook, shape.dinner - prep.minutes)) : cook, until: 21 * 60 + 30, minutes: prep.minutes, kind: 'prep', title: prep.title,
        note: r ? makes(Number(prep.servings.toFixed(1))) : duration(prep.minutes),
        detail: {
          type: 'prep', items: r ? itemsOf(plan, r, prep.servings) : [],
          steps: r && mealsOn(plan, day).some(({ meal }) => meal.slot === 'dinner' && meal.recipe === r.id) && !(weekday(day) === 5 && keepsSabbath(p)) ? [...steps, tonight] : steps,
          use: r ? gramsOf(r, prep.servings) : {}, makes: r ? { recipe: r.id, servings: prep.servings } : null, storage: r?.storage ?? '',
        },
      });
      if (!isQuick && !isSlow) cook += prep.minutes;
    }
    // What is there the next morning. Dinner can be of what was cooked that day.
    const eat = (isDinner: boolean) => { for (const { meal, recipe } of mealsOn(plan, day)) if (recipe.batch && (meal.slot === 'dinner') === isDinner && !settled(`${day}:${meal.slot}`)) have.set(portionKey(recipe.id), Math.max(0, (have.get(portionKey(recipe.id)) ?? 0) - dished(meal))); };
    eat(false);
    for (const x of sessions) if (x.recipe) have.set(portionKey(x.recipe), (have.get(portionKey(x.recipe)) ?? 0) + x.servings);
    eat(true);
  }
}

/** The groceries, on the next shopping day, and sooner for what runs out before it. */
function addShopping({ p, today, minute, last, drafts, shapes, settled }: Days, plan: Plan) {
  const needs: Need[] = [];
  // To the end of the plan, which can be past the days laid out.
  for (const day of range(today, plan.end)) for (const { recipe, servings } of cookedOn(plan, day, settled)) needs.push({ day, use: gramsOf(recipe, servings) });
  const canShop = (d: string) => !isAway(d) && !settled(`${d}:shop`) && !(d === today && minute > 20 * 60 + 30) && !isHomeLate(d);
  const nextShop = plan.shops.find((d) => d >= today && canShop(d)) ?? null;
  const stock = pantry();
  for (const key of plan.extras ?? []) if (plan.foods[key] && !stock.some((s) => s.key === key)) needs.push({ day: nextShop ?? today, use: { [key]: plan.foods[key].packGrams } });
  const list = shopping(plan, needs, stock, nextShop, today);
  const put = (day: string, items: ShopItem[], isExtra: boolean) => {
    if (day > last) return;
    const draft = shopDraft(plan, `${day}:shop`, shapes.get(day)!.shop, items, isExtra, p.toStore);
    drafts.get(day)!.push(isHoliday(day) ? { ...draft, note: `${words().shop.holiday} · ${draft.note}` } : draft);
  };

  let soon = list.nowBy && list.nowBy > today ? list.nowBy : today;
  // The day before a holiday, or else after it.
  const isShut = (d: string) => isHoliday(d) || (closesEarly(d) && (shapes.get(d)?.shop ?? 0) > 16 * 60);
  if (isShut(soon) && soon > today && canShop(addDays(soon, -1)) && !isShut(addDays(soon, -1))) soon = addDays(soon, -1);
  while ((!canShop(soon) || isShut(soon)) && soon <= last) soon = addDays(soon, 1);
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

/** Minutes to weigh and fill one. */
const BAG = 0.75;

/** From paying to standing in the kitchen. */
const HOME_AFTER = 45;

/** Fresh food for later in the week goes in the freezer, once they are home with it. */
function addFreezing({ p, today, minute, drafts, shapes }: Days, plan: Plan) {
  const { freeze, list } = words();
  /** What each day after tomorrow takes from the freezer. A solid block cannot be thawed by half. */
  const bagsOf = (key: string) => range(addDays(today, 2), plan.end).flatMap((day) => {
    const grams = cookedOn(plan, day).reduce((s, { recipe, servings }) => s + (gramsOf(recipe, servings)[key] ?? 0), 0);
    return grams >= 5 ? [grams] : [];
  });
  // A list can be ticked off on the day before or after the one it was for.
  for (const shop of tasksBetween(addDays(today, -1), addDays(today, 1))) {
    if (shop.detail.type !== 'shop' || shop.status !== 'done' || !shop.doneAt) continue;
    const home = momentOf(shop.doneAt + HOME_AFTER * 60_000);
    if (home.day !== today) continue;
    const bought = new Map(shop.detail.items.map((i) => [i.food, i.packs]));
    const fresh = pantry().filter((s) => bought.has(s.key) && s.location === 'freezer' && s.food && !isSoldFrozen(s.food));
    // What is eaten or cooked by tomorrow does not go in at all.
    const soon = usedIn(tasksBetween(today, addDays(today, 1)).filter((t) => t.status === 'todo'));
    // What came out of the freezer for it stays out, and is not in the new pack.
    const thawed = get('thawed') ?? {};
    for (const key of Object.keys(soon)) soon[key] = Math.max(0, soon[key]! - (thawed[key]?.grams ?? 0));
    // What was there before is in the freezer already.
    const toFreeze = (s: Stock) => Math.min(s.amount - (thawed[s.key]?.grams ?? 0), bought.get(s.key)! * s.food!.packGrams) - (soon[s.key] ?? 0);
    const frozen = fresh.filter((s) => toFreeze(s) > s.amount * 0.05), names = frozen.map((s) => s.name);
    if (!names.length) continue;
    let count = 0;
    const split = frozen.flatMap((s) => {
      let rest = toFreeze(s);
      const bags = bagsOf(s.key).map((b) => { const n = Math.min(b, rest); rest -= n; return n; }).filter((n) => n > 5);
      if (rest > 50) bags.push(rest);
      count += bags.length;
      return bags.length > 1 ? [freeze.split(s.name, list(bags.map((b) => mass(b, p.units))))] : [];
    });
    const kept = fresh.filter((s) => (soon[s.key] ?? 0) >= 5 && soon[s.key]! < s.amount);
    const id = `freeze:${shop.id}`;
    // It keeps its time. Heard of late, from a phone that had no connection, it is still to come.
    let at = taskById(id)?.task.minute ?? Math.max(home.minute, minute + 5);
    for (const d of drafts.get(today)!) if (isTraining(d.kind) && at + 5 > d.minute && at < d.minute + d.minutes) at = d.minute + d.minutes + AROUND_TRAINING;
    drafts.get(today)!.push({
      id, minute: at, until: shapes.get(today)!.bed, minutes: Math.max(5, Math.round((count * BAG) / 5) * 5), kind: 'freeze',
      title: names.length > 2 ? freeze.several(names.length) : freeze.title(some(names)),
      note: names.length > 2 ? some(names, names.length) : freeze.note,
      // What stays out keeps no longer than what was thawed.
      detail: { type: 'simple', steps: kept.map((s) => freeze.keep(mass(soon[s.key]!, p.units), s.name.toLowerCase())).concat(split), ...(kept.length && { thaw: Object.fromEntries(kept.map((s) => [s.key, soon[s.key]!])) }) },
    });
  }
}

/** The cooked portions there are, by recipe. */
const portionLots = () => new Map(pantry().flatMap((s) => { const recipe = recipeOfPortion(s.key); return recipe === null ? [] : [[recipe, lotsOf(s)] as [string, Lot[]]]; }));

/** Portions that no meal will need before they go off are frozen the day before, or before a trip. */
function addLeftovers({ today, last, drafts, shapes, settled }: Days, plan: Plan) {
  const { freeze, portions, weekday: dayName } = words();
  for (const [id, lots] of portionLots()) {
    for (const day of range(today, plan.end)) for (const { meal, recipe } of mealsOn(plan, day)) if (!settled(`${day}:${meal.slot}`)) eatFrom(lots, portionsOf(recipe, dished(meal))[id] ?? 0, day);
    const name = plan.recipes[id]?.name;
    const left = lots.filter((l) => l.until && l.until >= today && l.n > 0.7);
    if (!name || !left.length) continue;
    const until = left[0]!.until!, n = Math.round(left.reduce((s, l) => s + l.n, 0));
    const trip = trips().find((t) => t.leave > today && t.leave <= until);
    const day = [trip ? addDays(trip.leave, -1) : addDays(until, -1), today].sort().at(-1)!;
    // Once is enough.
    if (day > last || isAway(day) || taskById(`${addDays(day, -1)}:left:${id}`)?.task.status === 'done') continue;
    const { dinner, bed } = shapes.get(day)!;
    const freezes = !isNeverFrozen(plan.recipes[id]!.storage) && !/\b(salad|ensalada)\b/i.test(name);
    drafts.get(day)!.push({
      id: `${day}:left:${id}`, minute: freezes ? Math.min(dinner + 45, bed - 70) : dinner - 45, until: bed, minutes: 5, kind: 'freeze', title: (freezes ? freeze.title : freeze.finish)(name.toLowerCase()), note: freeze.left(portions(n)),
      detail: { type: 'simple', steps: [freeze.by(dayName(until)), freezes ? freeze.raw : freeze.extra], ...(freezes && { ice: { [portionKey(id)]: n } }) },
    });
  }
}

/** What tomorrow needs from the freezer comes out tonight. What was forgotten last night can still be thawed in cold water. */
function addThawing({ p, today, minute, last, drafts, shapes, settled }: Days, plan: Plan) {
  const { thaw, portions } = words();
  const stock = new Map(pantry().map((s) => [s.key, s]));
  const thawed = get('thawed') ?? {};
  const ready = new Map(Object.entries(thawed).map(([key, t]) => [key, t.grams]));
  const lots = portionLots();
  const lists = [...drafts].flatMap(([day, list]) => list.flatMap((d) => listed(d.detail).map((i) => ({ day, food: i.food }))));
  /** What a day needs that is frozen, less what is thawed already. */
  const frozenFor = (day: string, limit: (key: string) => number) => {
    const needs = new Map<string, { grams: number; amount: string }>();
    type Frozen = { key: string; name: string; grams: number; amount: string; portions?: number };
    const add = (r: Recipe, servings: number) => {
      for (const i of r.ingredients) {
        // The plan may want the next pack fresh, while there is some of the last one in the freezer.
        const f = plan.foods[i.food], s = lists.some((x) => x.food === i.food && x.day < day) ? null : stock.get(i.food);
        if (!(f?.thaw || s?.food?.thaw) || (s ?? f)?.location !== 'freezer' || limit(i.food) < 50) continue;
        const old = needs.get(i.food);
        const grams = (old?.grams ?? 0) + i.grams * servings;
        needs.set(i.food, { grams, amount: old ? mass(grams, p.units) : amount(i, servings) });
      }
    };
    for (const { recipe, servings } of cookedOn(plan, day, settled)) add(recipe, servings);
    const cooked = mealsOn(plan, day).filter(({ meal }) => !settled(`${day}:${meal.slot}`)).flatMap(({ meal, recipe: r }) => Object.entries(portionsOf(r, dished(meal)))).flatMap(([id, servings]) => {
      const recipe = plan.recipes[id];
      if (!recipe) return [];
      const { had, iced } = eatFrom(lots.get(id) ?? [], servings, day);
      // Still to be cooked, and so long before that it goes in the freezer in between.
      const made = sessionsOf(plan, id).findLast((x) => x.day <= day)?.day;
      const isIced = had >= servings - 0.01 ? iced > 0 : !!made && isFrozen(recipe.storage) && !(isChilled(recipe.storage) && day <= addDays(made, keepsFor(recipe.storage)));
      return isIced ? [{ key: portionKey(id), name: recipe.name, grams: 0, amount: portions(Number(servings.toFixed(2))), portions: iced || servings }] : [];
    });
    return [...cooked, ...[...needs].flatMap(([key, need]): Frozen[] => {
      const has = thawed[key] && thawed[key].until >= day ? ready.get(key) ?? 0 : 0;
      ready.set(key, Math.max(0, has - need.grams));
      const { name } = plan.foods[key]!;
      const grams = Math.min(need.grams, limit(key)) - has;
      return grams < need.grams * 0.1 ? [] : [{ key, name, grams, amount: grams < need.grams ? mass(grams, p.units) : need.amount }];
    })];
  };
  /** Nothing is moved after sundown on the evening a Sabbath begins: that is done the night before. */
  const isEve = (day: string) => weekday(day) === 5 && keepsSabbath(p);
  const sum = (foods: ReturnType<typeof frozenFor>, of: 'grams' | 'portions') => foods.reduce<Record<string, number>>((all, f) => (f[of] ? { ...all, [f.key]: (all[f.key] ?? 0) + f[of] } : all), {});
  const put = (id: string, day: string, at: number, until: number, foods: ReturnType<typeof frozenFor>, note: string, steps: string[]) => {
    const training = drafts.get(day)!.find((d) => isTraining(d.kind) && at + 5 > d.minute && at < d.minute + d.minutes);
    const names = [...new Set(foods.map((f) => f.name))];
    drafts.get(day)!.push({
      id, minute: training ? training.minute - 10 : at, until, minutes: 5, kind: 'freeze', title: names.length > 2 ? thaw.several(names.length) : thaw.title(some(names)), note,
      detail: { type: 'simple', steps: foods.some((f) => plan.foods[f.key] && isFish(plan.foods[f.key]!)) ? [thaw.fish, ...steps] : steps, thaw: sum(foods, 'grams'), ...(foods.some((f) => f.portions) && { melt: sum(foods, 'portions') }) },
    });
  };

  // Not what was bought since yesterday: for today that was never frozen, or it is still in the store.
  const fresh = new Set([...tasksBetween(addDays(today, -1), today).filter((t) => t.status === 'done'), ...drafts.get(today)!].flatMap((t) => listed(t.detail).map((i) => i.food)));
  const inStock = (key: string) => stock.get(key)?.amount ?? 0;
  /** What is left of it once a day is over. */
  const leftAfter = (key: string, day: string) => inStock(key) - (usedIn(range(today, day).flatMap((d) => drafts.get(d)!))[key] ?? 0);
  const late = frozenFor(today, inStock).filter((f) => f.grams && !fresh.has(f.key));
  if (late.length) {
    const packing = drafts.get(today)!.find((d) => d.kind === 'carry');
    // Cooking that moved to later today is still to come. What they take along is made as they pack it.
    const timeOf = (d: Draft): number => (packing?.detail.type === 'prep' && packing.detail.meals?.includes(d.id) ? timeOf(packing) : Math.max(d.minute, taskById(d.id)?.task.minute ?? 0));
    const uses = drafts.get(today)!.filter((d) => !settled(d.id) && timeOf(d) > minute && late.some((f) => f.key in usedIn([d])));
    const by = Math.min(...uses.map(timeOf));
    let at = Math.max(by - 75, minute);
    // It is cooked right after, so not with a workout in between, or work.
    const { work } = personOn(p, today);
    const ends = [...drafts.get(today)!.filter((d) => isTraining(d.kind)).map((d) => [d.minute, d.minute + d.minutes] as const), ...(work && !work.atHome ? [[work.start, shiftEnd(work) + 10] as const] : [])].flatMap(([from, to]) => (from < by && at < to ? [to] : []));
    if (ends.length) {
      at = Math.max(...ends) + 5;
      for (const d of uses) d.minute = Math.max(d.minute, at + 60);
    }
    if (uses.length) put(`${today}:thaw-now`, today, at, Math.max(by, at + 30), late, thaw.now, [...late.map((f) => thaw.take(f.name, f.amount)), thaw.bag, thaw.water]);
  }
  for (const day of range(today, last)) {
    if (isAway(day)) continue;
    const shape = shapes.get(day)!;
    // Fresh from the shop, it never went in: what tomorrow needs is left out. What is bought tomorrow is still in the store.
    const fresh = new Set([...drafts.get(day)!, ...tasksBetween(day, day).filter((t) => t.status === 'done')].flatMap((t) => listed(t.detail).filter((i) => !isSoldFrozen(i)).map((i) => i.food)));
    const on = (d: string) => frozenFor(d, (key) => (fresh.has(key) ? 0 : lists.some((x) => x.food === key && x.day <= day) ? Infinity : leftAfter(key, addDays(d, -1))));
    const foods = on(addDays(day, 1));
    if (isEve(addDays(day, 1))) foods.push(...on(addDays(day, 2)));
    // Today it can still be done before sundown.
    if (isEve(day) && (day !== today || !foods.some((f) => f.grams))) continue;
    // After dinner, or before a late shift.
    if (foods.length) put(`${day}:thaw`, day, isEve(day) ? 13 * 60 : shape.isLate ? shape.cook : Math.min(shape.dinner + 45, shape.bed - 70), shape.bed, foods, thaw.note, [...foods.map((f) => thaw.move(f.name, f.amount)), thaw.plate]);
  }
}

/** What the recipes cannot know: the rest of an opened can goes in the fridge, and what is bought frozen for tonight is still solid. */
function addKeeping({ p, today, last, drafts, shapes }: Days, plan: Plan) {
  const { thaw, openRest } = words();
  const thawed = get('thawed') ?? {};
  const left = new Map(pantry().map((s) => [s.key, s.amount]));
  for (const day of range(today, last)) {
    const list = drafts.get(day)!, shop = list.find((d) => d.kind === 'shop') ?? tasksBetween(day, day).find((t) => t.kind === 'shop' && t.status === 'done');
    const frozen = listed(shop?.detail).filter((i) => isSoldFrozen(i) && plan.foods[i.food]?.thaw && !thawed[i.food]).map((i) => i.food);
    const packed = mealsAtWork(p, plan, day, shapes.get(day)!)?.meals.map(({ meal }) => `${day}:${meal.slot}`) ?? [];
    for (const d of [...list].sort((a, b) => a.minute - b.minute)) {
      if (d.detail.type !== 'meal' && d.detail.type !== 'prep') continue;
      const opened: string[] = [];
      for (const [key, n] of Object.entries(d.detail.use)) {
        const f = plan.foods[key];
        if (!f || !(f.packGrams > 0)) continue;
        const closed = (grams: number) => Math.floor(grams / f.packGrams + 0.01);
        const there = left.get(key) ?? 0, before = there + Math.max(0, Math.ceil((n - there) / f.packGrams - 0.01)) * f.packGrams, after = Math.max(0, before - n);
        left.set(key, after);
        const rest = after % f.packGrams;
        if (f.openDays && (f.location === 'pantry' || f.location === 'counter') && closed(after) < closed(before) && rest > f.packGrams * 0.05 && rest < f.packGrams * 0.95) opened.push(f.name.toLowerCase());
      }
      // Eaten at work, it was opened while packing.
      const at = packed.includes(d.id) ? [...drafts.values()].flat().find((x) => x.id === `${day}:carry`) : d;
      if (opened.length && at && (at.detail.type === 'meal' || at.detail.type === 'prep')) at.detail = { ...at.detail, steps: [...at.detail.steps, openRest(some(opened, opened.length))] };
      const solid = frozen.filter((key) => key in usedIn([d]));
      if (solid.length && d.minute + 30 > shop!.minute) {
        d.detail = { ...d.detail, steps: [thaw.first(some(solid.map((key) => plan.foods[key]!.name.toLowerCase()))), ...d.detail.steps] };
        d.minutes += 30;
      }
    }
  }
}

/** Raw meat and fish that was thawed for a meal that was skipped, or that no meal takes, is cooked before it goes off. */
function addUsingUp({ today, last, drafts, shapes }: Days, plan: Plan) {
  const { thaw } = words();
  const thawed = get('thawed') ?? {};
  const raw = pantry().flatMap((s) => (s.food && isRaw(s.food) && s.expires && !thawed[s.key] ? [[s.key, { grams: s.amount, until: s.expires }] as const] : []));
  for (const [key, { grams, until }] of [...Object.entries(thawed), ...raw]) {
    const name = plan.foods[key]?.name ?? pantry().find((s) => s.key === key)?.name;
    const day = range(today, until < last ? until : last).findLast((d) => !isAway(d));
    if (!name || !day || until < today) continue;
    const used = usedIn(range(today, day).flatMap((d) => drafts.get(d)!))[key] ?? 0;
    if (grams - used < (thawed[key] ? Math.max(50, grams * 0.3) : 100)) continue;
    const { dinner, bed } = shapes.get(day)!;
    drafts.get(day)!.push({ id: `${day}:use:${key}`, minute: dinner - 45, until: bed, minutes: 5, kind: 'freeze', title: thaw.useUp(name.toLowerCase()), note: thaw.lastDay, detail: { type: 'simple', steps: [thawed[key] ? thaw.cookOrToss : thaw.cookOrFreeze] } });
  }
}

/** Minutes to get there, and to wash and get home. */
const AROUND_TRAINING = 15;
const isTraining = (kind: Task['kind']) => kind === 'lift' || kind === 'run';

/** From this many minutes on, cooking goes by itself for most of it. */
const SLOW = 100;
const handsOn = (d: Draft) => (d.kind === 'prep' && d.minutes >= SLOW ? 30 : d.minutes);

/** What goes where there is room for it. The rest have their times. */
const MOVES = new Set(['shop', 'prep', 'carry']);
/** What is done at home. */
const AT_HOME = new Set([...MOVES, 'freeze']);

function save(day: string, drafts: Draft[], existing: Map<string, Task>, { today: clockDay, minute: clockNow, missed }: Days) {
  const open = drafts.filter((d) => {
    const old = existing.get(d.id);
    return !old || old.status === 'todo';
  });
  // Back from a trip, it waits until they are home.
  const home = homeAt(day);
  if (home !== null) for (const d of open) if (AT_HOME.has(d.kind)) d.minute = Math.max(d.minute, home + 15);
  // Neither starts before now, nor in the middle of what was just done.
  for (const d of open) if (day === clockDay && MOVES.has(d.kind) && d.minute < clockNow - 20) {
    const old = existing.get(d.id);
    if (old) d.minute = Math.max(d.minute, old.minute);
    else if (d.kind === 'shop' || d.until > clockNow) d.minute = Math.min(clockNow + 15, d.until - 30);
  }
  const over = [...existing.values()].filter((t) => t.day === day && t.status === 'done' && (MOVES.has(t.kind) || isTraining(t.kind))).map((t) => {
    const at = t.doneAt ? momentOf(t.doneAt) : null;
    return { kind: t.kind, end: at?.day === day ? at.minute : t.minute + t.minutes, minutes: t.minutes };
  });
  const endOf = (kind: Task['kind']) => Math.max(0, ...over.filter((t) => t.kind === kind).map((t) => t.end));
  let bought = endOf('shop') && endOf('shop') + 10, cooked = endOf('prep');
  for (const d of open) if (d.id === `${day}:dinner`) d.minute = Math.max(d.minute, bought, cooked);
  const taken = open.filter((d) => isTraining(d.kind) || (d.kind === 'meal' && !d.waits)).map((d) => [d.minute - (isTraining(d.kind) ? AROUND_TRAINING : 0), d.minute + Math.max(d.minutes, 15) + (isTraining(d.kind) ? AROUND_TRAINING : 0)] as [number, number]);
  taken.push(...over.map((t) => [t.end - t.minutes, t.end + (isTraining(t.kind) ? AROUND_TRAINING : 0)] as [number, number]));
  const rank = (d: Draft) => (d.kind === 'carry' && !d.waits ? -1 : d.kind === 'shop' ? 0 : d.waits === 'shop' ? 1 : d.waits ? 3 : 2);
  for (const d of open.filter((x) => x.waits || MOVES.has(x.kind)).sort((a, b) => rank(a) - rank(b) || a.minute - b.minute)) {
    if (d.waits) d.minute = Math.max(d.minute, d.waits === 'cook' ? Math.max(cooked, bought) : bought);
    else if (d.detail.type === 'prep' && d.detail.makes) d.minute = Math.max(d.minute, bought);
    const { minute: meant } = d;
    for (let moved = true, guard = 0; moved && guard < 20; guard++) {
      moved = false;
      for (const [s, e] of taken) if (d.minute < e && d.minute + handsOn(d) > s) { d.minute = e; moved = true; }
    }
    // With no gap before work it is done alongside breakfast.
    if (d.kind === 'carry' && d.minute + d.minutes > d.until - 20) d.minute = meant;
    taken.push([d.minute, d.minute + handsOn(d)]);
    if (d.kind === 'shop') bought = d.minute + d.minutes + 10;
    if (d.kind === 'prep') cooked = d.minute + d.minutes;
  }
  // Meat thaws in water right before it is cooked, also when that has moved.
  const thaw = open.find((d) => d.id === `${day}:thaw-now`), cooks = open.filter((d) => thaw?.detail.type === 'simple' && Object.keys(usedIn([d])).some((key) => key in ((thaw.detail as { thaw?: object }).thaw ?? {})));
  if (thaw && cooks.length) {
    const by = Math.min(...cooks.map((d) => d.minute)), training = open.find((d) => isTraining(d.kind) && d.minute < by && d.minute + d.minutes > by - 75);
    thaw.minute = Math.max(thaw.minute, training ? training.minute + training.minutes + 5 : by - 75);
  }
  for (const d of open) {
    const old = existing.get(d.id);
    // The part of today that had passed before it was planned is left out, except a trip to the shop.
    if (missed(d.id, day, d.minute) && d.kind !== 'sleep') continue;
    const minute = old?.pinned ? old.minute : Math.round(d.minute / 5) * 5;
    // Winding down at another time puts out the light at another time.
    if (d.kind === 'sleep' && old?.pinned) d.note = words().rest.lightsOut(clock(minute + d.minutes));
    putTask({ ...d, day, minute, until: Math.max(d.until, minute + 60), status: 'todo', doneAt: null, pinned: old?.pinned ?? false });
  }
}

const isOpen = (x: Prep) => (taskById(`prep:${x.id}`)?.task.status ?? 'todo') === 'todo';
/** The cooking of a recipe that is still to come, soonest first. */
const sessionsOf = (plan: Plan, recipe: string) => plan.prep.filter((x) => x.recipe === recipe && x.day >= dayNow() && isOpen(x)).sort((a, b) => (a.day < b.day ? -1 : 1));
/** Sessions that make something else than planned, or nothing at all when hardly any of it is left. */
const resized = (plan: Plan, servings: Map<string, number>) => plan.prep.flatMap((x) => { const n = servings.get(x.id); return n === undefined ? [x] : n < 0.3 ? [] : [{ ...x, servings: n, planned: x.planned ?? x.servings }]; });

/** The cooking, without the portions of a meal that is no longer had. */
export function cookLess(plan: Plan, meal: PlannedMeal, day: string) {
  const from = sessionsOf(plan, meal.recipe).findLast((x) => feeds(x, day, meal.slot));
  return from ? resized(plan, new Map([[from.id, from.servings - dished(meal)]])) : plan.prep;
}

/** Cooks less when more would be there than the meals to come take: one was skipped, or a trip came up. */
export function useUp() {
  const plan = get('plan');
  if (!plan) return null;
  const today = dayNow();
  const cut = new Map<string, number>();
  const there = portionLots(), stock = new Set(pantry().map((s) => s.key));
  for (const id of new Set(plan.prep.flatMap((x) => x.recipe ?? []))) {
    const sessions = sessionsOf(plan, id), lots = there.get(id) ?? [];
    if (!sessions.length) continue;
    /** What each session has to make, after what is there. */
    const needed = new Map<string, number>();
    let wanted = 0, had = 0;
    for (const day of range(today, plan.end)) for (const { meal, recipe } of mealsOn(plan, day)) {
      if (recipe.id !== id || ['done', 'skipped'].includes(taskById(`${day}:${meal.slot}`)?.task.status ?? '')) continue;
      const from = eatFrom(lots, dished(meal), day).had;
      wanted += dished(meal); had += from;
      const session = sessions.findLast((x) => feeds(x, day, meal.slot));
      if (session) needed.set(session.id, (needed.get(session.id) ?? 0) + dished(meal) - from);
    }
    // More than all the meals take. What was bought for it already is cooked all the same, and the rest frozen, unless that much is cooked already.
    let spare = had + sessions.reduce((s, x) => s + x.servings, 0) - wanted;
    const isBought = !!plan.recipes[id]?.ingredients.some(({ food }) => { const f = plan.foods[food]; return !!f && (!!f.thaw || isRaw(f)) && stock.has(food); });
    if (isBought) spare = Math.min(spare, had);
    for (const x of sessions) {
      const less = Math.min(x.servings - (needed.get(x.id) ?? 0), spare);
      if (less < 0.7) continue;
      spare -= less;
      cut.set(x.id, x.servings - less);
    }
  }
  return cut.size ? { ...plan, prep: resized(plan, cut) } : null;
}

/** Moves what a past day left undone that still has to happen: cooking for meals to come. */
export function carryOver() {
  const plan = get('plan');
  if (!plan) return null;
  const today = dayNow();
  const late = plan.prep.filter((x) => x.day < today && isOpen(x));
  const useful = late.filter((x) => !x.recipe || range(today, plan.end).some((d) => plan.days[d]?.some((m) => m.recipe === x.recipe)));
  if (!late.length) return null;
  for (const x of late) dropTask(`prep:${x.id}`);
  // It is cooked this afternoon, so the lunch it was for and dinner change places.
  const meals = plan.days[today] ?? [], lunch = meals.find((m) => m.slot === 'lunch'), dinner = meals.find((m) => m.slot === 'dinner');
  const isLate = !!lunch && !!dinner && useful.some((x) => x.recipe === lunch.recipe) && !pantry().some((s) => s.key === portionKey(lunch.recipe) && s.amount >= dished(lunch));
  const swapped = isLate ? meals.map((m) => (m === lunch ? { ...dinner, slot: 'lunch' as const } : m === dinner ? { ...lunch, slot: 'dinner' as const } : m)) : meals;
  return { ...plan, days: { ...plan.days, [today]: swapped }, prep: [...plan.prep.filter((x) => !late.includes(x)), ...useful.map((x) => ({ ...x, day: today }))] };
}
