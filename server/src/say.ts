import { randomUUID } from 'node:crypto';
import { act, weigh } from './actions.ts';
import { ask, type Image } from './ai.ts';
import { targetsOn } from './body.ts';
import { askBelt } from './belt.ts';
import { describeCycle, hear } from './cycle.ts';
import { db, get, pantry, putTask, reply, set, setUndo, taskById, tasksBetween } from './db.ts';
import { describeKitchen, describePerson } from './describe.ts';
import { dropRace, LIFT_GOAL, putRace, RACE } from './goals.ts';
import { addMacros, consume, keep, macrosOf, recipeOfPortion } from './kitchen.ts';
import { now, shoppingDay, today } from './now.ts';
import { clamp } from './numbers.ts';
import { changeProfile, LIMITS, NAMED, NO_TRAIN, SHOPS_RARELY, TO_STORE, WORK } from './profile.ts';
import { cleanProgram, GEAR, LOGS, PROGRAM, setDeload, setGear, type RawProgram } from './program.ts';
import { describeRewards } from './rewards.ts';
import { bool, FOOD, INGREDIENT, list, MACROS, maybe, num, obj, pick, str } from './schema.ts';
import { AHEAD } from './day.ts';
import { resize } from './plan.ts';
import { putLiftGoal } from './strength.ts';
import { cookLess, layOut } from './tasks.ts';
import { addDays, clock, daysBetween, WEEKDAYS, weekday } from './time.ts';
import { dropTrip, putTrip, tripOn, trips, whyReplan } from './trips.ts';
import { Bad, type Food, type Ingredient, type Macros, type Plan, type PlannedMeal, type Profile, type Race, type Recipe, type Trip } from './types.ts';
import { words } from './words.ts';

// Say anything: what happened, or what should change, and Claude makes it so.

const PROFILE = obj({
  goal: pick('lose', 'recomp', 'maintain', 'gain'), aim: { ...str, description: 'What they are working toward, in their words, whole.' }, wake: num, sleepNeed: num, train: pick('morning', 'midday', 'evening'),
  work: WORK,
  workFrom: { ...maybe(str), description: 'The first day of the new work hours, YYYY-MM-DD, when that is not today.' },
  liftsPerWeek: num, runsPerWeek: num, weeklyRunKm: num, noTrain: NO_TRAIN, ...NAMED, shopDay: num, shopsRarely: SHOPS_RARELY, toStore: TO_STORE,
  kcalOffset: { ...num, description: 'Calories a day on top of what is worked out for them, or below 0 to take off. When the food is too much or too little: what it is now, 200 up or down.' },
  zip: str, stores: str, food: str, kitchen: str,
  limits: { ...LIMITS, description: `Whole, also what is not new. ${LIMITS.description}` },
  off: { ...list(pick('food', 'sleep')), description: 'All that they do not want planned. food is meals, groceries and cooking; sleep is getting up, stretching and winding down.' },
}, []);

const OP = {
  anyOf: [
    obj({ op: { const: 'done' }, task: str }),
    obj({ op: { const: 'skip' }, task: str }),
    obj({ op: { const: 'move' }, task: str, day: { ...maybe(str), description: 'The day it moves to, YYYY-MM-DD, or null for another time on its own day. Only a lift or a run can change days.' }, minute: { ...num, description: 'On the day it moves to.' } }),
    obj({ op: { const: 'ate' }, task: { ...maybe(str), description: 'The planned meal it replaces, or null for something extra.' }, name: str, macros: MACROS, used: { ...list(obj({ food: str, grams: num })), description: 'What it took from the kitchen, if anything.' } }),
    obj({ op: { const: 'servings' }, task: str, servings: num }),
    obj({ op: { const: 'swap' }, task: str, name: str, minutes: num, foods: { ...list(FOOD), description: 'Foods it needs that are not in the kitchen list.' }, ingredients: list(INGREDIENT), steps: list(str) }),
    obj({ op: { const: 'stock' }, food: FOOD, grams: { ...num, description: 'What there is now, in total. 0 when it is gone.' } }),
    obj({ op: { const: 'weight' }, kg: num }),
    obj({ op: { const: 'profile' }, change: PROFILE }),
    obj({ op: { const: 'program' }, program: PROGRAM }),
    obj({ op: { const: 'gear' }, bar: { ...maybe(num), description: 'What the empty bar weighs, if they say.' }, ...GEAR }),
    obj({ op: { const: 'deload' }, on: { ...bool, description: 'True to make the next seven days a deload week, false to call it off.' } }),
    obj({ op: { const: 'trip' }, place: { ...str, description: 'Where, as precisely as they said: city, neighbourhood, hotel.' }, leave: { ...str, description: 'The day they set off, YYYY-MM-DD. Today if they are already there.' }, back: { ...str, description: 'The day they get home, YYYY-MM-DD.' }, gym: { ...pick('full', 'dumbbells', 'none'), description: 'full has a barbell and a rack. A hotel has dumbbells unless they say. none anywhere else if nothing is said.' }, kitchen: bool, forWork: bool, notes: { ...str, description: 'Anything else that matters there. Empty if nothing.' } }),
    obj({ op: { const: 'cancelTrip' }, trip: { ...str, description: 'Its id.' } }),
    obj({ op: { const: 'race' }, race: { ...maybe(str), description: 'The id of the race this changes, or null for a new one.' }, ...RACE }),
    obj({ op: { const: 'cancelRace' }, race: { ...str, description: 'Its id.' } }),
    obj({ op: { const: 'liftGoal' }, ...LIFT_GOAL, weight: { ...num, description: 'In the unit of the program. 0 drops the goal.' } }),
    obj({ op: { const: 'run' }, meters: num, seconds: num, day: { ...str, description: 'YYYY-MM-DD' }, treadmill: bool, incline: maybe(num), hr: { ...maybe(num), description: 'Average heart rate.' }, kcal: maybe(num) }),
    obj({ op: { const: 'belt' }, on: { ...maybe(bool), description: 'Whether they run on a treadmill from now on.' }, easy: { ...maybe(num), description: 'Speed of easy running, in km/h.' }, hard: { ...maybe(num), description: 'Speed of hard intervals, in km/h.' }, hill: { ...maybe(num), description: 'Incline of hill repeats, in percent.' } }),
    obj({ op: { const: 'rest' }, until: { ...maybe(str), description: 'Last day without training, YYYY-MM-DD, or null to start again.' } }),
    obj({ op: { const: 'period' }, what: { ...pick('started', 'ended', 'rough'), description: 'rough is cramps, or feeling bad with it, today.' }, day: { ...str, description: 'YYYY-MM-DD. For ended, the first day without bleeding.' } }),
    obj({ op: { const: 'remember' }, note: str }),
    obj({ op: { const: 'forget' }, note: { ...str, description: 'The note, word for word.' } }),
    obj({ op: { const: 'receipt' } }),
    obj({ op: { const: 'replan' }, why: str }),
  ],
};
const SAY = obj({ reply: { ...str, description: 'What you changed, or the answer, in 25 words at most. They read it at a glance while busy, so leave out what the app already shows.' }, ops: list(OP) });

type Op =
  | { op: 'done' | 'skip'; task: string } | { op: 'move'; task: string; day?: string | null; minute: number }
  | { op: 'ate'; task: string | null; name: string; macros: Macros; used: { food: string; grams: number }[] }
  | { op: 'servings'; task: string; servings: number }
  | { op: 'swap'; task: string; name: string; minutes: number; foods: Food[]; ingredients: Ingredient[]; steps: string[] }
  | { op: 'stock'; food: Food; grams: number } | { op: 'weight'; kg: number }
  | { op: 'profile'; change: Partial<Profile> & { workFrom?: string | null } } | { op: 'program'; program: RawProgram } | ({ op: 'gear' } & Parameters<typeof setGear>[0])
  | { op: 'deload'; on: boolean } | ({ op: 'trip' } & Omit<Trip, 'id'>) | { op: 'cancelTrip'; trip: string }
  | ({ op: 'race'; race: string | null } & Omit<Race, 'id'>) | { op: 'cancelRace'; race: string }
  | { op: 'liftGoal'; name: string; weight: number; reps: number }
  | { op: 'run'; meters: number; seconds: number; day: string; treadmill: boolean; incline: number | null; hr: number | null; kcal: number | null }
  | ({ op: 'belt' } & Parameters<typeof askBelt>[0])
  | { op: 'period'; what: 'started' | 'ended' | 'rough'; day: string }
  | { op: 'rest'; until: string | null } | { op: 'remember' | 'forget'; note: string } | { op: 'replan'; why: string } | { op: 'receipt' };

const SYSTEM = `You run someone's health app. The app already plans their meals, shopping, training, stretching and sleep, and shows one task at a time. They may use it for only some of that. They tell you what happened, or ask for something, in a few words or a photo. Change what needs changing and answer briefly. Never ask a question back: make the sensible choice and say what you chose.

- They ate something else: "ate", with your best estimate of a typical portion, replacing the planned meal it stands for. If the day is now more than 150 kcal off, adjust what is left of it with "servings" between 0.6 and 1.4, never a batch dish they have already eaten from by less than they need.
- Something is missing or gone: "stock" it to 0, and "swap" the next meals that need it, out of what is in the kitchen, with the same calories and protein. One eaten at work is ready in minutes that morning. For something cooked already, its "portion:" key is the only ingredient, with the number of portions as its grams.
- Photos of a fridge or a shelf: "stock" for each food you can identify.
- A photo of a shopping receipt: only the op "receipt", and an empty reply. It is read in detail after you.
- They bought or found food: "stock", with the new total.
- Sick or hurt: "rest" for a sensible number of days. A worrying symptom (dizzy, chest pain, a swollen joint after surgery): "rest" for 30 days, and say to stop training, to see a doctor and to tell you here when they may start again. Name no date. Low blood sugar: check it now, before every session, before driving and at bedtime. Under 70, 15 g of fast sugar, check again after 15 minutes and repeat while it is low, then eat, and no driving until they are well; under 90, eat first. Someone with them calls an ambulance if they faint or cannot swallow.
- A lasting preference or fact: "remember", or the profile field it belongs in. A change that makes the coming meals wrong also needs "replan". Replanning takes minutes and changes the shopping, so use it only for that.
- They do not want food or sleep planned any more: the profile's off. Lifting or running: 0 days a week. To have food planned again they turn it on in Settings, under You, so say that.
- All of the food is too much, or too little: the profile's kcalOffset, and "servings" for today. The app makes the meals after today smaller or bigger by itself.
- News about their health that changes how much they should eat or how hard they can train (pregnant, breastfeeding, an eating disorder, a heart condition, a maximum from a doctor): the profile's limits, with "replan". If they ask to eat dangerously little, do not do it: say why, kindly, and that a doctor or a dietitian can help.
- A different program, other sets (a pyramid, back-offs, the warm-up) or a new working weight: "program", with the whole program, changing only what they said. After one good set a weight goes up by two small steps at most.
- The plates, dumbbells or bar they have, told or in a photo: "gear", with everything they have, also what you knew already. The app then loads only what they can put together, so leave the working weights alone. If they lack what an exercise needs, also "program", with one they can do instead. Back in a gym: "gear" with nulls.
- Going away, or already there: "trip". It moves their meals to things they can order there, fits lifting to the gym there and holds the shopping until they are back, so no "replan" and no "rest". If they do not say when they are back, assume three nights and say so. Changed dates: "trip" again with the new ones; home early means back is today. Called off: "cancelTrip". Moved for good: the profile's zip.
- A race to train for, or a change to one: "race", with everything about it. It builds their running up to that day and eases off before it. Called off: "cancelRace". A weight they want to lift one day: "liftGoal", and leave the program as it is. What they want from training or for their body: the profile's goal and aim.
- They ran, or show the screen of a treadmill: "run", with what it says. Work out what is missing from the pace or speed. It takes the place of the run planned that day, so no "done".
- They run on a treadmill now, or outside again, or want it faster, slower or steeper: "belt", with null for what stays. It goes up by itself after runs that went as planned.
- Training on another day than planned: "move", with the day. The days around it follow by themselves. Workouts keep the program's order: the first one still to do is always the next, so say that one's name.
- Their period started or ended, or a rough day with it: "period". A rough day makes today’s training lighter by itself. Several periods they list: one "period" for each.
- They want a lighter week, or feel run down but not ill: "deload".
- ${LOGS} Then use "program".
- News the next plan has to know, with the date: guests to feed, a symptom, a dish they are tired of, food they were given. "remember" it as well: the plan is made from the notes. Wild mushrooms or plants and home-canned food can poison: say to have them checked by someone who knows, and leave them out of the meals until then.
- A question: answer it from what you have here. No ops, unless it tells you something as above, or shows that what is planned is wrong: then put that right. Where your advice differs from what a recipe says, such as what to eat before a race or how much on a run, "swap" that meal too, so that both say the same.
- Say only what your ops do, or what the tasks show. Promise nothing else.

Times are minutes after midnight. Say times and amounts the way a person would. You are talking to the person: never mention ops, ids, keys or JSON.`;

export async function say(text: string, images: Image[] = [], pdfs: Image[] = []) {
  const p = get('profile')!;
  const program = get('program');
  const plan = get('plan');
  const { day: today, minute } = now();
  const tasks = tasksBetween(today, addDays(today, AHEAD - 1));
  const recipes = plan ? [...new Set(Object.entries(plan.days).filter(([d]) => d >= today).flatMap(([, meals]) => meals.map((m) => m.recipe)))].flatMap((id) => plan.recipes[id] ?? []) : [];
  const eaten = addMacros(tasks.filter((t) => t.day === today && t.status === 'done').flatMap((t) => (t.detail.type === 'meal' ? [t.detail.macros] : [])));
  const want = targetsOn(p, today);
  const line = (t: (typeof tasks)[number]) => {
    const d = t.detail;
    const more = d.type === 'meal' ? ` ${d.macros.kcal} kcal ${d.macros.protein} P, uses ${Object.entries(d.use).map(([k, v]) => `${k} ${Math.round(v * 10) / 10}`).join(', ')}` : d.type === 'run' || d.type === 'lift' ? ` ${t.note}` : '';
    return `- [${t.id}] ${t.day === today ? 'today' : WEEKDAYS[weekday(t.day)]} ${clock(t.minute)} (${t.minute}) ${t.kind}: ${t.title}, ${t.status}.${more}`;
  };
  const prompt = `Now: ${WEEKDAYS[weekday(today)]} ${today}, ${clock(minute)}.

The person:
${describePerson(p, today)}
Calorie offset ${p.kcalOffset}. Wakes at ${clock(p.wake)}, sleeps ${p.sleepNeed / 60} h, trains in the ${p.train}. Lifts ${p.liftsPerWeek} and runs ${p.runsPerWeek} times a week.${p.work ? ` Works ${[...(p.work.other ?? []), { ...p.work, days: p.work.days.filter((d) => !p.work!.other?.some((o) => o.days.includes(d))) }].map((h) => `${h.days.map((d) => WEEKDAYS[d]).join(', ')}, ${clock(h.start)} to ${clock(h.end)}`).join('; ')}${p.oldWork && p.oldWork.until > today ? `, from ${p.oldWork.until} on` : ''}.` : ''}${p.restUntil && p.restUntil >= today ? ` Resting until ${p.restUntil}.` : ''}
${p.off?.length ? `Does not have Cue plan: ${p.off.join(', ')}. ` : ''}${want ? `Daily targets: ${want.kcal} kcal, ${want.protein} P, ${want.carbs} C, ${want.fat} F. Eaten today: ${eaten.kcal} kcal, ${eaten.protein} P, ${eaten.carbs} C, ${eaten.fat} F.` : ''}${[...trips().filter((t) => t.back < today).slice(-1), ...trips().filter((t) => t.back >= today)].map((t) => `\n${t.back < today ? 'Last trip' : `Trip [${t.id}]`}: ${t.place}, ${t.leave} to ${t.back}, gym: ${t.gym}${t.kitchen ? ', has a kitchen' : ''}${t.forWork ? ', for work' : ''}${t.notes ? `. ${t.notes}` : ''}`).join('')}

Tasks:
${tasks.map(line).join('\n')}

${recipes.length ? `What the recipes say:\n${recipes.map((r) => `- ${r.name}, ${r.minutes} min: ${r.out ? r.out.items.join(', ') : r.ingredients.map((i) => `${i.food} ${Math.round(i.grams)} g`).join(', ')}. ${r.steps.join(' ')}${r.batch ? ` ${r.serve} ${r.storage}` : ''}`).join('\n')}\n\n` : ''}Kitchen:
${describeKitchen(today)}
${plan ? `\nOther foods with known keys: ${Object.values(plan.foods).filter((f) => !pantry().some((s) => s.key === f.key)).map((f) => f.key).join(', ') || 'none'}. Next shopping: ${plan.shops.find((d) => d >= today) ?? 'none planned'}. A "replan" shops ${shoppingDay() === today ? 'today' : 'tomorrow'}.` : ''}

How it is going:
${describeRewards()}
${/\b(periods?|cycles?|cramps?|cramping|pms|menstrua\w*|ovula\w*|luteal|follicular|premenstrual|per[ií]odos?|ciclos?|c[oó]licos?|regla|f[oó]licular)\b/i.test(text) ? `\n${describeCycle(today)}` : ''}
${program ? `\nLifting program:\n${JSON.stringify(program)}` : ''}

They say:
<message>
${text || (pdfs.length ? '(only the file)' : '(only the photos)')}
</message>`;
  const { value } = await ask<{ reply: string; ops: Op[] }>({ system: SYSTEM, prompt, schema: SAY, images: [...pdfs, ...images], effort: text.length > 4000 || pdfs.length ? 'medium' : 'low' });
  const { replan, refused } = apply(value.ops);
  const receipt = images.length > 0 && value.ops.some((o) => o.op === 'receipt');
  // What did not happen is not said to have.
  if (!receipt) reply(refused.join(' ') || value.reply);
  return { replan, receipt };
}

type Meal = Extract<Op, { op: 'ate' }>;
type Change = Extract<Op, { op: 'servings' | 'swap' }>;

/** Something eaten that was not planned, in place of a meal or on top of them. */
function ate(o: Meal) {
  const { day, minute } = now();
  // Ticked off already, and it turns out to have been something else.
  if (o.task && taskById(o.task)?.task.status === 'done') act({ id: randomUUID(), at: Date.now(), op: 'undo', task: o.task });
  const undo = { pantry: consume(Object.fromEntries(o.used.map((u) => [u.food, u.grams]))) };
  const eaten = { macros: o.macros, items: [], steps: [], use: {} };
  const old = o.task ? taskById(o.task)?.task : undefined;
  if (old?.detail.type === 'meal' && old.status !== 'done') {
    putTask({ ...old, title: o.name, detail: { ...old.detail, ...eaten }, status: 'done', doneAt: Date.now() });
    setUndo(old.id, { ...undo, title: old.title, detail: old.detail });
    return;
  }
  const id = `${day}:extra:${randomUUID().slice(0, 8)}`;
  putTask({
    id, day, minute, until: minute + 1, minutes: 5, kind: 'meal', title: o.name, note: words().meals.extra,
    detail: { type: 'meal', slot: 'extra', ...eaten }, status: 'done', doneAt: Date.now(), pinned: true,
  });
  setUndo(id, undo);
}

/** Changes a meal still to come: how much of it, or for something else. */
function changeMeal(o: Change) {
  const plan = get('plan');
  const task = taskById(o.task)?.task;
  if (!plan || task?.detail.type !== 'meal' || task.status !== 'todo') {
    if (o.op === 'swap') throw new Bad(words().no.swap);
    return;
  }
  const { slot } = task.detail;
  const put = (change: Partial<PlannedMeal>, more: Partial<Plan> = {}) => {
    const meals = plan.days[task.day];
    const old = meals?.find((m) => m.slot === slot);
    if (!meals || !old) return;
    const next = { ...plan, ...more, days: { ...plan.days, [task.day]: meals.map((m) => (m === old ? { ...m, ...change } : m)) } };
    set('plan', change.recipe && change.recipe !== old.recipe ? { ...next, prep: cookLess(next, old, task.day) } : next);
  };
  if (o.op === 'servings') { put({ servings: clamp(o.servings, 0.25, 3) }); return; }
  const cooked = o.ingredients.find((i) => recipeOfPortion(i.food) !== null), old = cooked && recipeOfPortion(cooked.food)!;
  if (cooked && old && plan.recipes[old] && !tripOn(task.day)) { put({ recipe: old, servings: cooked.grams > 0 && cooked.grams <= 4 ? cooked.grams : 1 }); return; }
  const foods = { ...plan.foods };
  for (const s of pantry()) if (s.food) foods[s.key] ??= s.food;
  for (const f of o.foods) foods[f.key] ??= f;
  if (!o.ingredients.length || o.ingredients.some((i) => !foods[i.food])) throw new Bad(words().no.swap);
  const id = `swap-${randomUUID().slice(0, 8)}`;
  const made: Recipe = { id, name: o.name, minutes: o.minutes, batch: false, ingredients: o.ingredients, steps: o.steps, serve: '', storage: '' };
  // Away from home it is something to get, not something from the kitchen.
  if (tripOn(task.day)) Object.assign(made, { ingredients: [], out: { where: '', items: o.ingredients.map((i) => foods[i.food]!.name), macros: macrosOf({ foods }, o.ingredients) } });
  put({ recipe: id, servings: 1 }, { foods, recipes: { ...plan.recipes, [id]: made } });
}

/** Days without training. Remembered, so that days off sick do not count against them. */
function rest(until: string | null) {
  const day = today();
  const before = (get('rests') ?? []).filter((r) => r.from < day).map((r) => (r.to >= day ? { ...r, to: addDays(day, -1) } : r));
  set('rests', until && until >= day ? [...before, { from: day, to: until }] : before);
  set('profile', { ...get('profile')!, restUntil: until });
}

function ran({ meters, seconds, day, treadmill, incline, hr, kcal }: Extract<Op, { op: 'run' }>) {
  const endedAt = Date.now() - Math.max(0, daysBetween(day, today())) * 86_400_000;
  const run = { startedAt: Math.round(endedAt - seconds * 1000), endedAt, meters, seconds, points: [], treadmill, incline: incline ?? undefined, hr: hr ?? undefined, kcal: kcal ?? undefined };
  act({ id: randomUUID(), at: Date.now(), op: 'run', run });
}

/** Does one thing. Returns why the food has to be planned again, if it has. */
function carryOut(o: Op): string | null {
  const p = get('profile')!;
  const change = (c: Partial<Profile>) => set('profile', { ...p, ...c });
  switch (o.op) {
    case 'done': case 'skip': act({ id: randomUUID(), at: Date.now(), op: o.op, task: o.task }); break;
    case 'move':
      if (!(o.minute >= 0)) throw new Bad(words().move.unclear);
      act({ id: randomUUID(), at: Date.now(), op: 'move', task: o.task, day: o.day, minute: Math.min(o.minute, 1640) });
      break;
    case 'ate': ate(o); break;
    case 'servings': case 'swap': changeMeal(o); break;
    case 'stock': keep(o.food, Math.max(0, o.grams), today()); break;
    case 'weight': weigh(today(), o.kg); break;
    case 'profile': {
      const tomorrow = addDays(today(), 1);
      const kcal = () => targetsOn(get('profile')!, tomorrow)?.kcal ?? 0;
      const before = kcal(), why = changeProfile(o.change);
      if (o.change.kcalOffset !== undefined && before && !why) resize(kcal() / before, tomorrow);
      return why;
    }
    case 'program': set('program', cleanProgram(o.program)); break;
    case 'gear': setGear(o); break;
    case 'deload': setDeload(o.on); break;
    case 'trip': return whyReplan(putTrip(o));
    case 'cancelTrip': return whyReplan(dropTrip(o.trip));
    case 'race': putRace({ ...o, id: o.race ?? undefined }); break;
    case 'cancelRace': dropRace(o.race); break;
    case 'liftGoal': putLiftGoal(o); break;
    case 'run': ran(o); break;
    case 'belt': askBelt(o); break;
    case 'period': hear(o.what, o.day); break;
    case 'rest': rest(o.until); break;
    case 'remember': change({ notes: [...p.notes.filter((n) => n !== o.note), o.note].slice(-40) }); break;
    case 'forget': change({ notes: p.notes.filter((n) => n !== o.note) }); break;
    case 'replan': return o.why;
  }
  return null;
}

/** Carries out what Claude decided. Anything that does not hold up is left out, and why is in `refused`. */
export const apply = db.transaction((ops: Op[]) => {
  let replan: string | null = null;
  const refused: string[] = [];
  for (const o of ops) {
    try {
      const why = carryOut(o);
      // Claude's own reason says more than ours.
      replan = o.op === 'replan' ? why : replan ?? why;
    } catch (e) {
      if (!(e instanceof Bad)) throw e;
      console.error(`${o.op}:`, e.message);
      refused.push(e.message);
    }
  }
  layOut();
  return { replan, refused };
});
