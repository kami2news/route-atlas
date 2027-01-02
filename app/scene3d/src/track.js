// 自分の路線の、線路・高架・トンネル・架線・駅。400 m ごとの組にして、近い所だけ作る。

import * as THREE from 'three';
import {clamp, hash, origin, settle, smooth, toWorld, unitAt} from './geo.js';
import {Crowd, P, Shape, color, stuff} from './shape.js';
import {groundRaw, SEA} from './dem.js';

const LONG = 400, STEP = 8;
const sleeper = () => new Shape().box(-0.13, 0.13, -1.2, 1.2, -0.31, -0.15, P.sleeper).geometry();

/** 自分の線路の近くかを、すばやく調べる。地面を削る所と、建物をどける所に使う。 */
export class Corridor {
  constructor(lines) {
    this.cells = new Map();
    this.k = 2 ** 20; // 1 マスは約 31 m
    for (const line of lines) {
      if (line.mode === 'air') continue;
      const p = line.path;
      for (let d = 0; d <= p.length; d += 10) {
        const [x, y] = p.point(d), key = Math.floor(x * this.k) * 2 ** 21 + Math.floor(y * this.k);
        if (!this.cells.has(key)) this.cells.set(key, []);
        this.cells.get(key).push({x, y, d, line});
      }
    }
  }

  /** いちばん近い点と、そこまでの m。約 30 m より遠ければ null。 */
  near(mx, my, test) {
    const cx = Math.floor(mx * this.k), cy = Math.floor(my * this.k);
    let best = null, least = 1e9;
    for (let i = -1; i <= 1; i++) {
      for (let j = -1; j <= 1; j++) {
        for (const q of this.cells.get((cx + i) * 2 ** 21 + cy + j) || []) {
          const r = Math.hypot(q.x - mx, q.y - my);
          if (r < least && (!test || test(q))) { least = r; best = q; }
        }
      }
    }
    if (!best) return null;
    // 点の間隔のぶん、線までの長さに直す
    const r = least / unitAt(my), p = best.line.path;
    const a = p.point(best.d - 5), b = p.point(best.d + 5), long = Math.hypot(b[0] - a[0], b[1] - a[1]) || 1;
    const side = Math.abs((mx - best.x) * (b[1] - a[1]) - (my - best.y) * (b[0] - a[0])) / long / unitAt(my);
    return {...best, r: r < 9 ? side : Math.max(side, r - 2)};
  }

  /** 地上の線路を敷く所の地面。盛り土と切り通しを作る。 */
  carve(mx, my, h) {
    const q = this.near(mx, my, o => o.line.mode === 'rail');
    if (!q || q.r > 32) return h;
    const t = q.line.path.height(q.d);
    if (t > h + 3.2 || t < h - 7.5) return h; // 高架と、深いトンネル
    const half = stationAt(q.line, q.d) ? 10.5 : q.line.single ? 4 : 6.5;
    const w = 1 - smooth(half, half + 13, q.r);
    return h * (1 - w) + (t - (q.line.small ? 0.3 : 1.25)) * w;
  }

  /** 地上や高架の線路・バスの道にかかるか。 */
  blocks(mx, my, extra = 0) {
    const q = this.near(mx, my, o => o.line.mode !== 'bus' || true);
    if (!q) return false;
    const p = q.line.path;
    const wide = q.line.mode === 'bus' ? 5 : stationAt(q.line, q.d) ? 11 : q.line.single ? 5 : 7.5;
    return q.r < wide + extra && (q.line.mode === 'bus' || p.depth(q.d) < 6);
  }
}

export const halfStation = line => line.mode === 'rail' ? (line.small ? 24 : Math.max(26, line.cars * 10 + 8)) : 9;
/** その道のりが駅の中なら、停留所の番号 + 1。 */
function stationAt(line, d, more = 0) {
  if (line.mode !== 'rail') return 0;
  const half = halfStation(line) + more, s = line.path.stop;
  let lo = 0, hi = s.length - 1;
  while (lo < hi) { const m = (lo + hi) >> 1; if (s[m] < d - half) lo = m + 1; else hi = m; }
  return Math.abs(s[lo] - d) <= half ? lo + 1 : 0;
}

const sub = (line, d) => {
  const p = line.path, deep = p.depth(d);
  if (line.small) return deep < -3.5 ? 'deck' : deep > 5 ? 'tube' : 'street';
  return deep > 5 ? 'tube' : deep < -3.5 ? 'deck' : 'bed';
};

export class Tracks {
  constructor(scene, lines, corridor, terrain) {
    Object.assign(this, {scene, lines, corridor, terrain});
    this.parts = new Map();
    this.jobs = 0;
    this.sleeper = sleeper();
  }

  settleAll() { for (const g of this.parts.values()) if (g.userData.mx !== undefined) settle(g); }

  /** 一度に 1 つだけ作る。作ったら true。 */
  update(mx, my, reach) {
    const want = [];
    for (const [i, line] of this.lines.entries()) {
      if (line.mode === 'air') continue;
      const p = line.path, n = Math.ceil(p.length / LONG) || 1;
      for (let k = 0; k < n; k++) {
        const [x, y] = p.point(Math.min(p.length, (k + 0.5) * LONG));
        const d = Math.hypot(x - mx, y - my) / origin.unit - LONG / 2;
        const key = `${i}/${k}`, old = this.parts.get(key);
        if (d < reach) {
          if (!old) want.push([d, key, line, k]);
          else if (old.userData.fine) for (const f of old.userData.fine) f.visible = d < 420;
        } else if (old && d > reach + 600) {
          this._drop(old);
          this.parts.delete(key);
        } else if (d > 20000) k += Math.floor((d - 20000) / LONG);
      }
    }
    want.sort((a, b) => a[0] - b[0]);
    this.calm = !want.length;
    for (const [, key, line, k] of want.slice(0, 4)) {
      const from = k * LONG, to = Math.min(line.path.length, from + LONG);
      // 標高が読み終わるまで待つ。途中の値で作ると、段差ができる
      let ok = true;
      for (let d = from - 40; d <= to + 80; d += 40) { line.path.height(d); if (!line.path.even.has(Math.floor(d / 40))) ok = false; }
      if (!ok) continue;
      const g = this._make(line, from, to);
      this.parts.set(key, g);
      this.scene.add(g);
      const [ax, ay] = line.path.point(from), [bx, by] = line.path.point(to), e = 60 * origin.unit;
      if (line.mode === 'rail') {
        this.terrain.reshape(n => n.m[0] < Math.max(ax, bx) + e && n.m[0] + n.m[2] > Math.min(ax, bx) - e &&
            n.m[1] < Math.max(ay, by) + e && n.m[1] + n.m[2] > Math.min(ay, by) - e);
      }
      return true;
    }
    return want.length > 0;
  }

  _drop(g) {
    this.scene.remove(g);
    g.traverse(o => {
      if (o.isMesh && o.geometry !== this.sleeper) o.geometry.dispose();
      if (o.isInstancedMesh) o.dispose();
      if (o.material?.map) { o.material.map.dispose(); o.material.dispose(); }
    });
  }

  _make(line, from, to) {
    const path = line.path, [mx, my] = path.point((from + to) / 2), unit = unitAt(my);
    const group = new THREE.Group();
    group.userData = {mx, my, unit, fine: []};
    /** 道のり [d] の、組の中での場所（東・北・上）と向き。 */
    const at = d => {
      const [x, y] = path.point(d), a = path.point(d - 4), b = path.point(d + 4);
      return {d, x: (x - mx) / unit, y: -(y - my) / unit, z: path.height(d), a: Math.atan2(a[1] - b[1], b[0] - a[0])};
    };
    const ringOf = (f, list) => list.map(([y, z]) => [f.x - Math.sin(f.a) * y, f.y + Math.cos(f.a) * y, f.z + z]);
    const frames = [];
    for (let d = from; d < to - 0.1; d += STEP) frames.push(at(d));
    frames.push(at(to));
    const main = new Shape(), fine = new Shape();
    const sweep = (shape, fs, list, paints, soft = false, open = false) => {
      if (fs.length > 1) shape.loft(fs.map(f => ringOf(f, list)), paints, soft, open);
    };
    /** [test] を満たす、ひと続きの所ごとに [run] を呼ぶ。 */
    const spans = (test, run) => {
      let part = [];
      for (const f of frames) {
        if (test(f)) part.push(f);
        else { if (part.length) run([...part, f]); part = []; }
      }
      if (part.length > 1) run(part);
    };
    const rail = line.mode === 'rail', offs = line.single ? [0] : [-2, 2], half = line.single ? 2.9 : 4.9;
    if (rail) {
      for (const f of frames) { f.kind = sub(line, f.d); f.stop = stationAt(line, f.d); }
      for (const wide of [false, true]) {
        const w = wide ? half + 3.6 : half;
        spans(f => f.kind === 'deck' && !!f.stop === wide, fs => {
          sweep(main, fs, [[-w * 0.5, -2.7], [-w, -1.5], [-w, 0.95], [-w + 0.2, 0.95], [-w + 0.2, -0.75], [w - 0.2, -0.75], [w - 0.2, 0.95], [w, 0.95], [w, -1.5], [w * 0.5, -2.7]], P.pale);
          // 外側の継ぎ目と排水の筋
          for (const f of fs) for (const s of [-1, 1]) {
            const [x, y] = ringOf(f, [[s * (w + 0.02), 0]])[0];
            fine.bar([x, y, f.z - 1.5], [x, y, f.z + 0.95], 0.06, P.grey);
          }
        });
        spans(f => f.kind === 'tube' && !!f.stop === wide, fs => {
          const e = wide ? half + 4.4 : half + 0.3, t = wide ? 6.6 : 5.9;
          sweep(main, fs, [[-e, -0.75], [-e, t - 1], [-e + 1.2, t], [e - 1.2, t], [e, t - 1], [e, -0.75]].reverse(), P.tunnel);
          for (const f of fs) for (const s of [-1, 1]) {
            const a = ringOf(f, [[s * (e - 0.12), 3.6]])[0], q = Math.cos(f.a) * 0.7, r = Math.sin(f.a) * 0.7;
            main.bar([a[0] - q, a[1] - r, a[2]], [a[0] + q, a[1] + r, a[2]], 0.12, P.tube);
          }
        });
      }
      const top = half - 1.1;
      spans(f => f.kind === 'deck' || f.kind === 'tube', fs => sweep(main, fs, [[-top - 0.4, -0.78], [-top, -0.28], [top, -0.28], [top + 0.4, -0.78]], P.ballast, false, true));
      spans(f => f.kind === 'bed', fs => {
        sweep(main, fs, [[-half - 1.6, -1.7], [-half + 0.4, -0.28], [half - 0.4, -0.28], [half + 1.6, -1.7]], P.ballast, false, true);
        for (const s of [-1, 1]) sweep(fine, fs, [[s * (half + 0.3) - 0.2, -1.2], [s * (half + 0.3) - 0.2, -0.55], [s * (half + 0.3) + 0.2, -0.55], [s * (half + 0.3) + 0.2, -1.2]], P.pale, false, true);
      });
      spans(f => f.kind === 'street', fs => sweep(main, fs, [[-half + 0.5, -0.5], [-half + 0.5, -0.015], [half - 0.5, -0.015], [half - 0.5, -0.5]], P.pale, false, true));
      for (const o of offs) {
        for (const g of [-0.57, 0.57]) {
          sweep(main, frames, [[o + g - 0.036, -0.17], [o + g - 0.036, 0], [o + g + 0.036, 0], [o + g + 0.036, -0.17]], P.rail, false, true);
          sweep(fine, frames, [[o + g - 0.075, -0.17], [o + g - 0.05, -0.1], [o + g + 0.05, -0.1], [o + g + 0.075, -0.17]], P.rust, false, true);
        }
      }
      this._ties(group, line, from, to, at, offs);
      this._poles(main, fine, line, from, to, at, half, offs);
      this._piers(main, line, from, to, at, half, mx, my, unit);
      this._mouths(main, frames, half);
      for (const [i, s] of path.stop.entries()) if (s >= from && (s < to || (to === path.length && s === to))) this._station(group, main, line, i, at, half);
    } else {
      // バスの道
      const road = color([0.075, 0.077, 0.08], 0.95), white = color([0.8, 0.8, 0.78], 0.8);
      sweep(main, frames, [[-4, -0.25], [-3.9, 0], [3.9, 0], [4, -0.25]], road, false, true);
      for (const o of [-3.6, 3.6]) sweep(main, frames, [[o - 0.08, 0.02], [o + 0.08, 0.02]], white, false, true);
      for (let d = from; d < to - 5; d += 10) sweep(main, [at(d), at(d + 5)], [[-0.08, 0.02], [0.08, 0.02]], white, false, true);
      for (const [i, s] of path.stop.entries()) if (s >= from && (s < to || (to === path.length && s === to))) this._busStop(group, main, line, i, at(s));
    }
    const mesh = new THREE.Mesh(main.geometry(), stuff), thin = new THREE.Mesh(fine.geometry(), stuff);
    for (const m of [mesh, thin]) m.receiveShadow = true;
    mesh.castShadow = true;
    group.add(mesh, thin);
    group.userData.fine.push(thin);
    settle(group);
    return group;
  }

  _ties(group, line, from, to, at, offs) {
    if (line.small) return;
    const n = Math.floor((to - from) / 0.62);
    const c = new Crowd(this.sleeper, n * offs.length + 2, stuff, false);
    // 形は全部の組で共通。置き場所だけを持つ
    for (let i = 0; i < n; i++) {
      const f = at(from + i * 0.62 + 0.3);
      for (const o of offs) c.put(f.x - Math.sin(f.a) * o, f.z, -(f.y + Math.cos(f.a) * o), f.a);
    }
    c.still();
    group.add(c.mesh);
    group.userData.fine.push(c.mesh);
  }

  _poles(main, fine, line, from, to, at, half, offs) {
    if (line.diesel) return; // ディーゼルの路線に架線はない
    const gap = 50, hold = [];
    for (let k = Math.ceil(from / gap); k * gap < to + gap; k++) {
      const f = at(k * gap), kind = sub(line, f.d), stop = stationAt(line, f.d);
      f.kind = kind;
      hold.push(f);
      if (k * gap >= to || kind === 'tube') continue;
      const w = stop ? half + 3.3 : half + 0.25, foot = kind === 'deck' ? -1.2 : -1.6;
      const q = (y, z) => [f.x - Math.sin(f.a) * y, f.y + Math.cos(f.a) * y, f.z + z];
      if (line.small) {
        main.bar(q(0, -0.2), q(0, 6.6), 0.16, P.pole);
        for (const o of offs) main.bar(q(0, 6), q(o * 1.25, 5.7), 0.07, P.pole);
        continue;
      }
      if (line.single) {
        main.bar(q(w, foot), q(w, 7.4), 0.28, P.pole).bar(q(w, 6.7), q(0, 6.3), 0.08, P.pole).bar(q(w, 5.3), q(0.3, 5.5), 0.06, P.pole);
      } else {
        for (const s of [-1, 1]) main.bar(q(s * w, foot), q(s * w, 7.6), 0.28, P.pole);
        // 上の梁は、細い骨組み
        main.bar(q(-w, 7.1), q(w, 7.1), 0.1, P.pole).bar(q(-w, 6.5), q(w, 6.5), 0.1, P.pole);
        const n = Math.round(w * 2 / 1.1);
        for (let i = 0; i < n; i++) {
          const a = -w + i * 2 * w / n, b = a + 2 * w / n;
          main.bar(q(a, i % 2 ? 7.1 : 6.5), q(b, i % 2 ? 6.5 : 7.1), 0.05, P.pole);
        }
        for (const o of offs) main.bar(q(o, 6.5), q(o, 5.9), 0.08, P.dark).bar(q(o + 1.3, 6.5), q(o + 0.1, 5.35), 0.05, P.dark);
      }
    }
    // 架線。柱の間で、つり線がたるむ
    for (let i = 0; i < hold.length - 1; i++) {
      const a = hold[i], b = hold[i + 1];
      if (a.kind === 'tube' || b.kind === 'tube') continue;
      const fs = [0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875, 1].map(t => ({...at(a.d + (b.d - a.d) * t), t}));
      for (const o of offs) {
        const p = (f, z) => [f.x - Math.sin(f.a) * o, f.y + Math.cos(f.a) * o, f.z + z];
        const hang = t => 5.95 - 1.9 * t * (1 - t);
        for (let j = 0; j < fs.length - 1; j++) {
          fine.bar(p(fs[j], 5.27), p(fs[j + 1], 5.27), 0.035, P.wire);
          if (line.small) continue;
          fine.bar(p(fs[j], hang(fs[j].t)), p(fs[j + 1], hang(fs[j + 1].t)), 0.03, P.wire);
          fine.bar(p(fs[j + 1], 5.27), p(fs[j + 1], hang(fs[j + 1].t)), 0.015, P.wire);
        }
      }
      if (!line.small) for (const s of line.single ? [1] : [-1, 1]) {
        const w = half + 0.25, p = f => [f.x - Math.sin(f.a) * s * w, f.y + Math.cos(f.a) * s * w, f.z + 7.5 - 1.6 * f.t * (1 - f.t)];
        for (let j = 0; j < fs.length - 1; j += 2) fine.bar(p(fs[j]), p(fs[j + 2]), 0.04, P.wire);
      }
    }
  }

  _piers(main, line, from, to, at, half, mx, my, unit) {
    for (let k = Math.ceil(from / 25); k * 25 < to; k++) {
      const f = at(k * 25);
      if (sub(line, f.d) !== 'deck') continue;
      const g = groundRaw(mx + f.x * unit, my - f.y * unit), low = (g === undefined || g === SEA ? 0 : g) - 3;
      const c = Math.cos(f.a), s = Math.sin(f.a), w = (stationAt(line, f.d) ? half + 3 : half) * 0.62;
      const q = (x, y, z) => [f.x + c * x - s * y, f.y + s * x + c * y, z];
      const block = (x, y0, y1, a, b) => {
        const p = [q(-x, y0, a), q(x, y0, a), q(x, y1, a), q(-x, y1, a)], r = [q(-x, y0, b), q(x, y0, b), q(x, y1, b), q(-x, y1, b)];
        for (let i = 0; i < 4; i++) main.face([p[i], p[(i + 1) % 4], r[(i + 1) % 4], r[i]], P.concrete);
      };
      const tall = f.z - 2.7;
      for (const o of line.single ? [0] : [-w * 0.62, w * 0.62]) block(0.75, o - 0.75, o + 0.75, low, tall);
      block(0.9, -w, w, tall - 1.1, tall + 0.05);
    }
  }

  /** トンネルの口。 */
  _mouths(main, frames, half) {
    for (let i = 1; i < frames.length; i++) {
      const a = frames[i - 1], b = frames[i];
      if ((a.kind === 'tube') === (b.kind === 'tube')) continue;
      const f = a.kind === 'tube' ? a : b, e = f.stop ? half + 4.4 : half + 0.3;
      const c = Math.cos(f.a), s = Math.sin(f.a), q = (x, y, z) => [f.x + c * x - s * y, f.y + s * x + c * y, f.z + z];
      const wall = (y0, y1, z0, z1) => {
        for (const x of [-0.6, 0.6]) main.face([q(x, y0, z0), q(x, y1, z0), q(x, y1, z1), q(x, y0, z1)], P.pale);
        main.face([q(-0.6, y0, z1), q(0.6, y0, z1), q(0.6, y1, z1), q(-0.6, y1, z1)], P.concrete);
        main.face([q(-0.6, y0, z0), q(0.6, y0, z0), q(0.6, y1, z0), q(-0.6, y1, z0)], P.concrete);
      };
      wall(-e - 9, -e, -2, 8);
      wall(e, e + 9, -2, 8);
      wall(-e, e, 5.9, 8);
    }
  }

  _station(group, main, line, i, at, half) {
    const path = line.path, mid = path.stop[i], long = halfStation(line), name = line.stops[i];
    const low = line.small, top = low ? 0.32 : 1.08, inner = (line.single ? 0 : 2) + (low ? 1.3 : 1.53), wide = low ? 2 : 3.8;
    const fs = [];
    for (let d = mid - long + 2; d <= mid + long - 2; d += 4) fs.push(at(d));
    const kind = sub(line, mid), sides = line.single ? [1] : [-1, 1];
    const ring = (f, list) => list.map(([y, z]) => [f.x - Math.sin(f.a) * y, f.y + Math.cos(f.a) * y, f.z + z]);
    const sweep = (a, b, list, k) => main.loft(fs.slice(a, b).map(f => ring(f, list)), k, false, true);
    const sign = this._sign(name, line, i);
    const tint = color(line.color, 0.4, 0.1);
    for (const s of sides) {
      const y = (o, z) => [s * (inner + o), z];
      const flip = list => s > 0 ? [...list].reverse() : list;
      const foot = kind === 'bed' ? -1.7 : -0.75;
      sweep(0, fs.length, flip([y(wide, foot), y(wide, top), y(0, top), y(0, top - 0.35), y(0.5, top - 0.4), y(0.5, foot)]), P.pale);
      sweep(0, fs.length, flip([y(0.32, top + 0.012), y(0.06, top + 0.012)]), color([0.85, 0.85, 0.83], 0.8));
      if (!low) sweep(0, fs.length, flip([y(1.15, top + 0.015), y(0.85, top + 0.015)]), P.tactile);
      const m = fs.length, a = low ? Math.floor(m * 0.3) : Math.floor(m * 0.12), b = low ? Math.ceil(m * 0.7) : Math.ceil(m * 0.88);
      if (kind !== 'tube') {
        const t = top + (low ? 2.5 : 3.35);
        sweep(a, b, flip([y(wide + 0.3, t + 0.5), y(wide * 0.55, t + 0.12), y(-0.35, t + 0.42), y(-0.35, t + 0.3), y(wide * 0.55, t), y(wide + 0.3, t + 0.38), y(wide + 0.3, t + 0.5)]), P.roof);
        sweep(a, b, flip([y(-0.37, t + 0.28), y(-0.37, t + 0.46)]), tint);
        for (let k = a; k < b; k += low ? 2 : 3) {
          const f = fs[k], p = (o, z) => ring(f, [y(o, z)])[0];
          main.bar(p(wide * 0.55, top), p(wide * 0.55, t + 0.1), 0.2, P.pole).bar(p(wide * 0.55, t - 0.3), p(0.4, t + 0.25), 0.1, P.pole).bar(p(wide * 0.55, t - 0.3), p(wide, t + 0.3), 0.1, P.pole);
        }
      }
      const t = top + (kind === 'tube' ? 4.2 : low ? 2.35 : 3.15);
      for (let k = a; k + 1 < b; k++) {
        if (k % 2) continue;
        const p = (f, o, z) => ring(f, [y(o, z)])[0];
        main.bar(p(fs[k], wide * 0.35, t), p(fs[k + 1], wide * 0.35, t), 0.13, P.tube);
      }
      // 駅名の板・ベンチ・自動販売機・階段の囲い
      for (let k = a + 2; k < b - 1; k += low ? 8 : 9) {
        const f = fs[k], turn = f.a + (s > 0 ? Math.PI : 0);
        const [x, yy, z] = ring(f, [y(wide - 0.12, top + 1.55)])[0];
        const board = new THREE.Mesh(sign.shape, sign.face);
        board.position.set(x, z, -yy);
        board.rotation.y = turn;
        group.add(board);
        const bench = new Shape();
        bench.box(-1.1, 1.1, -0.2, 0.2, 0.38, 0.44, tint).box(-1.1, 1.1, 0.18, 0.24, 0.44, 0.85, tint).box(-0.9, -0.84, -0.18, 0.18, 0, 0.4, P.dark).box(0.84, 0.9, -0.18, 0.18, 0, 0.4, P.dark);
        const spot = ring(fs[Math.min(b - 1, k + 3)], [y(wide - 0.5, top)])[0];
        main.add(bench, ...spot, f.a + (s > 0 ? 0 : Math.PI));
      }
      if (!low) {
        const f = fs[Math.floor(m / 2)], box = new Shape();
        for (const q of [-1, 1]) box.box(-5, 5, q * 1.0 - 0.06, q * 1.0 + 0.06, 0, 1.15, P.pale).box(-5, 5, q * 1.0 - 0.02, q * 1.0 + 0.02, 1.15, 2.4, P.glass);
        box.box(-5, 5, -1, 1, 0.005, 0.02, P.dark).box(5, 5.1, -1, 1, 0, 2.9, P.pale).box(-5, 5.1, -1.1, 1.1, 2.4, 2.55, P.roof).box(-5.06, -5, -0.9, 0.9, 2.1, 2.4, P.amber);
        main.add(box, ...ring(f, [y(wide * 0.62, top)])[0], f.a);
        const v = new Shape();
        for (const [o, c] of [[0, [0.75, 0.08, 0.07]], [1.1, [0.9, 0.9, 0.92]], [2.2, [0.1, 0.25, 0.6]]]) {
          v.box(o, o + 1, -0.35, 0.35, 0, 1.85, color(c, 0.4, 0.1)).box(o + 0.08, o + 0.92, -0.37, -0.35, 0.95, 1.7, color([0.95, 0.97, 1], 0.3, 0, 1.3));
        }
        main.add(v, ...ring(fs[Math.floor(m * 0.68)], [y(wide - 0.45, top)])[0], fs[Math.floor(m * 0.68)].a + (s > 0 ? 0 : Math.PI));
      }
    }
    if (!low) this._house(main, line, at(mid), kind, half, path, tint, at);
  }

  /** 駅の建物。高架なら下に、地上なら線路の上に、地下なら出入り口を置く。 */
  _house(main, line, f, kind, half, path, tint, at) {
    const h = new Shape(), g = f.z + path.depth(f.d);
    const lit = color([0.05, 0.055, 0.06], 0.08, 0.2, -11), wall = color([0.7, 0.69, 0.66], 0.8);
    if (kind === 'deck' && f.z - g > 6) {
      const t = f.z - 2.9 - g, w = half + 2.2;
      // 高架の下の店と改札。線路の曲がりに合わせて、5 m ずつ並べる
      for (let k = -5; k <= 5; k++) {
        const q = at(f.d + k * 5), e = new Shape(), high = q.z - 2.9 - g, door = Math.abs(k) < 2;
        e.box(-2.6, 2.6, -w, w, -2.5, high, wall, P.concrete);
        for (const s of [-1, 1]) {
          e.box(-2.25, 2.25, s * w - 0.05, s * w + 0.05, 0.2, Math.min(3, high - 0.8), lit);
          e.box(-2.6, 2.6, s * (w + 0.5) - 0.5, s * (w + 0.5) + 0.5, Math.min(3.2, high - 0.6), Math.min(3.45, high - 0.4), door ? tint : P.grey);
          if (high > 7) e.box(-2.25, 2.25, s * w - 0.05, s * w + 0.05, 4.9, high - 0.9, lit);
          if (door) e.box(-2.55, 2.55, s * (w + 0.1) - 0.1, s * (w + 0.1) + 0.1, Math.min(3.6, high - 0.3), Math.min(4.6, high + 0.6), color([0.95, 0.96, 1], 0.4, 0, 0.9));
        }
        main.add(e, q.x, q.y, g, q.a);
      }
    } else if (kind === 'tube') {
      for (const [x, y] of [[-32, 13], [30, -13]]) {
        const e = new Shape();
        e.box(-4, 4, -1.5, 1.5, -1.5, 0.9, P.pale).box(-3.9, 3.9, -1.42, 1.42, 0.9, 2.6, P.glass).box(-4.3, 4.3, -1.8, 1.8, 2.6, 2.85, P.roof)
            .box(4.2, 4.35, -1.3, 1.3, 2.05, 2.55, color([0.95, 0.96, 1], 0.4, 0, 1)).box(3.9, 4.02, -1.2, 1.2, 0, 2.05, P.dark);
        main.add(e, f.x + Math.cos(f.a) * x - Math.sin(f.a) * y, f.y + Math.sin(f.a) * x + Math.cos(f.a) * y, g, f.a + (x > 0 ? 0 : Math.PI));
      }
    } else {
      const w = half + 7, z = 7.6;
      h.box(-9, 9, -w, w, z, z + 0.5, P.concrete).box(-9, 9, -w, w, z + 0.5, z + 4.4, wall, P.roof).box(-9.5, 9.5, -w - 0.5, w + 0.5, z + 4.4, z + 4.7, P.roof);
      for (const s of [-1, 1]) {
        h.box(s * 9.03 - 0.03, s * 9.03 + 0.03, -w + 1, w - 1, z + 1.3, z + 3.6, lit);
        h.box(s * 9.06 - 0.03, s * 9.06 + 0.03, -3.5, 3.5, z + 3.75, z + 4.35, color([0.95, 0.96, 1], 0.4, 0, 0.9));
        // 外へ下りる階段
        const a = s * (w + 1.6);
        for (let k = 0; k < 16; k++) h.box(-8 + k * 1.1, -6.9 + k * 1.1, a - 1.5, a + 1.5, z - 0.6 - k * 0.5, z + 0.5 - k * 0.5, P.pale);
        for (let k = 0; k < 16; k++) h.box(-8 + k * 1.1, -6.9 + k * 1.1, a + s * 1.45 - 0.05, a + s * 1.45 + 0.05, z + 0.5 - k * 0.5, z + 1.6 - k * 0.5, P.glass);
        for (const x of [-7, 7]) h.box(x - 0.45, x + 0.45, s * (w - 0.8) - 0.45, s * (w - 0.8) + 0.45, -2, z, P.concrete);
      }
      main.add(h, f.x, f.y, f.z, f.a);
    }
  }

  _busStop(group, main, line, i, f) {
    const sign = this._sign(line.stops[i], line, i), tint = color(line.color, 0.4, 0.1);
    for (const s of [-1, 1]) {
      const h = new Shape();
      h.box(-5, 5, 4.2, 6.6, -0.3, 0.16, P.pale).box(-2.4, 2.4, 4.6, 6.3, 2.45, 2.55, P.roof).box(-2.4, 2.4, 6.2, 6.26, 0.3, 2.3, P.glass);
      for (const x of [-2.3, 2.3]) h.box(x - 0.05, x + 0.05, 6.15, 6.25, 0, 2.5, P.pole);
      h.box(-1.2, 1.2, 5.6, 5.95, 0.5, 0.58, P.wood).box(3.2, 3.28, 4.7, 4.78, 0, 2.7, P.pole).box(3.0, 3.5, 4.66, 4.82, 2.1, 2.7, tint).box(-2, 2, 5.4, 5.5, 2.36, 2.43, P.tube);
      main.add(h, f.x, f.y, f.z, f.a + (s > 0 ? 0 : Math.PI));
      const b = new THREE.Mesh(sign.shape, sign.face);
      b.scale.setScalar(0.6);
      b.position.set(f.x - Math.sin(f.a) * s * 6.15, f.z + 1.7, -(f.y + Math.cos(f.a) * s * 6.15));
      b.rotation.y = f.a + (s > 0 ? Math.PI : 0);
      group.add(b);
    }
  }

  _sign(name, line, i) {
    const c = document.createElement('canvas');
    c.width = 512;
    c.height = 160;
    const g = c.getContext('2d');
    g.fillStyle = '#fff';
    g.fillRect(0, 0, 512, 160);
    g.fillStyle = line.hex;
    g.fillRect(0, 112, 512, 20);
    g.fillStyle = '#1b1f27';
    g.textAlign = 'center';
    g.textBaseline = 'middle';
    let size = 64;
    const font = s => `600 ${s}px "Noto Sans JP", "Hiragino Sans", "Yu Gothic UI", sans-serif`;
    g.font = font(size);
    while (g.measureText(name).width > 470 && size > 18) g.font = font(size -= 4);
    g.fillText(name, 256, 60);
    g.font = font(17);
    g.textAlign = 'left';
    g.fillText((line.stops[i - 1] || '').slice(0, 12), 14, 148);
    g.textAlign = 'right';
    g.fillText((line.stops[i + 1] || '').slice(0, 12), 498, 148);
    const map = new THREE.CanvasTexture(c);
    map.colorSpace = THREE.SRGBColorSpace;
    map.anisotropy = 4;
    return {shape: new THREE.PlaneGeometry(2.4, 0.75),
      face: new THREE.MeshStandardMaterial({map, emissiveMap: map, emissive: 0xffffff, emissiveIntensity: 0.3, roughness: 0.5, side: THREE.DoubleSide})};
  }
}
export {stationAt, toWorld, clamp, hash};
