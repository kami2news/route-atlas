// 建物の材質。窓・店・ベランダ・屋根を、壁の上の m で計算して描く。写真は使わない。

import * as THREE from 'three';
import {night} from './shape.js';
import {SNOW, ground as weather} from './weather.js';

/** カメラと車両の間にある建物を、くり抜いて見せるための線。 */
export const cut = {from: {value: new THREE.Vector3()}, to: {value: new THREE.Vector3()}, r: {value: 0}};
export const late = {value: 0.5}; // 夜に明かりの付いている割合

export const facade = new THREE.MeshStandardMaterial({vertexColors: true, side: THREE.DoubleSide});
facade.onBeforeCompile = s => {
  Object.assign(s.uniforms, {snow: weather.snow, night, late, cutFrom: cut.from, cutTo: cut.to, cutR: cut.r});
  s.vertexShader = s.vertexShader.replace('#include <common>', `#include <common>
    attribute vec4 b; varying vec4 vb; varying vec3 lp, ln, wp;`)
      .replace('#include <begin_vertex>', `#include <begin_vertex>
    vb = b; lp = position; ln = normal; wp = (modelMatrix * vec4(position, 1.0)).xyz;`);
  s.fragmentShader = s.fragmentShader.replace('#include <common>', `#include <common>
    varying vec4 vb; varying vec3 lp, ln, wp; uniform float night, late, cutR, snow; uniform vec3 cutFrom, cutTo;
    ${SNOW}
    float h1(vec3 p) { p = fract(p * vec3(0.1031, 0.1130, 0.0973)); p += dot(p, p.yzx + 33.33); return fract((p.x + p.y) * p.z); }
    float vn(vec2 p) { vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
      return mix(mix(h1(vec3(i, 1.0)), h1(vec3(i + vec2(1, 0), 1.0)), f.x), mix(h1(vec3(i + vec2(0, 1), 1.0)), h1(vec3(i + vec2(1, 1), 1.0)), f.x), f.y); }
    // 0〜1 の中の [a, b] の帯。細かすぎる所は平均の明るさになる
    float band(float x, float a, float c, float w) { return smoothstep(a - w, a + w, x) - smoothstep(c - w, c + w, x); }`)
      .replace('#include <emissivemap_fragment>', `
    if (cutR > 0.0) {
      vec3 ray = cutTo - cutFrom; float len = length(ray), t = dot(wp - cutFrom, ray) / (len * len);
      if (t < 0.97) {
        float off = length(wp - cutFrom - ray * clamp(t, 0.0, 1.0)), lim = cutR * (0.25 + 0.75 * clamp(t, 0.0, 1.0)) + 2.0;
        float dots = h1(vec3(floor(gl_FragCoord.xy), 3.0));
        if (off < lim * (0.94 + 0.08 * dots)) discard;
      }
    }
    normal = normalize(vNormal); // 面の表裏は、形のデータによってまちまち
    vec3 n0 = normalize(ln); float seed = vb.x, tall = vb.y, v = lp.y - vb.z; int kind = int(vb.w + 0.5);
    float dist = distance(wp, cameraPosition), close = 1.0 - smoothstep(30.0, 160.0, dist);
    vec3 glow = vec3(0.0);
    if (abs(n0.y) < 0.6) {
      vec2 t = normalize(vec2(-n0.z, n0.x)); float u = dot(lp.xz, t) + seed * 31.0;
      float fh = kind == 0 ? 2.8 : kind == 1 ? 3.0 : kind == 4 ? 5.5 : 3.7;
      float floors = max(1.0, floor((tall - 0.4) / fh)); fh = max(2.5, (tall - 0.5) / floors);
      float sp = kind == 0 ? 3.1 + fract(seed * 7.7) : kind == 1 ? 3.4 : kind == 4 ? 6.5 : kind == 3 ? 3.2 : 1.55 + 1.6 * floor(fract(seed * 5.3) * 2.0);
      vec2 g = vec2(u / sp, v / fh), id = floor(g), f = fract(g), w = fwidth(g) * 0.75;
      float far = clamp(1.6 - max(w.x, w.y) * 2.2, 0.0, 1.0);
      float base = step(v, fh), inside = step(0.0, v) * step(v, floors * fh);
      vec4 r = kind == 0 ? vec4(0.28, 0.66, 0.34, 0.74) : kind == 1 ? vec4(0.1, 0.9, 0.3, 0.9) : kind == 4 ? vec4(0.15, 0.85, 0.62, 0.84)
             : fract(seed * 3.1) < 0.34 ? vec4(0.02, 0.98, 0.08, 0.93) : fract(seed * 3.1) < 0.7 ? vec4(-1.0, 2.0, 0.34, 0.8) : vec4(0.18, 0.82, 0.3, 0.84);
      float pick = h1(vec3(id, floor(seed * 999.0)));
      float here = kind == 0 ? step(0.34, pick) : kind == 4 ? step(0.25, pick) : 1.0;
      // 1 階の店
      float shop = base * step(1.5, float(kind)) * step(float(kind), 3.5) * step(0.25, fract(seed * 11.3));
      if (shop > 0.5) { r = vec4(0.06, 0.94, 0.04, 0.72); here = 1.0; }
      float win = band(f.x, r.x, r.y, w.x) * band(f.y, r.z, r.w, w.y) * here * inside;
      float mean = (min(r.y, 1.0) - max(r.x, 0.0)) * (r.w - r.z) * (kind == 0 ? 0.66 : 1.0) * inside;
      win = mix(mean, win, far);
      // 壁のむらと、目地・雨だれ
      float grime = 0.86 + 0.2 * vn(vec2(u * 0.35, v * 0.12) + seed * 50.0) + 0.1 * (vn(vec2(u * 2.5, v * 0.25)) - 0.5) * close;
      if (kind != 1) grime *= 1.0 - 0.12 * close * (1.0 - smoothstep(0.0, 0.035 + w.y, min(f.y, 1.0 - f.y)));
      vec3 wall = diffuseColor.rgb * grime;
      if (kind == 1) { // 集合住宅のベランダ。手すりの帯と、奥の陰
        float face1 = step(0.3, fract(seed * 17.1 + floor(abs(n0.x) * 1.9) * 0.37)), rail = band(f.y, 0.0, 0.32, w.y) * face1 * far;
        wall = mix(wall, wall * 1.12, rail); wall *= 1.0 - 0.45 * face1 * band(f.y, 0.32, 0.98, w.y) * (1.0 - win) * far;
        win *= mix(1.0, 0.85, face1);
      }
      // 窓枠と、上の影。奥まって見せる
      float frame = band(f.x, r.x - 0.03, r.y + 0.03, w.x) * band(f.y, r.z - 0.03, r.w + 0.03, w.y) * here * inside - win;
      wall = mix(wall, wall * 0.55, clamp(frame, 0.0, 1.0) * far * close);
      float top = smoothstep(r.w - 0.12, r.w, f.y) * win * far;
      vec3 pane = mix(vec3(0.045, 0.06, 0.075), vec3(0.16, 0.165, 0.16), step(0.62, pick) * 0.55 * far) * (1.0 - 0.6 * top);
      float mull = (kind == 0 || kind == 1) ? 1.0 - smoothstep(0.0, 0.02 + w.x, abs(f.x - 0.5)) : 0.0;
      pane = mix(pane, wall * 0.7, mull * far * close);
      diffuseColor.rgb = mix(wall, pane, win);
      roughnessFactor = mix(0.88, 0.12, win); metalnessFactor = mix(0.0, 0.15, win);
      // 夜の明かり
      float share = (shop > 0.5 ? 0.85 : kind == 2 ? late * 0.8 : kind == 4 ? 0.12 : late * 0.62);
      float on = mix(share, step(1.0 - share, h1(vec3(id + 7.0, floor(seed * 777.0) + 3.0))), far);
      vec3 warm = mix(vec3(1.0, 0.72, 0.4), vec3(0.85, 0.94, 1.0), kind == 2 ? 0.75 : step(0.7, h1(vec3(id, 9.0))) * 0.8);
      // 部屋ごとに明るさが違い、上のほうが明るい。カーテンの部屋は暗い
      float room = (0.25 + 0.95 * pick * pick) * (0.55 + 0.6 * smoothstep(r.z, r.w, f.y) * far) * (0.9 + 0.25 * vn(vec2(u * 2.0, v * 1.3)) * far);
      glow = warm * on * win * night * (shop > 0.5 ? 1.15 : 0.62 * room);
      if (shop > 0.5) { // 店の看板
        float sign = band(f.y, 0.78, 0.96, w.y) * step(0.3, pick);
        vec3 tone = 0.5 + 0.5 * cos(6.283 * (h1(vec3(id.x, 3.0, floor(seed * 99.0))) + vec3(0.0, 0.33, 0.67)));
        tone = mix(vec3(0.8), tone, 0.6); diffuseColor.rgb = mix(diffuseColor.rgb, tone * 0.6, sign * far); glow += tone * sign * night * 0.9 * far;
      }
      // 根元は、地面の照り返しがなく暗い
      diffuseColor.rgb *= mix(0.72, 1.0, smoothstep(0.0, 2.2, v));
    } else if (n0.y > 0.0) {
      float flatTop = step(0.985, n0.y);
      float stain = 0.8 + 0.28 * vn(lp.xz * 0.35 + seed * 9.0) + 0.14 * vn(lp.xz * 2.3) * close;
      diffuseColor.rgb *= stain;
      if (flatTop < 0.5) { // 瓦・屋根材の横の筋
        float q = lp.y * 3.6 / max(0.2, sqrt(1.0 - n0.y * n0.y)); float w = fwidth(q);
        diffuseColor.rgb *= 1.0 - 0.38 * (1.0 - smoothstep(0.0, 0.25 + w, fract(q))) * clamp(1.5 - w * 2.5, 0.0, 1.0);
      }
      roughnessFactor = 0.92; metalnessFactor = 0.0;
      diffuseColor.rgb = snowy(diffuseColor.rgb, n0.y, wp.xz, snow);
    }
    totalEmissiveRadiance += glow;`);
};
facade.customProgramCacheKey = () => 'facade';
/** 影にも同じくり抜きは使わない。影は建物の形のまま落とす。 */
