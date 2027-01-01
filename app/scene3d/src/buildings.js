// 建物。国の 3D 都市モデル（PLATEAU）の形を使い、ない所は地理院の建物の輪郭から立ち上げる。

import * as THREE from 'three';
import earcut from 'earcut';
import {DRACOLoader} from 'three/examples/jsm/loaders/DRACOLoader.js';
import {GLTFLoader} from 'three/examples/jsm/loaders/GLTFLoader.js';
import {fromEcef, hash, origin, settle, toM, unitAt} from './geo.js';
import {ask, demReady, ground} from './dem.js';
import {facade} from './facade.js';
import {P, Shape, stuff} from './shape.js';

const WALLS = {
  0: [[0.82, 0.79, 0.72], [0.87, 0.85, 0.8], [0.74, 0.69, 0.6], [0.66, 0.64, 0.61], [0.78, 0.72, 0.66], [0.6, 0.53, 0.45], [0.88, 0.88, 0.86]],
  1: [[0.78, 0.74, 0.67], [0.7, 0.62, 0.53], [0.83, 0.82, 0.79], [0.62, 0.53, 0.45], [0.74, 0.75, 0.75], [0.57, 0.46, 0.39]],
  2: [[0.55, 0.57, 0.59], [0.7, 0.69, 0.66], [0.42, 0.45, 0.48], [0.77, 0.76, 0.73], [0.5, 0.45, 0.4], [0.33, 0.37, 0.42]],
  3: [[0.72, 0.71, 0.68], [0.6, 0.58, 0.54], [0.8, 0.78, 0.74], [0.5, 0.49, 0.47]],
  4: [[0.68, 0.7, 0.72], [0.6, 0.65, 0.68], [0.76, 0.76, 0.73], [0.55, 0.58, 0.55]],
};
const ROOFS = [[0.13, 0.135, 0.15], [0.17, 0.165, 0.165], [0.24, 0.15, 0.12], [0.1, 0.13, 0.19], [0.2, 0.19, 0.18], [0.14, 0.19, 0.17], [0.3, 0.2, 0.14]];

/** 大きさから、家・集合住宅・事務所・店・倉庫を見分ける。 */
function kindOf(area, tall, seed) {
  if (tall < 10.5 && area < 190) return 0;
  if (tall < 14 && area > 900) return 4;
  if (tall < 12) return seed < 0.45 ? 3 : 1;
  if (tall > 45) return seed < 0.72 ? 2 : 1;
  return seed < 0.52 ? 1 : 2;
}

class Block {
  constructor() { this.pos = []; this.nor = []; this.col = []; this.b = []; this.extra = new Shape(); }
  tri(p, n, color, b) {
    for (const q of p) { this.pos.push(...q); this.nor.push(...n); this.col.push(...color); this.b.push(...b); }
  }
  group(mx, my) {
    const g = new THREE.Group();
    g.userData = {mx, my, unit: unitAt(my)};
    if (this.pos.length) {
      const s = new THREE.BufferGeometry();
      for (const [k, v, n] of [['position', this.pos, 3], ['normal', this.nor, 3], ['color', this.col, 3], ['b', this.b, 4]]) {
        s.setAttribute(k, new THREE.BufferAttribute(new Float32Array(v), n));
      }
      const m = new THREE.Mesh(s, facade);
      m.castShadow = m.receiveShadow = true;
      g.add(m);
    }
    if (this.extra.v.length) {
      const m = new THREE.Mesh(this.extra.geometry(), stuff);
      m.castShadow = m.receiveShadow = true;
      m.userData.small = true;
      g.add(m);
    }
    settle(g);
    return g;
  }
}

/** 点の並びを囲む、いちばん小さい長方形。 */
function rectangle(p) {
  let best = null;
  for (let k = 0; k < 12; k++) {
    const a = k * Math.PI / 24, c = Math.cos(a), s = Math.sin(a);
    let x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9;
    for (const [x, y] of p) {
      const u = x * c + y * s, v = y * c - x * s;
      x0 = Math.min(x0, u); x1 = Math.max(x1, u); y0 = Math.min(y0, v); y1 = Math.max(y1, v);
    }
    const area = (x1 - x0) * (y1 - y0);
    if (!best || area < best.area) best = {area, c, s, x0, x1, y0, y1};
  }
  return best;
}

/** 平らな屋根の小さな家に、切妻か寄棟の屋根を載せる。 */
function pitched(out, r, top, color, b, seed, wall) {
  const e = 0.45, w = r.x1 - r.x0, d = r.y1 - r.y0, turn = w < d;
  const at = (u, v, z) => {
    const [x, y] = turn ? [(r.x0 + r.x1) / 2 - v, (r.y0 + r.y1) / 2 + u] : [(r.x0 + r.x1) / 2 + u, (r.y0 + r.y1) / 2 + v];
    return [x * r.c - y * r.s, z, x * r.s + y * r.c];
  };
  const L = Math.max(w, d) / 2 + e, H = Math.min(w, d) / 2 + e, rise = H * (0.38 + 0.22 * hash(seed, 3)), hip = seed * 10 % 1 < 0.4 ? H * 0.9 : 0;
  const put = (p, c) => {
    const u = p[1].map((v, i) => v - p[0][i]), q = p[2].map((v, i) => v - p[0][i]);
    const n = [u[1] * q[2] - u[2] * q[1], u[2] * q[0] - u[0] * q[2], u[0] * q[1] - u[1] * q[0]];
    const l = Math.hypot(...n) * (n[1] < 0 ? -1 : 1) || 1;
    for (let i = 1; i < p.length - 1; i++) out.tri([p[0], p[i], p[i + 1]], n.map(k => k / l), c, b);
  };
  const ridge = Math.max(0, L - hip);
  put([at(-L, -H, top), at(L, -H, top), at(ridge, 0, top + rise), at(-ridge, 0, top + rise)], color);
  put([at(-L, H, top), at(L, H, top), at(ridge, 0, top + rise), at(-ridge, 0, top + rise)], color);
  for (const s of [-1, 1]) put([at(s * L, -H, top), at(s * L, H, top), at(s * ridge, 0, top + rise)], hip ? color : wall);
}

/** 屋上の機械・水のタンク・階段の小屋・手すり。 */
function rooftop(out, r, area, tall, top, seed, kind) {
  if (kind === 0 || area < 90) return;
  const w = r.x1 - r.x0, d = r.y1 - r.y0, s = out.extra, turn = Math.atan2(-r.s, r.c);
  const spot = (u, v) => {
    const x = r.x0 + w * u, y = r.y0 + d * v;
    return [x * r.c - y * r.s, -(x * r.s + y * r.c), top];
  };
  const put = (shape, u, v) => s.add(shape, ...spot(u, v), turn);
  if (kind !== 4) {
    const a = Math.min(3.4, w * 0.3), b = Math.min(2.6, d * 0.3);
    put(new Shape().box(-a, a, -b, b, -0.2, 2.6, P.pale, P.concrete), 0.3 + 0.4 * hash(seed, 1), 0.3 + 0.4 * hash(seed, 2));
    if (hash(seed, 4) < 0.4) put(new Shape().box(-1.3, 1.3, -1.1, 1.1, 1.0, 2.9, P.white).box(-1, 1, -0.9, 0.9, -0.1, 1.0, P.dark), 0.75, 0.25);
  }
  const n = Math.min(kind === 4 ? 5 : 8, Math.floor(area / 90));
  for (let i = 0; i < n; i++) {
    const q = 0.7 + hash(seed, i + 20) * 0.9;
    put(new Shape().box(-q, q, -0.6, 0.6, 0.05, 1.3 + hash(seed, i + 40) * 0.7, P.grey, P.roof), 0.14 + 0.72 * hash(seed, i * 3 + 7), 0.14 + 0.72 * hash(seed, i * 5 + 11));
  }
  if (tall > 55) put(new Shape().bar([0, 0, 0], [0, 0, 12], 0.25, P.white).box(-0.15, 0.15, -0.15, 0.15, 12, 12.3, P.tail), 0.5, 0.5);
}

export class Buildings {
  constructor(scene, corridor) {
    Object.assign(this, {scene, corridor});
    this.sets = null; // PLATEAU の、市区町村ごとの索引
    this.leaves = new Map();
    this.filled = new Set(); // PLATEAU の建物がある所（約 9 m のマス）
    this.draco = new DRACOLoader().setDecoderPath('draco/');
    this.reader = new GLTFLoader().setDRACOLoader(this.draco);
    this.tops = new Map(); // マス → 建物のてっぺんの標高。カメラがよけるのに使う
    this.queue = 0;
    fetch('plateau.json').then(r => r.json()).then(j => {
      this.sets = j.tiles.map(([w, s, e, n, url]) => {
        const a = toM(w, n), b = toM(e, s);
        return {a, b, url, state: 0, tiles: []};
      });
    }).catch(() => { this.sets = []; });
  }

  /** 建物の四角の中を、てっぺんの高さで埋める。 */
  _raise(r, mx, my, unit, top) {
    for (let u = r.x0; u <= r.x1 + 4; u += 8) {
      for (let v = r.y0; v <= r.y1 + 4; v += 8) {
        const a = Math.min(u, r.x1), b = Math.min(v, r.y1);
        const key = this.cell(mx + (a * r.c - b * r.s) * unit, my + (a * r.s + b * r.c) * unit);
        if (!(this.tops.get(key) > top)) this.tops.set(key, top);
      }
    }
  }
  top(mx, my) { return this.tops.get(this.cell(mx, my)) ?? -1e9; }

  cell(mx, my) { return Math.floor(mx * 2 ** 22) * 2 ** 23 + Math.floor(my * 2 ** 22); }
  has(mx, my) {
    const e = 1 / 2 ** 22;
    for (let i = -1; i <= 1; i++) for (let j = -1; j <= 1; j++) if (this.filled.has(this.cell(mx + i * e, my + j * e))) return true;
    return false;
  }

  /** その区画にかかる PLATEAU を、読み終えたか。 */
  async cover(mx0, my0, mx1, my1) {
    while (!this.sets) await new Promise(r => setTimeout(r, 50));
    const hit = o => o.a[0] < mx1 && o.b[0] > mx0 && o.a[1] < my1 && o.b[1] > my0;
    await Promise.all(this.sets.filter(hit).map(s => this._open(s).then(() =>
      Promise.all(s.tiles.filter(hit).map(t => this._load(t))))));
  }

  _open(set) {
    return set.wait ||= ask(set.url, r => r.json()).then(j => {
      const base = set.url.slice(0, set.url.lastIndexOf('/') + 1);
      const walk = k => {
        const uri = k.content?.uri || k.content?.url, v = k.boundingVolume?.region;
        if (k.children?.length) k.children.forEach(walk);
        else if (uri && v) {
          const d = 180 / Math.PI;
          set.tiles.push({url: base + uri, a: toM(v[0] * d, v[3] * d), b: toM(v[2] * d, v[1] * d)});
        }
      };
      if (j) walk(j.root);
    });
  }

  _load(t) {
    return t.wait ||= (async () => {
      const part = (a, b) => ask(t.url, r => r.arrayBuffer(), a === undefined ? undefined : {headers: {Range: `bytes=${a}-${b}`}});
      let glb = null;
      if (t.url.endsWith('.glb')) glb = await part(); // 新しい形式。小さく分かれている
      else {
        const head = await part(0, 27);
        if (!head || head.byteLength !== 28) return;
        const v = new DataView(head), from = 28 + v.getUint32(12, true) + v.getUint32(16, true) + v.getUint32(20, true) + v.getUint32(24, true);
        // 説明文を飛ばして、形だけを読む（大きさは 5 分の 1 ほど）
        glb = await part(from, v.getUint32(8, true) - 1);
      }
      if (!glb) return;
      const size = new DataView(glb).getUint32(12, true);
      const json = JSON.parse(new TextDecoder().decode(new Uint8Array(glb, 20, size)));
      const center = json.extensions?.CESIUM_RTC?.center || [0, 0, 0];
      const gltf = await this.reader.parseAsync(glb, '');
      await this._build(t, gltf.scene, center);
    })().catch(e => console.warn('建物', e.message));
  }

  async _build(t, root, center) {
    root.updateMatrixWorld(true);
    const all = new Map();
    const v = new THREE.Vector3();
    const mx = (t.a[0] + t.b[0]) / 2, my = (t.a[1] + t.b[1]) / 2, unit = unitAt(my);
    await demReady(t.a[0], t.a[1], t.b[0], t.b[1]);
    root.traverse(o => {
      if (!o.isMesh) return;
      const p = o.geometry.attributes.position, id = o.geometry.attributes._batchid || o.geometry.attributes._feature_id_0, ix = o.geometry.index;
      const pts = new Array(p.count);
      for (let i = 0; i < p.count; i++) {
        v.fromBufferAttribute(p, i).applyMatrix4(o.matrixWorld);
        const [x, y, h] = fromEcef(center[0] + v.x, center[1] - v.z, center[2] + v.y);
        pts[i] = [(x - mx) / unit, h, (y - my) / unit];
      }
      const n = ix ? ix.count : p.count;
      for (let i = 0; i < n; i += 3) {
        const k = ix ? [ix.getX(i), ix.getX(i + 1), ix.getX(i + 2)] : [i, i + 1, i + 2], b = id ? id.getX(k[0]) : 0;
        if (!all.has(b)) all.set(b, []);
        all.get(b).push(pts[k[0]], pts[k[1]], pts[k[2]]);
      }
      o.geometry.dispose();
    });
    const out = new Block();
    let done = 0;
    for (const p of all.values()) {
      if (++done % 60 === 0) await new Promise(r => setTimeout(r));
      let lo = 1e9, hi = -1e9, x = 0, z = 0;
      for (const q of p) { lo = Math.min(lo, q[1]); hi = Math.max(hi, q[1]); x += q[0]; z += q[2]; }
      x /= p.length;
      z /= p.length;
      const tall = hi - lo;
      if (!(tall > 1.5)) continue;
      // 近くのマスに印を付けて、地理院の建物と重ならないようにする
      const foot = [];
      let blocked = this.corridor.blocks(mx + x * unit, my + z * unit);
      for (const q of p) {
        const qx = mx + q[0] * unit, qy = my + q[2] * unit;
        this.filled.add(this.cell(qx, qy));
        if (!blocked && q[1] < lo + tall * 0.6 && this.corridor.blocks(qx, qy)) blocked = true;
        foot.push([q[0], q[2]]);
      }
      this.filled.add(this.cell(mx + x * unit, my + z * unit));
      if (blocked) continue;
      const base = ground(mx + x * unit, my + z * unit);
      this._raise(this._put(out, p, foot, lo, hi, base, hash(x, z)), mx, my, unit, base + tall);
    }
    t.group = out.group(mx, my);
    this.scene.add(t.group);
    this.leaves.set(t.url, t);
  }

  _put(out, p, foot, lo, hi, base, seed) {
    const r = rectangle(foot), tall = hi - lo;
    let area = 0, slope = false;
    const list = [];
    for (let i = 0; i < p.length; i += 3) {
      const [a, b, c] = [p[i], p[i + 1], p[i + 2]];
      const u = [b[0] - a[0], b[1] - a[1], b[2] - a[2]], w = [c[0] - a[0], c[1] - a[1], c[2] - a[2]];
      const n = [u[1] * w[2] - u[2] * w[1], u[2] * w[0] - u[0] * w[2], u[0] * w[1] - u[1] * w[0]], l = Math.hypot(...n);
      if (l < 1e-4) continue;
      const m = n.map(k => k / l);
      // 底の面は見えないので捨てる
      if (Math.abs(m[1]) > 0.9 && a[1] < lo + 0.5) continue;
      if (Math.abs(m[1]) > 0.3) { area += Math.abs(n[1]) / 2; if (Math.abs(m[1]) < 0.97) slope = true; if (m[1] < 0) m.forEach((k, j) => { m[j] = -k; }); }
      list.push([a, b, c, m]);
    }
    const kind = kindOf(area, tall, hash(seed, 9)), walls = WALLS[kind];
    const wall = walls[Math.floor(hash(seed, 5) * walls.length)];
    const sloped = ROOFS[Math.floor(hash(seed, 6) * ROOFS.length)], plain = kind === 4 ? [[0.5, 0.53, 0.55], [0.35, 0.42, 0.5], [0.45, 0.47, 0.44]][Math.floor(hash(seed, 7) * 3)] : [0.47, 0.465, 0.45];
    const gable = !slope && kind === 0 && area > 20 && area / r.area > 0.62;
    const sink = base - lo, roofTop = gable ? Math.max(2.6, tall - Math.min(r.x1 - r.x0, r.y1 - r.y0) * 0.16) : tall;
    const b = [seed, roofTop, base, kind], lift = q => [q[0], q[1] + sink - (gable && q[1] > hi - 0.3 ? tall - roofTop : 0) - (q[1] < lo + 0.3 ? 2.5 : 0), q[2]];
    for (const [a, c, d, m] of list) out.tri([lift(a), lift(c), lift(d)], m, Math.abs(m[1]) > 0.3 ? (slope || gable ? sloped : plain) : wall, b);
    if (gable) pitched(out, r, base + roofTop, sloped, b, seed, wall);
    else if (!slope || tall > 15) rooftop(out, r, area, tall, base + tall, seed, kind);
    return r;
  }

  /** 地理院の輪郭から立ち上げる。高さは種類と広さから決めた仮の値。 */
  outline(layer, x, y, n) {
    const mx = (x + 0.5) / n, my = (y + 0.5) / n, unit = unitAt(my), out = new Block();
    for (let i = 0; i < (layer?.length || 0); i++) {
      const f = layer.feature(i), code = f.properties.vt_code;
      const rings = f.loadGeometry().map(ring => ring.slice(0, -1).map(p => [(x + p.x / layer.extent) / n, (y + p.y / layer.extent) / n]));
      let outer = null, holes = [];
      const flush = () => {
        if (!outer || outer.length < 3) return;
        const c = outer.reduce((a, p) => [a[0] + p[0] / outer.length, a[1] + p[1] / outer.length], [0, 0]);
        // 隣の区画からはみ出したぶんは、隣で作る
        if (Math.floor(c[0] * n) !== x || Math.floor(c[1] * n) !== y) return;
        if (this.has(...c) || this.corridor.blocks(...c) || outer.some(p => this.corridor.blocks(...p))) return;
        const local = ring => ring.map(p => [(p[0] - mx) / unit, (p[1] - my) / unit]);
        const o = local(outer), hs = holes.map(local), flat = [...o, ...hs.flat()];
        const at = [];
        let k = o.length;
        for (const h of hs) { at.push(k); k += h.length; }
        const index = earcut(flat.flat(), at.length ? at : undefined);
        let area = 0;
        for (let j = 0; j < index.length; j += 3) {
          const [a, b, d] = [flat[index[j]], flat[index[j + 1]], flat[index[j + 2]]];
          area += Math.abs((b[0] - a[0]) * (d[1] - a[1]) - (b[1] - a[1]) * (d[0] - a[0])) / 2;
        }
        if (area < 12) return;
        const seed = hash(c[0] * 1e7 % 1000, c[1] * 1e7 % 1000);
        const tall = code === 3103 ? 48 + seed * 60 : code === 3102 ? Math.min(42, 9 + Math.sqrt(area) * (0.35 + seed * 0.6)) : code >= 3111 ? 4.2 : area < 190 ? 5.6 + seed * 1.8 : 6 + seed * 3.5;
        const base = ground(...c), p = [];
        for (let j = 0; j < index.length; j++) p.push([flat[index[j]][0], tall, flat[index[j]][1]]);
        for (const ring of [o, ...hs]) ring.forEach((a, j) => {
          const b = ring[(j + 1) % ring.length];
          p.push([a[0], 0, a[1]], [b[0], tall, b[1]], [b[0], 0, b[1]], [a[0], 0, a[1]], [a[0], tall, a[1]], [b[0], tall, b[1]]);
        });
        this._raise(this._put(out, p, o, 0, tall, base, seed), mx, my, unit, base + tall);
      };
      for (const ring of rings) {
        let s = 0;
        ring.forEach((a, j) => { const b = ring[(j + 1) % ring.length]; s += a[0] * b[1] - b[0] * a[1]; });
        if (s > 0) { flush(); outer = ring; holes = []; } else holes.push(ring);
      }
      flush();
    }
    return out.group(mx, my);
  }

  update(mx, my, reach) {
    if (!this.sets) return;
    for (const s of this.sets) {
      const gap = o => Math.hypot(Math.max(o.a[0] - mx, 0, mx - o.b[0]), Math.max(o.a[1] - my, 0, my - o.b[1])) / origin.unit;
      if (gap(s) > reach) continue;
      this._open(s);
      for (const t of s.tiles) {
        const d = gap(t);
        if (d < reach) { if (!t.wait && this.queue < 4) { this.queue++; this._load(t).finally(() => this.queue--); } }
      }
    }
    for (const t of this.leaves.values()) {
      const d = Math.hypot(Math.max(t.a[0] - mx, 0, mx - t.b[0]), Math.max(t.a[1] - my, 0, my - t.b[1])) / origin.unit;
      t.group.visible = d < reach + 400;
      if (d < reach + 2500) continue;
      this.scene.remove(t.group);
      t.group.traverse(o => o.geometry?.dispose());
      t.group = t.wait = null;
      this.leaves.delete(t.url);
    }
  }
  settleAll() { for (const t of this.leaves.values()) if (t.group) settle(t.group); }
}
