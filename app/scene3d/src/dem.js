// 地理院の標高タイルと、ほかのタイルの読み込み。

import {clamp} from './geo.js';

export const GSI = 'https://cyberjapandata.gsi.go.jp/xyz/';
export const SEA = -9999;

// 一度に頼みすぎない。形（標高・地図・建物）を先に、写真を後に読む
const waiting = [[], []];
let busy = 0;
function pump() {
  while (busy < 24 && (waiting[0].length || waiting[1].length)) {
    const job = (waiting[0].length ? waiting[0] : waiting[1]).shift();
    busy++;
    job().finally(() => { busy--; pump(); });
  }
}
export const loading = () => busy + waiting[0].length + waiting[1].length;
/** 失敗したら null。 */
export const ask = (url, read, init, rank = 0) => new Promise(done => {
  waiting[rank].push(() => fetch(url, init).then(r => r.ok ? read(r) : null).catch(() => null).then(done));
  pump();
});

export const image = url => ask(url, async r => createImageBitmap(await r.blob()), undefined, 1);

const canvas = new OffscreenCanvas(256, 256);
const pen = canvas.getContext('2d', {willReadFrequently: true});

const tiles = new Map();
/** 標高 256×256。海だけのタイルは null。 */
export function demTile(z, x, y) {
  const key = `${z}/${x}/${y}`;
  let t = tiles.get(key);
  if (!t) {
    if (tiles.size > 600) for (const k of [...tiles.keys()].slice(0, 200)) tiles.delete(k);
    t = {h: undefined};
    t.wait = ask(`${GSI}dem_png/${key}.png`, async r =>
        createImageBitmap(await r.blob(), {colorSpaceConversion: 'none'})).then(img => {
      if (!img) return t.h = null;
      pen.drawImage(img, 0, 0);
      const p = pen.getImageData(0, 0, 256, 256).data, h = new Float32Array(65536);
      for (let i = 0; i < 65536; i++) {
        const v = p[i * 4] * 65536 + p[i * 4 + 1] * 256 + p[i * 4 + 2];
        h[i] = v === 8388608 ? SEA : (v > 8388608 ? v - 16777216 : v) / 100;
      }
      return t.h = h;
    });
    tiles.set(key, t);
  }
  return t;
}

const Z = 14, N = 2 ** Z;
function cell(px, py) {
  const tx = Math.floor(px / 256), ty = Math.floor(py / 256);
  const h = demTile(Z, tx, ty).h;
  return h === undefined ? undefined : h === null ? SEA : h[(py - ty * 256) * 256 + px - tx * 256];
}

/** 標高（m）。海は SEA、まだ読めていなければ undefined。 */
export function groundRaw(mx, my) {
  const fx = mx * N * 256 - 0.5, fy = my * N * 256 - 0.5, x = Math.floor(fx), y = Math.floor(fy);
  const a = cell(x, y), b = cell(x + 1, y), c = cell(x, y + 1), d = cell(x + 1, y + 1);
  if (a === undefined || b === undefined || c === undefined || d === undefined) return undefined;
  if (a === SEA || b === SEA || c === SEA || d === SEA) {
    return fx - x < 0.5 ? (fy - y < 0.5 ? a : c) : (fy - y < 0.5 ? b : d);
  }
  const u = fx - x, v = fy - y;
  return (a * (1 - u) + b * u) * (1 - v) + (c * (1 - u) + d * u) * v;
}
/** 海を 0 m とした標高。 */
export const ground = (mx, my) => {
  const g = groundRaw(mx, my);
  return g === undefined || g === SEA ? 0 : g;
};
/** [mx, my] の周り [reach]（メルカトル）の標高が読めるまで待つ。 */
export function demReady(mx0, my0, mx1, my1) {
  const jobs = [], e = 1 / N / 200;
  for (let x = Math.floor((mx0 - e) * N); x <= Math.floor((mx1 + e) * N); x++) {
    for (let y = Math.floor((my0 - e) * N); y <= Math.floor((my1 + e) * N); y++) jobs.push(demTile(Z, x, y).wait);
  }
  return Promise.all(jobs);
}

/** 区画の中の点（0〜1）の標高。14 より粗い区画は、その細かさのタイルをそのまま使う。 */
export function coarse(h, u, v) {
  if (!h) return 0;
  const fx = clamp(u * 256 - 0.5, 0, 255), fy = clamp(v * 256 - 0.5, 0, 255);
  const x = Math.min(254, Math.floor(fx)), y = Math.min(254, Math.floor(fy));
  const at = i => h[i] === SEA ? 0 : h[i], i = y * 256 + x, s = fx - x, t = fy - y;
  return (at(i) * (1 - s) + at(i + 1) * s) * (1 - t) + (at(i + 256) * (1 - s) + at(i + 257) * s) * t;
}
