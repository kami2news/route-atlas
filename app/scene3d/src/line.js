// 路線の道すじ・高さと、便の位置。

import {clamp, toM, unitAt} from './geo.js';
import {SEA, groundRaw} from './dem.js';

const STEP = 40; // 高さを読む間隔（m）
const DECK = {elevated: 9, lrt: 0.25, tunnel: -18, existing: 1.1, road: 0.12, air: 0};

export class Path {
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
          this.at.push(this.at[k - 1] +
              Math.hypot(mx - this.x[k - 1], my - this.y[k - 1]) / unitAt((my + this.y[k - 1]) / 2));
          this.kind.push(s.structure);
        }
        this.x.push(mx);
        this.y.push(my);
      }
      this.stop.push(this.at[this.at.length - 1]);
    }
    this.length = this.at[this.at.length - 1];
    this.raw = new Map();
    this.even = new Map();
    this.round = this.mode === 'rail' ? 90 : this.mode === 'bus' ? 14 : 0;
  }

  _index(d) {
    let lo = 0, hi = this.at.length - 1;
    while (hi - lo > 1) {
      const m = (lo + hi) >> 1;
      if (this.at[m] <= d) lo = m; else hi = m;
    }
    return lo;
  }

  _straight(d) {
    const i = this._index(d);
    if (this.at.length < 2) return [this.x[0], this.y[0]];
    const t = (d - this.at[i]) / (this.at[i + 1] - this.at[i] || 1);
    return [this.x[i] + (this.x[i + 1] - this.x[i]) * t, this.y[i] + (this.y[i + 1] - this.y[i]) * t];
  }

  /** 道のり [d] の場所（メルカトル）。曲がり角は丸める。両端の先は、まっすぐ延ばす。 */
  point(d) {
    const r = Math.min(this.round, d, this.length - d);
    if (!(r > 1)) return this._straight(d);
    // 前後の平均を取ると、折れ線の角が曲線になる
    let x = 0, y = 0, w = 0;
    for (let k = -4; k <= 4; k++) {
      const p = this._straight(d + r * k / 4), q = 5 - Math.abs(k);
      x += p[0] * q;
      y += p[1] * q;
      w += q;
    }
    return [x / w, y / w];
  }

  structure(d) {
    return this.kind[this._index(clamp(d, 0, this.length))] || 'existing';
  }

  _raw(k) {
    const old = this.raw.get(k);
    if (old !== undefined) return old;
    const d = clamp(k * STEP, 0, this.length);
    const g = groundRaw(...this.point(d));
    if (g === undefined) return undefined;
    const deck = DECK[this.structure(d)];
    // 海や川の上は、橋にする。トンネルなら海の下を通す
    const v = g === SEA ? (deck < 0 ? deck - 12 : 9) : g + deck;
    this.raw.set(k, v);
    return v;
  }

  /** 前後 200 m の平均で、急な坂をならす。 */
  _even(k) {
    const old = this.even.get(k);
    if (old !== undefined) return old;
    const reach = this.mode === 'rail' ? 5 : 1;
    let sum = 0, n = 0, all = true;
    for (let i = k - reach; i <= k + reach; i++) {
      const v = this._raw(i);
      if (v === undefined) all = false; else { sum += v; n++; }
    }
    if (!n) return undefined;
    if (all) this.even.set(k, sum / n);
    return sum / n;
  }

  height(d) {
    if (this.mode === 'air') return this.flight(d);
    const k = Math.floor(d / STEP), t = d / STEP - k;
    const a = this._even(k), b = this._even(k + 1);
    if (a === undefined || b === undefined) return a ?? b ?? 0;
    return a + (b - a) * t;
  }

  /** 飛行機の高さ。離陸 7 %、着陸 5 % の坂で、高さ 10,000 m まで。 */
  flight(d) {
    const end = e => {
      const g = groundRaw(...this.point(e));
      return g === undefined || g === SEA ? 3 : g;
    };
    const a = end(0), b = end(this.length);
    const up = Math.max(0, d - 2000) * 0.07, down = Math.max(0, this.length - d - 1500) * 0.05;
    const t = clamp(d / (this.length || 1), 0, 1);
    return a + (b - a) * t + Math.min(up, down, 10000);
  }

  /** 地面からの深さ。地下なら正。 */
  depth(d) {
    const g = groundRaw(...this.point(d));
    return g === undefined ? 0 : (g === SEA ? 0 : g) - this.height(d);
  }
}

/** 駅の間の進み方。[a] は動き出し、[b] は止まるまでに使う割合。0 なら通過。 */
function ease(f, a, b) {
  const v = 1 / (1 - a / 2 - b / 2);
  if (a > 0 && f < a) return v * f * f / (2 * a);
  if (b > 0 && f > 1 - b) return 1 - v * (1 - f) * (1 - f) / (2 * b);
  return v * (f - a / 2);
}

export class Run {
  constructor(line, raw, patterns) {
    this.line = line;
    [this.down, this.express, this.start, this.unit] = raw;
    [this.arrive, this.depart] = patterns[raw[4]];
    this.from = this.down ? 0 : this.arrive.length - 1;
    this.to = this.down ? this.arrive.length - 1 : 0;
    this.end = this.start + this.arrive[this.to];
  }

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
