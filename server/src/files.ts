import { inflateRawSync } from 'node:zlib';
import type { Image } from './ai.ts';
import { Bad } from './types.ts';

// Files people keep a program in: an app's export, a spreadsheet, a PDF, a document.

export type Upload = { name: string; data: string };

const MOST = 60_000;
const MOST_UNPACKED = 20 * 1024 * 1024;

/** What Claude can read: words as text, and a PDF as it is. */
export function readFiles(files: Upload[]): { text: string; pdfs: Image[] } {
  const texts: string[] = [];
  const pdfs: Image[] = [];
  for (const f of files.slice(0, 5)) {
    const name = String(f.name ?? 'file').replace(/[<>"\n]/g, '').slice(0, 80);
    const bytes = Buffer.from(String(f.data ?? ''), 'base64');
    if (!bytes.length) throw new Bad(`${name} is empty.`);
    if (bytes.subarray(0, 5).toString('latin1') === '%PDF-') { pdfs.push({ media: 'application/pdf', data: bytes.toString('base64') }); continue; }
    const text = bytes.subarray(0, 2).toString('latin1') === 'PK' ? office(bytes, name) : plain(bytes, name);
    texts.push(`<file name="${name}">\n${shorten(text.trim())}\n</file>`);
  }
  return { text: texts.join('\n\n'), pdfs };
}

/** A long log keeps its start, with the headings, and its end. The newest workouts are at one or the other. */
function shorten(text: string) {
  return text.length <= MOST ? text : `${text.slice(0, MOST / 2)}\n[…]\n${text.slice(-MOST / 2)}`;
}

function plain(bytes: Buffer, name: string) {
  const wide = bytes[0] === 0xff && bytes[1] === 0xfe;
  const text = new TextDecoder(wide ? 'utf-16le' : 'utf-8').decode(bytes);
  if (text.includes('\0') || (text.match(/\uFFFD/g)?.length ?? 0) > text.length / 20) throw new Bad(`Cue can’t read ${name}. Try a CSV, PDF, Excel, Word or text file.`);
  return text;
}

/** The parts of a zip, from its directory at the end. */
function unzip(b: Buffer, wanted: RegExp) {
  const out = new Map<string, string>();
  const end = b.lastIndexOf(Buffer.from([0x50, 0x4b, 5, 6]));
  if (end < 0) return out;
  let at = b.readUInt32LE(end + 16);
  let room = MOST_UNPACKED;
  for (let n = b.readUInt16LE(end + 10); n > 0; n--) {
    if (b.readUInt32LE(at) !== 0x02014b50) break;
    const method = b.readUInt16LE(at + 10), size = b.readUInt32LE(at + 20), start = b.readUInt32LE(at + 42);
    const [nameSize, extra, comment] = [b.readUInt16LE(at + 28), b.readUInt16LE(at + 30), b.readUInt16LE(at + 32)];
    const name = b.toString('utf8', at + 46, at + 46 + nameSize);
    at += 46 + nameSize + extra + comment;
    if (!wanted.test(name)) continue;
    const from = start + 30 + b.readUInt16LE(start + 26) + b.readUInt16LE(start + 28);
    const packed = b.subarray(from, from + size);
    const data = method === 8 ? inflateRawSync(packed, { maxOutputLength: room }) : packed;
    room -= data.length;
    if (room <= 0) throw new Error('too large');
    out.set(name, data.toString('utf8'));
  }
  return out;
}

const words = (xml: string) => xml.replace(/<[^>]+>/g, '').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n))).replace(/&amp;/g, '&');

/** The text of an Excel or Word file. */
function office(bytes: Buffer, name: string) {
  let parts: Map<string, string>;
  try { parts = unzip(bytes, /^(word\/document|xl\/sharedStrings|xl\/worksheets\/sheet\d+)\.xml$/); } catch { throw new Bad(`${name} is damaged or too large.`); }
  const doc = parts.get('word/document.xml');
  if (doc) return words(doc.replace(/<\/w:tc>/g, '\t').replace(/<\/w:p>|<w:br\/>/g, '\n'));
  const strings = [...(parts.get('xl/sharedStrings.xml') ?? '').matchAll(/<si>([\s\S]*?)<\/si>/g)].map((m) => words(m[1]!));
  const sheets = [...parts].filter(([k]) => k.startsWith('xl/worksheets')).sort(([a], [b]) => a.localeCompare(b, 'en', { numeric: true })).map(([, xml]) =>
    [...xml.matchAll(/<row[^>]*>([\s\S]*?)<\/row>/g)].map(([, row]) => {
      const cells: string[] = [];
      for (const [, attrs, body = ''] of row!.matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
        const column = [...(attrs!.match(/r="([A-Z]+)/)?.[1] ?? '')].reduce((n, c) => n * 26 + c.charCodeAt(0) - 64, 0) - 1;
        const value = words(body.match(/<v>([\s\S]*?)<\/v>/)?.[1] ?? body.match(/<is>([\s\S]*?)<\/is>/)?.[1] ?? '');
        cells[column >= 0 && column < 200 ? column : cells.length] = /t="s"/.test(attrs!) ? strings[Number(value)] ?? '' : value;
      }
      return Array.from(cells, (c) => c ?? '').join(',');
    }).filter((line) => /[^,]/.test(line)).join('\n'));
  if (!sheets.some(Boolean)) throw new Bad(`Cue found nothing to read in ${name}. Try exporting it as CSV or PDF.`);
  return sheets.filter(Boolean).join('\n\n');
}
