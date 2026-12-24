import { weigh } from './actions.ts';
import { ask, type Image } from './ai.ts';
import { changeCycle } from './cycle.ts';
import { get, set } from './db.ts';
import { readFiles, type Upload } from './files.ts';
import { cleanGoals, RUN_KM, saveGoals, type Goals } from './goals.ts';
import { keep } from './kitchen.ts';
import { today } from './now.ts';
import { whole } from './numbers.ts';
import { cleanProgram, GEAR, LOGS, PROGRAM, setGear, type RawProgram } from './program.ts';
import { FOOD, list, num, obj, str } from './schema.ts';
import { defaultProgram } from './training.ts';
import type { Food, Part, Profile } from './types.ts';

// The person, from the few things they wrote and photographed.

const WEEK = {
  liftsPerWeek: { ...num, description: 'How many days a week they lift. 3 unless they say. 0 if they do not lift.' },
  runsPerWeek: { ...num, description: 'How many days a week they run. If they want to run but give no number, 3 with three lifts or fewer, else 2.' },
  weeklyRunKm: RUN_KM,
  work: { ...obj({ days: { ...list(num), description: '0 is Sunday' }, start: num, end: num }), type: ['object', 'null'], description: 'Working hours in minutes after midnight, with any commute. Null if they have none.' },
  notes: { ...list(str), description: 'Anything else worth remembering: injuries, conditions, habits.' },
};
const LIFTING = { program: PROGRAM, gear: obj(GEAR) };
const EATING = {
  shopDay: { ...num, description: 'Day of the week they shop, 0 is Sunday. 0 unless they say.' },
  stores: { ...str, description: 'Stores they named, or empty.' },
  food: { ...str, description: 'Everything they said about what they like, dislike, are allergic to, or follow. Empty if nothing.' },
  kitchen: { ...str, description: 'Equipment and time for cooking, if they said. Empty if nothing.' },
  pantry: { ...list(obj({ food: FOOD, grams: num })), description: 'Every food they said they have or that their photos show, with sensible guesses for the amounts and typical product data. Read labels where you can. Leave out what you cannot make out. Empty if there is nothing.' },
};

type Read = Pick<Profile, 'liftsPerWeek' | 'runsPerWeek' | 'weeklyRunKm' | 'work' | 'shopDay' | 'stores' | 'food' | 'kitchen' | 'notes'> & { pantry: { food: Food; grams: number }[]; program?: RawProgram; gear?: Parameters<typeof setGear>[0] };
const NOTHING: Read = { liftsPerWeek: 0, runsPerWeek: 0, weeklyRunKm: 0, work: null, shopDay: 0, stores: '', food: '', kitchen: '', notes: [], pantry: [] };

export type SetupForm = Pick<Profile, 'sex' | 'birthYear' | 'heightCm' | 'weightKg' | 'units' | 'goal' | 'wake' | 'train' | 'zip'> & { parts: Part[]; exerciseDays?: number; sleepNeed?: number; aim?: string; goals?: Goals; cycle?: boolean; training: string; food: string; life: string; images?: Image[]; programImages?: Image[]; files?: Upload[] };

/** What they wrote and showed, for the parts they want. */
async function read(form: SetupForm) {
  const files = readFiles(form.files ?? []), shown = form.programImages ?? [];
  const { value } = await ask<Partial<Read>>({
    system: `You read what someone wrote while setting up a health app, and fill in the form. Take only what they said and the defaults given. Keep their lifting program exactly as written: every exercise, set, rep and weight. ${LOGS}`,
    prompt: `Units: ${form.units}.\n\n<training>\n${[form.training, files.text, files.pdfs.length && 'It is in the attached PDF.', shown.length && `It is in the first ${shown.length === 1 ? 'photo' : `${shown.length} photos`}.`].filter(Boolean).join('\n\n') || 'Nothing. Use StrongLifts 5×5 with an empty bar, three days a week, and three runs.'}\n</training>\n\n<food>\n${form.food || 'Nothing.'}\n</food>\n\n<week>\n${form.life || 'Nothing. Assume work Monday to Friday, 9 to 5.'}\n</week>${form.images?.length ? `\n\nThe ${shown.length ? 'other ' : ''}photos show the food they have now: fridge, freezer, cupboards.` : ''}`,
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
  const { liftsPerWeek, runsPerWeek } = cleanGoals(rest, parts);
  set('profile', {
    sex, birthYear, heightCm, weightKg, units, goal, aim, wake, train, zip, sleepNeed, restUntil: null, kcalOffset: 0, ...rest, liftsPerWeek, runsPerWeek,
    exerciseDays: whole(form.exerciseDays, 0, 7), off: (['food', 'sleep'] as const).filter((x) => !parts.includes(x)),
    shopDay: ((Math.round(rest.shopDay) % 7) + 7) % 7,
  });
  // What they were shown and put right counts for more than a second reading.
  if (form.goals && isRead) {
    const goals = cleanGoals(form.goals);
    saveGoals(goals);
    if (goals.weeklyRunKm) set('profile', { ...get('profile')!, weeklyRunKm: goals.weeklyRunKm });
  }
  // There to start from if they lift one day.
  set('program', program ? cleanProgram(program) : defaultProgram(units === 'imperial' ? 'lb' : 'kg'));
  if (gear) setGear(gear);
  // The switch goes away when they change their sex back, but keeps what it was set to.
  if (form.cycle && sex === 'female') changeCycle({ on: true });
  weigh(today(), weightKg);
  for (const { food, grams } of pantry) keep(food, grams, today());
}
