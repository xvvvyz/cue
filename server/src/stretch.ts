import type { StretchDetail } from './types.ts';
import type { Session } from './training.ts';

type Hold = StretchDetail['holds'][number];
const hold = (name: string, cue: string, seconds = 40, sides = true): Hold => ({ name, cue, seconds, sides });

const HOLDS = {
  couch: hold('Couch stretch', 'Back shin against the wall or sofa. Squeeze that glute, ribs down.', 45),
  hamstring: hold('Lying hamstring', 'On your back, leg straight up, hands behind the thigh.', 40),
  calf: hold('Wall calf stretch', 'Back heel down, knee straight. Lean in.', 30),
  figure4: hold('Figure four', 'On your back, ankle over knee. Pull the leg toward you.', 40),
  pigeon: hold('Pigeon', 'Front shin across, hips level. Fold forward slowly.', 45),
  adductor: hold('Frog', 'Knees wide on something soft. Sit your hips back.', 60, false),
  chest: hold('Doorway chest', 'Forearm on the frame, step through. Chin tucked.', 30),
  lat: hold('Child’s pose reach', 'Hips to heels, walk both hands to one side.', 40),
  thoracic: hold('Open book', 'On your side, knees stacked. Follow your hand with your eyes.', 40),
  squat: hold('Deep squat', 'Heels down, elbows inside your knees. Breathe low.', 60, false),
  twist: hold('Lying twist', 'Knees to one side, both shoulders heavy.', 45),
  legs: hold('Legs up the wall', 'Let everything go. Long breaths out.', 90, false),
};

/** Eight to ten minutes for what today worked, ending with something that slows you down for bed. */
export function stretchFor(session: Session | undefined): StretchDetail {
  const h = HOLDS;
  const holds = session?.run && !session.lift
    ? [h.calf, h.couch, h.hamstring, h.figure4, h.legs]
    : session?.lift
      ? [h.squat, h.couch, h.chest, h.lat, h.pigeon, h.legs]
      : [h.thoracic, h.lat, h.adductor, h.hamstring, h.twist, h.legs];
  return { type: 'stretch', holds };
}

export const stretchMinutes = (d: StretchDetail) => Math.round(d.holds.reduce((s, x) => s + (x.seconds + 8) * (x.sides ? 2 : 1), 0) / 60);
