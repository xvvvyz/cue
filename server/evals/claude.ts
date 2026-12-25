import type { Tokens, Usage } from './life.ts';

// The evals run on a Claude subscription and nothing else. This is the only way in.

/** Leaves a person's process when the subscription has nothing left for now. */
export const LIMIT = 75;

/** The environment for a process that may ask Claude: the subscription's token, and no other way to pay. */
export function subscription(model: string, folder: string): Record<string, string> {
  const token = process.env.CLAUDE_CODE_OAUTH_TOKEN;
  if (!token) throw new Error('CLAUDE_CODE_OAUTH_TOKEN is not set. Make one with `claude setup-token`. An API key will not do.');
  return { PATH: process.env.PATH ?? '', HOME: folder, DATA_DIR: folder, NODE_ENV: 'evals', CUE_MODEL: model, CLAUDE_CODE_OAUTH_TOKEN: token };
}

/** What a person's process tells: how much of the subscription is used, from 0 to 1. */
export type Heard = { used: number };

/** Counts what Claude is asked, by what it is for, and stops everything if it would not be the subscription that pays. */
export async function meter(what: () => string) {
  const other = Object.keys(process.env).filter((k) => /^(ANTHROPIC_|CLAUDE_CODE_USE_|AWS_|GOOGLE_)/.test(k));
  if (other.length || !process.env.CLAUDE_CODE_OAUTH_TOKEN) throw new Error(`Only a Claude subscription may be used here. Found ${other.join(', ') || 'no token'}.`);
  const { listen } = await import('../src/ai.ts');
  const asked = new Map<string, { usage: Usage; prompts: string[]; answers: number }>();
  const at = () => {
    const label = what();
    let a = asked.get(label);
    if (!a) asked.set(label, a = { usage: noUsage(), prompts: [], answers: 0 });
    return a;
  };
  const stop = (why: string, code: number) => { console.error(why); process.exit(code); };
  // A resumed conversation counts on from where it was.
  const sessions = new Map<string, Tokens & { dollars: number }>();
  listen((m, { prompt, resume }) => {
    const a = at(), { usage } = a;
    if (m.type === 'system' && m.subtype === 'init') {
      if (m.apiKeySource !== 'none') stop(`Claude was about to be paid for with "${m.apiKeySource}", not the subscription.`, 1);
      usage.calls++;
      if (!resume) a.prompts.push(prompt);
    }
    if (m.type === 'rate_limit_event') {
      const i = m.rate_limit_info as typeof m.rate_limit_info & { unifiedWindows?: Record<string, { utilization?: number }> };
      // The fullest of its windows: five hours, a week.
      const used = Math.max(i.utilization ?? 0, ...Object.values(i.unifiedWindows ?? {}).map((w) => w.utilization ?? 0));
      if (used) process.send?.({ used } satisfies Heard);
      if (i.isUsingOverage || i.overageInUse) stop('The subscription is used up and extra usage would be paid for.', LIMIT);
      if (i.status === 'rejected') stop(`The subscription is used up${i.resetsAt ? ` until ${new Date(i.resetsAt * 1000).toISOString()}` : ''}.`, LIMIT);
    }
    if (m.type === 'assistant') {
      if (!usage.models.includes(m.message.model)) usage.models.push(m.message.model);
      usage.searches += m.message.content.filter((b) => b.type === 'tool_use' && /^Web/.test(b.name)).length;
    }
    if (m.type === 'result') {
      a.answers++;
      usage.minutes += m.duration_ms / 60_000;
      const total = { input: 0, cached: 0, output: 0, dollars: 0 };
      for (const u of Object.values(m.modelUsage)) { total.input += u.inputTokens + u.cacheCreationInputTokens; total.cached += u.cacheReadInputTokens; total.output += u.outputTokens; total.dollars += u.costUSD; }
      const before = sessions.get(m.session_id);
      const goesOn = before && total.output >= before.output;
      for (const k of ['input', 'cached', 'output'] as const) usage.tokens[k] += total[k] - (goesOn ? before[k] : 0);
      usage.dollars! += total.dollars - (goesOn ? before.dollars : 0);
      sessions.set(m.session_id, total);
    }
  });
  /** What was asked since it was last taken. */
  return (label: string) => { const a = asked.get(label); asked.delete(label); return a; };
}

export const noUsage = (): Usage => ({ tokens: { input: 0, cached: 0, output: 0 }, dollars: 0, minutes: 0, calls: 0, searches: 0, models: [] });
