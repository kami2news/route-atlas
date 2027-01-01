// 場所の計算。メルカトルの 0〜1（倍精度）と、原点の近くの m（東 x・上 y・南 z）で扱う。

const EARTH = 40075016.686;

export const toM = (lon, lat) => {
  const s = Math.sin(lat * Math.PI / 180);
  return [lon / 360 + 0.5, 0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)];
};
export const latOf = my => Math.atan(Math.sinh((0.5 - my) * 2 * Math.PI)) * 180 / Math.PI;
/** その緯度での、1 m の長さ。 */
export const unitAt = my => Math.cosh((0.5 - my) * 2 * Math.PI) / EARTH;
export const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
export const mix = (a, b, t) => a + (b - a) * t;
export const smooth = (a, b, v) => {
  const t = clamp((v - a) / (b - a), 0, 1);
  return t * t * (3 - 2 * t);
};
/** いつも同じ値になる、0〜1 のでたらめな数。 */
export const hash = (a, b = 0) => {
  const s = Math.sin(a * 127.1 + b * 311.7) * 43758.5453;
  return s - Math.floor(s);
};

/** 世界の原点。遠くへ動いたら取り直し、置いてある物は組ごとに動かす。 */
export const origin = {x: 0.5, y: 0.5, unit: 1 / EARTH};
export const toWorld = (mx, my) => [(mx - origin.x) / origin.unit, (my - origin.y) / origin.unit];

/** 自分の原点を持つ物の組を、いまの世界に置く。 */
export function settle(group) {
  const {mx, my, unit} = group.userData;
  const [x, z] = toWorld(mx, my);
  const s = unit / origin.unit;
  group.position.set(x, 0, z);
  group.scale.set(s, 1, s);
  group.updateMatrixWorld(true);
}

export function setOrigin(mx, my) {
  origin.x = mx;
  origin.y = my;
  origin.unit = unitAt(my);
}

/** 地心の座標（ECEF）から、メルカトルと高さ。 */
export function fromEcef(x, y, z) {
  const a = 6378137, e2 = 0.00669437999014, p = Math.hypot(x, y);
  let lat = Math.atan2(z, p * (1 - e2)), n = a, h = 0;
  for (let i = 0; i < 4; i++) {
    const s = Math.sin(lat);
    n = a / Math.sqrt(1 - e2 * s * s);
    h = p / Math.cos(lat) - n;
    lat = Math.atan2(z, p * (1 - e2 * n / (n + h)));
  }
  const [mx, my] = toM(Math.atan2(y, x) * 180 / Math.PI, lat * 180 / Math.PI);
  return [mx, my, h];
}
