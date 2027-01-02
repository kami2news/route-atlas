// 車両の形。どれもこのアプリのために作ったもので、実在の車両はまねていない。

import {P, Shape, color} from './shape.js';

let L = 9.75; // 車体の半分の長さ。車両ごとに変える
const W = 1.44; // 幅の半分

/** 車体の断面（右下から上を回って左下まで。前から見て左回り）。 */
const SIDE = [[-1.36, 0.95], [-1.43, 1.15], [-W, 1.5], [-W, 2.0], [-W, 2.95], [-1.4, 3.2], [-1.24, 3.43], [-0.9, 3.6], [-0.4, 3.68]];
const SECTION = [...SIDE, ...SIDE.map(([y, z]) => [-y, z]).reverse()];

/** 側面の部品。[s] が +1 なら左。 */
function panel(m, s, x0, x1, z0, z1, k, out = 0.012) {
  const y = (W + out) * s;
  const p = [[x0, y, z0], [x1, y, z0], [x1, y, z1], [x0, y, z1]];
  m.face(s > 0 ? [p[1], p[0], p[3], p[2]] : p, k);
}

function window(m, s, x0, x1, z0, z1) {
  panel(m, s, x0 - 0.06, x1 + 0.06, z0 - 0.06, z1 + 0.06, P.dark, 0.008);
  panel(m, s, x0, x1, z0, z1, P.glass, 0.014);
  // 奥の車内。夜だけ明るい
  panel(m, s, x0 + 0.04, x1 - 0.04, z0 + 0.1, z1 - 0.04, P.cabin.lit, 0.018);
}
P.cabin.lit = color([0.066, 0.062, 0.054], 0.07, 0.15, -9);

function bogie(m, x) {
  for (const s of [-1, 1]) {
    m.box(x - 1.55, x + 1.55, s * 1.0 - 0.12, s * 1.0 + 0.12, 0.42, 0.68, P.under);
    m.box(x - 0.3, x + 0.3, s * 1.0 - 0.2, s * 1.0 + 0.2, 0.6, 0.98, P.dark);
    for (const dx of [-1.05, 1.05]) {
      m.wheel(x + dx, s * 0.56, 0.43, 0.43, 0.13, P.rust, 12);
      m.box(x + dx - 0.2, x + dx + 0.2, s * 1.0 - 0.18, s * 1.0 + 0.18, 0.3, 0.6, P.under);
    }
  }
  m.box(x - 0.25, x + 0.25, -1, 1, 0.45, 0.75, P.under);
}

function pantograph(m, x) {
  for (const s of [-1, 1]) m.box(x - 0.7, x + 0.7, s * 0.55 - 0.03, s * 0.55 + 0.03, 3.85, 3.92, P.grey);
  m.bar([x - 0.6, 0, 3.92], [x + 0.75, 0, 4.5], 0.09, P.dark).bar([x + 0.75, 0, 4.5], [x - 0.15, 0, 5.15], 0.06, P.dark);
  for (const d of [-0.2, 0.1]) m.bar([x + d, -0.85, 5.2], [x + d, 0.85, 5.2], 0.06, P.dark);
  for (const s of [-1, 1]) m.bar([x - 0.05, s * 0.85, 5.2], [x - 0.05, s * 1.05, 5.05], 0.05, P.dark);
}

/** 何も決めていない路線の車両。 */
const PLAIN = {size: 0, nose: 'slant', doors: 4, seat: 'long', paint: 'band', power: 'electric'};
/** 先頭の顔の長さ。 */
const NOSE = {flat: 0.35, slant: 1.35, round: 1.5, bullet: 5.4};

/** 側面の色。下から、すそ・腰・窓下・窓・窓上・肩。 */
function sides(paint) {
  const s = P.steel, b = P.band;
  return {band: [s, s, s, s, s, s], lower: [b, b, s, s, s, s], window: [s, s, b, b, s, s], full: [b, b, b, b, b, b]}[paint];
}
const skinOf = paint => { const a = sides(paint); return [...a, ...Array(5).fill(P.roof), ...[...a].reverse()]; };

/** 鉄道の 1 両。[front] は 1 = 先頭、-1 = 最後尾、0 = 中間、2 = 1 両だけで両方に顔がある。 */
function car(front, panto, d = PLAIN) {
  L = d.size === 1 ? 8.75 : 9.75;
  const m = new Shape(), cut = NOSE[d.nose], paint = sides(d.paint);
  const x0 = front < 0 || front === 2 ? -L + cut : -L, x1 = front > 0 ? L - cut : L;
  const ring = x => SECTION.map(([y, z]) => [x, y, z]);
  m.loft([ring(x0), ring(x1)], skinOf(d.paint), true, true);
  m.face([[x0, -1.36, 0.95], [x0, 1.36, 0.95], [x1, 1.36, 0.95], [x1, -1.36, 0.95]], P.under);
  const cap = (x, s) => { const f = ring(x); m.face(s > 0 ? f.reverse() : f, d.paint === 'full' ? P.band : P.steel); };
  if (front <= 0) cap(x1, 1);
  if (front === 0 || front === 1) cap(x0, -1);

  // 扉。1 枚なら車端、2 枚なら車端寄り、3 枚からは等間隔
  const all = d.doors === 1 ? [-L + 1.9] : d.doors === 2 ? [-L * 0.58, L * 0.58]
      : Array.from({length: d.doors}, (_, i) => ((i + 0.5) / d.doors * 2 - 1) * L * 0.985);
  const doors = all.filter(x => x - 0.8 > x0 + (front === 2 ? 0.2 : 0) && x + 0.8 < x1 - (front > 0 ? 0.2 : 0));
  const light = d.seat === 'recline' ? 1.25 : 1.6; // 座席ごとの小さな窓か、大きな窓か
  const glass = (s, a, b) => {
    const n = Math.round((b - a) / light);
    if (b - a < 0.7) return;
    for (let i = 0; i < Math.max(1, n); i++) {
      const w = (b - a) / Math.max(1, n);
      window(m, s, a + w * i + 0.07, a + w * (i + 1) - 0.07, 1.92, 2.84);
    }
  };
  for (const s of [-1, 1]) {
    if (d.paint === 'band') {
      panel(m, s, x0, x1, 2.97, 3.13, P.band);
      panel(m, s, x0, x1, 1.3, 1.62, P.band);
      panel(m, s, x0, x1, 1.66, 1.72, P.band);
    } else if (d.paint === 'full') {
      panel(m, s, x0, x1, 1.6, 1.68, P.white);
    } else if (d.paint === 'lower') {
      panel(m, s, x0, x1, 1.5, 1.66, P.band);
      panel(m, s, x0, x1, 1.72, 1.77, P.band);
    }
    for (const c of doors) {
      panel(m, s, c - 0.72, c + 0.72, 1.06, 3.06, P.seam, 0.02);
      for (const [a, b] of [[c - 0.68, c - 0.015], [c + 0.015, c + 0.68]]) {
        panel(m, s, a, b, 1.1, 1.5, paint[1], 0.026);
        panel(m, s, a, b, 1.5, 3.02, paint[3], 0.026);
        if (d.paint === 'band') panel(m, s, a, b, 1.3, 1.62, P.band, 0.03);
        panel(m, s, a + 0.12, b - 0.12, 1.92, 2.82, P.glass, 0.032);
        panel(m, s, a + 0.15, b - 0.15, 1.98, 2.78, P.cabin.lit, 0.036);
      }
      panel(m, s, c - 0.12, c + 0.12, 3.1, 3.16, P.amber, 0.03);
    }
    const edge = [x0 - 0.55, ...doors, x1 + (front > 0 ? 0.3 : 0.55)];
    for (let i = 0; i < edge.length - 1; i++) glass(s, edge[i] + 0.93, edge[i + 1] - 0.93);
    for (let x = x0 + 1; x < x1; x += 2.4) panel(m, s, x, x + 0.02, 1.0, 1.28, P.seam, 0.006);
  }
  // 床下と屋根の機器
  const diesel = d.power === 'diesel';
  const r = diesel ? [[-4.4, -1.2, P.dark], [-0.9, 0.9, P.under], [1.3, 4.4, P.dark]]
      : [[-4.6, -2.6, P.under], [-2.3, -0.4, P.dark], [-0.1, 1.9, P.under], [2.2, 4.6, P.dark]];
  for (const [a, b, k] of r) for (const s of [-1, 1]) m.box(a, b, s * 0.85 - 0.45, s * 0.85 + 0.45, diesel ? 0.28 : 0.35, 0.97, k);
  for (const x of [-5.2, 0, 5.2]) {
    if (panto && x > 0 || x - 1.5 < x0 || x + 1.5 > x1) continue;
    m.box(x - 1.5, x + 1.5, -0.95, 0.95, 3.6, 3.94, P.grey, P.roof);
    for (const q of [-0.7, 0.7]) m.box(x + q - 0.4, x + q + 0.4, -0.4, 0.4, 3.94, 3.97, P.dark);
  }
  if (diesel) for (const s of [-1, 1]) m.box(2.3, 2.7, s * 0.9 - 0.14, s * 0.9 + 0.14, 3.5, 4.0, P.dark);
  if (panto && !diesel) pantograph(m, 5.2);
  const bogies = L - 2.95;
  bogie(m, -bogies);
  bogie(m, bogies);
  if (front <= 0) m.box(L, L + 0.25, -0.95, 0.95, 1.05, 3.3, P.rubber);
  if (front === 0 || front === 1) m.box(-L - 0.25, -L, -0.95, 0.95, 1.05, 3.3, P.rubber);
  if (front) nose(m, Math.min(1, front), d);
  if (front === 2) nose(m, -1, d);
  return m.geometry();
}

/** 遠くの 1 両。窓と帯だけの簡単な形。 */
function plainCar(d = PLAIN) {
  L = d.size === 1 ? 8.75 : 9.75;
  const m = new Shape(), few = [[-1.38, 0.9], [-W, 1.5], [-W, 2.95], [-1.1, 3.5], [0, 3.7], [1.1, 3.5], [W, 2.95], [W, 1.5], [1.38, 0.9]];
  const s = sides(d.paint);
  m.loft([few.map(([y, z]) => [-L, y, z]), few.map(([y, z]) => [L, y, z])], [s[0], s[3], s[4], P.roof, P.roof, s[4], s[3], s[0]], false, true);
  for (const k of [-1, 1]) {
    if (d.paint === 'band') panel(m, k, -L, L, 1.3, 1.65, P.band);
    panel(m, k, -L, L, 1.95, 2.82, P.cabin.lit);
    m.box(k * (L - 2.95) - 1.5, k * (L - 2.95) + 1.5, -1, 1, 0.1, 0.9, P.under);
  }
  for (const x of [-L, L]) m.box(x - 0.02, x + 0.02, -1.2, 1.2, 1, 3.2, P.dark);
  return m.geometry();
}

/** 先頭の顔。前を x の正の向きに作ってから、最後尾なら裏返す。 */
function nose(m, f, d) {
  const n = new Shape();
  ({flat: flatNose, slant: slantNose, round: roundNose, bullet: bulletNose})[d.nose](n, L - NOSE[d.nose], f > 0 ? P.lamp : P.tail, d);
  m.add(n, 0, 0, 0, f > 0 ? 0 : Math.PI);
}

/** 少し傾いた大きな窓と、細い灯り。 */
function slantNose(n, a, lamp) {
  const at = (x, w, lift) => SECTION.map(([y, z]) => [x, y * w, z > 3 ? z - lift : z]);
  const k = [P.steel, P.steel, P.band, P.band, P.band, P.band, P.roof, P.roof, P.roof, P.roof, P.roof, P.band, P.band, P.band, P.band, P.steel, P.steel];
  // 上ほど後ろへ傾ける
  const lean = (ring, x0) => ring.map(([x, y, z]) => [x - Math.max(0, z - 1.5) * 0.24 * x0, y, z]);
  const rings = [at(a, 1, 0), lean(at(a + 0.75, 0.985, 0.02), 0.5), lean(at(a + 1.2, 0.93, 0.08), 1), lean(at(a + 1.32, 0.86, 0.16), 1.05)];
  n.loft(rings, k, true, true);
  n.face([...rings[3]].reverse(), P.band);
  const face = (y0, y1, z0, z1, p, out) => {
    const x = z => a + 1.32 - Math.max(0, z - 1.5) * 0.252 + out;
    n.face([[x(z0), y0, z0], [x(z0), y1, z0], [x(z1), y1, z1], [x(z1), y0, z1]], p);
  };
  face(-1.16, 1.16, 1.78, 3.3, P.glass, 0.015);
  face(-0.5, 0.5, 2.98, 3.2, P.dark, 0.02);
  face(-0.44, 0.44, 3.02, 3.16, P.amber, 0.03);
  face(-1.1, 1.1, 1.0, 1.24, P.dark, 0.012);
  for (const s of [-1, 1]) {
    const y = s * 0.88;
    face(y - 0.23, y + 0.23, 1.5, 1.72, P.dark, 0.012);
    face(y - 0.19, y + 0.19, 1.57, 1.68, lamp, 0.03);
  }
  n.bar([a + 1.15, 0.35, 1.84], [a + 1.0, -0.25, 2.5], 0.035, P.rubber);
  skirt(n, a, a + 1.25);
}

/** 排障器と連結器。 */
function skirt(n, a, b) {
  n.box(a, b, -1.28, 1.28, 0.38, 0.97, P.dark);
  n.box(b - 0.05, b + 0.45, -0.16, 0.16, 0.72, 0.98, P.under);
}

/** まっすぐな顔。窓が 3 つで、まん中は通り抜けの扉。 */
function flatNose(n, a, lamp, d) {
  const at = (x, w) => SECTION.map(([y, z]) => [x, y * w, z]), x = a + 0.35;
  n.loft([at(a, 1), at(a + 0.22, 1), at(x, 0.955)], skinOf(d.paint), true, true);
  n.face(at(x, 0.955).reverse(), d.paint === 'full' ? P.band : P.steel);
  const face = (y0, y1, z0, z1, p, out) => n.face([[x + out, y0, z0], [x + out, y1, z0], [x + out, y1, z1], [x + out, y0, z1]], p);
  face(-1.3, 1.3, 1.25, 1.62, P.band, 0.006);
  for (const s of [-1, 1]) {
    face(Math.min(s * 0.5, s * 1.22), Math.max(s * 0.5, s * 1.22), 1.95, 2.95, P.dark, 0.008);
    face(Math.min(s * 0.55, s * 1.17), Math.max(s * 0.55, s * 1.17), 2.0, 2.9, P.glass, 0.014);
    n.tube([[x - 0.02, 0.15, s * 0.9, 1.42], [x + 0.06, 0.15, s * 0.9, 1.42], [x + 0.06, 0.001, s * 0.9, 1.42]], P.grey, 12);
    n.tube([[x + 0.05, 0.11, s * 0.9, 1.42], [x + 0.07, 0.11, s * 0.9, 1.42], [x + 0.075, 0.001, s * 0.9, 1.42]], lamp, 12);
    n.bar([x + 0.03, s * 0.44, 1.05], [x + 0.03, s * 0.44, 3.05], 0.04, P.seam);
  }
  face(-0.36, 0.36, 1.05, 3.0, P.steel, 0.02);
  face(-0.27, 0.27, 1.98, 2.88, P.glass, 0.03);
  face(-0.55, 0.55, 3.12, 3.38, P.dark, 0.01);
  face(-0.48, 0.48, 3.16, 3.34, P.amber, 0.02);
  skirt(n, a - 0.3, x - 0.02);
}

/** 丸い顔。左右へ回り込む大きな 2 枚窓。 */
function roundNose(n, a, lamp, d) {
  const long = 1.5, steps = 7, rings = [];
  for (let i = 0; i <= steps; i++) {
    const t = i / steps * 0.94, w = Math.sqrt(1 - t * t * 0.86);
    rings.push(SECTION.map(([y, z]) => {
      const u = Math.max(0, (z - 2.1) / 1.6);
      return [a + long * t - Math.max(0, t - 0.35) * u * u * 0.9, y * w, z > 2.9 ? 2.9 + (z - 2.9) * Math.sqrt(1 - t * t * 0.55) : z];
    }));
  }
  const base = skinOf(d.paint);
  const look = (r, i) => i === 3 || i === 13 ? (r >= 2 ? P.glass : base[i]) : i === 2 || i === 14 || i === 1 || i === 15 ? P.band : base[i];
  n.loft(rings, look, true, true);
  const end = rings[steps], x = end[0][0], e = (y0, y1, z0, z1, p, out) => n.face([[x + out, y0, z0], [x + out, y1, z0], [x + out - 0.1, y1, z1], [x + out - 0.1, y0, z1]], p);
  n.face([...end].reverse(), P.band);
  const w = Math.abs(end[3][1]) * 0.98;
  e(-w, w, 2.0, 2.95, P.glass, 0.02);
  e(-0.03, 0.03, 2.0, 2.95, P.steel, 0.035);
  n.tube([[x - 0.35, 0.17, 0, 3.2], [x - 0.12, 0.17, 0, 3.2], [x - 0.1, 0.13, 0, 3.2], [x - 0.1, 0.001, 0, 3.2]], P.grey, 14);
  for (const s of [-1, 1]) {
    n.tube([[x - 0.3, 0.16, s * 0.6, 1.5], [x + 0.06, 0.16, s * 0.6, 1.5], [x + 0.065, 0.001, s * 0.6, 1.5]], P.grey, 14);
    n.tube([[x + 0.05, 0.12, s * 0.6, 1.5], [x + 0.08, 0.12, s * 0.6, 1.5], [x + 0.085, 0.001, s * 0.6, 1.5]], lamp, 14);
  }
  skirt(n, a, x - 0.1);
}

/** 長く低い鼻。窓は途中の斜めの面に付く。 */
function bulletNose(n, a, lamp, d) {
  const long = NOSE.bullet, steps = 14, rings = [];
  for (let i = 0; i <= steps; i++) {
    const t = i / steps, w = Math.sqrt(Math.max(0.02, 1 - t ** 2.6 * 0.93)), h = 1 - 0.69 * (t * t * (3 - 2 * t));
    rings.push(SECTION.map(([y, z]) => [a + long * t, y * w, 0.95 + (z - 0.95) * h]));
  }
  // 先の丸み
  const tip = rings[steps];
  for (const [x, k] of [[0.09, 0.8], [0.14, 0.45]]) rings.push(tip.map(([, y, z]) => [a + long + x, y * k, 1.3 + (z - 1.3) * k]));
  const base = skinOf(d.paint);
  // 肩から上だけを、運転席の窓にする
  n.loft(rings, (r, i) => r >= 4 && r < 8 && i >= 4 && i <= 12 ? P.glass : i >= 5 && i <= 11 ? (r < 4 ? base[i] : d.paint === 'band' ? P.white : P.band) : d.paint === 'band' && i !== 1 && i !== 15 ? P.steel : i === 1 || i === 15 ? P.band : base[i], true, true);
  n.face([...rings[steps + 2]].reverse(), P.band);
  for (const s of [-1, 1]) {
    const q = [[10, 3], [11, 3]].map(([r, i]) => rings[r][s > 0 ? SECTION.length - 1 - i : i]);
    const [p, o] = q;
    n.bar([p[0], p[1] + s * 0.02, p[2] + 0.03], [o[0], o[1] + s * 0.02, o[2] + 0.03], 0.13, lamp);
  }
  n.face([[a, -1.36, 0.95], [a, 1.36, 0.95], [a + long, 0.35, 0.95], [a + long, -0.35, 0.95]], P.under);
  n.box(a, a + long * 0.72, -1.15, 1.15, 0.36, 0.96, P.dark);
}

/** 低い床の路面電車 1 両（長さは 1.1 倍で使う）。 */
function tram(front) {
  const m = new Shape(), h = 9.4;
  const sec = [[-1.1, 0.28], [-1.2, 0.5], [-1.22, 1.2], [-1.2, 2.6], [-1.05, 3.05], [-0.5, 3.2]];
  const all = [...sec, ...sec.map(([y, z]) => [-y, z]).reverse()];
  const ring = (x, w = 1, cut = 0) => all.map(([y, z]) => [x - Math.max(0, z - 1) * cut, y * w, z]);
  const k = [P.white, P.band, P.white, P.white, P.roof, P.roof, P.roof, P.white, P.white, P.band, P.white];
  const x1 = front > 0 ? h - 1.6 : h, x0 = front < 0 ? -h + 1.6 : -h;
  m.loft([ring(x0), ring(x1)], k, true, true);
  const cap = (n) => n.loft([ring(h - 1.6), ring(h - 0.9, 0.96, 0.1), ring(h - 0.3, 0.84, 0.3), ring(h, 0.6, 0.42)], k, true, true).face(ring(h, 0.6, 0.42).reverse(), P.glass);
  if (front) {
    const n = cap(new Shape());
    for (const s of [-1, 1]) n.box(h - 0.35, h - 0.12, s * 0.72 - 0.12, s * 0.72 + 0.12, 0.75, 0.92, front > 0 ? P.lamp : P.tail);
    m.add(n, 0, 0, 0, front > 0 ? 0 : Math.PI);
  }
  for (const s of [-1, 1]) {
    const y = 1.235 * s, put = (a, b, z0, z1, p, o) => {
      const q = [[a, y + o * s, z0], [b, y + o * s, z0], [b, y + o * s, z1], [a, y + o * s, z1]];
      m.face(s > 0 ? [q[1], q[0], q[3], q[2]] : q, p);
    };
    put(x0 + 0.1, x1 - 0.1, 1.15, 2.55, P.glass, 0);
    for (let x = x0 + 0.5; x < x1 - 1.5; x += 1.7) put(x, x + 1.5, 1.3, 2.45, P.cabin.lit, 0.01);
    for (const d of [-4.5, 4.5]) put(d - 0.65, d + 0.65, 0.35, 2.55, P.glass, 0.012);
  }
  m.box(-4, 4, -0.9, 0.9, 3.15, 3.5, P.grey, P.roof);
  for (const x of [-5.5, 5.5]) m.box(x - 1.3, x + 1.3, -1.05, 1.05, 0.08, 0.4, P.dark);
  if (front >= 0) m.bar([5, 0, 3.3], [6, 0, 4.2], 0.07, P.dark).bar([6, 0, 4.2], [5.2, 0, 5.1], 0.05, P.dark).bar([5.2, -0.8, 5.15], [5.2, 0.8, 5.15], 0.05, P.dark);
  return m.geometry();
}

/** バス。[part] は 連節バスの 'front'・'rear'、ほかは 'one'。 */
function bus(d = {size: 0, doors: 2, paint: 'band'}, part = 'one') {
  const tour = d.size === 2, rear = part === 'rear', back = part !== 'front';
  const m = new Shape(), h = rear ? 3.6 : tour ? 5.95 : 5.35, up = tour ? 0.36 : 0;
  const sec = [[-1.2, 0.3], [-1.25, 0.6], [-1.25, 2.6 + up], [-1.16, 2.9 + up], [-0.9, 3.02 + up]];
  const all = [...sec, ...sec.map(([y, z]) => [-y, z]).reverse()];
  const ring = (x, w = 1, cut = 0) => all.map(([y, z]) => [x - Math.max(0, z - 1.2) * cut, y * w, z]);
  const body = d.paint === 'full' ? P.band : P.white, k = [P.band, body, body, P.white, P.white, P.white, body, body, P.band];
  m.loft(rear ? [ring(-h + 0.1, 0.97), ring(-h + 0.35), ring(h)] : [ring(-h + 0.1, back ? 0.97 : 1), ring(-h + 0.35), ring(h - 0.5), ring(h - 0.1, 0.98, 0.06), ring(h, 0.93, 0.08)], k, true, true);
  m.face((rear ? ring(h) : ring(h, 0.93, 0.08)).reverse(), body).face(ring(-h + 0.1, back ? 0.97 : 1), body);
  m.face([[-h, -1.2, 0.32], [-h, 1.2, 0.32], [h, 1.2, 0.32], [h, -1.2, 0.32]], P.under);
  const x = z => h - Math.max(0, z - 1.2) * 0.08 + 0.015;
  const face = (y0, y1, z0, z1, p, o = 0) => m.face([[x(z0) + o, y0, z0], [x(z0) + o, y1, z0], [x(z1) + o, y1, z1], [x(z1) + o, y0, z1]], p);
  if (!rear) {
    face(-1.1, 1.1, 1.15, 2.5 + up, P.glass);
    face(-0.95, 0.95, 2.56 + up, 2.86 + up, P.dark);
    face(-0.8, 0.8, 2.6 + up, 2.82 + up, P.amber, 0.01);
  } else m.box(h, h + 1.5, -1.1, 1.1, 0.5, 2.85, P.rubber); // 連節のほろ
  for (const s of [-1, 1]) {
    if (!rear) face(Math.min(s * 0.75, s * 1.05), Math.max(s * 0.75, s * 1.05), 0.62, 0.82, P.lamp, 0.01);
    if (back) m.box(-h + 0.06, -h + 0.11, s * 1 - 0.1, s * 1 + 0.1, 0.9, 1.3, P.tail);
    const y = 1.262 * s, put = (a, b, z0, z1, p, o = 0) => {
      const q = [[a, y + o * s, z0], [b, y + o * s, z0], [b, y + o * s, z1], [a, y + o * s, z1]];
      m.face(s > 0 ? [q[1], q[0], q[3], q[2]] : q, p);
    };
    const low = tour ? 1.55 : 1.3;
    if (d.paint === 'lower') put(-h + 0.35, h - 0.3, 0.6, 1.25, P.band, 0.002);
    if (d.paint === 'window') put(-h + 0.35, h - 0.3, 1.2, 2.6 + up, P.band, -0.006);
    put(-h + 0.5, h - 0.45, low, 2.5 + up, P.glass);
    for (let a = -h + 0.6; a < h - 1.6; a += 1.5) put(a, a + 1.38, low + 0.08, 2.44 + up, P.cabin.lit, 0.008);
    if (d.paint === 'band') put(-h + 0.3, h - 0.3, 0.95, 1.12, P.band, 0.004);
    // 乗り口は左
    const doors = rear ? (d.doors > 2 ? [0.6] : []) : [h - 1.45, -0.9, -h + 1.5].slice(0, part === 'front' ? Math.min(2, d.doors) : d.doors);
    if (s > 0) for (const c of doors) put(c - 0.6, c + 0.6, 0.38, 2.5, P.glass, 0.012);
    for (const a of rear ? [-1.0] : part === 'front' ? [-2.6, 2.7] : [-3.1, h - 2.35]) {
      m.wheel(a, s * 1.12, 0.48, 0.48, 0.3, P.rubber, 16).wheel(a, s * 1.14, 0.48, 0.26, 0.3, P.steel, 12);
    }
    if (!rear) m.box(h - 0.05, h + 0.3, s * 1.3 - 0.07, s * 1.3 + 0.07, 1.9, 2.3, P.dark);
  }
  if (back) m.face([[-h + 0.07, 1.05, 1.5], [-h + 0.07, -1.05, 1.5], [-h + 0.07, -1.05, 2.5], [-h + 0.07, 1.05, 2.5]], P.glass);
  m.box(rear ? -1.5 : -2.6, rear ? 1 : 1.2, -0.85, 0.85, 3.0 + up, 3.2 + up, P.white);
  return m.geometry();
}

/** 前から後ろへ薄くなる板（翼）。[root]・[tip] は [前の x, 後ろの x, y, z, 厚さ]。 */
function wing(m, root, tip, k) {
  const sec = ([f, b, y, z, t]) => [[f, 0], [f - (f - b) * 0.25, 1], [b, 0.05], [f - (f - b) * 0.3, -0.45]].map(([x, h]) => [x, y, z + h * t]);
  const a = sec(root), b = sec(tip), left = tip[2] > root[2] || tip[3] > root[3] + 2;
  for (let i = 0; i < 4; i++) {
    const j = (i + 1) % 4, q = [a[i], a[j], b[j], b[i]];
    m.face(left ? q.reverse() : q, k);
  }
  m.face(left ? [...b].reverse() : b, k);
}

function plane(d = {size: 1, paint: 'band'}) {
  const m = new Shape(), prop = d.size === 0, body = d.paint === 'full' ? P.band : P.white;
  m.tube([[-19.4, 0.12, 0, 5.35], [-18, 0.55, 0, 5.15], [-14, 1.35, 0, 4.7], [-9.5, 1.9, 0, 4.28], [-6, 2.02, 0, 4.15], [13, 2.02, 0, 4.15],
    [15.4, 1.85, 0, 4.06], [17, 1.5, 0, 3.92], [18.2, 1.0, 0, 3.78], [18.9, 0.5, 0, 3.68], [19.15, 0.05, 0, 3.64]], body, 28);
  const metal = color([0.78, 0.8, 0.82], 0.35, 0.4);
  for (const s of [-1, 1]) {
    wing(m, [5.6, -2.6, 1.4 * s, 3.1, 0.62], [-1.6, -4.1, 8.6 * s, 3.55, 0.3], metal);
    wing(m, [-1.6, -4.1, 8.6 * s, 3.55, 0.3], [-5.3, -6.5, 17 * s, 4.15, 0.12], metal);
    wing(m, [-5.3, -6.5, 17 * s, 4.15, 0.12], [-6.5, -7.2, 17.5 * s, 6.1, 0.05], P.band); // 翼端の小さな翼
    wing(m, [-14.2, -17.2, 0.6 * s, 5.2, 0.25], [-17.4, -18.7, 6.4 * s, 5.75, 0.1], metal);
    const y = 5.6 * s;
    if (d.paint === 'window' || d.paint === 'lower') { // 窓の下の帯
      const z = d.paint === 'window' ? 3.95 : 3.1, w = Math.sqrt(2.04 ** 2 - (z - 4.15) ** 2) * s, w2 = Math.sqrt(2.04 ** 2 - (z + 0.3 - 4.15) ** 2) * s;
      const q = [[-6, w * 1.004, z], [13, w * 1.004, z], [13, w2 * 1.004, z + 0.3], [-6, w2 * 1.004, z + 0.3]];
      m.face(s > 0 ? [q[1], q[0], q[3], q[2]] : q, P.band);
    }
    if (prop) { // プロペラ。回っているように、薄い円で見せる
      m.tube([[-1.6, 0.25, y, 3.0], [0.5, 0.62, y, 3.0], [4.6, 0.55, y, 3.0], [5.3, 0.12, y, 3.0]], body, 16);
      for (let i = 0; i < 6; i++) { const q = Math.PI * i / 3; m.bar([5.0, y, 3.0], [5.0, y + Math.cos(q) * 2.1, 3.0 + Math.sin(q) * 2.1], 0.16, P.dark); }
    } else {
    m.tube([[-0.6, 0.45, y, 2.0], [0.6, 0.78, y, 2.05], [2.6, 1.05, y, 2.1], [4.6, 1.08, y, 2.1], [5.1, 0.98, y, 2.1]], P.white, 20);
    m.tube([[3.9, 0.92, y, 2.1], [4.0, 0.1, y, 2.1]], P.dark, 16).tube([[5.1, 0.98, y, 2.1], [4.6, 0.9, y, 2.1], [4.0, 0.88, y, 2.1]], P.dark, 16);
    m.box(0.2, 3.2, y - 0.12, y + 0.12, 2.9, 3.5, metal);
    }
    // 客室の窓と扉
    for (let x = -11; x < 13.2; x += 0.55) {
      if (Math.abs(x - 2) < 0.5) continue;
      const r = x < -9.5 ? 1.75 : 2.03, z = 4.55, yy = Math.sqrt(Math.max(0, r * r - 0.16)) * s, yb = Math.sqrt(Math.max(0, r * r - 0.5)) * s;
      const q = [[x, yy, z - 0.15], [x + 0.26, yy, z - 0.15], [x + 0.26, yb, z + 0.2], [x, yb, z + 0.2]];
      m.face(s > 0 ? [q[1], q[0], q[3], q[2]] : q, P.cabin.lit);
    }
    m.box(-5.9, -5.7, s * 17 - 0.1, s * 17 + 0.1, 4.2, 4.35, s > 0 ? P.tail : color([0.1, 1, 0.3], 0.3, 0, 4));
  }
  // 垂直尾翼。路線の色を塗る
  const fin = (x0, x1, z, t) => [[x0, 0, z], [x0 - (x0 - x1) * 0.3, t, z], [x1, 0, z], [x0 - (x0 - x1) * 0.3, -t, z]];
  const a = fin(-12.2, -17.4, 5.7, 0.2), b = fin(-16.9, -19.3, 11.9, 0.08);
  for (let i = 0; i < 4; i++) {
    const j = (i + 1) % 4;
    m.face([a[j], a[i], b[i], b[j]], P.band);
  }
  m.face([...b].reverse(), P.band);
  // 操縦席の窓
  for (const s of [-1, 1]) {
    const q = [[17.35, 0.06 * s, 4.95], [16.6, 1.15 * s, 4.78], [16.25, 1.05 * s, 5.2], [16.75, 0.06 * s, 5.45]];
    m.face(s > 0 ? q : [...q].reverse(), P.glass);
  }
  return m.geometry();
}

function auto(kind) {
  const m = new Shape(), tall = kind === 'van', truck = kind === 'truck';
  const h = truck ? 3.2 : 2.15, w = truck ? 1.05 : 0.86, k = color([1, 1, 1], 0.25, 0.3, 0, 1);
  const low = y => [[-h, y, 0.3], [h, y, 0.3], [h, y, truck ? 1.1 : 0.82], [h - 1.0, y, truck ? 1.2 : 0.95], [-h, y, truck ? 1.1 : 0.98]];
  const band = (p, q) => { for (let i = 0; i < p.length; i++) { const j = (i + 1) % p.length; m.face([p[j], p[i], q[i], q[j]], k); } };
  const right = low(-w), left = low(w);
  m.face(right, k).face([...left].reverse(), k);
  band(left, right);
  const roof = truck ? 2.2 : tall ? 1.8 : 1.45, back = truck ? 0.9 : tall ? -h + 0.1 : -h + 0.75, front = truck ? h - 0.1 : h - 1.1;
  const rw = w - 0.14, z0 = truck ? 1.1 : 0.94;
  const b = [[back, w - 0.03, z0], [front, w - 0.03, z0], [front, -w + 0.03, z0], [back, -w + 0.03, z0]];
  const t = [[back + (tall || truck ? 0.1 : 0.45), rw, roof], [front - (truck ? 0.3 : 0.75), rw, roof], [front - (truck ? 0.3 : 0.75), -rw, roof], [back + (tall || truck ? 0.1 : 0.45), -rw, roof]];
  for (let i = 0; i < 4; i++) { const j = (i + 1) % 4; m.face([b[j], b[i], t[i], t[j]], P.glass); }
  m.face([t[0], t[3], t[2], t[1]], k);
  if (truck) m.box(-h, 0.8, -1.1, 1.1, 0.75, 2.75, P.white);
  for (const s of [-1, 1]) {
    for (const x of [-h + 0.75, h - 0.75]) m.wheel(x, s * (w - 0.08), 0.32, 0.32, 0.2, P.rubber, 10);
    m.box(h - 0.02, h + 0.03, s * 0.6 - 0.16, s * 0.6 + 0.16, 0.6, 0.74, color([1, 0.97, 0.88], 0.3, 0, -9));
    m.box(-h - 0.03, -h + 0.02, s * 0.62 - 0.16, s * 0.62 + 0.16, 0.66, 0.82, color([0.6, 0.03, 0.02], 0.3, 0, -5));
  }
  return m.geometry();
}

function person() {
  const m = new Shape(), skin = color([0.75, 0.56, 0.44], 0.7), hair = color([0.05, 0.04, 0.035], 0.7);
  const cloth = color([1, 1, 1], 0.9, 0, 0, 1);
  m.box(-0.1, 0.1, 0.02, 0.16, 0, 0.8, color([0.1, 0.11, 0.15], 0.9)).box(-0.1, 0.1, -0.16, -0.02, 0, 0.8, color([0.1, 0.11, 0.15], 0.9));
  m.box(-0.13, 0.13, -0.21, 0.21, 0.78, 1.38, cloth).box(-0.08, 0.08, 0.21, 0.29, 0.8, 1.34, cloth).box(-0.08, 0.08, -0.29, -0.21, 0.8, 1.34, cloth);
  m.box(-0.1, 0.11, -0.09, 0.09, 1.41, 1.6, skin).box(-0.12, 0.09, -0.1, 0.1, 1.55, 1.68, hair);
  return m.geometry();
}

export const MODELS = {
  sedan: () => auto('sedan'), van: () => auto('van'), truck: () => auto('truck'), person,
};

/** 路線の車両。形が同じなら同じ [key] になる。[make] は部品ごとの形を作る関数。 */
export function fleetOf(line) {
  const d = line.design;
  if (line.mode === 'rail') {
    if (line.small) return {key: 'tram', long: 19, make: {head: () => tram(1), tail: () => tram(-1)}};
    const v = {...PLAIN, ...d};
    return {
      key: `rail${line.cars === 1 ? 1 : ''}${JSON.stringify([v.size, v.nose, v.doors, v.seat === 'recline', v.paint, v.power])}`, long: v.size === 1 ? 18 : 20,
      make: {far: () => plainCar(v), head: () => line.cars === 1 ? car(2, true, v) : car(1, false, v), middle: () => car(0, false, v), power: () => car(0, true, v), tail: () => car(-1, false, v)},
    };
  }
  if (line.mode === 'bus') {
    const v = {size: 0, doors: 2, paint: 'band', ...d}, key = `bus${JSON.stringify([v.size, v.doors, v.paint])}`;
    return v.size === 1 ? {key, make: {front: () => bus(v, 'front'), rear: () => bus(v, 'rear')}} : {key, make: {one: () => bus(v)}};
  }
  const v = {size: 1, paint: 'band', ...d};
  return {key: `air${v.size}${v.paint}`, scale: [0.72, 1, 1.72][v.size], make: {one: () => plane(v)}};
}
