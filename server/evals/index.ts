import { closeSync, cpSync, existsSync, mkdirSync, mkdtempSync, openSync, readdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { addDays, monday } from '../src/time.ts';
import { LIMIT, subscription, type Heard } from './claude.ts';
import { compare, detail } from './compare.ts';
import { describeLife } from './describe.ts';
import type { Life, Run } from './life.ts';
import { PEOPLE, personBy } from './people.ts';

// How good the plans are, and with which model. See README.md.

const RUNS = join(import.meta.dir, 'runs');
const { values: o, positionals: [command = 'help', ...rest] } = parseArgs({
  allowPositionals: true,
  options: {
    model: { type: 'string', default: 'claude-opus-5-6' }, judge: { type: 'string', default: 'claude-sonnet-5-6' },
    people: { type: 'string', default: '10' }, shop: { type: 'boolean', default: false }, plans: { type: 'string', default: '2' }, start: { type: 'string' }, name: { type: 'string' },
    at: { type: 'string', default: '2' }, upto: { type: 'string', default: '80' },
  },
});

const fileOf = (run: string, person: string, what: 'life.json' | 'marks.json' | 'life.log' | 'marks.log') => join(RUNS, run, `${person}.${what}`);
const readRun = async (name: string) => (await Bun.file(join(RUNS, name, 'run.json')).json()) as Run;
const allRuns = () => (existsSync(RUNS) ? readdirSync(RUNS).filter((n) => existsSync(join(RUNS, n, 'run.json'))).sort() : []);
const git = (...args: string[]) => Bun.spawnSync(['git', ...args], { cwd: import.meta.dir }).stdout.toString().trim();

/** How much of the subscription is used, as far as it has said. */
let used = 0;
let spent = false;
const mayGoOn = () => !spent && used * 100 < Number(o.upto);

/** Runs one of the scripts here with a folder of its own, that is gone after. */
async function script(file: string, args: string[], model: string, log: string) {
  const folder = mkdtempSync(join(tmpdir(), 'cue-eval-')), out = openSync(log, 'w');
  try {
    const p = Bun.spawn(['bun', join(import.meta.dir, file), ...args], {
      // From there, so that no .env of a project is picked up on the way.
      cwd: folder, env: subscription(model, folder), stdout: out, stderr: out,
      ipc: (m: Heard) => { used = m.used; },
    });
    const code = await p.exited;
    if (code === LIMIT) spent = true;
    return code;
  } finally {
    closeSync(out);
    rmSync(folder, { recursive: true, force: true });
  }
}

/** A number is that many from the top of the list. */
const who = (people: string) => (people === 'all' ? PEOPLE : /^\d+$/.test(people) ? PEOPLE.slice(0, Number(people)) : people.split(',').map(personBy)).map((p) => p.id);

async function run() {
  const model = o.model, name = o.name ?? `${git('log', '-1', '--format=%cs-%h')}${git('status', '--porcelain', '--', '../src') ? '+' : ''}-${model.replace('claude-', '')}`;
  const folder = join(RUNS, name);
  mkdirSync(folder, { recursive: true });
  const old = allRuns().includes(name) ? await readRun(name) : null;
  if (old && old.model !== model) throw new Error(`${name} was made with ${old.model}. Give this one another --name.`);
  const today = new Date().toISOString().slice(0, 10);
  const info: Run = old ?? { name, model, judge: o.judge, start: o.start ?? addDays(monday(today), 7), plans: Number(o.plans), shop: o.shop, commit: git('describe', '--always', '--dirty') };
  await Bun.write(join(folder, 'run.json'), JSON.stringify(info, null, 2));
  const people = who(o.people);
  console.log(`${name}: ${people.length} people, ${info.plans} plans each, from ${info.start}. Judged by ${info.judge}${info.shop ? ', also in the store' : ''}.`);

  const queue = people.filter((id) => !existsSync(fileOf(name, id, 'marks.json')));
  const failed: string[] = [];
  const work = async () => {
    for (let id = queue.shift(); id; id = queue.shift()) {
      if (!mayGoOn()) { failed.push(id); continue; }
      const began = Date.now(), life = fileOf(name, id, 'life.json');
      let log = fileOf(name, id, 'life.log');
      let code = 0;
      if (!existsSync(life)) code = await script('live.ts', [id, info.start, String(info.plans), life], model, log);
      if (!code) code = await script('judge.ts', [life, fileOf(name, id, 'marks.json'), ...(info.shop ? ['shop'] : [])], info.judge, log = fileOf(name, id, 'marks.log'));
      if (code) failed.push(id);
      console.log(`${id}: ${code === LIMIT ? 'stopped, the subscription is used up for now' : code ? `failed, see ${log}` : 'done'} (${Math.round((Date.now() - began) / 60_000)} min${used ? `, ${Math.round(used * 100)}% of the limit used` : ''})`);
    }
  };
  await Promise.all(Array.from({ length: Number(o.at) }, work));
  if (failed.length) console.log(`\nNot finished: ${failed.join(', ')}. The same command goes on from here.`);
  console.log(`\n${await compare(RUNS, [name])}`);
  if (failed.length) process.exitCode = 1;
}

const one = () => known([rest[0] ?? ''])[0]!;
const known = (names: string[]) => names.map((n) => { if (!allRuns().includes(n)) throw new Error(`There is no run "${n}". There are: ${allRuns().join(', ') || 'none'}.`); return n; });

const commands: Record<string, () => Promise<unknown>> = {
  run,
  compare: async () => console.log(await compare(RUNS, rest.length ? known(rest) : allRuns())),
  problems: async () => console.log(await detail(RUNS, one(), rest[1])),
  show: async () => { const who = personBy(rest[1] ?? ''); console.log(describeLife((await Bun.file(fileOf(one(), who.id, 'life.json')).json()) as Life, who)); },
  /** The same weeks judged once more, as a run of its own, as when the judges have changed. */
  again: async () => {
    const from = one(), name = o.name ?? `${from}-again`;
    const people = who(o.people).filter((id) => existsSync(fileOf(from, id, 'life.json')));
    if (!allRuns().includes(name)) await Bun.write(join(RUNS, name, 'run.json'), JSON.stringify({ ...await readRun(from), name, judge: o.judge, shop: o.shop } satisfies Run, null, 2));
    for (const id of people) cpSync(fileOf(from, id, 'life.json'), fileOf(name, id, 'life.json'));
    Object.assign(o, { name, model: (await readRun(name)).model, people: people.join(',') });
    await run();
  },
  help: async () => console.log(await Bun.file(join(import.meta.dir, 'README.md')).text()),
};

try {
  if (command === 'run' || command === 'again') subscription('', '');
  await (commands[command] ?? commands.help!)();
} catch (e) {
  console.error((e as Error).message);
  process.exitCode = 1;
}
