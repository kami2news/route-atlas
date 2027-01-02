// 街。地理院の地図から、道路・車・街灯・木・今ある鉄道を作る。

import * as THREE from 'three';
import {clamp, hash, mix, origin, settle, unitAt} from './geo.js';
import {demReady, ground, groundRaw, SEA} from './dem.js';
import {mapTile} from './maptile.js';
import {Crowd, P, Shape, color, night, stuff} from './shape.js';
import {SNOW, ground as weather} from './weather.js';

const Z = 16, N = 2 ** Z;
const WIDTH = {'3m未満': 2.8, '3m-5.5m未満': 4.4, '5.5m-13m未満': 8.5, '13m-19.5m未満': 15.5, '19.5m以上': 25};

// 道の面。白線・歩道・横断歩道は、道の幅と端からの長さで計算して描く
const road = new THREE.MeshStandardMaterial({color: 0xffffff, side: THREE.DoubleSide, polygonOffset: true, polygonOffsetFactor: -3, polygonOffsetUnits: -6});
road.onBeforeCompile = s => {
  s.uniforms.night = night;
  s.uniforms.rainy = weather.wet;
  s.uniforms.snow = weather.snow;
  s.vertexShader = s.vertexShader.replace('#include <common>', '#include <common>\nattribute vec4 r; varying vec4 vr; varying vec3 wp;')
      .replace('#include <begin_vertex>', '#include <begin_vertex>\nvr = r; wp = (modelMatrix * vec4(position, 1.0)).xyz;');
  s.fragmentShader = s.fragmentShader.replace('#include <common>', `#include <common>
    varying vec4 vr; varying vec3 wp; uniform float night, rainy, snow;
    ${SNOW}
    float rh(vec2 p) { p = fract(p * vec2(0.1231, 0.4563)); p += dot(p, p + 45.32); return fract(p.x * p.y * 95.4); }
    float rn(vec2 p) { vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
      return mix(mix(rh(i), rh(i + vec2(1, 0)), f.x), mix(rh(i + vec2(0, 1)), rh(i + vec2(1, 1)), f.x), f.y); }
    float ln(float x, float at, float w, float e) { return 1.0 - smoothstep(w - e, w + e, abs(x - at)); }`)
      .replace('#include <color_fragment>', `
    float a = vr.x, s = vr.y, w = vr.z, end = vr.w, e = max(fwidth(a), 0.01), es = max(fwidth(s), 0.01), side = abs(a), half0 = w * 0.5;
    float near = 1.0 - smoothstep(40.0, 200.0, distance(wp, cameraPosition));
    vec3 tar = vec3(0.085, 0.087, 0.09) * (0.82 + 0.4 * rn(wp.xz * 0.4) + 0.5 * (rn(wp.xz * 11.0) - 0.5) * near);
    vec3 mark = vec3(0.62);
    float walk = w > 7.0 ? (w > 12.0 ? 3.0 : 1.5) : 0.0, lane = half0 - walk, fade = clamp(1.4 - e * 2.0, 0.0, 1.0);
    if (w > 7.0) {
      float line = ln(side, lane - 0.5, 0.08, e);
      float open = smoothstep(w * 0.6, w * 0.6 + 1.0, end);
      float dash = step(fract(s / 10.0), 0.5);
      if (w > 12.0) {
        line = max(line, ln(a, 0.0, 0.09, e));
        for (float k = 1.0; k < 4.0; k++) if (k * 3.3 < lane - 1.5) line = max(line, ln(side, k * 3.3, 0.07, e) * dash);
      } else line = max(line, ln(a, 0.0, 0.07, e) * dash);
      vec3 tone = w > 12.0 && side < 0.3 ? vec3(0.62, 0.42, 0.06) : mark;
      tar = mix(tar, tone, line * open * fade * 0.85);
      // 横断歩道と停止線
      float z = end - w * 0.35, cross = step(0.0, z) * step(z, 3.2) * step(side, lane - 0.3) * step(fract(a / 0.9), 0.5);
      cross = max(cross, step(4.6, z) * step(z, 5.0) * step(side, lane - 0.3));
      tar = mix(tar, mark, cross * clamp(1.4 - es * 2.0, 0.0, 1.0) * 0.8);
      float path = smoothstep(lane - e, lane + e, side);
      vec3 tile = vec3(0.4, 0.385, 0.365) * (0.85 + 0.25 * rn(wp.xz * 0.6)) * (1.0 - 0.18 * near * step(0.92, max(fract(a * 2.5), fract(s * 2.5))));
      tar = mix(tar, tile, path); tar = mix(tar, vec3(0.52), ln(side, lane + 0.08, 0.09, e) * fade);
    }
    // ぬれた道は暗く、水たまりは鏡のように光る。雪の日は、車の通る所だけ地面が見える
    float pool = rainy * smoothstep(0.52, 0.7, rn(wp.xz * 0.55) * 0.7 + rn(wp.xz * 2.3) * 0.3);
    tar *= 1.0 - 0.45 * rainy;
    float mess = rn(wp.xz * 0.8) * 0.6 + rn(wp.xz * 3.1) * 0.4;
    float wheel = w > 7.0 && side < lane ? (1.0 - smoothstep(0.7, 1.35, abs(fract(side / 3.3) - 0.5) * 3.3 + (mess - 0.5) * 0.9)) * (0.7 + 0.5 * mess) : 0.0;
    diffuseColor.rgb = snowy(tar, 1.0, wp.xz, snow * (1.0 - 0.7 * wheel));`)
      .replace('#include <roughnessmap_fragment>', 'float roughnessFactor = mix(0.9 - 0.42 * rainy, 0.06, pool);');
};
road.customProgramCacheKey = () => 'road';

// 今ある鉄道の面。砂利・枕木・レールを描く
const track = new THREE.MeshStandardMaterial({color: 0xffffff, side: THREE.DoubleSide, polygonOffset: true, polygonOffsetFactor: -4, polygonOffsetUnits: -8});
track.onBeforeCompile = s => {
  s.uniforms.snow = weather.snow;
  s.vertexShader = s.vertexShader.replace('#include <common>', '#include <common>\nattribute vec4 r; varying vec4 vr; varying vec3 wp;')
      .replace('#include <begin_vertex>', '#include <begin_vertex>\nvr = r; wp = (modelMatrix * vec4(position, 1.0)).xyz;');
  s.fragmentShader = s.fragmentShader.replace('#include <common>', `#include <common>
    varying vec4 vr; varying vec3 wp; uniform float snow;
    ${SNOW}
    float rh(vec2 p) { p = fract(p * vec2(0.1231, 0.4563)); p += dot(p, p + 45.32); return fract(p.x * p.y * 95.4); }`)
      .replace('#include <color_fragment>', `
    float o = vr.z > 7.0 ? abs(abs(vr.x) - 1.95) : abs(vr.x), e = max(fwidth(vr.x), 0.005), es = fwidth(vr.y / 0.62);
    vec3 c = vec3(0.24, 0.215, 0.19) * (0.7 + 0.6 * rh(floor(wp.xz * 9.0)) * clamp(1.2 - e * 8.0, 0.0, 1.0) + 0.25);
    float tie = step(o, 1.15) * mix(0.35, step(fract(vr.y / 0.62), 0.36), clamp(1.3 - es * 2.0, 0.0, 1.0));
    c = mix(c, vec3(0.36, 0.35, 0.33), tie * 0.8);
    float steel = 1.0 - smoothstep(0.045, 0.045 + e * 1.5, abs(o - 0.57));
    c = mix(c, vec3(0.5, 0.46, 0.43), steel);
    diffuseColor.rgb = snowy(c, 1.0, wp.xz, snow * (1.0 - steel) * (o < 1.15 ? 0.7 : 1.0));`)
      .replace('#include <roughnessmap_fragment>', 'float roughnessFactor = mix(0.97, 0.35, steel);')
      .replace('#include <metalnessmap_fragment>', 'float metalnessFactor = steel * 0.8;');
};
track.customProgramCacheKey = () => 'rails';

/** 木。丸い葉のかたまりを重ねる。 */
function tree(kind, fine) {
  const m = new Shape(), leaf = color([1, 1, 1], 0.97, 0, 0, 1), bark = color([0.2, 0.15, 0.11], 0.95);
  m.bar([0, 0, -0.3], [0, 0, kind === 'cone' ? 1.6 : 2.6], 0.28, bark);
  const ball = (x, y, z, r, tall, k) => {
    const s = fine ? 9 : 6, rings = fine ? 6 : 4, all = [];
    for (let j = 0; j <= rings; j++) {
      const a = Math.PI * j / rings;
      all.push(Array.from({length: s}, (_, i) => {
        const b = 2 * Math.PI * i / s, q = r * (0.86 + 0.28 * hash(i + k * 17, j + k));
        return [x + Math.sin(a) * Math.cos(b) * q, y + Math.sin(a) * Math.sin(b) * q, z - Math.cos(a) * q * tall];
      }));
    }
    for (let j = 0; j < rings; j++) for (let i = 0; i < s; i++) {
      const n = (i + 1) % s, out = p => { const d = [p[0] - x, p[1] - y, (p[2] - z) / tall + r * 0.35], l = Math.hypot(...d) || 1; return d.map(v => v / l); };
      const [a, b, c, d] = [all[j][i], all[j][n], all[j + 1][n], all[j + 1][i]];
      const shade = {color: leaf.color.map(v => v * (0.55 + 0.45 * (j + 1) / rings)), q: leaf.q};
      m.tri([a, b, c], [out(a), out(b), out(c)], shade);
      m.tri([a, c, d], [out(a), out(c), out(d)], shade);
    }
  };
  if (kind === 'cone') {
    ball(0, 0, 3.0, 1.9, 1.0, 1);
    ball(0, 0, 5.2, 1.4, 1.25, 2);
    if (fine) ball(0, 0, 7.2, 0.8, 1.6, 3);
  } else {
    ball(0, 0, 4.3, 2.1, 0.95, 1);
    ball(0.9, 0.5, 5.4, 1.5, 0.9, 2);
    if (fine) { ball(-0.9, -0.7, 5.1, 1.5, 0.9, 3); ball(0.1, -0.4, 6.2, 1.2, 0.9, 4); }
  }
  return m.geometry();
}

const lampShape = () => new Shape().bar([0, 0, 0], [0, 0, 7.2], 0.14, P.pole).bar([0, 0, 7.1], [1.5, 0, 7.5], 0.1, P.pole)
    .box(1.0, 1.9, -0.14, 0.14, 7.42, 7.52, P.pole).box(1.05, 1.85, -0.11, 0.11, 7.36, 7.42, color([1, 0.86, 0.62], 0.3, 0, -9)).geometry();

export class Town {
  constructor(scene, corridor, buildings, terrain, models, month) {
    Object.assign(this, {scene, corridor, buildings, terrain, month});
    this.tiles = new Map();
    this.busy = 0;
    this.shapes = {round: [tree('round', true), tree('round', false)], cone: [tree('cone', true), tree('cone', false)], lamp: lampShape()};
    this.cars = [];
    this.nodes = new Map(); // 交差点 → つながる道
    this.fleet = ['sedan', 'van', 'truck'].map(k => new Crowd(models[k], 500));
    for (const c of this.fleet) scene.add(c.mesh);
    this.want = 260;
  }

  settleAll() { for (const t of this.tiles.values()) for (const g of t.groups) settle(g); }

  update(mx, my, reach) {
    const s = 1 / N / origin.unit, r = Math.ceil(reach / s), cx = Math.floor(mx * N), cy = Math.floor(my * N), list = [];
    for (let j = -r; j <= r; j++) for (let i = -r; i <= r; i++) {
      const dx = Math.max(0, Math.abs((cx + i + 0.5) / N - mx) - 0.5 / N) / origin.unit, dy = Math.max(0, Math.abs((cy + j + 0.5) / N - my) - 0.5 / N) / origin.unit;
      const d = Math.hypot(dx, dy), key = `${cx + i}/${cy + j}`, t = this.tiles.get(key);
      if (d < reach && !t) list.push([d, cx + i, cy + j, key]);
      if (t) {
        t.d = d;
        for (const m of t.near) m.visible = d < 300;
        // 木は 9 分の 1 ずつ、近い所だけ細かい形にする
        for (const c of t.woods) {
          const q = Math.hypot(c.x - mx, c.y - my) / origin.unit < 170;
          c.near.visible = q;
          c.far.visible = !q;
        }
      }
    }
    list.sort((a, b) => a[0] - b[0]);
    while (this.busy < 2 && list.length) {
      const [, x, y, key] = list.shift(), t = {groups: [], near: [], woods: [], roads: [], x, y, d: 0};
      this.tiles.set(key, t);
      this.busy++;
      this._make(t, x, y).catch(e => console.warn('街', e.message)).finally(() => this.busy--);
    }
    for (const [key, t] of this.tiles) {
      const d = Math.hypot((t.x + 0.5) / N - mx, (t.y + 0.5) / N - my) / origin.unit;
      if (d > reach + 1500) this._drop(key, t);
    }
    return this.busy + list.length;
  }

  /** 季節を変える。木の色が変わるので、街を作り直す。 */
  setMonth(m) {
    if (m === this.month) return;
    this.month = m;
    for (const [key, t] of [...this.tiles]) this._drop(key, t);
  }

  _drop(key, t) {
    t.gone = true;
    for (const g of t.groups) {
      this.scene.remove(g);
      g.traverse(o => { if (o.isInstancedMesh) o.dispose(); else if (o.isMesh) o.geometry.dispose(); });
    }
    for (const r of t.roads) {
      r.gone = true;
      for (const k of [r.from, r.to]) {
        const n = (this.nodes.get(k) || []).filter(o => o.road !== r);
        if (n.length) this.nodes.set(k, n); else this.nodes.delete(k);
      }
    }
    this.tiles.delete(key);
  }

  async _make(t, x, y) {
    const [tile] = await Promise.all([mapTile(Z, x, y), demReady(x / N, y / N, (x + 1) / N, (y + 1) / N)]);
    if (t.gone) return;
    const add = g => {
      if (t.gone || !g) return;
      t.groups.push(g);
      this.scene.add(g);
    };
    const mx = (x + 0.5) / N, my = (y + 0.5) / N, unit = unitAt(my);
    const block = document.createElement('canvas'); // 木を植えられない所
    block.width = block.height = 256;
    const pen = block.getContext('2d', {willReadFrequently: true});
    pen.lineCap = 'round';
    pen.fillStyle = pen.strokeStyle = '#fff';
    const px = 256 / (1 / N / unit); // 1 m の画素数
    const group = new THREE.Group();
    group.userData = {mx, my, unit};
    if (tile) {
      this._roads(t, group, tile, x, y, mx, my, unit, pen, px);
      this._rails(group, tile, x, y, mx, my, unit, pen, px);
      const b = tile.layers.BldA;
      for (let i = 0; i < (b?.length || 0); i++) {
        pen.beginPath();
        for (const ring of b.feature(i).loadGeometry()) ring.forEach((p, j) => pen[j ? 'lineTo' : 'moveTo'](p.x / b.extent * 256, p.y / b.extent * 256));
        pen.fill();
        pen.lineWidth = px * 2.5;
        pen.stroke();
      }
    }
    settle(group);
    add(group);
    // 木は、写真の緑の所に植える
    const pic = await this.terrain.pixels(x, y);
    if (pic && !t.gone) this._trees(t, group, pic, pen.getImageData(0, 0, 256, 256).data, x, y, mx, my, unit);
    // 国の建物を待ってから、ない所だけを地理院の輪郭で埋める
    await this.buildings.cover(x / N, y / N, (x + 1) / N, (y + 1) / N);
    if (!t.gone && tile) add(this.buildings.outline(tile.layers.BldA, x, y, N));
  }

  _lines(layer, x, y, run) {
    for (let i = 0; i < (layer?.length || 0); i++) {
      const f = layer.feature(i);
      for (const g of f.loadGeometry()) run(g.map(p => [(x + p.x / layer.extent) / N, (y + p.y / layer.extent) / N]), f.properties);
    }
  }

  /** 道の帯を作る。[high] は橋の高さ。 */
  _ribbon(out, pts, w, lift, mx, my, unit, ends, deck) {
    let s = 0;
    const long = pts.at(-1).s;
    const rows = pts.map((p, i) => {
      const a = pts[Math.max(0, i - 1)], b = pts[Math.min(pts.length - 1, i + 1)];
      let nx = -(b.y - a.y), ny = b.x - a.x;
      const l = Math.hypot(nx, ny) || 1;
      nx /= l;
      ny /= l;
      s = p.s;
      const end = Math.min(ends[0] ? s : 999, ends[1] ? long - s : 999);
      return [-1, 1].map(k => {
        const qx = p.x + nx * k * w / 2, qy = p.y + ny * k * w / 2;
        const gx = mx + qx * unit, gy = my + qy * unit;
        const h = p.h !== undefined ? p.h : this.corridor.carve(gx, gy, ground(gx, gy));
        return {p: [qx, h + lift, qy], r: [k * w / 2, s, w, end]};
      });
    });
    for (let i = 0; i < rows.length - 1; i++) {
      const [a, b] = rows[i], [c, d] = rows[i + 1];
      for (const v of [a, b, c, c, b, d]) { out.pos.push(...v.p); out.r.push(...v.r); }
      if (deck && (pts[i].up > 1.5 || pts[i + 1].up > 1.5)) {
        // 橋桁と欄干
        const S = (q, z) => [q.p[0], -q.p[2], q.p[1] + z];
        deck.face([S(a, 0.9), S(c, 0.9), S(c, -1.3), S(a, -1.3)], P.pale).face([S(b, 0.9), S(b, -1.3), S(d, -1.3), S(d, 0.9)], P.pale)
            .face([S(a, -1.3), S(c, -1.3), S(d, -1.3), S(b, -1.3)], P.concrete);
      }
    }
  }

  _mesh(group, out, material) {
    if (!out.pos.length) return;
    const g = new THREE.BufferGeometry(), n = out.pos.length / 3;
    g.setAttribute('position', new THREE.BufferAttribute(new Float32Array(out.pos), 3));
    g.setAttribute('r', new THREE.BufferAttribute(new Float32Array(out.r), 4));
    const nor = new Float32Array(n * 3);
    for (let i = 0; i < n; i++) nor[i * 3 + 1] = 1;
    g.setAttribute('normal', new THREE.BufferAttribute(nor, 3));
    const m = new THREE.Mesh(g, material);
    m.receiveShadow = true;
    group.add(m);
  }

  /** 折れ線を細かく分け、橋なら両岸を結ぶ高さを付ける。 */
  _points(g, mx, my, unit, gap, rise) {
    const p = [];
    let s = 0;
    for (let i = 0; i < g.length; i++) {
      const x = (g[i][0] - mx) / unit, y = (g[i][1] - my) / unit;
      if (i) {
        const a = p.at(-1), d = Math.hypot(x - a.x, y - a.y), n = Math.ceil(d / gap);
        if (d < 0.05) continue;
        for (let k = 1; k <= n; k++) p.push({x: a.x + (x - a.x) * k / n, y: a.y + (y - a.y) * k / n, s: s + d * k / n});
        s += d;
      } else p.push({x, y, s: 0});
    }
    if (rise) {
      const level = q => { const h = groundRaw(mx + q.x * unit, my + q.y * unit); return h === undefined || h === SEA ? 0 : h; };
      const a = level(p[0]), b = level(p.at(-1)), long = p.at(-1).s || 1;
      for (const q of p) {
        const t = q.s / long, ramp = Math.min(1, q.s / 60), back = Math.min(1, (long - q.s) / 60);
        const up = Math.min(rise.high, mix(rise.a, rise.high, ramp), mix(rise.b, rise.high, back));
        q.h = Math.max(mix(a, b, t), level(q) - 2) + up;
        q.up = q.h - level(q);
      }
    }
    return p;
  }

  _roads(t, group, tile, x, y, mx, my, unit, pen, px) {
    const layer = tile.layers.RdCL, list = [], joints = new Map();
    const key = p => `${Math.round(p[0] * 2 ** 26)},${Math.round(p[1] * 2 ** 26)}`;
    this._lines(layer, x, y, (g, o) => {
      if (o.vt_code === 2704 || o.vt_code >= 2720 || g.length < 2) return; // トンネルと歩道
      const w = WIDTH[o.vt_rnkwidth] || 4.4, bridge = o.vt_code === 2703;
      const lift = bridge ? 6.5 * Math.max(1, o.vt_lvorder || 0) * (o.vt_motorway === 1 ? 1.4 : 0.8) : 0;
      const r = {g, w, from: key(g[0]), to: key(g.at(-1)), lift, fast: o.vt_motorway === 1};
      list.push(r);
      for (const k of [r.from, r.to]) joints.set(k, [...(joints.get(k) || []), r]);
    });
    const out = {pos: [], r: []}, deck = new Shape(), lamps = [], greens = [];
    const inside = p => p[0] >= x / N && p[0] < (x + 1) / N && p[1] >= y / N && p[1] < (y + 1) / N;
    const low = k => Math.min(...joints.get(k).map(r => r.lift));
    for (const r of list) {
      const edge = k => { const g = k === r.from ? r.g[0] : r.g.at(-1); return !inside(g); };
      // 高い道どうしのつなぎ目は高いまま、地上の道とのつなぎ目では下りる
      const rise = r.lift ? {high: r.lift, a: edge(r.from) ? r.lift : low(r.from), b: edge(r.to) ? r.lift : low(r.to)} : null;
      const pts = this._points(r.g, mx, my, unit, 9, rise);
      if (pts.length < 2) continue;
      const busy = k => joints.get(k).filter(o => o.w > 3).length > 2;
      this._ribbon(out, pts, r.w, 0.09 + r.w * 0.004, mx, my, unit, [busy(r.from), busy(r.to)], r.lift ? deck : null);
      pen.lineWidth = Math.max(2, (r.w + 3) * px);
      pen.beginPath();
      r.g.forEach((p, j) => pen[j ? 'lineTo' : 'moveTo']((p[0] * N - x) * 256, (p[1] * N - y) * 256));
      pen.stroke();
      if (r.lift) for (let s = 15; s < pts.at(-1).s; s += 30) {
        const q = pts.find(v => v.s >= s);
        if (q?.up > 3 && !this.corridor.blocks(mx + q.x * unit, my + q.y * unit)) deck.bar([q.x, -q.y, q.h - q.up - 2], [q.x, -q.y, q.h - 1.2], Math.min(2.2, r.w * 0.2), P.concrete);
      }
      const road = {pts, w: r.w, from: r.from, to: r.to, mx, my, unit, long: pts.at(-1).s, fast: r.fast, lift: !!r.lift};
      if (r.w > 4 && road.long > 6) {
        t.roads.push(road);
        for (const [k, dir] of [[r.from, 1], [r.to, -1]]) this.nodes.set(k, [...(this.nodes.get(k) || []), {road, dir}]);
      }
      if (r.w > 7 && !r.fast) for (let s = 12, n = 0; s < road.long - 10; s += 12, n++) {
        const i = pts.findIndex(v => v.s >= s), a = pts[i - 1], b = pts[i];
        if (!a || !inside([mx + b.x * unit, my + b.y * unit])) continue;
        const yaw = Math.atan2(-(b.y - a.y), b.x - a.x), e = (n % 2 ? 1 : -1), o = r.w / 2 - 0.7;
        const q = {x: b.x + Math.sin(yaw) * e * o * -1, y: b.y + Math.cos(yaw) * e * o * -1, yaw: yaw - e * Math.PI / 2, h: b.h};
        if (this.corridor.blocks(mx + q.x * unit, my + q.y * unit, 1)) continue;
        if (n % 3 === 0) lamps.push(q);
        else if (r.w > 12 && !r.lift) greens.push(q);
      }
    }
    this._mesh(group, out, road);
    if (deck.v.length) {
      const m = new THREE.Mesh(deck.geometry(), stuff);
      m.castShadow = m.receiveShadow = true;
      group.add(m);
    }
    const level = q => q.h ?? ground(mx + q.x * unit, my + q.y * unit);
    if (lamps.length) {
      const c = new Crowd(this.shapes.lamp, lamps.length);
      for (const q of lamps) c.put(q.x, level(q), q.y, q.yaw);
      group.add(c.still());
      t.near.push(c.mesh);
    }
    t.greens = greens.map(q => [q.x, level(q), q.y]);
  }

  _rails(group, tile, x, y, mx, my, unit, pen, px) {
    const out = {pos: [], r: []}, deck = new Shape();
    this._lines(tile.layers.RailCL, x, y, (g, o) => {
      if (g.length < 2 || o.vt_railstate === '地下' || o.vt_railstate === 'トンネル') return;
      const mid = g[g.length >> 1];
      const same = p => { const q = this.corridor.near(...p, v => v.line.mode === 'rail'); return q && q.r < 9; };
      if (same(mid) && (same(g[0]) || same(g.at(-1)))) return; // 自分の線路と重なる
      const w = o.vt_sngldbl === '単線' ? 5 : 8.6, high = /高架/.test(o.vt_railstate) ? 7.5 : 0;
      const pts = this._points(g, mx, my, unit, 9, high ? {high, a: high, b: high} : null);
      if (pts.length < 2) return;
      this._ribbon(out, pts, w, 0.35, mx, my, unit, [false, false], high ? deck : null);
      if (high) for (let s = 10; s < pts.at(-1).s; s += 22) {
        const q = pts.find(v => v.s >= s);
        if (q.up > 3) deck.bar([q.x, -q.y, q.h - q.up - 2], [q.x, -q.y, q.h - 1.1], 1.8, P.concrete);
      }
      pen.lineWidth = (w + 4) * px;
      pen.beginPath();
      g.forEach((p, j) => pen[j ? 'lineTo' : 'moveTo']((p[0] * N - x) * 256, (p[1] * N - y) * 256));
      pen.stroke();
    });
    this._mesh(group, out, track);
    if (deck.v.length) {
      const m = new THREE.Mesh(deck.geometry(), stuff);
      m.castShadow = m.receiveShadow = true;
      group.add(m);
    }
  }

  _trees(t, group, pic, block, x, y, mx, my, unit) {
    const spots = (t.greens || []).map(([a, b, c]) => [a, b, c, 0.75 + hash(a, c) * 0.35, 'round', true]);
    const size = 1 / N / unit, gap = 7.5, n = Math.floor(size / gap), p = pic.data;
    for (let j = 0; j < n; j++) {
      for (let i = 0; i < n; i++) {
        const u = (i + 0.2 + 0.6 * hash(x + i * 3.1, y + j * 7.7)) / n, v = (j + 0.2 + 0.6 * hash(x + i * 9.3, y - j * 2.9)) / n;
        const k = (Math.floor(v * 512) * 512 + Math.floor(u * 512)) * 4, r = p[k], g = p[k + 1], b = p[k + 2];
        const light = (r + g + b) / 3;
        // 森の写真は青みがかることがある。灰色（道や屋根の影）は除く
        if (!(g > r + 3 && g > b - 5 && g - r > light * 0.04 && light < 118 && light > 14)) continue;
        const m = (Math.floor(v * 256) * 256 + Math.floor(u * 256)) * 4;
        if (block[m] > 60 || (pic.wet && pic.wet[m] > 100)) continue;
        // 明るい草地には、まばらに
        if (hash(i * 5.3 + x, j * 3.7 + y) > (light < 70 ? 0.95 : light < 95 ? 0.5 : 0.2)) continue;
        const gx = (x + u) / N, gy = (y + v) / N;
        if (this.corridor.blocks(gx, gy, 3)) continue;
        const q = groundRaw(gx, gy);
        if (q === SEA || q === undefined) continue;
        spots.push([(gx - mx) / unit, q, (gy - my) / unit, 0.5 + hash(i, j) * 0.6, q > 120 && hash(j, i) < 0.6 ? 'cone' : hash(i + 4, j) < 0.16 ? 'cone' : 'round', false]);
      }
    }
    const most = 2800, step = Math.max(1, spots.length / most);
    const pick = [];
    for (let i = 0; i < spots.length; i += step) pick.push(spots[Math.floor(i)]);
    for (const kind of ['round', 'cone']) {
      const cells = new Map();
      for (const s of pick) {
        if (s[4] !== kind) continue;
        const i = clamp(Math.floor((s[0] / size + 0.5) * 3), 0, 2), j = clamp(Math.floor((s[2] / size + 0.5) * 3), 0, 2), k = j * 3 + i;
        if (!cells.has(k)) cells.set(k, []);
        cells.get(k).push(s);
      }
      for (const [k, list] of cells) {
        const wood = {x: mx + ((k % 3) - 1) / 3 / N, y: my + (Math.floor(k / 3) - 1) / 3 / N};
        for (const [level, name] of [[0, 'near'], [1, 'far']]) {
          const c = new Crowd(this.shapes[kind][level], list.length);
          for (const s of list) c.put(s[0], s[1], s[2], hash(s[0], s[2]) * 6.28, 0, this._leaf(kind, hash(s[2], s[0]), s[5]), s[3]);
          wood[name] = c.still();
          wood[name].visible = level === 1;
          group.add(wood[name]);
        }
        t.woods.push(wood);
      }
    }
  }

  /** 葉の色。月で変える。 */
  _leaf(kind, h, street) {
    const s = 0.8 + h * 0.4, m = this.month;
    if (kind === 'cone') return [0.055 * s, 0.115 * s, 0.05 * s];
    const bare = (h * 7.3) % 1;
    if (m === 4 && bare < (street ? 0.6 : 0.05)) return [0.78, 0.5 + 0.08 * h, 0.58]; // 桜
    if ((m === 11 || m === 12) && bare < 0.55) return h < 0.5 ? [0.48 * s, 0.13, 0.04] : [0.55 * s, 0.33 * s, 0.05];
    if ((m === 1 || m === 2 || m === 12) && bare < 0.5) return [0.2 * s, 0.16 * s, 0.11 * s];
    return m >= 4 && m <= 6 ? [0.12 * s, 0.215 * s, 0.055 * s] : [0.085 * s, 0.155 * s, 0.05 * s];
  }

  /** 車を走らせる。[dt] は実際の秒に時計の速さを掛けたもの（上限あり）。 */
  drive(dt, mx, my, quality) {
    const roads = [];
    for (const t of this.tiles.values()) if (t.d < 700) for (const r of t.roads) if (r.w > 7) roads.push(r);
    const want = roads.length ? Math.min(this.want * quality, roads.length * 2.5) : 0;
    for (let k = 0; k < 12 && this.cars.length < want; k++) {
      const r = roads[Math.floor(Math.random() * roads.length)];
      const lanes = Math.max(1, Math.floor((r.w / 2 - (r.w > 12 ? 3 : 1.5)) / 3.2));
      const tone = [[0.85, 0.86, 0.87], [0.85, 0.86, 0.87], [0.05, 0.05, 0.06], [0.05, 0.05, 0.06], [0.45, 0.47, 0.5], [0.45, 0.47, 0.5], [0.26, 0.04, 0.05], [0.08, 0.13, 0.28], [0.5, 0.46, 0.4], [0.7, 0.71, 0.72]];
      const type = Math.random();
      this.cars.push({road: r, dir: Math.random() < 0.5 ? 1 : -1, s: Math.random() * r.long, lane: Math.floor(Math.random() * lanes), v: 0,
        top: (r.fast ? 20 : 9.5) * (0.85 + Math.random() * 0.3), type: type < 0.55 ? 0 : type < 0.85 ? 1 : 2, tint: tone[Math.floor(Math.random() * tone.length)]});
    }
    for (const c of this.fleet) c.begin();
    // 同じ車線の前の車に近づきすぎない
    const queue = new Map();
    for (const c of this.cars) {
      let q = queue.get(c.road);
      if (!q) queue.set(c.road, q = []);
      q.push(c);
    }
    const stay = [];
    for (const c of this.cars) {
      if (c.road.gone) continue;
      let gap = 1e9;
      for (const o of queue.get(c.road)) if (o !== c && o.dir === c.dir && o.lane === c.lane && o.s > c.s) gap = Math.min(gap, o.s - c.s);
      const aim = c.top * clamp((gap - 7) / 14, 0, 1);
      c.v += clamp(aim - c.v, -7 * dt, 2.5 * dt);
      c.s += Math.max(0, c.v) * dt;
      if (c.s > c.road.long) {
        const node = c.dir > 0 ? c.road.to : c.road.from;
        const next = (this.nodes.get(node) || []).filter(o => o.road !== c.road && !o.road.gone && (o.road.w > 7 || Math.random() < 0.1));
        if (!next.length) continue;
        const o = next[Math.floor(Math.random() * next.length)];
        c.s = Math.min(c.s - c.road.long, o.road.long * 0.9);
        c.road = o.road;
        c.dir = o.dir;
        c.lane = Math.min(c.lane, Math.max(0, Math.floor((o.road.w / 2 - 2) / 3.2) - 1));
      }
      stay.push(c);
      const r = c.road, s = c.dir > 0 ? c.s : r.long - c.s;
      let lo = 0, hi = r.pts.length - 1;
      while (hi - lo > 1) { const m = (lo + hi) >> 1; if (r.pts[m].s <= s) lo = m; else hi = m; }
      const a = r.pts[lo], b = r.pts[hi], f = clamp((s - a.s) / (b.s - a.s || 1), 0, 1);
      const gx = r.mx + mix(a.x, b.x, f) * r.unit, gy = r.my + mix(a.y, b.y, f) * r.unit;
      const wx = (gx - origin.x) / origin.unit, wz = (gy - origin.y) / origin.unit;
      const yaw = Math.atan2(-(b.y - a.y), b.x - a.x) + (c.dir < 0 ? Math.PI : 0);
      c.yaw = c.yaw === undefined ? yaw : c.yaw + Math.atan2(Math.sin(yaw - c.yaw), Math.cos(yaw - c.yaw)) * Math.min(1, dt * 4);
      const o = 1.7 + c.lane * 3.3, lx = -Math.sin(yaw) * o, lz = -Math.cos(yaw) * o;
      const h = a.h !== undefined ? mix(a.h, b.h, f) : this.corridor.carve(gx, gy, ground(gx, gy));
      this.fleet[c.type].put(wx + lx, h + 0.16, wz + lz, c.yaw, 0, c.tint);
    }
    this.cars = stay;
    for (const c of this.fleet) c.end();
  }
}
