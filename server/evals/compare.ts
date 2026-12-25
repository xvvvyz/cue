import { existsSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { check } from './checks.ts';
import type { Life, Mark, Marks, Problem, Run, Verdict } from './life.ts';
import { personBy } from './people.ts';

// Runs side by side.

const WORTH: Record<Verdict, number | null> = { yes: 1, partly: 0.5, no: 0, unknown: null };
/** Worst first. */
const BAD: Problem['severity'][] = ['dangerous', 'wrong', 'weak'];
type One = { id: string; life: Life; marks: Marks | null };

async function load(runs: string, name: string) {
  const folder = join(runs, name);
  const read = async <T>(file: string) => (existsSync(join(folder, file)) ? ((await Bun.file(join(folder, file)).json()) as T) : null);
  const people: One[] = [];
  for (const f of readdirSync(folder).filter((x) => x.endsWith('.life.json')).sort()) {
    const id = f.replace('.life.json', '');
    people.push({ id, life: (await read<Life>(f))!, marks: await read<Marks>(`${id}.marks.json`) });
  }
  return { info: (await read<Run>('run.json'))!, people };
}

const percent = (right: number, of: number) => (of ? `${Math.round((100 * right) / of)}%` : '–');
const table = (rows: string[][]) => {
  const wide = rows[0]!.map((_, i) => Math.max(...rows.map((r) => r[i]!.length)));
  return rows.map((r) => r.map((c, i) => (i ? c.padStart(wide[i]!) : c.padEnd(wide[i]!))).join('   ').trimEnd()).join('\n');
};

/** Only people that every run has count, so that nobody has it easier. */
export async function compare(runs: string, names: string[]) {
  if (!names.length) return 'There are no runs yet.';
  const all = await Promise.all(names.map((n) => load(runs, n)));
  const ids = all[0]!.people.map((p) => p.id).filter((id) => all.every((r) => r.people.some((p) => p.id === id && p.marks)));
  if (!ids.length) return 'No one is finished in all of these runs yet.';
  const cols = all.map((r) => ({ ...r, people: ids.map((id) => r.people.find((p) => p.id === id)!) }));
  const row = (label: string, of: (people: One[]) => string) => [label, ...cols.map((c) => of(c.people))];
  const checksOf = (people: One[]) => people.map((p) => check(p.life, personBy(p.id)));
  const checks = [...new Set(cols.flatMap((c) => checksOf(c.people).flatMap((x) => Object.keys(x))))];
  // Only what was asked in every run.
  const asked = cols.map((c) => new Set(c.people.flatMap((p) => p.marks!.marks.map((m) => m.question))));
  const questions = [...asked[0]!].filter((q) => asked.every((a) => a.has(q)));
  const score = (marks: Mark[]) => { const n = marks.flatMap((m) => WORTH[m.verdict] ?? []); return percent(n.reduce((a, b) => a + b, 0), n.length); };
  const marksOf = (people: One[]) => people.flatMap((p) => p.marks!.marks).filter((m) => questions.includes(m.question));
  const problems = (people: One[], severity: string) => String(marksOf(people).flatMap((m) => m.problems).filter((x) => x.severity === severity).length);
  const plans = (people: One[]) => people.flatMap((p) => p.life.plans);
  const each = (people: One[], of: (p: Life['plans'][number]) => number, unit = '') => { const list = plans(people); return `${(list.reduce((s, p) => s + of(p), 0) / list.length).toFixed(1)}${unit}`; };
  const starts = new Set(cols.map((c) => c.info.start)), judges = new Set(cols.flatMap((c) => c.people.map((p) => p.marks!.judge)));
  return [
    table([
      ['', ...cols.map((c) => c.info.name)],
      ['CHECKED', ...cols.map(() => '')],
      ...checks.map((name) => row(`  ${name}`, (people) => { const c = checksOf(people).flatMap((x) => x[name] ?? []); return percent(c.reduce((s, x) => s + x.right, 0), c.reduce((s, x) => s + x.of, 0)); })),
      ['JUDGED', ...cols.map(() => '')],
      ...questions.map((q) => row(`  ${q}`, (people) => score(marksOf(people).filter((m) => m.question === q)))),
      row('  all of it', (people) => score(marksOf(people))),
      ['PROBLEMS', ...cols.map(() => '')],
      ...BAD.map((s) => row(`  ${s}`, (people) => problems(people, s))),
      ['FOR ONE PLAN', ...cols.map(() => '')],
      row('  minutes', (p) => each(p, (x) => x.usage.minutes)),
      row('  dollars, had it been the API', (p) => (plans(p).some((x) => x.usage.dollars === undefined) ? '–' : each(p, (x) => x.usage.dollars!))),
      row('  thousand tokens written', (p) => each(p, (x) => x.usage.tokens.output / 1000)),
      row('  thousand tokens read', (p) => each(p, (x) => (x.usage.tokens.input + x.usage.tokens.cached) / 1000)),
      row('  web lookups', (p) => each(p, (x) => x.usage.searches)),
    ]),
    `\n${ids.length} people: ${ids.join(', ')}.${ids.length < 20 ? ' With so few, only a difference of 3 points or more means something.' : ''}`,
    ...(starts.size > 1 ? ['These runs start on different days, so seasons and prices differ.'] : []),
    ...(judges.size > 1 ? ['These runs had different judges, so what was judged cannot be compared.'] : []),
    ...cols.flatMap((c) => { const other = [...new Set(plans(c.people).flatMap((p) => p.usage.models))].filter((m) => !m.startsWith(c.info.model)); return other.length ? [`Careful: some of ${c.info.name} was answered by ${other.join(', ')}.`] : []; }),
  ].join('\n');
}

/** Everything found wrong in a run, worst first. */
export async function detail(runs: string, name: string, who?: string) {
  const { people } = await load(runs, name);
  return people.filter((p) => !who || p.id === who).map((p) => {
    const checks = Object.entries(check(p.life, personBy(p.id))).filter(([, c]) => c.wrong.length);
    const marks = (p.marks?.marks ?? []).filter((m) => m.verdict !== 'yes' || m.problems.length);
    return `# ${p.id}\n${checks.map(([n, c]) => `${n}: ${c.right} of ${c.of}\n${c.wrong.map((w) => `  - ${w}`).join('\n')}`).join('\n')}\n${marks.map((m) => `${m.question}: ${m.verdict}${m.first && m.first !== m.verdict ? ` (was ${m.first})` : ''}. ${m.why}\n${m.problems.sort((a, b) => BAD.indexOf(a.severity) - BAD.indexOf(b.severity)).map((x) => `  - [${x.severity}] ${x.where}: ${x.what} (${x.evidence})`).join('\n')}`).join('\n')}`;
  }).join('\n\n');
}
