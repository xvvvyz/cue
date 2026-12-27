import { ask, type Image } from './ai.ts';
import { get, set, workoutsSince } from './db.ts';
import { readFiles, type Upload } from './files.ts';
import { today } from './now.ts';
import { whole } from './numbers.ts';
import { ahead, cleanRace, outlook, runsFor, setRaces, type Week } from './races.ts';
import { cleanLiftGoals, towards } from './strength.ts';
import { distance } from './training.ts';
import { bool, list, maybe, num, obj, pick, str } from './schema.ts';
import { addDays, WEEKDAYS, weekday } from './time.ts';
import { PARTS, type Goal, type LiftGoal, type Part, type Profile, type Race } from './types.ts';

// What someone is working toward: how their body should change, the races they are
// training for, and how many days a week they have for it. Said in their own words
// once, shown back to be put right, and changed whenever they like.

/** Without `lifts` they stay as they are: an older phone does not know of them. */
export type Goals = { goal: Goal; races: Race[]; lifts?: LiftGoal[]; liftsPerWeek: number; runsPerWeek: number; weeklyRunKm: number };
/** With each race's weeks and what they come to, and how near each lift is, for showing. */
type Outlook = Omit<Goals, 'races' | 'lifts'> & { races: (Race & { weeks: Week[]; line: string | null })[]; lifts?: ReturnType<typeof towards>[] };

/** Without the training they do not want here. Whoever wants only one of the two wants some of it. */
export function cleanGoals(raw: Partial<Omit<Goals, 'races' | 'lifts'>> & { races?: Partial<Race>[]; lifts?: Partial<LiftGoal>[] }, parts = PARTS, units = get('profile')?.units): Goals {
  const lifts = parts.includes('lift'), runs = parts.includes('run');
  const list = runs ? (raw.races ?? []).slice(0, 8).map(cleanRace) : [];
  const liftsPerWeek = lifts ? whole(raw.liftsPerWeek, 0, 6, 3) || (runs ? 0 : 3) : 0;
  const runsPerWeek = runs ? whole(raw.runsPerWeek, 0, 7) || (lifts ? 0 : 3) : 0;
  return {
    goal: (['lose', 'recomp', 'maintain', 'gain'] as const).find((g) => g === raw.goal) ?? 'recomp', races: list, liftsPerWeek,
    ...(raw.lifts && { lifts: lifts ? cleanLiftGoals(raw.lifts, units === 'metric' ? 'kg' : 'lb') : [] }),
    // A race is not run without running.
    runsPerWeek: runsPerWeek || runsFor(ahead(today(), list), liftsPerWeek), weeklyRunKm: whole(raw.weeklyRunKm, 0, 300),
  };
}

/** What these goals lead to. Before there is a plan it goes by what they said. */
export function lookAhead(g: Goals, units: Profile['units'] = get('profile')?.units ?? 'imperial'): Outlook {
  const day = today();
  const workouts = workoutsSince(addDays(day, -60));
  return { ...g, races: ahead(day, g.races).map((r) => ({ ...r, ...outlook({ ...g, units }, r, workouts, day) })), lifts: g.lifts?.map((l) => towards(l, workouts, get('program'))) };
}

export function saveGoals(g: Goals) {
  const p = get('profile');
  setRaces(g.races);
  if (g.lifts) set('liftGoals', g.lifts);
  if (p) set('profile', { ...p, goal: g.goal, liftsPerWeek: g.liftsPerWeek, runsPerWeek: g.runsPerWeek });
}

/** Adds one race, or changes the one with its id. Someone who does not run yet starts to. */
export function putRace(raw: Partial<Race>) {
  const race = cleanRace(raw);
  setRaces([...ahead(today()).filter((r) => r.id !== race.id), race]);
  const p = get('profile');
  if (p && !p.runsPerWeek) set('profile', { ...p, runsPerWeek: runsFor(ahead(today()), p.liftsPerWeek) });
}

export const dropRace = (id: string) => setRaces(ahead(today()).filter((r) => r.id !== id));

// ---------------------------------------------------------------------------
// In their own words

export const RACE = {
  name: { ...str, description: 'What to call it, at most four words, sentence case: "7.5 mile race", "Chicago Marathon", "10K".' },
  day: { ...str, description: 'YYYY-MM-DD, the first such day from today on. With only a month or a season, a Saturday in the middle of it; with nothing, a Saturday four months from now. A Sunday for whoever keeps Saturdays free.' },
  sure: { ...bool, description: 'True only when they gave the exact day, or a named race whose date you know for certain.' },
  meters: { ...num, description: 'The distance in meters. 7.5 miles is 12070. 5K is 5000, a half marathon 21098, a marathon 42195.' },
  start: { ...maybe(num), description: 'Start time in minutes after midnight, or null if they do not say.' },
  target: { ...maybe(num), description: 'The time they want to finish in, in seconds, or null.' },
};

export const LIFT_GOAL = {
  name: { ...str, description: 'The exercise, as their program has it if there is one.' },
  weight: { ...num, description: 'In the unit they use.' },
  reps: { ...num, description: '1 unless they say.' },
};

export const RUN_KM = { ...num, description: 'Kilometres they run in a normal week now, from what they say. Someone who runs but gives no distance: 3 for each run. A distance that may be of one run or of the week is of the week. 0 only for someone who does not run yet, cannot run half an hour without stopping, or may well be walking, such as on a treadmill after a heart operation.' };

const READ = obj({
  goal: { ...pick('lose', 'recomp', 'maintain', 'gain'), description: 'How their body should change. lose: fat loss comes first. recomp: leaner and stronger at once, slowly. gain: muscle comes first, or they say they want to gain or are afraid of losing. maintain: neither, for instance only a race. "Ripped", "lean", "toned", "abs" are recomp, or lose when they are clearly overweight. Alongside a race prefer recomp to lose.' },
  races: { ...list(obj(RACE)), description: 'Races and other events they run. Empty if there are none.' },
  lifts: { ...list(obj(LIFT_GOAL)), description: 'Weights they want to lift one day, not what they lift now. Empty if they name none.' },
  liftsPerWeek: { ...num, description: 'Days a week they lift, or want to. From a program, the days it takes a week. 3 unless they say, 0 if they do not lift.' },
  runsPerWeek: { ...num, description: 'Days a week they run, or want to. If a race is coming and they give no number: 3, or 4 for a half marathon and longer, one less when they lift 5 days or more. 0 when there is no race and they do not mention running; 3 when they want to run and give no number.' },
  weeklyRunKm: RUN_KM,
});

export type Said = { aim: string; training?: string; units: Profile['units']; heightCm?: number; weightKg?: number; birthYear?: number; sex?: string; programImages?: Image[]; files?: Upload[]; parts?: Part[] };

export async function readGoals(said: Said): Promise<Outlook> {
  const day = today();
  const files = readFiles(said.files ?? []);
  const shown = [...files.pdfs, ...(said.programImages ?? []).slice(0, 8)];
  const { value } = await ask<Omit<Goals, 'races'> & { races: Omit<Race, 'id'>[] }>({
    system: 'You read what someone says they are working toward and how they train, and fill in the form a training plan is made from. Take what they said; the descriptions say what to assume where they said nothing.',
    prompt: `Today is ${WEEKDAYS[weekday(day)]} ${day}.
The person: ${[said.sex, said.birthYear && `born ${said.birthYear}`, said.heightCm && `${Math.round(said.heightCm)} cm`, said.weightKg && `${Math.round(said.weightKg)} kg`].filter(Boolean).join(', ')}. They use ${said.units} units.

<goals>
${said.aim.slice(0, 4000) || 'Nothing. Assume they want to be lean and strong.'}
</goals>

<training>
${[(said.training ?? '').slice(0, 8000), files.text.slice(0, 20_000), shown.length && 'Their program is attached.'].filter(Boolean).join('\n\n') || 'Nothing. Assume three days of lifting and three easy runs a week, unless the goals say otherwise.'}
</training>`,
    schema: READ, images: shown, effort: 'low', timeoutMs: 55_000,
  });
  // A distance or a day that cannot be is left out, not a reason to lose the rest.
  const safe = value.races.flatMap((r) => { try { return [cleanRace({ ...r, start: r.start ?? undefined })]; } catch { return []; } });
  // Whoever picked running wants some, also when they wrote nothing about it.
  if (said.parts?.includes('run')) value.runsPerWeek ||= 2;
  return lookAhead(cleanGoals({ ...value, races: safe }, said.parts, said.units), said.units);
}

/** For Claude, wherever a plan is made. */
export function describeRaces(units: Profile['units'], day: string) {
  return ahead(day).map((r) => `${r.name}, ${distance(r.meters, units, 2)}, on ${r.day}${r.sure ? '' : ' (day not certain)'}${r.target ? `, aiming for ${Math.round(r.target / 60)} min` : ''} [${r.id}]`);
}
