// The pictures Cue is shown by on other sites: a link's preview
// (`public/card.jpg`) and a profile's picture and banner (`../brand/`). The
// sun and its two moons in the sky of the site's page, where the colors and
// shapes here come from (`.page` and `.discs` in public/index.html). Run it
// again after changing them or the slogan.
//
//   cd site && bun i && bun run brand

import {
  AVATAR,
  drawPictures,
  fontFace,
  LINKEDIN_BANNER,
  PREVIEW,
} from './lib/pictures.ts';

/** For a sun of radius 1: how far each disc is set behind the last, the radius
 * of what the last one cuts out of it, and how far the sun's light reaches. */
const STEP = { x: 0.513, y: 0.378 };
const CUT = 1.113;
const REACH = 3.4;

const SKY = 'linear-gradient(174deg in oklab,#14175c 6%,#4b379c 50%,#ad5dac)';

/** From the back to the front. */
const DISCS = [
  '#9682fa 12%,#bb6ccb 90%',
  '#d9caff 12%,#fba6c6 90%',
  '#fff 12%,#fff6f0 48%,#ffcdbe 90%',
];

/** A box `2 * r` wide around a middle at `x` and `y`. */
const round = (x: number, y: number, r: number, style: string) =>
  `<i style="left:${x - r}px;top:${y - r}px;width:${2 * r}px;height:${2 * r}px;${style}"></i>`;

/** The three discs and the sun's light, the middle of them all at `x` and `y`
 * and the sun's radius `r`. */
const discs = (x: number, y: number, r: number) => {
  const step = { x: STEP.x * r, y: STEP.y * r };
  const light =
    'background:radial-gradient(closest-side in oklab,#a78fffa0,transparent)';
  const cut = `mask:radial-gradient(circle ${CUT * r}px at ${r + step.x}px ${r - step.y}px,transparent calc(100% - .7px),#000)`;

  return [
    round(x + step.x, y - step.y, REACH * r, light),
    ...DISCS.map((colors, index) => {
      const style = `border-radius:50%;background:linear-gradient(156deg,${colors})`;
      const ahead = index - 1;
      return round(
        x + ahead * step.x,
        y - ahead * step.y,
        r,
        index < DISCS.length - 1 ? `${style};${cut}` : style
      );
    }),
  ].join('');
};

const words = `<p style="top:398px;width:100%;text-align:center;font:600 76px/80px Inter;letter-spacing:-0.045em;color:#fff">Eat, train and<br>sleep on cue</p>`;

await drawPictures(
  [
    {
      body: discs(600, 212, 104) + words,
      path: 'public/card.jpg',
      size: PREVIEW,
    },
    {
      body: discs(AVATAR.width / 2, AVATAR.height / 2, 116),
      path: '../brand/avatar.png',
      size: AVATAR,
    },
    {
      body: discs(1180, 228, 150),
      path: '../brand/linkedin-banner.png',
      size: LINKEDIN_BANNER,
    },
  ],
  `${await fontFace('Inter', 'node_modules/inter-ui/variable-latin/InterVariable-subset.woff2')}body{background:${SKY}}`
);
