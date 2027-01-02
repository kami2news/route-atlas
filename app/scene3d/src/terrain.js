// 地形。四分木で、近いほど細かい区画にする。地面は地理院の写真、水面は地図の水部から塗り分ける。

import * as THREE from 'three';
import {hash, settle, toWorld, unitAt, clamp, smooth} from './geo.js';
import {GSI, coarse, demReady, demTile, ground, image} from './dem.js';
import {mapTile} from './maptile.js';
import {SNOW, ground as weather} from './weather.js';

const GRID = 48, TOP = 10, DEEP = 17;
const dry = (() => {
  const t = new THREE.DataTexture(new Uint8Array([0, 0, 0, 255]), 1, 1);
  t.needsUpdate = true;
  return t;
})();

export const ripple = {value: 0}; // 水面の動き（秒）

function material(map, water, plain) {
  const m = new THREE.MeshStandardMaterial({map, roughness: 0.96, metalness: 0});
  m.onBeforeCompile = s => {
    s.uniforms.water = {value: water};
    s.uniforms.ripple = ripple;
    s.uniforms.plain = plain;
    s.uniforms.rainy = weather.wet;
    s.uniforms.snow = weather.snow;
    s.vertexShader = s.vertexShader.replace('#include <common>', '#include <common>\nvarying vec3 gp;')
        .replace('#include <begin_vertex>', '#include <begin_vertex>\ngp = (modelMatrix * vec4(position, 1.0)).xyz;');
    s.fragmentShader = s.fragmentShader.replace('#include <common>', `#include <common>
      varying vec3 gp; uniform sampler2D water; uniform float ripple, plain, rainy, snow;
      ${SNOW}
      float gh(vec2 p) { p = fract(p * vec2(0.1231, 0.4563)); p += dot(p, p + 45.32); return fract(p.x * p.y * 95.4); }
      float gn(vec2 p) { vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
        return mix(mix(gh(i), gh(i + vec2(1, 0)), f.x), mix(gh(i + vec2(0, 1)), gh(i + vec2(1, 1)), f.x), f.y); }`)
        .replace('#include <map_fragment>', `#include <map_fragment>
      float wet = smoothstep(0.35, 0.65, texture2D(water, vMapUv).r);
      float near = 1.0 - smoothstep(120.0, 700.0, distance(gp, cameraPosition));
      if (plain < 0.5) {
        // 写真は暗く青いので持ち上げ、近くは細かい粒を足してぼけを隠す
        vec3 k = pow(diffuseColor.rgb, vec3(0.86)) * vec3(1.1, 1.06, 0.98);
        k *= 1.0 / (1.0 + 1.5 * max(0.0, dot(k, vec3(0.3, 0.59, 0.11)) - 0.12)); // 白い地面が飛ばないようにする
        float speck = gn(gp.xz * 1.7) * 0.5 + gn(gp.xz * 6.3) * 0.3 + gn(gp.xz * 0.21) * 0.35;
        diffuseColor.rgb = k * mix(1.0, 0.62 + 0.68 * speck, near);
      }
      diffuseColor.rgb *= 1.0 - 0.38 * rainy;
      diffuseColor.rgb = snowy(diffuseColor.rgb, 1.0, gp.xz, snow * mix(1.0, 0.72, smoothstep(2500.0, 14000.0, distance(gp, cameraPosition))) * (0.74 + 0.26 * smoothstep(0.02, 0.2, dot(diffuseColor.rgb, vec3(0.33)))) * (1.0 - wet));
      diffuseColor.rgb = mix(diffuseColor.rgb, mix(vec3(0.018, 0.06, 0.075), diffuseColor.rgb, 0.12), wet);`)
        .replace('#include <roughnessmap_fragment>', '#include <roughnessmap_fragment>\nroughnessFactor = mix(roughnessFactor - 0.34 * rainy, 0.07, wet);')
        .replace('#include <normal_fragment_maps>', `#include <normal_fragment_maps>
      if (wet > 0.01) {
        vec2 q = gp.xz; float e = 0.35;
        #define WV(p) (gn((p) * 0.31 + ripple * vec2(0.5, 0.33)) + 0.6 * gn((p) * 0.83 - ripple * vec2(0.42, 0.7)) + 0.35 * gn((p) * 2.1 + ripple))
        float a = WV(q), fade = mix(0.02, 0.16, near);
        vec3 w = normalize(vec3((a - WV(q + vec2(e, 0.0))) * fade / e, 1.0, (a - WV(q + vec2(0.0, e))) * fade / e));
        normal = normalize(mix(normal, (viewMatrix * vec4(w, 0.0)).xyz, wet));
      }`);
  };
  m.customProgramCacheKey = () => 'ground';
  return m;
}

/** 写真 2×2 枚を 1 枚に貼り合わせる。 */
async function photo(z, x, y, kind) {
  const ext = kind === 'pale' ? 'png' : 'jpg', name = kind === 'pale' ? 'pale' : 'seamlessphoto';
  const max = 18, c = document.createElement('canvas');
  c.width = c.height = 512;
  const g = c.getContext('2d', {willReadFrequently: true});
  g.fillStyle = kind === 'pale' ? '#e8eef2' : '#39503f';
  g.fillRect(0, 0, 512, 512);
  let any = false;
  if (z + 1 <= max) {
    await Promise.all([0, 1, 2, 3].map(async i => {
      const img = await image(`${GSI}${name}/${z + 1}/${x * 2 + (i & 1)}/${y * 2 + (i >> 1)}.${ext}`);
      if (img) { g.drawImage(img, (i & 1) * 256, (i >> 1) * 256); any = true; }
    }));
  }
  if (!any) {
    const img = await image(`${GSI}${name}/${z}/${x}/${y}.${ext}`);
    if (img) g.drawImage(img, 0, 0, 512, 512);
  }
  if (kind !== 'pale' && z < 14) {
    // 粗い区画の写真は、かすんで白い。近くの写真の明るさにそろえる
    const d = g.getImageData(0, 0, 512, 512), p = d.data;
    let sum = 0;
    for (let i = 0; i < p.length; i += 4096) sum += p[i] + p[i + 1] + p[i + 2];
    const mean = sum / (p.length / 4096) / 3, haze = Math.max(0, mean - 85) * 0.75, k = 1.1;
    for (let i = 0; i < p.length; i += 4) {
      const m = (p[i] + p[i + 1] + p[i + 2]) / 3;
      p[i] = (m + (p[i] - m) * 1.15 - haze) * k + 4;
      p[i + 1] = (m + (p[i + 1] - m) * 1.15 - haze) * k + 2;
      p[i + 2] = (m + (p[i + 2] - m) * 0.9 - haze) * k - 6;
    }
    g.putImageData(d, 0, 0);
  }
  return [c, g];
}

/** 水部を白く塗った絵。水がなければ null。 */
async function waterMask(z, x, y) {
  const mz = Math.min(z, 16), k = z - mz;
  const tile = await mapTile(mz, x >> k, y >> k);
  const layer = tile?.layers.WA;
  if (!layer?.length) return null;
  const c = document.createElement('canvas');
  c.width = c.height = 256;
  const g = c.getContext('2d');
  g.fillStyle = '#000';
  g.fillRect(0, 0, 256, 256);
  g.fillStyle = '#fff';
  const s = 256 * 2 ** k / layer.extent, ox = (x & (2 ** k - 1)) * 256, oy = (y & (2 ** k - 1)) * 256;
  for (let i = 0; i < layer.length; i++) {
    g.beginPath();
    for (const ring of layer.feature(i).loadGeometry()) {
      ring.forEach((p, j) => g[j ? 'lineTo' : 'moveTo'](p.x * s - ox, p.y * s - oy));
      g.closePath();
    }
    g.fill('evenodd');
  }
  return c;
}

class Node {
  constructor(z, x, y) {
    Object.assign(this, {z, x, y, state: 0, seen: 0, kids: null, lo: 0, hi: 200});
    const n = 2 ** z;
    this.m = [x / n, y / n, 1 / n];
    this.size = 1 / n / unitAt((y + 0.5) / n);
  }
}

export class Terrain {
  constructor(scene, renderer) {
    this.group = new THREE.Group();
    scene.add(this.group);
    this.nodes = new Map();
    this.kind = 'photo';
    this.plain = {value: 0};
    this.frame = 0;
    this.sharp = Math.min(8, renderer.capabilities.getMaxAnisotropy());
    /** 線路を敷く所の地面の高さを決める関数。main が入れる。 */
    this.carve = null;
    this.detail = 1;
  }

  setKind(kind) {
    this.kind = kind;
    this.plain.value = kind === 'pale' ? 1 : 0;
    for (const n of this.nodes.values()) this._drop(n);
    this.nodes.clear();
  }

  node(z, x, y) {
    const key = `${z}/${x}/${y}`;
    let n = this.nodes.get(key);
    if (!n) this.nodes.set(key, n = new Node(z, x, y));
    return n;
  }

  async _load(n) {
    n.state = 1;
    const {z, x, y} = n, kind = this.kind;
    const [[pic, pen], mask, h] = await Promise.all([
      photo(z, x, y, kind), waterMask(z, x, y),
      z < 14 ? demTile(z, x, y).wait : demReady(n.m[0], n.m[1], n.m[0] + n.m[2], n.m[1] + n.m[2]),
    ]);
    if (this.kind !== kind || !this.nodes.has(`${z}/${x}/${y}`)) return;
    n.pen = z >= 16 ? pen : null;
    n.mask = mask;
    const map = new THREE.CanvasTexture(pic);
    map.colorSpace = THREE.SRGBColorSpace;
    map.anisotropy = this.sharp;
    // 描画側に渡し終えた絵は、手元から捨てる
    if (z < 16) map.onUpdate = () => { pic.width = pic.height = 1; map.onUpdate = null; };
    const water = mask ? new THREE.CanvasTexture(mask) : dry;
    n.h = h;
    n.mesh = new THREE.Mesh(this._shape(n), material(map, water, this.plain));
    n.mesh.receiveShadow = true;
    n.mesh.matrixAutoUpdate = true;
    n.mesh.userData = {mx: n.m[0], my: n.m[1], unit: unitAt(n.m[1] + n.m[2] / 2)};
    n.mesh.visible = false;
    settle(n.mesh);
    this.group.add(n.mesh);
    n.state = 2;
  }

  _shape(n) {
    const g = n.z >= 16 ? 64 : GRID, w = g + 3, pos = new Float32Array(w * w * 3), uv = new Float32Array(w * w * 2);
    const unit = unitAt(n.m[1] + n.m[2] / 2), size = n.m[2] / unit;
    n.lo = 1e9;
    n.hi = -1e9;
    for (let j = 0; j < w; j++) {
      for (let i = 0; i < w; i++) {
        const u = clamp((i - 1) / g, 0, 1), v = clamp((j - 1) / g, 0, 1);
        const mx = n.m[0] + n.m[2] * u, my = n.m[1] + n.m[2] * v;
        let h = n.z < 14 ? coarse(n.h, u, v) : ground(mx, my);
        if (n.z >= 15 && this.carve) h = this.carve(mx, my, h);
        n.lo = Math.min(n.lo, h);
        n.hi = Math.max(n.hi, h);
        // 外側の 1 列は、隣の区画との隙間を隠す垂れ幕
        const skirt = i === 0 || j === 0 || i === w - 1 || j === w - 1;
        const k = j * w + i;
        pos.set([u * size, skirt ? h - size * 0.04 - 2 : h, v * size], k * 3);
        uv.set([u, 1 - v], k * 2);
      }
    }
    const index = [];
    for (let j = 0; j < w - 1; j++) {
      for (let i = 0; i < w - 1; i++) {
        const a = j * w + i;
        index.push(a, a + w, a + 1, a + 1, a + w, a + w + 1);
      }
    }
    const s = new THREE.BufferGeometry();
    s.setAttribute('position', new THREE.BufferAttribute(pos, 3));
    s.setAttribute('uv', new THREE.BufferAttribute(uv, 2));
    s.setIndex(index);
    s.computeVertexNormals();
    // 垂れ幕の向きは、内側の隣に合わせる。継ぎ目の線が出ないようにする
    const nor = s.attributes.normal;
    for (let j = 0; j < w; j++) {
      for (let i = 0; i < w; i++) {
        const q = clamp(j, 2, w - 3) * w + clamp(i, 2, w - 3), k = j * w + i;
        if (i < 2 || j < 2 || i > w - 3 || j > w - 3) nor.setXYZ(k, nor.getX(q), nor.getY(q), nor.getZ(q));
      }
    }
    return s;
  }

  /** 線路の高さが分かったあとで、近くの地面を作り直す。 */
  reshape(test) {
    for (const n of this.nodes.values()) {
      if (n.state === 2 && n.z >= 15 && test(n)) {
        n.mesh.geometry.dispose();
        n.mesh.geometry = this._shape(n);
      }
    }
  }

  _drop(n) {
    if (!n.mesh) return;
    this.group.remove(n.mesh);
    n.mesh.geometry.dispose();
    n.mesh.material.map.dispose();
    n.mesh = null;
  }

  settleAll() {
    for (const n of this.nodes.values()) if (n.mesh) settle(n.mesh);
  }

  update(camera, mx, my, reach) {
    this.frame++;
    const eye = camera.position;
    for (const n of this.nodes.values()) if (n.mesh) n.mesh.visible = false;
    let starts = 0;
    const need = n => {
      n.seen = this.frame;
      if (n.state === 0 && starts < 10) { starts++; this._load(n); }
      return n.state === 2;
    };
    const near = n => {
      const [x, z] = toWorld(n.m[0], n.m[1]), s = n.size;
      const dx = Math.max(x - eye.x, 0, eye.x - x - s), dz = Math.max(z - eye.z, 0, eye.z - z - s);
      return Math.hypot(dx, dz, Math.max(0, eye.y - n.hi));
    };
    const draw = n => {
      const ready = need(n), d = near(n);
      if (d > reach) return;
      if (n.z < DEEP && d < n.size * (n.z >= 15 ? 0.9 : 1.15) * this.detail) {
        n.kids ||= [0, 1, 2, 3].map(i => this.node(n.z + 1, n.x * 2 + (i & 1), n.y * 2 + (i >> 1)));
        const all = n.kids.map(need).every(Boolean);
        if (all || !ready) return n.kids.forEach(draw);
      }
      if (ready) n.mesh.visible = true;
    };
    const t = 2 ** TOP, cx = Math.floor(mx * t), cy = Math.floor(my * t);
    const span = reach > 60000 ? 3 : 1;
    for (let j = -span; j <= span; j++) for (let i = -span; i <= span; i++) draw(this.node(TOP, cx + i, cy + j));
    this.calm = starts === 0 && ![...this.nodes.values()].some(n => n.state === 1);
    if (this.frame % 120 === 0) {
      for (const [key, n] of this.nodes) {
        if (this.frame - n.seen > 600 && n.state !== 1) {
          this._drop(n);
          this.nodes.delete(key);
        }
      }
      for (const n of this.nodes.values()) if (n.kids?.some(k => !this.nodes.has(`${k.z}/${k.x}/${k.y}`))) n.kids = null;
    }
  }

  /** z16 の区画の写真の画素を読む関数。木を植える所を探すのに使う。 */
  async pixels(x, y) {
    const n = this.node(16, x, y);
    n.seen = this.frame;
    if (n.state === 0) await this._load(n);
    for (let i = 0; i < 100 && n.state !== 2; i++) await new Promise(r => setTimeout(r, 100));
    if (!n.pen || this.kind === 'pale') return null;
    return {data: n.pen.getImageData(0, 0, 512, 512).data,
            wet: n.mask?.getContext('2d').getImageData(0, 0, 256, 256).data};
  }
}
export {hash, smooth};
