export type Goal = 'lose' | 'recomp' | 'maintain' | 'gain';
export type Slot = 'breakfast' | 'lunch' | 'snack' | 'dinner';
export type RunType = 'easy' | 'quality' | 'long' | 'race';

export type Profile = {
  sex: 'male' | 'female';
  birthYear: number;
  heightCm: number;
  weightKg: number;
  units: 'imperial' | 'metric';
  goal: Goal;
  /** What they are working toward, in their words. */
  aim?: string;
  /** Minutes after midnight. */
  wake: number;
  sleepNeed: number;
  /** `atHome`: false for whoever leaves the house for it, and carries their food. `other`: the days of these with hours of their own. */
  work: { days: number[]; start: number; end: number; atHome?: boolean; other?: { days: number[]; start: number; end: number }[] } | null;
  /** Their hours until a day still to come, on which those above begin. */
  oldWork?: { until: string; work: Profile['work']; wake: number };
  train: 'morning' | 'midday' | 'evening';
  liftsPerWeek: number;
  runsPerWeek: number;
  weeklyRunKm: number;
  /** They said they do not run yet, so runs start with walking in between. */
  newRunner?: boolean;
  /** Weekdays they never train on. */
  noTrain?: number[];
  /** The weekdays they said they lift or run on, where they named them. */
  liftDays?: number[];
  runDays?: number[];
  /** They run easy, by their own words, so nothing hard unless a race asks for it. */
  easyRuns?: boolean;
  /** 0 is Sunday. */
  shopDay: number;
  /** They only shop every other week. */
  shopsRarely?: boolean;
  /** Minutes to get to the store, where it is far. */
  toStore?: number;
  zip: string;
  stores: string;
  food: string;
  kitchen: string;
  /** Facts learned along the way, in the person's words. */
  notes: string[];
  /** No training up to and including this day. */
  restUntil: string | null;
  /** Correction to daily calories, learned from the weight trend. */
  kcalOffset: number;
  /** What they do not use Cue for. Lifting and running are off at no days a week. */
  off?: Off[];
  /** Days a week of exercise that Cue does not plan, which still takes food. */
  exerciseDays?: number;
  limits?: Limits;
};

/** What their health asks of their food, whatever their goal is. */
export type Limits = {
  /** Eating less than they burn would do harm. */
  noDeficit: boolean;
  /** Calories a day on top, for a baby. */
  extraKcal: number;
  /** Grams a day at most, where a doctor or a diet sets it. */
  maxProtein: number | null;
  maxCarbs: number | null;
  /** Training that stays easy: no hard runs, and weight added slowly. */
  gentle: boolean;
  /** Training on an empty stomach is dangerous for them. */
  eatFirst?: boolean;
};

type Off = 'food' | 'sleep';
/** What someone starting out can leave out. */
export type Part = Off | 'lift' | 'run';
export const PARTS: Part[] = ['food', 'lift', 'run', 'sleep'];
export const plans = (p: Pick<Profile, 'off'>, part: Off) => !p.off?.includes(part);

export type Macros = { kcal: number; protein: number; carbs: number; fat: number };

export type Location = 'fridge' | 'freezer' | 'pantry' | 'counter';

export type Food = {
  key: string;
  name: string;
  /** The exact product to put in the basket. */
  product: string;
  packGrams: number;
  packLabel: string;
  price: number | null;
  section: string;
  location: Location;
  shelfLifeDays: number;
  /** In season near them when it was planned. */
  season?: boolean;
  /** How long it keeps once open, where that is much shorter: a can, a carton. */
  openDays?: number | null;
  /** From the freezer it goes to the fridge the evening before. */
  thaw?: boolean;
  per100: Macros;
};

export type Ingredient = { food: string; grams: number; qty: number; unit: string };

export type Recipe = {
  id: string;
  name: string;
  minutes: number;
  /** Cooked ahead by a prep task, eaten from the fridge. */
  batch: boolean;
  /** Per serving. */
  ingredients: Ingredient[];
  steps: string[];
  /** Batch only: how to serve a cooked portion, and how to keep it. */
  serve: string;
  storage: string;
  /** Ordered or picked up on a trip, so it comes with its macros. Its ingredients are only what comes along from home, and so are the cooked portions, by recipe. */
  out?: { where: string; items: string[]; macros: Macros; portions?: Record<string, number> };
};

export type Trip = {
  id: string;
  /** As they put it: a city, a neighbourhood, a hotel. */
  place: string;
  /** The day they set off and the day they get home. */
  leave: string;
  back: string;
  gym: 'full' | 'dumbbells' | 'none';
  kitchen: boolean;
  forWork: boolean;
  notes: string;
  /** When they are home again on the last day, once the trip is planned. */
  home?: number;
};

/** A weight they want to lift one day, for so many reps. */
export type LiftGoal = { name: string; weight: number; reps: number; unit: 'lb' | 'kg' };

export type Race = {
  id: string;
  name: string;
  day: string;
  /** Minutes after midnight. */
  start: number;
  meters: number;
  /** Seconds to finish in, if they have a time in mind. */
  target: number | null;
  /** False while the day is a guess, from "in July". */
  sure: boolean;
};

export type PlannedMeal = {
  slot: Slot; recipe: string; servings: number;
  /** Portions of it that other people eat. */
  others?: number;
};

export type Prep = {
  id: string;
  day: string;
  title: string;
  minutes: number;
  recipe: string | null;
  servings: number;
  /** What it was to make at first, when it makes less now. Its steps were written for that. */
  planned?: number;
  steps: string[];
};

/** A farmers market, for the ones who like to go. Everything is at the store as well. */
type Market = { name: string; address: string; /** "Saturday, 9 AM to 1 PM" */ when: string };

export type Plan = {
  start: string;
  end: string;
  store: { name: string; address: string; why: string };
  market?: Market | null;
  shops: string[];
  foods: Record<string, Food>;
  recipes: Record<string, Recipe>;
  days: Record<string, PlannedMeal[]>;
  prep: Prep[];
  /** Foods no recipe uses that have to be in the house: glucose tablets. */
  extras?: string[];
};

/** One working set, where they are not all alike. */
export type WorkSet = {
  /** Of the lift's working weight. */
  percent: number;
  reps: number;
  /** That many or more: as many as they can. */
  plus?: boolean;
  /** Seconds to rest after it, where that is not the usual. */
  rest?: number | null;
  /** Exactly what it is done with, where they chose it for the day. */
  weight?: number;
};

export type Exercise = {
  name: string;
  equipment: 'barbell' | 'dumbbell' | 'machine' | 'bodyweight';
  sets: number;
  reps: number;
  /** Double progression: add weight only once every set reaches this. */
  repsMax: number | null;
  /** Reps are seconds, as for a plank. */
  timed: boolean;
  rest: number;
  /** The sets one by one, for a pyramid, back-offs, drop sets and the like. `sets` and `reps` are then their number and the reps of the heaviest. */
  work?: WorkSet[];
  /** False on a day that leaves the working weight as it is, however it goes. */
  raises?: boolean;
};

/** The working weight of a lift, shared by every workout it appears in. */
/** `wins`: how often in a row it went well at this weight, while that is not enough to add to it. */
type Lift = { weight: number; increment: number; fails: number; wins?: number };

/** What there is to lift with at home. Null is as much of anything as it takes, as in a gym. */
export type Gear = {
  plates: { weight: number; pairs: number }[] | null;
  /** The weight of one, for each size there is. */
  dumbbells: number[] | null;
};

export type Program = {
  name: string;
  unit: 'lb' | 'kg';
  bar: number;
  gear?: Gear;
  /** Their own, for every barbell lift, or nothing for the usual. */
  warmup?: Warmup[];
  workouts: { name: string; exercises: Exercise[] }[];
  lifts: Record<string, Lift>;
  /** Index of the workout to do next. */
  next: number;
  /** Weight is added every second or third time, for whoever is past adding it every time. */
  isSlow?: boolean;
  /** Weeks of lifting before an easy one. 0 is never; 6 when it does not say. */
  deloadEvery?: number;
  /** The first day of an easy week they asked for. */
  deloadFrom?: string | null;
};

/** By percent of the first working set, 0 being the empty bar. */
export type Warmup = { percent: number; reps: number };

export type LiftSet = { weight: number; reps: number };

/** `justToday`: changed for the day, so how it goes says nothing about the working weight. */
export type LiftEntry = Exercise & { weight: number; warmups: LiftSet[]; note: string; justToday?: boolean };

export type LiftDetail = {
  type: 'lift';
  workout: string;
  unit: 'lb' | 'kg';
  /** On a trip: it does not move the program on. */
  away?: boolean;
  /** Lighter on purpose, so it does not change the working weights. */
  deload?: boolean;
  exercises: LiftEntry[];
  /** As it was, where they changed it for the day. */
  planned?: LiftEntry[];
};

/** What a treadmill is set to, in km/h and percent. `of` is what it is for: the parts with the same one change together. */
export type Belt = { of: 'warm' | 'walk' | 'easy' | 'hard' | 'hill' | 'race' | 'stride'; speed: number; incline: number };
/** For how long it was. */
export type Lap = Belt & { seconds: number };

export type RunStep = {
  kind: 'warm' | 'steady' | 'hard' | 'easy' | 'cool';
  label: string;
  seconds: number | null;
  meters: number | null;
  cue: string;
  /** For when it is run on a treadmill. */
  belt?: Belt;
};

/** `treadmill`: they run on one these days, so it is planned for that. `planned`: as it was, where they changed it for the day. */
export type RunDetail = { type: 'run'; run: RunType; meters: number; steps: RunStep[]; treadmill?: boolean; planned?: RunStep[] };

type MealDetail = {
  type: 'meal';
  slot: Slot | 'extra';
  macros: Macros;
  items: { name: string; amount: string }[];
  steps: string[];
  /** What leaves the kitchen when it is eaten: food key or `portion:<recipe>`. */
  use: Record<string, number>;
  /** Something to order, not to make. */
  out?: boolean;
};

type PrepDetail = {
  type: 'prep';
  items: { name: string; amount: string }[];
  steps: string[];
  use: Record<string, number>;
  makes: { recipe: string; servings: number } | null;
  storage: string;
  /** The meals that this makes that morning, to be eaten at work. */
  meals?: string[];
};

export type ShopItem = {
  food: string;
  name: string;
  product: string;
  packs: number;
  packLabel: string;
  price: number | null;
  section: string;
  /** Always empty. An older app cannot read a list without it. */
  store: '';
  season?: true;
};

export type ShopDetail = { type: 'shop'; store: string; address: string; why: string; total: number; items: ShopItem[]; market?: Market };

type Hold = { name: string; cue: string; seconds: number; sides: boolean };

export type StretchDetail = { type: 'stretch'; holds: Hold[]; /** As it was, where they changed it for the day. */ planned?: Hold[] };

/** A change to one exercise, hold or kind of part of a run, for one day. `reps` are seconds for what is held. */
export type Tweak = { gone?: boolean; sets?: LiftSet[]; seconds?: number; meters?: number; speed?: number; incline?: number };

type SimpleDetail = { type: 'simple'; steps: string[]; /** Grams of each food that this takes out of the freezer. */ thaw?: Record<string, number>; /** Cooked portions that this puts in it. */ ice?: Record<string, number>; /** Cooked portions that this takes out of it. */ melt?: Record<string, number> };

type WeighDetail = { type: 'weigh'; last: number };

export type Detail =
  | MealDetail | PrepDetail | ShopDetail | LiftDetail | RunDetail | StretchDetail | SimpleDetail | WeighDetail;

type Kind = 'wake' | 'weigh' | 'meal' | 'prep' | 'shop' | 'lift' | 'run' | 'stretch' | 'sleep' | 'pack' | 'freeze' | 'carry';

export type Task = {
  id: string;
  day: string;
  /** Minutes after midnight of `day`; past 1440 is the small hours that follow. */
  minute: number;
  /** When it stops being the thing to do now. */
  until: number;
  minutes: number;
  kind: Kind;
  title: string;
  note: string;
  detail: Detail;
  status: 'todo' | 'done' | 'skipped';
  doneAt: number | null;
  /** The person chose the time, so the planner leaves it. */
  pinned: boolean;
};

export type LiftResult = {
  startedAt: number;
  endedAt: number;
  deload?: boolean;
  /** `weights` is what each set was done with, where they differ. `warmups` were done before them, and count for nothing. `at` and `warmAt` are when each was done. `justToday` is not from the phone: the plan had it changed for the day. */
  exercises: { name: string; weight: number; target: number; reps: number[]; weights?: number[]; warmups?: LiftSet[]; at?: (number | null)[]; warmAt?: (number | null)[]; justToday?: boolean }[];
};

/**
 * A route as [seconds from start, latitude, longitude, altitude, moving seconds, metres so far].
 * The last two are missing from runs of before they were recorded.
 */
export type RunResult = {
  startedAt: number;
  endedAt: number;
  meters: number;
  /** Moving time. */
  seconds: number;
  points: number[][];
  /** On a treadmill: no route, and the distance is what it said. */
  treadmill?: boolean;
  /** Metres climbed. */
  climb?: number;
  /** What it was set to on the way, when Cue ran along. */
  laps?: Lap[];
  /** Average incline of the treadmill, in percent. */
  incline?: number;
  /** Average heart rate. */
  hr?: number;
  kcal?: number;
  /** Best time over each distance within the run, in seconds: `5k` and so on. Worked out by the phone. */
  efforts?: Record<string, number>;
};

/** From the watch: the night that ended this day, and the day itself. */
export type DayHealth = {
  day: string;
  sleepMinutes?: number;
  bedAt?: number;
  wokeAt?: number;
  hrv?: number;
  restingHr?: number;
  steps?: number;
};

/** What Apple Health and the watch call lifting. */
export const STRENGTH = 'strength';

/** A mistake in the request. Its message is shown as is. */
export class Bad extends Error {}
