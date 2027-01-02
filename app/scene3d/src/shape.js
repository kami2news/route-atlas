// 形を組む道具と、車両・構造物に使う 1 つの材質。
// 形は x が前、y が左、z が上の m で書き、three の向き（y が上）に直して出す。

import * as THREE from 'three';

import {SNOW, ground} from './weather.js';

export const night = {value: 0};

/** 色と、[粗さ, 金属, 光, 路線の色の割合]。光は正なら昼も、負なら夜だけ。 */
const paint = (color, rough = 0.6, metal = 0, glow = 0, tint = 0) => ({color, q: [rough, metal, glow, tint]});
export const P = {
  steel: paint([0.74, 0.76, 0.78], 0.32, 0.75),
  white: paint([0.9, 0.91, 0.92], 0.3, 0.1),
  band: paint([1, 1, 1], 0.35, 0.1, 0, 1),
  glass: paint([0.03, 0.04, 0.05], 0.06, 0.2),
  cabin: paint([0.9, 0.84, 0.66], 0.2, 0, -1.5), // 夜に明るい窓
  shade: paint([0.1, 0.11, 0.12], 0.1, 0.2, -0.0001),
  dark: paint([0.09, 0.095, 0.1], 0.7, 0.2),
  under: paint([0.16, 0.165, 0.17], 0.75, 0.3),
  grey: paint([0.45, 0.47, 0.49], 0.6, 0.2),
  seam: paint([0.25, 0.26, 0.27], 0.6, 0.3),
  rubber: paint([0.03, 0.03, 0.03], 0.9, 0),
  lamp: paint([1, 0.97, 0.88], 0.3, 0, 6),
  tail: paint([1, 0.06, 0.03], 0.3, 0, 3),
  amber: paint([1, 0.55, 0.12], 0.3, 0, 2.2),
  concrete: paint([0.56, 0.555, 0.53], 0.93),
  pale: paint([0.68, 0.675, 0.65], 0.9),
  ballast: paint([0.3, 0.275, 0.25], 1),
  sleeper: paint([0.47, 0.46, 0.44], 0.95),
  rail: paint([0.62, 0.58, 0.55], 0.28, 0.9),
  rust: paint([0.3, 0.2, 0.14], 0.8, 0.4),
  pole: paint([0.5, 0.52, 0.53], 0.55, 0.5),
  wire: paint([0.08, 0.08, 0.09], 0.5, 0.5),
  tactile: paint([0.85, 0.66, 0.08], 0.85),
  roof: paint([0.72, 0.74, 0.76], 0.5, 0.35),
  tube: paint([1, 0.98, 0.93], 0.4, 0, 1.6),
  tunnel: paint([0.2, 0.2, 0.195], 0.95),
  wood: paint([0.4, 0.27, 0.16], 0.8),
};
export const color = (c, rough, metal, glow, tint) => paint(c, rough, metal, glow, tint);

const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
const cross = (u, w) => [u[1] * w[2] - u[2] * w[1], u[2] * w[0] - u[0] * w[2], u[0] * w[1] - u[1] * w[0]];
const unit = v => { const l = Math.hypot(...v) || 1; return [v[0] / l, v[1] / l, v[2] / l]; };

export class Shape {
  constructor() { this.v = []; }

  tri(p, n, k) {
    for (let i = 0; i < 3; i++) this.v.push(p[i][0], p[i][2], -p[i][1], n[i][0], n[i][2], -n[i][1], ...k.color, ...k.q);
  }

  /** 平らな面。頂点は、表から見て左回り。 */
  face(p, k) {
    const n = unit(cross(sub(p[1], p[0]), sub(p[2], p[0])));
    for (let i = 1; i < p.length - 1; i++) this.tri([p[0], p[i], p[i + 1]], [n, n, n], k);
    return this;
  }

  box(x0, x1, y0, y1, z0, z1, k, top = k) {
    const p = (x, y, z) => [x ? x1 : x0, y ? y1 : y0, z ? z1 : z0];
    this.face([p(0, 0, 1), p(1, 0, 1), p(1, 1, 1), p(0, 1, 1)], top);
    this.face([p(0, 0, 0), p(0, 1, 0), p(1, 1, 0), p(1, 0, 0)], k);
    this.face([p(1, 0, 0), p(1, 1, 0), p(1, 1, 1), p(1, 0, 1)], k);
    this.face([p(0, 0, 0), p(0, 0, 1), p(0, 1, 1), p(0, 1, 0)], k);
    this.face([p(0, 1, 0), p(0, 1, 1), p(1, 1, 1), p(1, 1, 0)], k);
    this.face([p(0, 0, 0), p(1, 0, 0), p(1, 0, 1), p(0, 0, 1)], k);
    return this;
  }

  /** 2 点を結ぶ角棒。 */
  bar(a, b, w, k) {
    const d = unit(sub(b, a)), up = Math.abs(d[2]) > 0.9 ? [1, 0, 0] : [0, 0, 1];
    const s = unit(cross(up, d)), t = cross(d, s), h = w / 2;
    const q = (p, i, j) => p.map((v, m) => v + s[m] * i * h + t[m] * j * h);
    const r = [[1, 1], [-1, 1], [-1, -1], [1, -1]];
    for (let i = 0; i < 4; i++) {
      const [m, n] = [r[i], r[(i + 1) % 4]];
      this.face([q(a, ...m), q(a, ...n), q(b, ...n), q(b, ...m)], k);
    }
    return this.face(r.map(c => q(b, ...c)), k).face([...r].reverse().map(c => q(a, ...c)), k);
  }

  /** 前後に並べた輪をつなぐ。輪は後ろから前へ、点は前から見て左回り。[soft] なら丸く見せる。 */
  loft(rings, paints, soft = true, open = false) {
    const n = rings[0].length, last = open ? n - 1 : n;
    const nor = rings.map((ring, r) => ring.map((p, i) => {
      const a = rings[Math.max(0, r - 1)][i], b = rings[Math.min(rings.length - 1, r + 1)][i];
      const c = ring[open ? Math.max(0, i - 1) : (i + n - 1) % n], d = ring[open ? Math.min(n - 1, i + 1) : (i + 1) % n];
      return unit(cross(sub(d, c), sub(b, a)).map(v => -v));
    }));
    for (let r = 0; r < rings.length - 1; r++) {
      for (let i = 0; i < last; i++) {
        const j = (i + 1) % n, k = typeof paints === 'function' ? paints(r, i) : Array.isArray(paints) ? paints[i % paints.length] : paints;
        const a = rings[r][i], b = rings[r + 1][i], c = rings[r + 1][j], d = rings[r][j];
        if (!soft) { this.face([a, b, c, d], k); continue; }
        this.tri([a, b, c], [nor[r][i], nor[r + 1][i], nor[r + 1][j]], k);
        this.tri([a, c, d], [nor[r][i], nor[r + 1][j], nor[r][j]], k);
      }
    }
    return this;
  }

  /** x 軸の向きの筒。[rings] は [x, 半径, 中心の y, 中心の z]。 */
  tube(rings, k, sides = 14) {
    return this.loft(rings.map(([x, r, y = 0, z = 0]) =>
      Array.from({length: sides}, (_, i) => {
        const t = -2 * Math.PI * i / sides;
        return [x, y + Math.cos(t) * r, z + Math.sin(t) * r];
      })), k);
  }

  /** 車輪など、左右の向きの円柱。 */
  wheel(x, y, z, r, w, k, sides = 14) {
    const ring = Array.from({length: sides}, (_, i) => [x + Math.cos(2 * Math.PI * i / sides) * r, z + Math.sin(2 * Math.PI * i / sides) * r]);
    for (const [s, yy] of [[1, y + w / 2], [-1, y - w / 2]]) {
      const f = ring.map(([a, b]) => [a, yy, b]);
      this.face(s > 0 ? f.reverse() : f, k);
    }
    ring.forEach(([a, b], i) => {
      const [c, d] = ring[(i + 1) % sides];
      this.face([[a, y - w / 2, b], [a, y + w / 2, b], [c, y + w / 2, d], [c, y - w / 2, d]].reverse(), k);
    });
    return this;
  }

  add(other, x = 0, y = 0, z = 0, turn = 0) {
    const c = Math.cos(turn), s = Math.sin(turn), o = other.v;
    for (let i = 0; i < o.length; i += 13) {
      const px = o[i], py = -o[i + 2], nx = o[i + 3], ny = -o[i + 5];
      this.v.push(px * c - py * s + x, o[i + 1] + z, -(px * s + py * c + y), nx * c - ny * s, o[i + 4], -(nx * s + ny * c), ...o.slice(i + 6, i + 13));
    }
    return this;
  }

  geometry() {
    const n = this.v.length / 13, g = new THREE.BufferGeometry();
    const b = new THREE.InterleavedBuffer(new Float32Array(this.v), 13);
    for (const [name, size, at] of [['position', 3, 0], ['normal', 3, 3], ['color', 3, 6], ['q', 4, 9]]) {
      g.setAttribute(name, new THREE.InterleavedBufferAttribute(b, size, at));
    }
    g.userData.n = n;
    this.v = null;
    return g;
  }
}

function make(extra = {}) {
  const m = new THREE.MeshStandardMaterial({vertexColors: true, side: THREE.DoubleSide, ...extra});
  m.onBeforeCompile = s => {
    s.uniforms.night = night;
    s.uniforms.snow = ground.snow;
    s.vertexShader = s.vertexShader.replace('#include <common>', `#include <common>
      attribute vec4 q; varying vec4 vq; varying vec3 wp;
      #ifdef USE_INSTANCING
      attribute vec3 tint;
      #endif`)
        .replace('#include <color_vertex>', `#include <color_vertex>
      vq = q;
      #ifdef USE_INSTANCING
      vColor.rgb = mix(vColor.rgb, tint, q.w);
      wp = (modelMatrix * instanceMatrix * vec4(position, 1.0)).xyz;
      #else
      wp = (modelMatrix * vec4(position, 1.0)).xyz;
      #endif`);
    s.fragmentShader = s.fragmentShader.replace('#include <common>', `#include <common>
      varying vec4 vq; varying vec3 wp; uniform float night, snow;
      ${SNOW}
      float sh(vec3 p) { p = fract(p * vec3(0.1031, 0.1030, 0.0973)); p += dot(p, p.yzx + 33.33); return fract((p.x + p.y) * p.z); }
      float sn(vec3 p) { vec3 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
        return mix(mix(mix(sh(i), sh(i + vec3(1,0,0)), f.x), mix(sh(i + vec3(0,1,0)), sh(i + vec3(1,1,0)), f.x), f.y),
                   mix(mix(sh(i + vec3(0,0,1)), sh(i + vec3(1,0,1)), f.x), mix(sh(i + vec3(0,1,1)), sh(i + vec3(1,1,1)), f.x), f.y), f.z); }`)
        .replace('#include <color_fragment>', `#include <color_fragment>
      if (vq.x > 0.85) { // 石や土は、汚れと粒を付ける
        float fine = smoothstep(60.0, 10.0, distance(wp, cameraPosition));
        diffuseColor.rgb *= 0.74 + 0.3 * sn(wp * 0.45) + 0.22 * sn(wp * vec3(2.2, 0.5, 2.2)) + (vq.x > 0.98 ? 1.1 : 0.25) * fine * (sn(wp * 9.0) - 0.5);
        if (vq.x > 0.96 && vq.x < 0.98) { // 葉の細かい明暗
          float leaf = smoothstep(220.0, 30.0, distance(wp, cameraPosition));
          diffuseColor.rgb *= mix(0.9, 0.35 + 0.75 * sn(wp * 3.1) + 0.75 * sn(wp * 8.0), leaf);
        }
      }`)
        .replace('#include <roughnessmap_fragment>', `float roughnessFactor = vq.x;
      if (snow > 0.0 && vq.z == 0.0) {
        float up = inverseTransformDirection(normalize(vNormal), viewMatrix).y;
        // 葉は上だけ、走る車両の屋根は薄く積もる
        diffuseColor.rgb = snowy(diffuseColor.rgb, up, wp.xz, snow * (vq.x > 0.96 && vq.x < 0.98 ? 0.8 : vq.x > 0.85 ? 1.0 : vq.y > 0.2 ? 0.35 : 0.0));
      }`)
        .replace('#include <metalnessmap_fragment>', 'float metalnessFactor = vq.y;')
        .replace('#include <emissivemap_fragment>', `
      totalEmissiveRadiance += diffuseColor.rgb * (max(vq.z, 0.0) * (0.35 + 0.65 * night) + max(-vq.z, 0.0) * night);`);
  };
  m.customProgramCacheKey = () => 'stuff';
  return m;
}
export const stuff = make();
/** 隠れている車両を透かして描く材質。 */
export const ghost = make({blending: THREE.CustomBlending, blendSrc: THREE.ConstantAlphaFactor, blendDst: THREE.OneMinusConstantAlphaFactor,
  blendAlpha: 0.45, depthFunc: THREE.GreaterDepth, depthWrite: false});

const M = new THREE.Matrix4(), E = new THREE.Euler(0, 0, 0, 'YZX'), Q = new THREE.Quaternion(),
      A = new THREE.Vector3(), S = new THREE.Vector3(1, 1, 1);

/** 同じ形をたくさん置く。毎コマ begin → put → end。 */
export class Crowd {
  constructor(geometry, max, material = stuff, shadow = true) {
    // 形の中身は共有し、置き場所と色だけを別に持つ
    const shared = geometry;
    geometry = new THREE.BufferGeometry();
    for (const k of Object.keys(shared.attributes)) if (k !== 'tint') geometry.setAttribute(k, shared.attributes[k]);
    geometry.setIndex(shared.index);
    this.mesh = new THREE.InstancedMesh(geometry, material, max);
    this.tint = new THREE.InstancedBufferAttribute(new Float32Array(max * 3).fill(1), 3);
    geometry.setAttribute('tint', this.tint);
    this.mesh.castShadow = shadow;
    this.mesh.receiveShadow = true;
    this.mesh.frustumCulled = false;
    this.max = max;
    this.n = 0;
  }
  begin() { this.n = 0; }
  put(x, y, z, yaw, pitch = 0, tint = null, scale = 1, tall = scale) {
    if (this.n >= this.max) return;
    E.set(0, yaw, pitch);
    M.compose(A.set(x, y, z), Q.setFromEuler(E), S.set(scale, tall, scale));
    M.toArray(this.mesh.instanceMatrix.array, this.n * 16);
    if (tint) this.tint.array.set(tint, this.n * 3);
    this.n++;
  }
  /** 動かない物は、見えないときに描かないよう、範囲を決めておく。 */
  still() {
    this.end();
    this.mesh.computeBoundingSphere();
    this.mesh.frustumCulled = true;
    return this.mesh;
  }
  end() {
    this.mesh.count = this.n;
    this.mesh.visible = this.n > 0;
    this.mesh.instanceMatrix.needsUpdate = true;
    this.tint.needsUpdate = true;
  }
}
