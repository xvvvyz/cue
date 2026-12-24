// What Claude is doing right now, for the phone to show while someone waits.

export type Step = 'read' | 'search' | 'write' | 'check';
type Progress = { step: Step | null; note: string | null };

let now: Progress = { step: null, note: null };

export const progress = () => now;
export function tell(step: Step | null, note: string | null = null) { now = { step, note: note && note.slice(0, 80) }; }

/** The latest name in an answer that is still being written: a food, then a meal. */
export function lastName(json: string) {
  const names = [...json.matchAll(/"name"\s*:\s*"((?:[^"\\]|\\.){2,60})"/g)];
  try { return names.length ? (JSON.parse(`"${names.at(-1)![1]}"`) as string) : null; } catch { return null; }
}

/** What a search is about, without the words that are only there for the search engine. */
export const subject = (query: string) =>
  query.split(/[;\n]/)[0]!.replace(/["“”]/g, '').replace(/\b(20\d\d|prices?|cost|nutrition(al)?|facts?|label|calories|protein|fat|carbs|macros|per (lb|oz|serving)|grams?|store|address|hours|precios?|nutrici[oó]n(al)?|calor[ií]as|prote[ií]na|etiqueta|tienda|direcci[oó]n|horario|site:\S+)\b/gi, ' ').replace(/\s+/g, ' ').trim() || null;
