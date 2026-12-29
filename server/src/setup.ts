import { weigh } from './actions.ts';
import { ask, type Image } from './ai.ts';
import { changeCycle } from './cycle.ts';
import { headsUp, needsClearance } from './body.ts';
import { get, reply, set } from './db.ts';
import { readFiles, type Upload } from './files.ts';
import { cleanGoals, RUN_KM, saveGoals, type Goals } from './goals.ts';
import { keep } from './kitchen.ts';
import { today } from './now.ts';
import { addDays } from './time.ts';
import { cleanProgram, GEAR, LOGS, PROGRAM, setGear, type RawProgram } from './program.ts';
import { FOOD, list, num, obj, str } from './schema.ts';
import { LIMITS, NAMED, NO_TRAIN, SHOPS_RARELY, tidy, TO_STORE, WORK } from './profile.ts';
import { defaultProgram } from './training.ts';
import { riseFor } from './trips.ts';
import type { Food, Part, Profile } from './types.ts';
import { words } from './words.ts';

// The person, from the few things they wrote and photographed.

const WEEK = {
  limits: LIMITS,
  liftsPerWeek: { ...num, description: 'How many days a week they lift. 3 unless they say. 0 if they do not lift.' },
  runsPerWeek: { ...num, description: 'How many days a week they run. If they want to run but give no number, 3 with three lifts or fewer, else 2.' },
  weeklyRunKm: RUN_KM,
  work: WORK,
  noTrain: NO_TRAIN, ...NAMED,
  notes: { ...list(str), description: 'Anything else worth remembering: injuries, conditions, habits.' },
};
const LIFTING = { program: PROGRAM, gear: obj(GEAR) };
const EATING = {
  shopDay: { ...num, description: 'Day of the week they shop, 0 is Sunday. 0 unless they say.' },
  stores: { ...str, description: 'Stores they named, or empty.' },
  shopsRarely: SHOPS_RARELY,
  toStore: TO_STORE,
  food: { ...str, description: 'Everything they said about what they like, dislike, are allergic to, or follow. Empty if nothing.' },
  kitchen: { ...str, description: 'Equipment and time for cooking, if they said. Empty if nothing.' },
  pantry: { ...list(obj({ food: FOOD, grams: num })), description: 'Every food they said they have or that their photos show, with sensible guesses for the amounts and typical product data. Read labels where you can. Leave out what you cannot make out. Empty if there is nothing.' },
};

type Read = Pick<Profile, 'limits' | 'noTrain' | 'liftDays' | 'runDays' | 'easyRuns' | 'shopsRarely' | 'toStore' | 'liftsPerWeek' | 'runsPerWeek' | 'weeklyRunKm' | 'work' | 'shopDay' | 'stores' | 'food' | 'kitchen' | 'notes'> & { pantry: { food: Food; grams: number }[]; program?: RawProgram; gear?: Parameters<typeof setGear>[0] };
const NOTHING: Read = { liftsPerWeek: 0, runsPerWeek: 0, weeklyRunKm: 0, work: null, shopDay: 0, stores: '', food: '', kitchen: '', notes: [], pantry: [] };

export type SetupForm = Pick<Profile, 'sex' | 'birthYear' | 'heightCm' | 'weightKg' | 'units' | 'goal' | 'wake' | 'train' | 'zip'> & { parts: Part[]; exerciseDays?: number; sleepNeed?: number; aim?: string; goals?: Goals; cycle?: boolean; training: string; food: string; life: string; images?: Image[]; programImages?: Image[]; files?: Upload[] };

/** What the phone has for getting up before anything is picked, which may be too late for their work. */
const UNPICKED = 390;

/** What they wrote and showed, for the parts they want. */
async function read(form: SetupForm) {
  const files = readFiles(form.files ?? []), shown = form.programImages ?? [];
  const { value } = await ask<Partial<Read>>({
    system: `You read what someone wrote while setting up a health app, and fill in the form. Take only what they said and the defaults given. Keep their lifting program exactly as written: every exercise, set, rep and weight. Where they give none, choose exercises that the equipment they have, their age and their injuries allow, and start light. ${LOGS}`,
    prompt: `Units: ${form.units}. ${form.sex}, born ${form.birthYear}, ${Math.round(form.heightCm)} cm, ${Math.round(form.weightKg)} kg.${form.aim ? `\n\n<aim>\n${form.aim}\n</aim>` : ''}\n\n<training>\n${[form.training, files.text, files.pdfs.length && 'It is in the attached PDF.', shown.length && `It is in the first ${shown.length === 1 ? 'photo' : `${shown.length} photos`}.`].filter(Boolean).join('\n\n') || 'Nothing. Use StrongLifts 5×5 with an empty bar, three days a week, and three runs.'}\n</training>\n\n<food>\n${form.food || 'Nothing.'}\n</food>\n\n<week>\n${form.life || 'Nothing. Assume work Monday to Friday, 9 to 5.'}\n</week>${form.images?.length ? `\n\nThe ${shown.length ? 'other ' : ''}photos show the food they have now: fridge, freezer, cupboards.` : ''}`,
    schema: obj({ ...WEEK, ...(form.parts.includes('lift') ? LIFTING : {}), ...(form.parts.includes('food') ? EATING : {}) }),
    images: [...files.pdfs, ...shown, ...(form.images ?? [])],
  });
  return value;
}

export async function setUp(form: SetupForm) {
  const { parts, sex, birthYear, heightCm, weightKg, units, goal, aim, wake, train, zip, sleepNeed = 480 } = form;
  // For sleep alone nothing was written, so there is nothing to read.
  const isRead = parts.some((x) => x !== 'sleep');
  const { program, gear, pantry, ...rest } = { ...NOTHING, ...(isRead ? await read(form) : {}) };
  // Whoever picked running wants some, also when they wrote nothing about it.
  if (parts.includes('run')) rest.runsPerWeek ||= 2;
  const { liftsPerWeek, runsPerWeek } = cleanGoals(rest, parts);
  set('profile', tidy({
    sex, birthYear, heightCm, weightKg, units, goal, aim, wake: wake === UNPICKED ? riseFor(wake, rest.work) : wake, train, zip, sleepNeed, restUntil: null, kcalOffset: 0, ...rest, liftsPerWeek, runsPerWeek,
    exerciseDays: form.exerciseDays, off: (['food', 'sleep'] as const).filter((x) => !parts.includes(x)),
  }));
  // There to start from if they lift one day, and before their goals, which go by its names.
  const start = program ? cleanProgram(program) : defaultProgram(units === 'imperial' ? 'lb' : 'kg');
  set('program', get('profile')!.limits?.gentle ? { ...start, isSlow: true } : start);
  if (gear) setGear(gear);
  // What they were shown and put right counts for more than a second reading.
  if (form.goals && isRead) {
    const goals = cleanGoals(form.goals);
    saveGoals(goals);
    if (goals.weeklyRunKm) set('profile', { ...get('profile')!, weeklyRunKm: goals.weeklyRunKm });
  }
  if (isRead && parts.includes('run') && !get('profile')!.weeklyRunKm) set('profile', { ...get('profile')!, newRunner: true });
  const p = get('profile')!;
  const news = headsUp(p);
  if (p.liftsPerWeek + p.runsPerWeek && needsClearance(p)) {
    set('profile', { ...p, restUntil: addDays(today(), 365) });
    news.unshift(words().clearance);
  }
  if (news.length) reply(news.join('\n\n'));
  // The switch goes away when they change their sex back, but keeps what it was set to.
  if (form.cycle && sex === 'female') changeCycle({ on: true });
  weigh(today(), weightKg);
  for (const { food, grams } of pantry) keep(food, grams, today());
}
