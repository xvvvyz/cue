import { civil } from '../src/time.ts';

// Another time than it is. It runs on at the usual speed from wherever it is put.

const Real = Date;
let ahead = 0;
const now = () => Real.now() + ahead;

export function fakeClock() {
  globalThis.Date = new Proxy(Real, {
    construct: (target, args, as) => Reflect.construct(target, args.length ? args : [now()], as),
    get: (target, key) => (key === 'now' ? now : Reflect.get(target, key)),
  });
}

/** Puts the clock at a minute of a day where the person is. It never goes back. */
export function setClock(day: string, minute: number, tz: string) {
  const wanted = Real.parse(`${day}T00:00:00Z`) + minute * 60_000;
  const local = civil(wanted, tz);
  const offset = Real.parse(`${local.date}T00:00:00Z`) + local.minute * 60_000 - wanted;
  ahead = Math.max(ahead, wanted - offset - Real.now());
}
