// 車両の形。どれもこのアプリのために作ったもので、実在の車両はまねていない。

import {P, Shape, color} from './shape.js';

const L = 9.75, W = 1.44; // 車体の半分の長さと幅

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

/** 通勤形の電車 1 両。[front] は 1 = 先頭、-1 = 最後尾、0 = 中間。 */
function car(front, panto) {
  const m = new Shape();
  const x0 = front < 0 ? -L + 1.35 : -L, x1 = front > 0 ? L - 1.35 : L;
  const ring = x => SECTION.map(([y, z]) => [x, y, z]);
  const skin = [P.steel, P.steel, P.steel, P.steel, P.steel, P.steel, P.roof, P.roof, P.roof, P.roof, P.roof, P.steel, P.steel, P.steel, P.steel, P.steel, P.steel];
  m.loft([ring(x0), ring(x1)], skin, true, true);
  m.face([[x0, -1.36, 0.95], [x0, 1.36, 0.95], [x1, 1.36, 0.95], [x1, -1.36, 0.95]], P.under);
  const cap = (x, s) => { const f = ring(x); m.face(s > 0 ? f.reverse() : f, P.steel); };
  if (front <= 0) cap(x1, 1);
  if (front >= 0) cap(x0, -1);

  const doors = [-7.2, -2.4, 2.4, 7.2].filter(x => x - 0.8 > x0 && x + 0.8 < x1 - (front > 0 ? 0.2 : 0));
  for (const s of [-1, 1]) {
    panel(m, s, x0, x1, 2.97, 3.13, P.band);
    panel(m, s, x0, x1, 1.3, 1.62, P.band);
    panel(m, s, x0, x1, 1.66, 1.72, P.band);
    for (const d of doors) {
      panel(m, s, d - 0.72, d + 0.72, 1.06, 3.06, P.seam, 0.02);
      for (const [a, b] of [[d - 0.68, d - 0.015], [d + 0.015, d + 0.68]]) {
        panel(m, s, a, b, 1.1, 3.02, P.steel, 0.026);
        panel(m, s, a, b, 1.3, 1.62, P.band, 0.03);
        panel(m, s, a + 0.12, b - 0.12, 1.92, 2.82, P.glass, 0.032);
        panel(m, s, a + 0.15, b - 0.15, 1.98, 2.78, P.cabin.lit, 0.036);
      }
      panel(m, s, d - 0.12, d + 0.12, 3.1, 3.16, P.amber, 0.03);
    }
    for (let i = 0; i < doors.length - 1; i++) {
      const a = doors[i] + 1.0, b = doors[i + 1] - 1.0;
      if (b - a > 3.2) continue;
      window(m, s, a, (a + b) / 2 - 0.05, 1.92, 2.84);
      window(m, s, (a + b) / 2 + 0.05, b, 1.92, 2.84);
    }
    if (x1 - doors.at(-1) > 2) window(m, s, doors.at(-1) + 1.0, x1 - 0.45, 1.92, 2.84);
    if (doors[0] - x0 > 2) window(m, s, x0 + 0.45, doors[0] - 1.0, 1.92, 2.84);
    for (let x = x0 + 1; x < x1; x += 2.4) panel(m, s, x, x + 0.02, 1.0, 1.28, P.seam, 0.006);
  }
  // 床下と屋根の機器
  const r = [[-4.6, -2.6, P.under], [-2.3, -0.4, P.dark], [-0.1, 1.9, P.under], [2.2, 4.6, P.dark]];
  for (const [a, b, k] of r) for (const s of [-1, 1]) m.box(a, b, s * 0.85 - 0.45, s * 0.85 + 0.45, 0.35, 0.97, k);
  for (const x of [-5.2, 0, 5.2]) {
    if (panto && x > 0) continue;
    m.box(x - 1.5, x + 1.5, -0.95, 0.95, 3.6, 3.94, P.grey, P.roof);
    for (const d of [-0.7, 0.7]) m.box(x + d - 0.4, x + d + 0.4, -0.4, 0.4, 3.94, 3.97, P.dark);
  }
  if (panto) pantograph(m, 5.2);
  bogie(m, -6.8);
  bogie(m, 6.8);
  if (front <= 0) m.box(L, L + 0.25, -0.95, 0.95, 1.05, 3.3, P.rubber);
  if (front >= 0) m.box(-L - 0.25, -L, -0.95, 0.95, 1.05, 3.3, P.rubber);
  if (front) nose(m, front);
  return m.geometry();
}

/** 遠くの 1 両。窓と帯だけの簡単な形。 */
function plainCar() {
  const m = new Shape(), few = [[-1.38, 0.9], [-W, 1.5], [-W, 2.95], [-1.1, 3.5], [0, 3.7], [1.1, 3.5], [W, 2.95], [W, 1.5], [1.38, 0.9]];
  m.loft([few.map(([y, z]) => [-L, y, z]), few.map(([y, z]) => [L, y, z])], [P.steel, P.steel, P.steel, P.roof, P.roof, P.steel, P.steel, P.steel], false, true);
  for (const s of [-1, 1]) {
    panel(m, s, -L, L, 1.3, 1.65, P.band);
    panel(m, s, -L, L, 1.95, 2.82, P.cabin.lit);
    m.box(s * 6.8 - 1.5, s * 6.8 + 1.5, -1, 1, 0.1, 0.9, P.under);
  }
  for (const x of [-L, L]) m.box(x - 0.02, x + 0.02, -1.2, 1.2, 1, 3.2, P.dark);
  return m.geometry();
}

/** 先頭の顔。少し傾いた大きな窓と、細い灯り。 */
function nose(m, f) {
  const n = new Shape();
  const at = (x, w, lift) => SECTION.map(([y, z]) => [x, y * w, z > 3 ? z - lift : z]);
  const a = L - 1.35;
  const k = [P.steel, P.steel, P.band, P.band, P.band, P.band, P.roof, P.roof, P.roof, P.roof, P.roof, P.band, P.band, P.band, P.band, P.steel, P.steel];
  // 上ほど後ろへ傾ける
  const lean = (ring, x0) => ring.map(([x, y, z]) => [x - Math.max(0, z - 1.5) * 0.24 * x0, y, z]);
  const rings = [at(a, 1, 0), lean(at(a + 0.75, 0.985, 0.02), 0.5), lean(at(a + 1.2, 0.93, 0.08), 1), lean(at(a + 1.32, 0.86, 0.16), 1.05)];
  n.loft(rings, k, true, true);
  const end = rings[3];
  n.face([...end].reverse(), P.band);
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
    face(Math.min(y, y + 0.02) - 0.22, Math.max(y, y + 0.02) + 0.22, 1.5, 1.72, P.dark, 0.012);
    face(y - 0.19, y + 0.19, 1.57, 1.68, f > 0 ? P.lamp : P.tail, 0.03);
  }
  n.bar([a + 1.15, 0.35, 1.84], [a + 1.0, -0.25, 2.5], 0.035, P.rubber);
  n.box(a, a + 1.25, -1.28, 1.28, 0.38, 0.97, P.dark);
  n.box(a + 1.2, a + 1.7, -0.16, 0.16, 0.72, 0.98, P.under);
  m.add(n, 0, 0, 0, f > 0 ? 0 : Math.PI);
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

function bus() {
  const m = new Shape(), h = 5.35;
  const sec = [[-1.2, 0.3], [-1.25, 0.6], [-1.25, 2.6], [-1.16, 2.9], [-0.9, 3.02]];
  const all = [...sec, ...sec.map(([y, z]) => [-y, z]).reverse()];
  const ring = (x, w = 1, cut = 0) => all.map(([y, z]) => [x - Math.max(0, z - 1.2) * cut, y * w, z]);
  const k = [P.band, P.white, P.white, P.white, P.white, P.white, P.white, P.white, P.band];
  m.loft([ring(-h + 0.1, 0.97), ring(-h + 0.35), ring(h - 0.5), ring(h - 0.1, 0.98, 0.06), ring(h, 0.93, 0.08)], k, true, true);
  m.face(ring(h, 0.93, 0.08).reverse(), P.white).face(ring(-h + 0.1, 0.97), P.white);
  m.face([[-h, -1.2, 0.32], [-h, 1.2, 0.32], [h, 1.2, 0.32], [h, -1.2, 0.32]], P.under);
  const x = z => h - Math.max(0, z - 1.2) * 0.08 + 0.015;
  const face = (y0, y1, z0, z1, p, o = 0) => m.face([[x(z0) + o, y0, z0], [x(z0) + o, y1, z0], [x(z1) + o, y1, z1], [x(z1) + o, y0, z1]], p);
  face(-1.1, 1.1, 1.15, 2.5, P.glass);
  face(-0.95, 0.95, 2.56, 2.86, P.dark);
  face(-0.8, 0.8, 2.6, 2.82, P.amber, 0.01);
  for (const s of [-1, 1]) {
    face(Math.min(s * 0.75, s * 1.05), Math.max(s * 0.75, s * 1.05), 0.62, 0.82, P.lamp, 0.01);
    m.box(-h + 0.06, -h + 0.11, s * 1 - 0.1, s * 1 + 0.1, 0.9, 1.3, P.tail);
    const y = 1.262 * s, put = (a, b, z0, z1, p, o = 0) => {
      const q = [[a, y + o * s, z0], [b, y + o * s, z0], [b, y + o * s, z1], [a, y + o * s, z1]];
      m.face(s > 0 ? [q[1], q[0], q[3], q[2]] : q, p);
    };
    put(-h + 0.5, h - 0.45, 1.3, 2.5, P.glass);
    for (let a = -h + 0.6; a < h - 1.6; a += 1.5) put(a, a + 1.38, 1.38, 2.44, P.cabin.lit, 0.008);
    put(-h + 0.3, h - 0.3, 0.95, 1.12, P.band, 0.004);
    if (s > 0) for (const d of [-0.9, 3.9]) put(d - 0.6, d + 0.6, 0.38, 2.5, P.glass, 0.012); // 乗り口は左
    for (const a of [-3.1, 3.0]) {
      m.wheel(a, s * 1.12, 0.48, 0.48, 0.3, P.rubber, 16).wheel(a, s * 1.14, 0.48, 0.26, 0.3, P.steel, 12);
    }
    m.box(h - 0.05, h + 0.3, s * 1.3 - 0.07, s * 1.3 + 0.07, 1.9, 2.3, P.dark);
  }
  m.face([[-h + 0.07, 1.05, 1.5], [-h + 0.07, -1.05, 1.5], [-h + 0.07, -1.05, 2.5], [-h + 0.07, 1.05, 2.5]], P.glass);
  m.box(-2.6, 1.2, -0.85, 0.85, 3.0, 3.2, P.white);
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

function plane() {
  const m = new Shape();
  m.tube([[-19.4, 0.12, 0, 5.35], [-18, 0.55, 0, 5.15], [-14, 1.35, 0, 4.7], [-9.5, 1.9, 0, 4.28], [-6, 2.02, 0, 4.15], [13, 2.02, 0, 4.15],
    [15.4, 1.85, 0, 4.06], [17, 1.5, 0, 3.92], [18.2, 1.0, 0, 3.78], [18.9, 0.5, 0, 3.68], [19.15, 0.05, 0, 3.64]], P.white, 28);
  const metal = color([0.78, 0.8, 0.82], 0.35, 0.4);
  for (const s of [-1, 1]) {
    wing(m, [5.6, -2.6, 1.4 * s, 3.1, 0.62], [-1.6, -4.1, 8.6 * s, 3.55, 0.3], metal);
    wing(m, [-1.6, -4.1, 8.6 * s, 3.55, 0.3], [-5.3, -6.5, 17 * s, 4.15, 0.12], metal);
    wing(m, [-5.3, -6.5, 17 * s, 4.15, 0.12], [-6.5, -7.2, 17.5 * s, 6.1, 0.05], P.band); // 翼端の小さな翼
    wing(m, [-14.2, -17.2, 0.6 * s, 5.2, 0.25], [-17.4, -18.7, 6.4 * s, 5.75, 0.1], metal);
    const y = 5.6 * s;
    m.tube([[-0.6, 0.45, y, 2.0], [0.6, 0.78, y, 2.05], [2.6, 1.05, y, 2.1], [4.6, 1.08, y, 2.1], [5.1, 0.98, y, 2.1]], P.white, 20);
    m.tube([[3.9, 0.92, y, 2.1], [4.0, 0.1, y, 2.1]], P.dark, 16).tube([[5.1, 0.98, y, 2.1], [4.6, 0.9, y, 2.1], [4.0, 0.88, y, 2.1]], P.dark, 16);
    m.box(0.2, 3.2, y - 0.12, y + 0.12, 2.9, 3.5, metal);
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
  far: plainCar, head: () => car(1, false), middle: () => car(0, false), power: () => car(0, true), tail: () => car(-1, false),
  tramHead: () => tram(1), tramTail: () => tram(-1),
  bus, plane, sedan: () => auto('sedan'), van: () => auto('van'), truck: () => auto('truck'), person,
};
