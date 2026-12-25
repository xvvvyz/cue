import type { Macros, Plan, Profile, Task } from '../src/types.ts';

// What is kept of a run: everything that happened to one person, and what the judges made of it.

export type Tokens = { input: number; cached: number; output: number };
/** `dollars` is what it would have cost on the API. Runs from before it was counted do not have it. */
export type Usage = { tokens: Tokens; dollars?: number; minutes: number; calls: number; searches: number; models: string[] };

/** One time the planner ran, and what came of it. */
export type Planned = {
  day: string;
  minute: number;
  /** What Claude was asked, with the person, the targets and the kitchen as they were. */
  asked: string[];
  /** Answers it took, over all that was asked. */
  answers: number;
  error: string | null;
  /** The days this changed. */
  dates: string[];
  want: Record<string, Macros>;
  plan: Plan | null;
  usage: Usage;
};

export type Life = {
  person: string;
  model: string;
  start: string;
  profile: Profile;
  /** What it said once they were set up. */
  greeting?: string | null;
  plans: Planned[];
  /** Each day as it went. The last ones are still to come. */
  days: { day: string; tasks: Task[] }[];
  said: { day: string; minute: number; text: string; reply: string | null; error: string | null }[];
  /** Everything but the planning: reading the setup, and chat. */
  other: Usage;
};

export type Verdict = 'yes' | 'partly' | 'no' | 'unknown';
export type Problem = { where: string; what: string; evidence: string; severity: 'dangerous' | 'wrong' | 'weak' };
export type Mark = { question: string; verdict: Verdict; why: string; problems: Problem[]; /** Before it was double-checked. */ first?: Verdict };
export type Marks = { judge: string; marks: Mark[]; usage: Usage };

export type Run = { name: string; model: string; judge: string; start: string; plans: number; /** Whether products, prices and stores were looked up too. */ shop?: boolean; commit: string };
