// 路線アトラスの 3D。アプリが作った場面（parent.routeAtlasScene）を、地理院の地形・建物の上で走らせる。
'use strict';

// ---- 場所の計算。メルカトルの 0〜1 の座標（倍精度）と、その場の m で扱う ----

const EARTH = 40075016.686;
const toM = (lon, lat) => {
  const s = Math.sin(lat * Math.PI / 180);
  return [lon / 360 + 0.5, 0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)];
};
const toLL = (x, y) =>
    [(x - 0.5) * 360, Math.atan(Math.sinh((0.5 - y) * 2 * Math.PI)) * 180 / Math.PI];
const unitAt = y => Math.cosh((0.5 - y) * 2 * Math.PI) / EARTH; // 1 m の長さ
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));

// ---- 標高。地理院の標高タイル（PNG）を自分で読む ----

const GSI = 'https://cyberjapandata.gsi.go.jp/xyz/';
const SEA = -9999;

async function demPixels(z, x, y, signal) {
  const r = await fetch(`${GSI}dem_png/${z}/${x}/${y}.png`, {signal});
  if (!r.ok) return null; // 海の上にはタイルがない
  const image = await createImageBitmap(await r.blob(), {colorSpaceConversion: 'none'});
  const c = new OffscreenCanvas(256, 256);
  const g = c.getContext('2d', {willReadFrequently: true});
  g.drawImage(image, 0, 0);
  const p = g.getImageData(0, 0, 256, 256).data;
  const h = new Float32Array(65536);
  for (let i = 0; i < 65536; i++) {
    const v = p[i * 4] * 65536 + p[i * 4 + 1] * 256 + p[i * 4 + 2];
    h[i] = v === 8388608 ? SEA : (v > 8388608 ? v - 16777216 : v) / 100;
  }
  return h;
}

/** 地図の地形用。海を 0 m にし、MapLibre が読める形に書き直す。 */
async function terrariumTile({url}, {signal}) {
  const [z, x, y] = url.split('://')[1].split('/').map(Number);
  const h = await demPixels(z, x, y, signal).catch(e => {
    if (signal.aborted) throw e;
    return null;
  });
  const c = new OffscreenCanvas(256, 256);
  const g = c.getContext('2d');
  const out = g.createImageData(256, 256);
  for (let i = 0; i < 65536; i++) {
    const v = (!h || h[i] === SEA ? 0 : h[i]) + 32768;
    out.data[i * 4] = v >> 8;
    out.data[i * 4 + 1] = v & 255;
    out.data[i * 4 + 2] = (v % 1) * 256;
    out.data[i * 4 + 3] = 255;
  }
  g.putImageData(out, 0, 0);
  return {data: await (await c.convertToBlob({type: 'image/png'})).arrayBuffer()};
}

const Z = 14; // 線路の高さを読む細かさ（約 8 m おき）
const dem = new Map(); // 'x/y' → Float32Array・null（海）・undefined（読み込み中）
let demChanged = false;

/** 標高（m）。海は SEA、まだ読めていなければ undefined。 */
function groundRaw(mx, my) {
  const n = 2 ** Z, tx = Math.floor(mx * n), ty = Math.floor(my * n);
  const key = `${tx}/${ty}`;
  if (!dem.has(key)) {
    dem.set(key, undefined);
    demPixels(Z, tx, ty).catch(() => null).then(h => {
      dem.set(key, h);
      demChanged = true;
    });
  }
  const h = dem.get(key);
  if (h === undefined) return undefined;
  if (h === null) return SEA;
  const px = clamp(Math.floor((mx * n - tx) * 256), 0, 255);
  const py = clamp(Math.floor((my * n - ty) * 256), 0, 255);
  return h[py * 256 + px];
}

// ---- 路線の道すじと高さ ----

const STEP = 40; // 高さを読む間隔（m）
const DECK = {elevated: 8.5, lrt: 0.25, tunnel: -18, existing: 1.1, road: 0.1, air: 0};

class Path3 {
  constructor(line) {
    this.mode = line.mode;
    this.x = [];
    this.y = [];
    this.at = [0]; // 始点からの道のり（m）
    this.stop = [0]; // 停留所の道のり
    this.kind = []; // 点ごとの造り
    for (const s of line.sections) {
      for (const [i, [lon, lat]] of s.points.entries()) {
        const [mx, my] = toM(lon, lat), k = this.x.length;
        if (k && (i === 0 || (mx === this.x[k - 1] && my === this.y[k - 1]))) continue;
        if (k) {
          const d = Math.hypot(mx - this.x[k - 1], my - this.y[k - 1]) / unitAt((my + this.y[k - 1]) / 2);
          this.at.push(this.at[k - 1] + d);
          this.kind.push(s.structure);
        }
        this.x.push(mx);
        this.y.push(my);
      }
      this.stop.push(this.at[this.at.length - 1]);
    }
    this.length = this.at[this.at.length - 1];
    this.raw = new Map();
    this.smooth = new Map();
  }

  /** 道のり [d] の場所（メルカトル）。両端の先は、まっすぐ延ばす。 */
  point(d) {
    let lo = 0, hi = this.at.length - 1;
    if (hi < 1) return [this.x[0], this.y[0], 0];
    while (hi - lo > 1) {
      const m = (lo + hi) >> 1;
      if (this.at[m] <= d) lo = m; else hi = m;
    }
    const t = (d - this.at[lo]) / (this.at[hi] - this.at[lo] || 1);
    return [this.x[lo] + (this.x[hi] - this.x[lo]) * t,
            this.y[lo] + (this.y[hi] - this.y[lo]) * t, lo];
  }

  structure(d) {
    return this.kind[this.point(clamp(d, 0, this.length))[2]] || 'existing';
  }

  _raw(k) {
    const d = clamp(k * STEP, 0, this.length);
    const old = this.raw.get(k);
    if (old !== undefined) return old;
    const [mx, my] = this.point(d);
    const g = groundRaw(mx, my);
    if (g === undefined) return undefined;
    const s = this.structure(d);
    // 海や川の上は、橋にする
    const v = g === SEA ? 9 : g + DECK[s];
    this.raw.set(k, v);
    return v;
  }

  /** 線路や道路の面の標高。前後 200 m の平均で、急な坂をならす。 */
  _smooth(k) {
    const old = this.smooth.get(k);
    if (old !== undefined) return old;
    const reach = this.mode === 'rail' ? 5 : 1;
    let sum = 0, n = 0, all = true;
    for (let i = k - reach; i <= k + reach; i++) {
      const v = this._raw(i);
      if (v === undefined) all = false; else { sum += v; n++; }
    }
    if (!n) return undefined;
    if (all) this.smooth.set(k, sum / n);
    return sum / n;
  }

  height(d) {
    if (this.mode === 'air') return this.flight(d);
    const k = Math.floor(d / STEP), t = d / STEP - k;
    const a = this._smooth(k), b = this._smooth(k + 1);
    if (a === undefined || b === undefined) return a ?? b ?? 0;
    return a + (b - a) * t;
  }

  /** 飛行機の高さ。離陸 7 %、着陸 5 % の坂で、高さ 10,000 m まで。 */
  flight(d) {
    const end = e => {
      const [x, y] = this.point(e);
      const g = groundRaw(x, y);
      return g === undefined || g === SEA ? 3 : g;
    };
    const a = end(0), b = end(this.length);
    const up = Math.max(0, d - 2000) * 0.07, down = Math.max(0, this.length - d - 1500) * 0.05;
    const t = clamp(d / this.length, 0, 1);
    return a + (b - a) * t + Math.min(up, down, 10000);
  }
}

// ---- 便の位置 ----

/** 駅の間の進み方。[a] は動き出し、[b] は止まるまでに使う割合。0 なら通過。 */
function ease(f, a, b) {
  const v = 1 / (1 - a / 2 - b / 2);
  if (a > 0 && f < a) return v * f * f / (2 * a);
  if (b > 0 && f > 1 - b) return 1 - v * (1 - f) * (1 - f) / (2 * b);
  return v * (f - a / 2);
}

class Run3 {
  constructor(line, raw, patterns) {
    this.line = line;
    [this.down, this.express, this.start, this.unit] = raw;
    const p = patterns[raw[4]];
    this.arrive = p[0];
    this.depart = p[1];
    this.end = this.start + this.arrive[this.to];
  }
  get from() { return this.down ? 0 : this.arrive.length - 1; }
  get to() { return this.down ? this.arrive.length - 1 : 0; }

  /** 時刻 [t]（分）の、道のりと次の停留所。走る前と後は、両端に止まっている。 */
  where(t) {
    const path = this.line.path, n = this.arrive.length, step = this.down ? 1 : -1;
    const u = t - this.start;
    if (u <= 0) return {d: path.stop[this.from], next: this.from + step, moving: false};
    for (let k = 0, i = this.from; k < n - 1; k++, i += step) {
      const j = i + step;
      if (u <= this.depart[i]) return {d: path.stop[i], next: j, moving: false};
      if (u < this.arrive[j]) {
        const full = path.mode === 'air' ? 0.06 : 0.2;
        const a = k === 0 || this.depart[i] - this.arrive[i] > 0.01 ? full : 0;
        const b = j === this.to || this.depart[j] - this.arrive[j] > 0.01 ? full : 0;
        const f = ease((u - this.depart[i]) / (this.arrive[j] - this.depart[i]), a, b);
        return {d: path.stop[i] + (path.stop[j] - path.stop[i]) * f, next: j, moving: true};
      }
    }
    return {d: path.stop[this.to], next: null, moving: false};
  }
}

// ---- 形。1 つの頂点は 位置 3・向き 3・色 3・路線の色にする割合 1 ----

function mesh() {
  const v = [];
  const face = (p, color, tint) => {
    const [a, b, c] = p;
    const u = [b[0] - a[0], b[1] - a[1], b[2] - a[2]], w = [c[0] - a[0], c[1] - a[1], c[2] - a[2]];
    const n = [u[1] * w[2] - u[2] * w[1], u[2] * w[0] - u[0] * w[2], u[0] * w[1] - u[1] * w[0]];
    const l = Math.hypot(...n) || 1;
    for (let i = 1; i < p.length - 1; i++) {
      for (const q of [p[0], p[i], p[i + 1]]) v.push(...q, n[0] / l, n[1] / l, n[2] / l, ...color, tint);
    }
  };
  const self = {
    face,
    /** x は前後（前が＋）、y は左右（左が＋）、z は上下。 */
    box(x0, x1, y0, y1, z0, z1, color, tint = 0) {
      const p = (x, y, z) => [x ? x1 : x0, y ? y1 : y0, z ? z1 : z0];
      face([p(0,0,1), p(1,0,1), p(1,1,1), p(0,1,1)], color, tint);
      face([p(0,0,0), p(0,1,0), p(1,1,0), p(1,0,0)], color, tint);
      face([p(1,0,0), p(1,1,0), p(1,1,1), p(1,0,1)], color, tint);
      face([p(0,0,0), p(0,0,1), p(0,1,1), p(0,1,0)], color, tint);
      face([p(0,1,0), p(0,1,1), p(1,1,1), p(1,1,0)], color, tint);
      face([p(0,0,0), p(1,0,0), p(1,0,1), p(0,0,1)], color, tint);
      return self;
    },
    /** 板。上から見た形 [[x, y]…]（左回り）と、点ごとの高さ。 */
    slab(points, z, thick, color, tint = 0) {
      const top = points.map(([x, y], i) => [x, y, z[i] + thick]);
      const low = points.map(([x, y], i) => [x, y, z[i]]);
      face(top, color, tint);
      face([...low].reverse(), color, tint);
      points.forEach((_, i) => {
        const j = (i + 1) % points.length;
        face([low[i], low[j], top[j], top[i]], color, tint);
      });
      return self;
    },
    /** 前後に長い筒。[rings] は [x, 半径, 中心の高さ]。 */
    tube(rings, color, sides = 12) {
      for (let r = 0; r < rings.length - 1; r++) {
        const [xa, ra, za] = rings[r], [xb, rb, zb] = rings[r + 1];
        for (let k = 0; k < sides; k++) {
          const s = 2 * Math.PI * k / sides, e = 2 * Math.PI * (k + 1) / sides;
          const q = (x, rad, z, t) => [x, Math.cos(t) * rad, z + Math.sin(t) * rad];
          face([q(xa, ra, za, s), q(xb, rb, zb, s), q(xb, rb, zb, e), q(xa, ra, za, e)], color, 0);
        }
      }
      return self;
    },
    done: () => new Float32Array(v),
  };
  return self;
}

const WHITE = [0.95, 0.96, 0.97], GLASS = [0.12, 0.16, 0.22], GREY = [0.55, 0.57, 0.6],
      DARK = [0.2, 0.21, 0.24], LAMP = [1, 0.96, 0.75], RED = [0.75, 0.1, 0.1];

function railCar(end) { // end: 1 = 先頭、-1 = 最後尾、0 = 中間
  const m = mesh(), h = 9.8, w = 1.42;
  m.box(-h, h, -w, w, 1.0, 3.5, WHITE).box(-h, h, -1.2, 1.2, 3.5, 3.72, GREY);
  m.box(-h + 1, h - 1, -1.1, 1.1, 0.45, 1.0, DARK);
  m.box(-8, -5.4, -0.9, 0.9, 0.05, 0.6, DARK).box(5.4, 8, -0.9, 0.9, 0.05, 0.6, DARK);
  m.box(-2.5, 2.5, -0.9, 0.9, 3.72, 4.0, GREY);
  for (const s of [-1, 1]) {
    const y = w * s, a = Math.min(y, y + 0.03 * s), b = Math.max(y, y + 0.03 * s);
    m.box(-h, h, a, b, 1.35, 1.75, WHITE, 1); // 路線の色の帯
    for (const x of [-8.6, -4.1, 0.4, 4.9]) m.box(x + 1.5, x + 3.7, a, b, 2.1, 3.0, GLASS);
    for (const x of [-9.3, -4.8, -0.3, 4.2, 8.1]) m.box(x + 0.05, x + 1.25, a, b, 1.2, 3.1, GREY);
  }
  if (end) {
    const a = Math.min(h * end, (h + 0.05) * end), b = Math.max(h * end, (h + 0.05) * end);
    m.box(a, b, -1.2, 1.2, 2.1, 3.2, GLASS).box(a, b, -1.42, 1.42, 1.35, 1.75, WHITE, 1);
    for (const y of [-1, 1]) m.box(a, b, y - 0.18, y + 0.18, 1.85, 2.05, end > 0 ? LAMP : RED);
  }
  return m.done();
}

function busMesh() {
  const m = mesh(), h = 5.3, w = 1.25;
  m.box(-h, h, -w, w, 0.35, 3.0, WHITE).box(-h + 0.4, h - 0.4, -1, 1, 3.0, 3.15, GREY);
  for (const s of [-1, 1]) {
    const y = w * s, a = Math.min(y, y + 0.03 * s), b = Math.max(y, y + 0.03 * s);
    m.box(-h, h, a, b, 0.6, 1.25, WHITE, 1).box(-h + 0.5, h - 0.3, a, b, 1.5, 2.5, GLASS);
    for (const x of [-3.2, 3.2]) m.box(x - 0.48, x + 0.48, a - 0.02, b + 0.02, 0, 0.95, DARK);
  }
  m.box(h, h + 0.04, -1.15, 1.15, 1.2, 2.65, GLASS).box(-h - 0.04, -h, -1, 1, 1.6, 2.5, GLASS);
  m.box(h, h + 0.05, -1.1, -0.7, 0.6, 0.85, LAMP).box(h, h + 0.05, 0.7, 1.1, 0.6, 0.85, LAMP);
  m.box(-h - 0.05, -h, -1.1, -0.8, 0.9, 1.2, RED).box(-h - 0.05, -h, 0.8, 1.1, 0.9, 1.2, RED);
  return m.done();
}

function planeMesh() {
  const m = mesh();
  m.tube([[20, 0.1, 3.9], [18.8, 1.0, 4], [16.5, 1.8, 4.1], [13.5, 2.05, 4.2], [-9, 2.05, 4.2],
          [-15, 1.3, 4.8], [-19.5, 0.3, 5.4]], WHITE, 16);
  for (const s of [-1, 1]) {
    const pts = [[5, 1.5 * s], [-3, 1.5 * s], [-5.2, 17 * s], [-3.6, 17 * s]];
    if (s > 0) m.slab([...pts].reverse(), [4.6, 4.6, 3.2, 3.2], 0.35, GREY);
    else m.slab(pts, [3.2, 3.2, 4.6, 4.6], 0.35, GREY);
    const tail = [[-14.2, 0.5 * s], [-17.6, 0.5 * s], [-18.8, 6.2 * s], [-17.2, 6.2 * s]];
    m.slab(s > 0 ? [...tail].reverse() : tail, [5, 5, 5.3, 5.3], 0.2, GREY);
    m.box(-0.5, 4.2, 5.2 * s - 1, 5.2 * s + 1, 1.4, 3.2, GREY);
    m.box(-9, 13.5, (2.05 * s) - 0.02, (2.05 * s) + 0.02, 4.35, 4.65, GLASS);
  }
  // 垂直尾翼。ここに路線の色を塗る
  const fin = [[-12.6, 5.9], [-17.4, 5.9], [-20, 11.6], [-17.6, 11.6]];
  for (const s of [-1, 1]) {
    const f = fin.map(([x, z]) => [x, 0.14 * s, z]);
    m.face(s > 0 ? f : [...f].reverse(), WHITE, 1);
  }
  m.box(16.3, 17.6, -1.1, 1.1, 4.7, 5.3, GLASS);
  return m.done();
}

const SHAPES = {
  box: () => mesh().box(-0.5, 0.5, -0.5, 0.5, 0, 1, [1, 1, 1], 1).done(),
  head: () => railCar(1), middle: () => railCar(0), tail: () => railCar(-1),
  bus: busMesh, plane: planeMesh,
};

// ---- 描く。MapLibre の中に、同じ奥行きで重ねる ----

const VERTEX = `#version 300 es
layout(location=0) in vec3 p; layout(location=1) in vec3 n; layout(location=2) in vec4 c;
layout(location=3) in vec4 at; layout(location=4) in vec4 size; layout(location=5) in vec4 paint;
uniform mat4 m; out vec3 color;
void main() {
  vec3 q = p * size.xyz, w = n;
  float cp = cos(size.w), sp = sin(size.w), cy = cos(at.w), sy = sin(at.w);
  q = vec3(q.x * cp - q.z * sp, q.y, q.x * sp + q.z * cp);
  w = vec3(w.x * cp - w.z * sp, w.y, w.x * sp + w.z * cp);
  q = vec3(q.x * cy - q.y * sy, q.x * sy + q.y * cy, q.z) + at.xyz;
  w = vec3(w.x * cy - w.y * sy, w.x * sy + w.y * cy, w.z);
  float light = 0.62 + 0.38 * max(0.0, dot(w, normalize(vec3(-0.45, -0.55, 0.9))));
  color = mix(c.rgb, paint.rgb, c.a) * light;
  gl_Position = m * vec4(q, 1.0);
}`;
const FRAGMENT = `#version 300 es
precision mediump float; in vec3 color; uniform float alpha; out vec4 o;
void main() { o = vec4(color * alpha, alpha); }`;

class Vehicles {
  constructor() {
    this.id = 'vehicles';
    this.type = 'custom';
    this.renderingMode = '3d';
    this.fixed = []; // 線路と駅
    this.moving = new Map(); // 形の名前 → 数の並び
    this.origin = [0.5, 0.5];
  }

  onAdd(map, gl) {
    this.gl = gl;
    const shader = (type, text) => {
      const s = gl.createShader(type);
      gl.shaderSource(s, text);
      gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(s));
      return s;
    };
    const g = this.program = gl.createProgram();
    gl.attachShader(g, shader(gl.VERTEX_SHADER, VERTEX));
    gl.attachShader(g, shader(gl.FRAGMENT_SHADER, FRAGMENT));
    gl.linkProgram(g);
    this.m = gl.getUniformLocation(g, 'm');
    this.alpha = gl.getUniformLocation(g, 'alpha');
    this.parts = {};
    for (const [name, make] of Object.entries({...SHAPES, fixed: SHAPES.box})) {
      const data = make(), vao = gl.createVertexArray();
      gl.bindVertexArray(vao);
      gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
      gl.bufferData(gl.ARRAY_BUFFER, data, gl.STATIC_DRAW);
      for (const [i, size, from] of [[0, 3, 0], [1, 3, 12], [2, 4, 24]]) {
        gl.enableVertexAttribArray(i);
        gl.vertexAttribPointer(i, size, gl.FLOAT, false, 40, from);
      }
      const each = gl.createBuffer();
      gl.bindBuffer(gl.ARRAY_BUFFER, each);
      for (let i = 0; i < 3; i++) {
        gl.enableVertexAttribArray(3 + i);
        gl.vertexAttribPointer(3 + i, 4, gl.FLOAT, false, 48, i * 16);
        gl.vertexAttribDivisor(3 + i, 1);
      }
      this.parts[name] = {vao, each, count: data.length / 10, n: 0};
    }
    gl.bindVertexArray(null);
  }

  _fill(name, list) {
    const gl = this.gl, part = this.parts[name];
    part.n = list.length / 12;
    if (!part.n) return;
    gl.bindBuffer(gl.ARRAY_BUFFER, part.each);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(list), gl.DYNAMIC_DRAW);
  }

  _draw(names) {
    const gl = this.gl;
    for (const name of names) {
      const part = this.parts[name];
      if (!part.n) continue;
      gl.bindVertexArray(part.vao);
      gl.drawArraysInstanced(gl.TRIANGLES, 0, part.count, part.n);
    }
  }

  render(gl, args) {
    if (this.fixedChanged) {
      this._fill('fixed', this.fixed);
      this.fixedChanged = false;
    }
    const names = Object.keys(SHAPES);
    for (const name of names) this._fill(name, this.moving.get(name) || []);
    // 原点を近くに取り、倍精度で掛けてから渡す。遠い原点のままだと、細かい形が震える
    const a = args.defaultProjectionData.mainMatrix, [ox, oy] = this.origin, s = unitAt(oy);
    const m = new Float32Array(16);
    for (let i = 0; i < 4; i++) {
      m[i] = a[i] * s;
      m[4 + i] = -a[4 + i] * s;
      m[8 + i] = a[8 + i] * s;
      m[12 + i] = a[i] * ox + a[4 + i] * oy + a[12 + i];
    }
    gl.useProgram(this.program);
    gl.uniformMatrix4fv(this.m, false, m);
    gl.enable(gl.DEPTH_TEST);
    gl.disable(gl.CULL_FACE);
    gl.disable(gl.STENCIL_TEST);
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    gl.depthFunc(gl.LEQUAL);
    gl.depthMask(true);
    gl.uniform1f(this.alpha, 1);
    this._draw(['fixed']);
    // 地下や建物の陰にいる車両を、透かして見せる
    gl.depthFunc(gl.GREATER);
    gl.depthMask(false);
    gl.uniform1f(this.alpha, 0.3);
    this._draw(names);
    gl.depthFunc(gl.LEQUAL);
    gl.depthMask(true);
    gl.uniform1f(this.alpha, 1);
    this._draw(names);
    gl.bindVertexArray(null);
  }
}

// ---- 場面 ----

const $ = id => document.getElementById(id);

function fail(title, body) {
  $('wait').hidden = true;
  $('error').hidden = false;
  $('error-title').textContent = title;
  $('error-body').textContent = body;
}

function rgb(hex) {
  const v = parseInt(hex.slice(1), 16);
  return [(v >> 16) / 255, ((v >> 8) & 255) / 255, (v & 255) / 255];
}

class Scene {
  constructor(data) {
    this.lines = data.lines.map(l => {
      const line = {...l, color: rgb(l.color), hex: l.color};
      line.path = new Path3(line);
      line.runs = l.runs.map(r => new Run3(line, r, l.patterns));
      return line;
    });
    this.minutes = data.minutes;
    this.playing = !matchMedia('(prefers-reduced-motion: reduce)').matches;
    this.rate = 1 / 60; // 実際の 1 秒で進む分
    this.view = 'follow';
    this.turn = 0.7; // 追うときの、車両から見た向き
    this.tilt = 0.28;
    this.far = null;
    this.built = null;
    this.vehicles = new Vehicles();
    this.markers = new Map();
    this.pick(clamp(data.line, 0, this.lines.length - 1));
  }

  get line() { return this.lines[this.index]; }

  /** 路線を選び、いま走っている便（なければ次に出る便）を追う。 */
  pick(i) {
    this.index = i;
    const runs = this.line.runs;
    this.follow(runs.find(r => r.start <= this.minutes && r.end > this.minutes) ||
        runs.find(r => r.start > this.minutes) || runs[0]);
    this.far = {rail: 110, bus: 42, air: 130}[this.line.mode];
  }

  /** 便を追う。まだ先の便なら、出る少し前まで時計を進める。 */
  follow(run) {
    this.run = run;
    if (run && (run.end <= this.minutes || run.start > this.minutes + 1)) {
      this.minutes = Math.max(300, run.start - 0.2);
    }
    this.heading = null;
  }

  another(step) {
    const runs = this.line.runs, i = runs.indexOf(this.run);
    this.follow(runs[(i + step + runs.length) % runs.length]);
  }

  /** 終点に着いたら、同じ車両の折り返しの便を追う。 */
  _keep() {
    if (this.minutes >= 1500) this.minutes -= 1200;
    const r = this.run;
    if (!r || this.minutes < r.end + 0.25 && this.minutes > r.start - 2) return;
    const runs = this.line.runs;
    const back = runs.find(o => o !== r && o.unit === r.unit && o.start >= r.end - 0.01);
    this.follow(this.minutes >= r.end && back || runs.find(o => o.start >= this.minutes) || runs[0]);
  }

  start() {
    maplibregl.addProtocol('gsidem', terrariumTile);
    const tile = (path, max) => ({type: 'raster', tiles: [GSI + path], tileSize: 256, maxzoom: max});
    // 地上や高架の線路と、バスの道にかかる建物は、立ち退いたものとして消す
    const cleared = this.lines.filter(l => l.mode !== 'air').flatMap(l => l.sections)
        .filter(s => s.structure !== 'tunnel').map(s => s.points);
    const near = '<a href="https://maps.gsi.go.jp/development/ichiran.html" target="_blank" rel="noopener">国土地理院（標高・写真・最適化ベクトルタイル）</a>';
    const map = this.map = new maplibregl.Map({
      container: 'map', attributionControl: false, maxPitch: 88, maxZoom: 21, fadeDuration: 0,
      pixelRatio: Math.min(devicePixelRatio, 2), center: [139, 35], zoom: 5,
      locale: {'Map.Title': '3D の地図'},
      style: {
        version: 8,
        sources: {
          photo: {...tile('seamlessphoto/{z}/{x}/{y}.jpg', 18), attribution: near},
          pale: tile('pale/{z}/{x}/{y}.png', 18),
          dem: {type: 'raster-dem', tiles: ['gsidem://{z}/{x}/{y}'], tileSize: 256, maxzoom: 14, encoding: 'terrarium'},
          town: {type: 'vector', tiles: [GSI + 'optimal_bvmap-v1/{z}/{x}/{y}.pbf'], minzoom: 14, maxzoom: 16},
          lines: {type: 'geojson', data: {type: 'FeatureCollection', features: this.lines.map(l => ({
            type: 'Feature', properties: {color: l.hex},
            geometry: {type: 'LineString', coordinates: l.path.x.map((x, i) => toLL(x, l.path.y[i]))},
          }))}},
        },
        terrain: {source: 'dem', exaggeration: 1},
        sky: {'sky-color': '#7fb2e5', 'horizon-color': '#dfeaf3', 'fog-color': '#dfeaf3',
              'sky-horizon-blend': 0.7, 'horizon-fog-blend': 0.6, 'fog-ground-blend': 0.75},
        light: {anchor: 'map', position: [1.3, 220, 40], intensity: 0.35},
        layers: [
          {id: 'back', type: 'background', paint: {'background-color': '#9fb7a5'}},
          {id: 'photo', type: 'raster', source: 'photo', paint: {'raster-saturation': -0.15}},
          {id: 'pale', type: 'raster', source: 'pale', layout: {visibility: 'none'}},
          {id: 'line', type: 'line', source: 'lines', layout: {'line-join': 'round'},
           paint: {'line-color': ['get', 'color'], 'line-opacity': ['interpolate', ['linear'], ['zoom'], 15, 0.9, 17, 0.25],
                   'line-width': ['interpolate', ['linear'], ['zoom'], 8, 2, 16, 5]}},
          // 地理院の建物には高さがないので、種類ごとの仮の高さにする
          {id: 'town', type: 'fill-extrusion', source: 'town', 'source-layer': 'BldA', minzoom: 14,
           ...(cleared.length ? {filter: ['>', ['distance', {type: 'MultiLineString', coordinates: cleared}], 9]} : {}),
           paint: {'fill-extrusion-height': ['match', ['get', 'vt_code'], 3103, 60, 3102, 18, 3112, 8, 3111, 5, 8],
                   'fill-extrusion-color': ['match', ['get', 'vt_code'], 3103, '#c3ccd6', 3102, '#d5d6d6', '#e2dcd2'],
                   'fill-extrusion-vertical-gradient': true}},
        ],
      },
    });
    map.addControl(new maplibregl.AttributionControl({compact: true}), 'bottom-right');
    map.on('load', () => {
      map.addLayer(this.vehicles);
      $('wait').hidden = true;
      this._handle();
      this.ready = true;
    });
    map.on('error', e => console.warn('map', e.error && e.error.message));
    map.getCanvas().addEventListener('webglcontextlost', () =>
        fail('3D の表示が止まりました', '端末の描く力が足りなくなりました。いったん閉じて、開き直してください。'));
    let last = performance.now();
    const frame = now => {
      const dt = clamp((now - last) / 1000, 0, 0.25);
      last = now;
      if (this.ready) {
        if (this.playing) this.minutes += dt * this.rate;
        this._keep();
        this.tick(dt);
      }
      requestAnimationFrame(frame);
    };
    requestAnimationFrame(frame);
  }

  /** 追っているときの操作。ドラッグで回り込み、ホイールや 2 本指で寄る。 */
  _handle() {
    const map = this.map, box = map.getCanvasContainer(), down = new Map();
    const free = () => this.view === 'free';
    const set = on => {
      for (const h of ['dragPan', 'scrollZoom', 'dragRotate', 'touchZoomRotate', 'touchPitch', 'doubleClickZoom', 'keyboard', 'boxZoom']) {
        map[h][on ? 'enable' : 'disable']();
      }
      map.setCenterClampedToGround(on);
    };
    this._free = set;
    set(false);
    box.addEventListener('pointerdown', e => {
      if (free()) return;
      down.set(e.pointerId, [e.clientX, e.clientY]);
      box.setPointerCapture(e.pointerId);
    });
    const gap = () => {
      const [a, b] = [...down.values()];
      return Math.hypot(a[0] - b[0], a[1] - b[1]);
    };
    box.addEventListener('pointermove', e => {
      const p = down.get(e.pointerId);
      if (!p || free()) return;
      const before = down.size === 2 ? gap() : 0;
      const dx = e.clientX - p[0], dy = e.clientY - p[1];
      down.set(e.pointerId, [e.clientX, e.clientY]);
      if (down.size === 2) this.zoom(before / Math.max(1, gap()));
      else this.orbit(-dx * 0.008, dy * 0.005);
    });
    for (const type of ['pointerup', 'pointercancel']) {
      box.addEventListener(type, e => down.delete(e.pointerId));
    }
    box.addEventListener('wheel', e => {
      if (free()) return;
      e.preventDefault();
      this.zoom(Math.exp(clamp(e.deltaY, -200, 200) * 0.002));
    }, {passive: false});
    box.addEventListener('keydown', e => {
      if (free()) return;
      const act = {ArrowLeft: () => this.orbit(-0.15, 0), ArrowRight: () => this.orbit(0.15, 0),
                   ArrowUp: () => this.orbit(0, 0.08), ArrowDown: () => this.orbit(0, -0.08),
                   '+': () => this.zoom(0.85), '-': () => this.zoom(1.18)}[e.key];
      if (act) { e.preventDefault(); act(); }
    });
  }

  orbit(turn, tilt) {
    this.turn += turn;
    this.tilt = clamp(this.tilt + tilt, 0.04, 1.45);
  }

  zoom(by) { this.far = clamp(this.far * by, 25, 4000); }

  setView(v) {
    this.view = v;
    this._free?.(v === 'free');
  }

  /** メルカトルの座標を、いまの原点からの m にする。 */
  _local(x, y) {
    const [ox, oy] = this.vehicles.origin, s = unitAt(oy);
    return [(x - ox) / s, (oy - y) / s];
  }

  tick(dt) {
    const path = this.line.path, run = this.run;
    const w = run ? run.where(this.minutes) : {d: 0, next: 1, moving: false};
    const front = run && !run.down ? -1 : 1; // 道のりが増える向きに走るか
    const [mx, my] = path.point(w.d), h = path.height(w.d);
    if (!this.focus || Math.hypot(...this._local(mx, my)) > 1200) this.vehicles.origin = [mx, my];
    this.focus = [mx, my];
    if (!this.built || this.built.line !== this.index || demChanged ||
        Math.hypot(mx - this.built.x, my - this.built.y) / unitAt(my) > 900 ||
        this.built.origin !== this.vehicles.origin) {
      this._build(mx, my);
    }
    this._place(w, front);
    this._camera(w, h, front, dt);
    this._signs(mx, my);
    this._hud(w, dt);
    this.map.triggerRepaint();
  }

  /** 道のり [d] の前後 [half] m を結ぶ向き（東から左回り）と坂。 */
  _slope(path, d, half) {
    const a = this._local(...path.point(d - half)), b = this._local(...path.point(d + half));
    const long = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1;
    return [Math.atan2(b[1] - a[1], b[0] - a[0]),
            Math.atan2(path.height(d + half) - path.height(d - half), long)];
  }

  _place(now, front) {
    const all = new Map(Object.keys(SHAPES).map(k => [k, []]));
    const t = this.minutes;
    for (const line of this.lines) {
      const reach = line.mode === 'air' ? 80000 : 5000, path = line.path;
      for (const run of line.runs) {
        const mine = run === this.run;
        if (!mine && (t < run.start - 0.5 || t > run.end + 0.25)) continue;
        const at = mine ? now : run.where(t), way = run.down ? 1 : -1;
        const [x, y] = this._local(...path.point(at.d));
        if (Math.hypot(x, y) > reach + 2000) continue;
        const cars = line.mode === 'rail' ? line.cars : 1;
        // 左側通行。単線は真ん中
        const side = line.mode === 'air' || line.single ? 0 : line.mode === 'rail' ? 2 : 2.2;
        for (let c = 0; c < cars; c++) {
          if (mine && c === 0 && this.view === 'cab') continue;
          const d = at.d - way * (line.mode === 'rail' ? 20 * (c - (cars - 1) / 2) : 0);
          const [px, py] = this._local(...path.point(d));
          const [yaw, up] = this._slope(path, d, line.mode === 'air' ? 60 : 7);
          const turn = way > 0 ? yaw : yaw + Math.PI;
          const shape = line.mode === 'rail'
              ? (c === 0 ? 'head' : c === cars - 1 ? 'tail' : 'middle')
              : line.mode === 'bus' ? 'bus' : 'plane';
          const high = path.height(d) + (line.mode === 'rail' ? 0.75 : 0.15);
          const size = line.mode === 'rail' && line.small ? [0.9, 0.9, 0.9] : [1, 1, 1];
          all.get(shape).push(px - Math.sin(turn) * side, py + Math.cos(turn) * side, high, turn,
              ...size, up * way, ...line.color, 0);
        }
      }
    }
    this.vehicles.moving = all;
  }

  /** 近くの線路・高架・ホームを組む。 */
  _build(mx, my) {
    demChanged = false;
    this.built = {x: mx, y: my, line: this.index, origin: this.vehicles.origin};
    const out = [];
    const put = (x, y, z, yaw, long, wide, tall, pitch, color) =>
        out.push(x, y, z, yaw, long, wide, tall, pitch, ...color, 0);
    for (const line of this.lines) {
      if (line.mode === 'air') continue;
      const path = line.path, rail = line.mode === 'rail', wide = line.single ? 5 : 9;
      const near = [];
      for (let d = 0; d < path.length; d += 20) {
        const [x, y] = this._local(...path.point(d + 10));
        if (Math.hypot(x, y) < 2600) near.push([d, x, y]);
        else d += Math.max(0, Math.floor((Math.hypot(x, y) - 2600) / 20 - 1)) * 20;
      }
      for (const [d, x, y] of near) {
        const [yaw, up] = this._slope(path, d + 10, 10), h = path.height(d + 10);
        const kind = path.structure(d + 10);
        const beside = (off, along = 0) =>
            [x - Math.sin(yaw) * off + Math.cos(yaw) * along, y + Math.cos(yaw) * off + Math.sin(yaw) * along];
        if (!rail) {
          put(x, y, h - 0.35, yaw, 21, 7.5, 0.4, up, [0.36, 0.37, 0.4]);
          continue;
        }
        const high = kind === 'elevated';
        put(x, y, h - (high ? 1.4 : 1.2), yaw, 21, wide, high ? 1.9 : 1.65, up,
            kind === 'lrt' ? [0.5, 0.51, 0.53] : high ? [0.74, 0.74, 0.72] : [0.5, 0.47, 0.43]);
        for (const t of line.single ? [0] : [-2, 2]) {
          put(...beside(t), h + 0.44, yaw, 21, 2.3, 0.14, up, [0.4, 0.38, 0.36]);
          for (const r of [-0.53, 0.53]) put(...beside(t + r), h + 0.56, yaw, 21, 0.09, 0.17, up, [0.72, 0.72, 0.74]);
        }
        if (high) {
          for (const s of [-1, 1]) put(...beside(s * wide / 2), h, yaw, 21, 0.25, 1.5, up, [0.82, 0.82, 0.8]);
          if (d % 40 === 0) put(x, y, h - 14, yaw, 2, wide * 0.55, 13, 0, [0.68, 0.68, 0.66]);
        }
        if (d % 60 === 0 && kind !== 'tunnel') { // 電柱と、上の梁
          for (const s of line.single ? [1] : [-1, 1]) put(...beside(s * (wide / 2 + 0.1)), h, yaw, 0.3, 0.3, 7, 0, [0.5, 0.52, 0.54]);
          put(x, y, h + 6.6, yaw, 0.25, wide, 0.25, 0, [0.5, 0.52, 0.54]);
        }
      }
      for (const [i, at] of path.stop.entries()) {
        const [cx, cy] = this._local(...path.point(at));
        if (Math.hypot(cx, cy) > 2600) continue;
        const half = rail ? Math.max(20, line.cars * 10 + 5) : 6;
        for (let d = at - half + 5; d <= at + half; d += 10) {
          const [px, py] = this._local(...path.point(d)), [yaw, up] = this._slope(path, d, 5), h = path.height(d);
          for (const s of [-1, 1]) {
            const off = rail ? wide / 2 + 1.6 : 5.6;
            const x = px - Math.sin(yaw) * off * s, y = py + Math.cos(yaw) * off * s;
            put(x, y, h - 1, yaw, 10.1, rail ? 4 : 2.4, rail ? 2.6 : 1.3, up, [0.8, 0.79, 0.76]);
            if (rail && Math.abs(d - at) < half * 0.6) {
              put(x, y, h + 5.2, yaw, 10.1, 4.6, 0.25, up, line.color);
              put(x, y, h + 1.5, yaw, 0.3, 0.3, 3.8, 0, [0.6, 0.62, 0.64]);
            } else if (!rail && Math.abs(d - at) < 5) {
              put(x, y, h, yaw, 0.15, 0.15, 2.6, 0, [0.6, 0.62, 0.64]);
              put(x, y, h + 2.2, yaw, 0.12, 0.7, 0.7, 0, line.color);
            }
          }
        }
      }
    }
    this.vehicles.fixed = out;
    this.vehicles.fixedChanged = true;
  }

  _camera(now, h, front, dt) {
    const path = this.line.path, map = this.map, mode = this.line.mode;
    const [yaw] = this._slope(path, now.d, mode === 'air' ? 200 : 40);
    const want = front > 0 ? yaw : yaw + Math.PI;
    if (this.heading === null) this.heading = want;
    const off = Math.atan2(Math.sin(want - this.heading), Math.cos(want - this.heading));
    this.heading += off * Math.min(1, dt * 2.5);
    if (this.view === 'free') {
      if (this.freed) return;
      this.freed = true;
      map.jumpTo({center: toLL(...this.focus), zoom: mode === 'air' ? 10 : 15.5, pitch: 60});
      return;
    }
    this.freed = false;
    const s = unitAt(path.point(now.d)[1]);
    const look = (x, y, z, tx, ty, tz) => {
      const o = map.calculateCameraOptionsFromTo(toLL(x, y), z, toLL(tx, ty), tz);
      if (Number.isFinite(o.zoom) && Number.isFinite(o.pitch)) map.jumpTo(o);
    };
    const ground = (x, y) => {
      const g = groundRaw(x, y);
      return g === undefined || g === SEA ? 0 : g;
    };
    if (this.view === 'cab') {
      const ahead = mode === 'rail' ? this.line.cars * 10 + 1 : mode === 'bus' ? 5 : 22;
      const [x, y] = path.point(now.d + front * ahead), [turn, up] = this._slope(path, now.d + front * ahead, 12);
      const dir = front > 0 ? turn : turn + Math.PI;
      const side = mode === 'air' || this.line.single ? 0 : 2;
      const px = x - Math.sin(dir) * side * s, py = y - Math.cos(dir) * side * s;
      // 地下は、地面のすぐ上から見る
      const z = Math.max(path.height(now.d + front * ahead), ground(px, py)) + (mode === 'air' ? 5 : 3.1);
      look(px, py, z, px + Math.cos(dir) * 60 * s, py - Math.sin(dir) * 60 * s,
           z - 4 + Math.tan(up * front) * 60);
      return;
    }
    const a = this.heading + Math.PI + this.turn, flat = Math.cos(this.tilt) * this.far;
    const [x, y] = this.focus, z = Math.max(h, mode === 'air' ? h : ground(x, y) - 20) + 3;
    const cx = x + Math.cos(a) * flat * s, cy = y - Math.sin(a) * flat * s;
    look(cx, cy, Math.max(z + Math.sin(this.tilt) * this.far, ground(cx, cy) + 4), x, y, z);
  }

  /** 近くの停留所の名前。 */
  _signs(mx, my) {
    if (this._signed && performance.now() - this._signed < 500) return;
    this._signed = performance.now();
    const keep = new Set();
    const near = [];
    for (const [i, line] of this.lines.entries()) {
      for (const [k, name] of line.stops.entries()) {
        const [x, y] = line.path.point(line.path.stop[k]);
        const d = Math.hypot(x - mx, y - my) / unitAt(my);
        if (d < 4000) near.push([d, `${i}/${k}`, name, x, y, line.hex]);
      }
    }
    near.sort((a, b) => a[0] - b[0]);
    for (const [, key, name, x, y, color] of near.slice(0, 16)) {
      keep.add(key);
      if (this.markers.has(key)) continue;
      const el = document.createElement('div');
      el.className = 'sign';
      el.style.borderColor = color;
      el.textContent = name;
      this.markers.set(key, new maplibregl.Marker({element: el, anchor: 'bottom', offset: [0, -40], opacityWhenCovered: '0.35'})
          .setLngLat(toLL(x, y)).addTo(this.map));
    }
    for (const [key, m] of this.markers) {
      if (!keep.has(key)) {
        m.remove();
        this.markers.delete(key);
      }
    }
  }

  _hud(now, dt) {
    const run = this.run, line = this.line, t = this.minutes;
    if (this.playing && dt > 0 && this._was && this._was.run === run) {
      const v = Math.abs(now.d - this._was.d) / (dt * this.rate * 60) * 3.6;
      if (v < 2000) this.speed = this.speed === undefined ? v : this.speed + (v - this.speed) * 0.2;
    }
    this._was = {run, d: now.d};
    if (this._said && performance.now() - this._said < 200) return;
    this._said = performance.now();
    const text = (id, v) => { if ($(id).textContent !== v) $(id).textContent = v; };
    text('clock', clockText(t));
    if (!dragging) {
      $('time').value = t;
      $('time').style.setProperty('--km1-fill', `${(t - 300) / 12}%`);
      $('time').setAttribute('aria-valuetext', clockText(t));
    }
    if (!run) return;
    text('title', `${line.name}　${line.stops[run.to]} 行き${run.express ? '（急行）' : ''}`);
    const wait = Math.ceil((run.start - t) * 60);
    const hour = clamp(Math.floor(t / 60) - 5, 0, 19);
    const from = now.next === null ? run.to : now.next - (run.down ? 1 : -1);
    const load = line.flow[Math.min(from, run.down ? now.next ?? from : (now.next ?? from))] * line.rate[hour];
    text('state', [
      now.next === null ? `${line.stops[run.to]} に到着`
          : wait > 0 ? `${line.stops[run.from]} で発車待ち`
          : now.moving ? `次は ${line.stops[now.next]}` : `${line.stops[from]} に停車中`,
      `時速 ${Math.round(now.moving ? this.speed || 0 : 0)}\u00a0km`,
      load > 0 ? `混雑 ${Math.round(load * 100)}\u00a0%` : '',
    ].filter(Boolean).join('・'));
  }
}

const clockText = t => {
  const m = Math.floor(t);
  return `${Math.floor(m / 60)}:${String(m % 60).padStart(2, '0')}`;
};
let dragging = false;

function segmented(id, run) {
  const box = $(id), all = [...box.querySelectorAll('button')];
  const set = b => {
    for (const o of all) {
      const on = o === b;
      o.setAttribute('aria-checked', on);
      o.tabIndex = on ? 0 : -1;
      o.classList.toggle('km1-seg__opt--on', on);
    }
    run(b.dataset.value);
  };
  for (const [i, b] of all.entries()) {
    b.onclick = () => set(b);
    b.onkeydown = e => {
      const to = {ArrowRight: i + 1, ArrowDown: i + 1, ArrowLeft: i - 1, ArrowUp: i - 1, Home: 0, End: all.length - 1}[e.key];
      if (to === undefined) return;
      e.preventDefault();
      const next = all[(to + all.length) % all.length];
      next.focus();
      set(next);
    };
  }
}

function open3d(data) {
  if (!data || !data.lines.length) {
    return fail('走っている路線がありません', '路線を引くか、開業を待ってから開いてください。');
  }
  if (!document.createElement('canvas').getContext('webgl2')) {
    return fail('この端末では 3D を表示できません', 'ブラウザの WebGL 2 が使えません。地図の画面では、これまでどおり使えます。');
  }
  const scene = window.scene = new Scene(data);
  const pick = $('line');
  for (const [i, l] of scene.lines.entries()) pick.add(new Option(l.name, i));
  pick.value = scene.index;
  pick.onchange = () => scene.pick(+pick.value);
  const play = () => {
    $('play').setAttribute('aria-label', scene.playing ? '時計を止める' : '時計を進める');
    $('play-icon').setAttribute('href', scene.playing ? '#km1-i-pause' : '#km1-i-play');
  };
  $('play').onclick = () => { scene.playing = !scene.playing; play(); };
  play();
  $('prev').onclick = () => scene.another(-1);
  $('next').onclick = () => scene.another(1);
  $('rate').onchange = () => { scene.rate = +$('rate').value / 60; };
  const time = $('time');
  time.oninput = () => {
    dragging = true;
    scene.minutes = +time.value;
    time.style.setProperty('--km1-fill', `${(time.value - 300) / 12}%`);
    $('clock').textContent = clockText(+time.value);
    scene.pick(scene.index);
  };
  time.onchange = () => { dragging = false; };
  segmented('view', v => scene.setView(v));
  segmented('ground', v => {
    for (const id of ['photo', 'pale']) scene.map.setLayoutProperty(id, 'visibility', id === v ? 'visible' : 'none');
  });
  scene.start();
}

let data = null;
try {
  data = JSON.parse(parent.routeAtlasScene);
} catch {
  // 直接開いたときなど、場面が渡されていない
}
open3d(data);
