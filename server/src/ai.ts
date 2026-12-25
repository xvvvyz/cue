import { query, type SDKMessage } from '@anthropic-ai/claude-agent-sdk';
import { mkdirSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { DATA_DIR, get } from './db.ts';
import { words } from './words.ts';

// Claude, on the subscription the token in CLAUDE_CODE_OAUTH_TOKEN belongs to.
// It has the web and nothing else: no files, no shell, no settings of the host.

const MODEL = process.env.CUE_MODEL ?? 'claude-opus-5-6';
const HOME = join(DATA_DIR, 'claude');
mkdirSync(HOME, { recursive: true });

/** A photo, or a PDF. */
export type Image = { media: string; data: string };
type Ask = {
  system: string;
  prompt: string;
  schema: Record<string, unknown>;
  images?: Image[];
  web?: boolean;
  effort?: 'low' | 'medium' | 'high';
  timeoutMs?: number;
  /** Continues an earlier exchange. */
  resume?: string;
  /** Each web search as it starts. */
  onSearch?: (query: string) => void;
  /** The answer so far, while it is written. */
  onWrite?: (json: string) => void;
};

export class ClaudeError extends Error {}

/** Hears everything Claude sends back, for the evals to count and to check. */
type Listener = (message: SDKMessage, asked: Pick<Ask, 'prompt' | 'resume'>) => void;
let listener: Listener | null = null;
export const listen = (to: Listener) => { listener = to; };

/** Added to whatever is asked of it, for someone whose phone is in Spanish. */
const SPANISH = `

Their phone is in Spanish, so write everything they will read in Spanish: names of foods, meals, recipes, workouts and races, steps, notes, replies. Natural Latin American Spanish that is at home in any country, with "tú", as short as it would be in English, and with a capital only at the start. Kitchen measures too, in the singular: "taza", "cda", "cdta", "filete", "diente".
What the app reads stays as described: keys and ids in English, "whole" as a measure, the section of the store as one of the English words given, and times as in "9:30 AM". Products and pack sizes stay as they are on the package, stores and places as they are called there, and an exercise, food or note that has a name already keeps it word for word.`;

const asking = new Set<AbortController>();
/** Ends whatever is being asked. Nothing comes of it. */
export const stopAsking = () => { for (const a of asking) a.abort(); };

/** Forgets what was asked and answered before a moment, photos included. */
export function forgetBefore(at: number) {
  for (const f of new Bun.Glob('projects/**/*').scanSync({ cwd: HOME, absolute: true })) if (Bun.file(f).lastModified < at) rmSync(f, { force: true });
}

export async function ask<T>({ system, prompt, schema, images = [], web, effort = 'medium', timeoutMs = 180_000, resume, onSearch, onWrite }: Ask): Promise<{ value: T; session: string }> {
  if (!process.env.CLAUDE_CODE_OAUTH_TOKEN && !process.env.ANTHROPIC_API_KEY) throw new ClaudeError(words().claude.off);
  const abort = new AbortController();
  asking.add(abort);
  const timer = setTimeout(() => abort.abort(), timeoutMs);
  const tools = web ? ['WebSearch', 'WebFetch'] : [];
  async function* once() {
    yield {
      type: 'user' as const,
      parent_tool_use_id: null,
      message: {
        role: 'user' as const,
        content: [
          ...images.map((i) => i.media === 'application/pdf'
            ? { type: 'document' as const, source: { type: 'base64' as const, media_type: 'application/pdf' as const, data: i.data } }
            : { type: 'image' as const, source: { type: 'base64' as const, media_type: i.media as 'image/jpeg', data: i.data } }),
          { type: 'text' as const, text: prompt },
        ],
      },
    };
  }
  let written: string | null = null;
  try {
    for await (const m of query({
      prompt: once(),
      options: {
        model: MODEL, systemPrompt: get('lang') === 'es' ? system + SPANISH : system, effort, tools, allowedTools: tools, permissionMode: 'dontAsk',
        settingSources: [], maxTurns: web ? 60 : 8, outputFormat: { type: 'json_schema', schema }, abortController: abort, cwd: HOME, resume, includePartialMessages: !!onWrite,
        env: {
          PATH: process.env.PATH, HOME, CLAUDE_CONFIG_DIR: HOME, TZ: process.env.TZ,
          CLAUDE_CODE_OAUTH_TOKEN: process.env.CLAUDE_CODE_OAUTH_TOKEN, ANTHROPIC_API_KEY: process.env.ANTHROPIC_API_KEY,
          CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: '1', DISABLE_AUTOUPDATER: '1', CLAUDE_AGENT_SDK_CLIENT_APP: 'cue',
        },
      },
    })) {
      listener?.(m, { prompt, resume });
      if (m.type === 'assistant') for (const b of m.message.content) {
        if (b.type === 'tool_use' && b.name === 'WebSearch') onSearch?.(String((b.input as { query?: string }).query ?? ''));
      }
      if (m.type === 'stream_event') {
        const e = m.event;
        if (e.type === 'content_block_start') written = e.content_block.type === 'tool_use' && e.content_block.name === 'StructuredOutput' ? '' : null;
        else if (e.type === 'content_block_delta' && e.delta.type === 'input_json_delta' && written !== null) onWrite?.(written += e.delta.partial_json);
      }
      if (m.type !== 'result') continue;
      if (m.subtype === 'success' && !m.is_error && m.structured_output) return { value: m.structured_output as T, session: m.session_id };
      const text = m.subtype === 'success' ? m.result : m.errors?.join(' ') || m.subtype;
      throw new ClaudeError(explain(text));
    }
    throw new ClaudeError(words().claude.stopped);
  } catch (e) {
    if (abort.signal.aborted) throw new ClaudeError(words().claude.slow);
    if (e instanceof ClaudeError) throw e;
    throw new ClaudeError(explain(String((e as Error).message ?? e)));
  } finally {
    clearTimeout(timer);
    asking.delete(abort);
    abort.abort();
  }
}

function explain(text: string) {
  const { claude: say } = words();
  if (/limit/i.test(text) && /(usage|rate|hit|reached|session|week)/i.test(text)) return say.limit(text).slice(0, 200);
  if (/\b401\b|authenticat|oauth|(invalid|expired) .*token/i.test(text)) return say.token;
  return text.slice(0, 200) || say.silent;
}
