import { SQLiteError } from 'bun:sqlite';
import { act, type Action } from './actions.ts';
import { ClaudeError, type Image } from './ai.ts';
import { changeCycle, cyclePage, readPeriods, type CycleChange } from './cycle.ts';
import { db, get, once, reply, set } from './db.ts';
import { authorized, devices, isNew, NeedsCode, newCode, pair, removeDevice } from './devices.ts';
import { clearError, cookAround, pickUp, planning, startPlan, startReceipt, startSay, startSetup, tick } from './jobs.ts';
import { page, icon } from './page.ts';
import { changeProfile, checkBody } from './profile.ts';
import { setDeload, setGear } from './program.ts';
import type { SetupForm } from './setup.ts';
import { history, revision, state, wipe } from './state.ts';
import { layOut } from './tasks.ts';
import { cleanGoals, lookAhead, readGoals, saveGoals, type Goals, type Said } from './goals.ts';
import { lifting } from './lifts.ts';
import { readTreadmill, runPage, running } from './runs.ts';
import { readFiles, type Upload } from './files.ts';
import { dropTrip, moveTo, putTrip, whyReplan } from './trips.ts';
import { validTz } from './time.ts';
import { Bad, PARTS, type Gear, type Profile, type Trip } from './types.ts';
import { logApple, nights, workouts, type AppleHealth } from './watch.ts';
import { langOf, words } from './words.ts';

const PORT = Number(process.env.PORT ?? 4050);

const json = (body: unknown, status = 200) => Response.json(body, { status, headers: { 'cache-control': 'no-store' } });

const EDITABLE = ['goal', 'aim', 'units', 'wake', 'sleepNeed', 'train', 'liftsPerWeek', 'runsPerWeek', 'shopDay', 'zip', 'stores', 'food', 'kitchen', 'notes', 'off', 'exerciseDays', 'sex', 'birthYear', 'heightCm', 'weightKg'] as const;

/** For what makes no sense before there is a person. */
function mustBeSetUp() {
  if (!get('profile')) throw new Bad(words().no.setUp);
}

async function api(req: Request, url: URL): Promise<Response> {
  const route = `${req.method} ${url.pathname}`;
  const body = async <T>() => (await req.json().catch(() => { throw new Bad('Expected JSON.'); })) as T;
  const show = () => { const s = state(); return json({ ...s, revision: revision(s) }); };

  if (route === 'POST /api/pair') {
    const { name, code } = await body<{ name?: string; code?: string }>();
    return json({ token: pair(typeof name === 'string' ? name : 'iPhone', code) });
  }
  if (!authorized(req)) return json({ error: 'Not paired.' }, 401);

  const zone = req.headers.get('x-timezone');
  if (zone && zone !== get('tz') && validTz(zone)) {
    const news = moveTo(zone);
    if (news) reply(news);
    layOut();
  }
  // What is laid out is written in it. An older app is in English and does not say so.
  const lang = langOf(req.headers.get('x-language'));
  if (lang !== (get('lang') ?? 'en')) { set('lang', lang); layOut(); }

  switch (route) {
    case 'GET /api/state': {
      const s = state();
      const r = revision(s);
      return url.searchParams.get('revision') === r ? new Response(null, { status: 204 }) : json({ ...s, revision: r });
    }
    case 'POST /api/act': {
      const { actions } = await body<{ actions: Action[] }>();
      if (!Array.isArray(actions)) throw new Bad('Expected actions.');
      for (const a of actions) {
        try { void cookAround(act(a)); } catch (e) {
          // Nothing can be kept right now, so the phone has to hold on to it.
          if (e instanceof SQLiteError && /FULL|IOERR|READONLY|BUSY|LOCKED|CANTOPEN/.test(e.code ?? '')) throw e;
          console.error(`action ${a?.op} ${a?.id}:`, e);
          // One that breaks something here would hold up all that come after it. What was done is in the log, but for the route.
          if (!(e instanceof Bad)) console.error(JSON.stringify(a, (key, value) => (key === 'points' ? undefined : value)));
        }
      }
      return show();
    }
    case 'POST /api/setup': {
      // A phone with an older app has all of it.
      const form = { parts: PARTS, ...(await body<Omit<SetupForm, 'parts'> & Partial<SetupForm>>()) };
      if (!form.parts.length) throw new Bad(words().no.part);
      checkBody(form, form.parts.includes('food'));
      readFiles(form.files ?? []); // Anything unreadable is said now, not a minute into the wait.
      if (!planning()) void startSetup({ ...form, images: form.images?.slice(0, 10), programImages: form.programImages?.slice(0, 8) });
      return show();
    }
    case 'POST /api/say': {
      const { id, text = '', images = [], files = [] } = await body<{ id?: string; text?: string; images?: Image[]; files?: Upload[] }>();
      if (!text.trim() && !images.length && !files.length) throw new Bad(words().no.words);
      mustBeSetUp();
      const read = readFiles(files);
      if (id && !once(id)) return show();
      void startSay([text.slice(0, 8000), read.text].filter(Boolean).join('\n\n'), images.slice(0, 8), read.pdfs);
      return show();
    }
    case 'POST /api/receipt': {
      const { id, images = [], task = null } = await body<{ id?: string; images?: Image[]; task?: string | null }>();
      if (!images.length) throw new Bad(words().no.photo);
      mustBeSetUp();
      if (id && !once(id)) return show();
      void startReceipt(images.slice(0, 8), task);
      return show();
    }
    case 'POST /api/plan': {
      if (!planning()) void startPlan((await body<{ reason?: string }>()).reason);
      return show();
    }
    case 'POST /api/profile': {
      const change = await body<Partial<Profile>>();
      mustBeSetUp();
      const allowed = Object.fromEntries(EDITABLE.filter((k) => k in change).map((k) => [k, change[k]]));
      const why = changeProfile(allowed);
      layOut();
      if (why) void startPlan(why);
      return show();
    }
    case 'POST /api/trip': {
      const { trip, remove } = await body<{ trip?: Partial<Trip>; remove?: string }>();
      mustBeSetUp();
      const why = whyReplan(trip ? putTrip(trip) : dropTrip(remove ?? ''));
      layOut();
      if (why) void startPlan(why);
      return show();
    }
    case 'POST /api/goals/read': return json(await readGoals(await body<Said>()));
    // Shows what a change would lead to, before it is one.
    case 'POST /api/goals/preview': {
      const { units, ...goals } = await body<Goals & { units?: Profile['units'] }>();
      return json(lookAhead(cleanGoals(goals), units));
    }
    case 'POST /api/goals': {
      mustBeSetUp();
      saveGoals(cleanGoals(await body<Goals>()));
      layOut();
      return show();
    }
    case 'GET /api/lifts': return json(lifting());
    case 'GET /api/runs': return json(running());
    case 'GET /api/workouts': return json(workouts());
    case 'GET /api/history': return json(history());
    case 'GET /api/sleep': return json({ nights: nights() });
    case 'GET /api/cycle': return json(cyclePage());
    case 'POST /api/cycle': {
      // Periods can be brought along while setting up.
      if (changeCycle(await body<CycleChange>()) && get('profile')) layOut();
      return show();
    }
    case 'POST /api/cycle/read': return json(await readPeriods((await body<{ files?: Upload[] }>()).files ?? []));
    case 'GET /api/run': {
      const run = runPage(url.searchParams.get('id') ?? '');
      return run ? json(run) : json({ error: words().run.gone }, 404);
    }
    case 'POST /api/run/read': {
      const { images = [], seconds } = await body<{ images?: Image[]; seconds?: number }>();
      if (!images.length) throw new Bad(words().no.photo);
      return json(await readTreadmill(images.slice(0, 4), Number(seconds) || 0));
    }
    case 'POST /api/program': {
      const { deload, deloadEvery, bar, gear } = await body<{ deload?: boolean; deloadEvery?: number; bar?: number; gear?: Partial<Gear> }>();
      mustBeSetUp();
      if (deloadEvery !== undefined && Number.isInteger(deloadEvery) && deloadEvery >= 0 && deloadEvery <= 16) set('program', { ...get('program')!, deloadEvery });
      if (deload !== undefined) setDeload(deload);
      // One without the other leaves the other as it is.
      if (bar || gear) setGear({ ...(gear ?? get('program')?.gear), bar });
      layOut();
      return show();
    }
    case 'POST /api/dismiss': clearError(); set('reply', null); return show();
    // The years before are sent by themselves, so that a server too old to take them says so.
    case 'POST /api/apple':
    case 'POST /api/apple/history': logApple(await body<AppleHealth>()); return show();
    case 'GET /api/devices': return json({ devices: devices(req) });
    case 'POST /api/devices/code': return json(newCode());
    case 'POST /api/devices/remove': removeDevice((await body<{ id?: string }>()).id ?? '', req); return json({ devices: devices(req) });
    case 'POST /api/reset': wipe(); return show();
  }

  return json({ error: 'Not found.' }, 404);
}

const server = Bun.serve({
  port: PORT,
  hostname: process.env.HOST ?? '0.0.0.0',
  maxRequestBodySize: 24 * 1024 * 1024,
  idleTimeout: 60,
  async fetch(req) {
    const url = new URL(req.url);
    try {
      if (url.pathname === '/health') return json({ ok: true });
      if (url.pathname.startsWith('/api/')) return await api(req, url);
      if (url.pathname === '/icon.png') return icon();
      if (url.pathname === '/') {
        const lang = langOf(req.headers.get('accept-language')), { open, openCue } = words(lang).phone;
        return page(lang, open, openCue, `cue://pair?host=${encodeURIComponent(url.host)}`);
      }
      return json({ error: 'Not found.' }, 404);
    } catch (e) {
      if (e instanceof NeedsCode) return json({ error: e.message }, 403);
      if (e instanceof Bad) return json({ error: e.message }, 400);
      if (e instanceof ClaudeError) return json({ error: e.message }, 502);
      console.error(req.method, url.pathname, e);
      return json({ error: words().no.server }, 500);
    }
  },
});

console.log(`cue on :${server.port}, claude ${process.env.CLAUDE_CODE_OAUTH_TOKEN ? 'connected' : 'not connected'}`);
if (isNew()) console.log('The first iPhone to connect gets in. After that, a new one needs a code.');

pickUp();
const timer = setInterval(() => void tick().catch((e) => console.error('tick:', e)), 5 * 60_000);
void tick().catch((e) => console.error('tick:', e));

for (const signal of ['SIGTERM', 'SIGINT'] as const) {
  process.on(signal, () => { clearInterval(timer); server.stop(); db.close(); process.exit(0); });
}
