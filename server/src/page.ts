import { existsSync } from 'node:fs';
import { join } from 'node:path';
import type { Lang } from './words.ts';

const escape = (s: string) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]!);
const ICON = join(import.meta.dir, '../icon.png');

export function icon() {
  return existsSync(ICON) ? new Response(Bun.file(ICON), { headers: { 'cache-control': 'max-age=86400' } }) : new Response(null, { status: 404 });
}

/** The only page there is: a way into the app. */
export function page(lang: Lang, text: string, action: string, href: string) {
  return new Response(`<!doctype html><html lang="${lang}"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>Cue</title><link rel="icon" href="/icon.png"><style>
:root{color-scheme:light dark}
body{margin:0;min-height:100dvh;display:grid;place-content:center;justify-items:center;gap:28px;padding:24px;box-sizing:border-box;font:600 28px/1.2 -apple-system,system-ui,sans-serif;letter-spacing:-.02em;text-align:center;background:light-dark(#fff,#000);color:light-dark(#000,#fff)}
p{margin:0;max-width:15em;text-wrap:balance}
a{font-size:17px;letter-spacing:0;text-decoration:none;padding:15px 28px;border-radius:99px;background:light-dark(#000,#fff);color:light-dark(#fff,#000)}
</style><p>${escape(text)}</p><a href="${escape(href)}">${escape(action)}</a></html>`, { headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' } });
}
