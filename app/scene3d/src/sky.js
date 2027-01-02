// 太陽と空。時刻で、光の向き・色・強さ・かすみを決める。

import * as THREE from 'three';
import {latOf, mix, smooth} from './geo.js';

const C = (r, g, b) => new THREE.Color().setRGB(r, g, b);
const blend = (a, b, t) => a.clone().lerp(b, t);

const SHADER = {
  uniforms: {
    sun: {value: new THREE.Vector3()}, top: {value: C(0, 0, 0)}, low: {value: C(0, 0, 0)},
    glow: {value: C(0, 0, 0)}, night: {value: 0}, time: {value: 0}, clouds: {value: 1}, gray: {value: 0},
  },
  vertexShader: `varying vec3 d; void main() { d = position;
    vec4 p = projectionMatrix * mat4(mat3(modelViewMatrix)) * vec4(position, 1.0); gl_Position = p.xyww; }`,
  fragmentShader: `uniform vec3 sun, top, low, glow; uniform float night, time, clouds, gray; varying vec3 d;
    float h(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    float n(vec2 p) { vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
      return mix(mix(h(i), h(i + vec2(1, 0)), f.x), mix(h(i + vec2(0, 1)), h(i + vec2(1, 1)), f.x), f.y); }
    float fbm(vec2 p) { float s = 0.0, a = 0.5; for (int i = 0; i < 5; i++) { s += a * n(p); p = p * 2.03 + 17.0; a *= 0.5; } return s; }
    void main() {
      vec3 v = normalize(d);
      float up = max(v.y, 0.0), to = max(dot(v, sun), 0.0);
      vec3 c = mix(low, top, 1.0 - pow(1.0 - min(up * 1.15, 1.0), 3.0));
      c += glow * (pow(to, 4.0) * 0.5 * pow(1.0 - up, 3.0) + pow(to, 60.0) * 0.5);
      c += glow * smoothstep(0.99985, 0.99995, to) * 30.0 * (1.0 - gray);
      if (night > 0.05 && v.y > 0.0) {
        vec2 q = v.xz / (v.y + 0.4) * 190.0; float s = h(floor(q));
        c += night * smoothstep(0.994, 1.0, s) * smoothstep(0.45, 0.1, length(fract(q) - 0.5)) * up * 1.2;
      }
      if (clouds > 0.0 && v.y > 0.015) {
        vec2 q = v.xz / (v.y + 0.12) * 1.1 + time * 0.004;
        float f = fbm(q * 1.3), f2 = fbm((q + sun.xz * 0.12) * 1.3);
        float a = smoothstep(0.5, 0.78, f) * smoothstep(0.015, 0.2, v.y) * clouds;
        vec3 lit = mix(low * 1.05, vec3(1.0) * max(max(low.r, low.g), low.b) * 1.25 + glow * 0.5, clamp(0.55 + (f - f2) * 4.0, 0.0, 1.0));
        c = mix(c, lit, a * 0.85);
      }
      if (gray > 0.0) { // 一面の雲。厚いところほど暗い
        vec2 q = v.xz / (max(v.y, 0.0) + 0.18) * 0.8 + time * 0.006;
        float f = fbm(q * 1.4);
        c = mix(c, mix(low, top, 0.25) * (0.72 + 0.5 * f * smoothstep(0.0, 0.25, v.y)), gray);
      }
      gl_FragColor = vec4(c, 1.0);
      #include <tonemapping_fragment>
      #include <colorspace_fragment>
    }`,
};

export class Sky {
  constructor(renderer, scene) {
    this.scene = scene;
    this.material = new THREE.ShaderMaterial({...SHADER, side: THREE.BackSide, depthWrite: false, depthTest: true});
    this.dome = new THREE.Mesh(new THREE.SphereGeometry(1, 32, 24), this.material);
    this.dome.frustumCulled = false;
    this.dome.renderOrder = 50; // 奥の空いた所だけを塗る
    scene.add(this.dome);
    this.sun = new THREE.DirectionalLight(0xffffff, 3);
    this.sun.castShadow = true;
    scene.add(this.sun, this.sun.target);
    this.fill = new THREE.HemisphereLight(0xffffff, 0x777766, 0.4);
    scene.add(this.fill);
    scene.fog = new THREE.FogExp2(0xffffff, 0.0001);
    this.maker = new THREE.PMREMGenerator(renderer);
    this.room = new THREE.Scene();
    this.room.add(new THREE.Mesh(new THREE.SphereGeometry(50, 32, 16), this.material));
    this.floor = new THREE.Mesh(new THREE.CircleGeometry(49, 24).rotateX(-Math.PI / 2).translate(0, -3, 0),
        new THREE.MeshBasicMaterial());
    this.room.add(this.floor);
    this.night = 0;
    this.made = -99;
  }

  /** [minutes] は 0 時からの分、[month] は 1〜12。 */
  set(minutes, my, month, mx, far, weather = {gray: 0, rain: 0, snow: 0}) {
    const lat = latOf(my) * Math.PI / 180;
    const tilt = -23.44 * Math.PI / 180 * Math.cos(2 * Math.PI * (month - 1 + 0.5 + 0.35) / 12);
    // 太陽が真南に来る時刻は、東経 135 度で 12 時
    const hour = (minutes / 60 - 12 + ((mx - 0.5) * 360 - 135) / 15) * Math.PI / 12;
    const high = Math.asin(Math.sin(lat) * Math.sin(tilt) + Math.cos(lat) * Math.cos(tilt) * Math.cos(hour));
    const east = -Math.cos(tilt) * Math.sin(hour);
    const north = (Math.sin(tilt) - Math.sin(high) * Math.sin(lat)) / Math.cos(lat);
    const deg = high * 180 / Math.PI;
    const sun = new THREE.Vector3(east, Math.sin(high), -north).normalize();
    const day = smooth(-4, 12, deg), dusk = smooth(-9, 0, deg) * (1 - smooth(2, 20, deg));
    this.night = 1 - smooth(-6, 4, deg);
    const u = this.material.uniforms;
    u.sun.value.copy(sun);
    u.night.value = 1 - smooth(-12, -4, deg);
    u.top.value = blend(C(0.006, 0.012, 0.035), C(0.1, 0.27, 0.66), day);
    u.low.value = blend(blend(C(0.03, 0.04, 0.075), C(0.62, 0.76, 0.92), day), C(0.66, 0.5, 0.5), dusk * 0.5);
    u.glow.value = blend(C(1, 0.9, 0.72), C(1.3, 0.55, 0.2), 1 - smooth(4, 25, deg)).multiplyScalar(smooth(-7, 3, deg));
    const gray = weather.gray, flat = v => { const m = (v.r + v.g + v.b) / 3 * mix(1, weather.snow ? 0.95 : weather.rain ? 0.55 : 0.75, gray); v.lerp(C(m * 0.95, m, m * 1.05), gray * 0.94); };
    u.gray.value = gray;
    flat(u.low.value);
    flat(u.top.value);
    u.glow.value.multiplyScalar(1 - gray * 0.96);
    this.low = u.low.value;
    // 夜は、月の光として弱く青く照らす
    const moon = deg < -3;
    const from = moon ? new THREE.Vector3(0.35, 0.75, 0.45).normalize() : sun.clone().setY(Math.max(sun.y, 0.09)).normalize();
    this.from = from;
    this.sun.color = moon ? C(0.5, 0.62, 1) : blend(C(1, 0.5, 0.22), C(1, 0.95, 0.87), smooth(1, 28, deg));
    this.sun.intensity = moon ? 0.16 * smooth(-3, -9, deg) + 0.02 : 4.8 * smooth(-3, 14, deg) + 0.02;
    this.sun.intensity *= 1 - 0.9 * gray;
    this.sun.color.lerp(C(0.9, 0.95, 1), gray * 0.8);
    // 日陰が青くなりすぎないように、街の照り返しの色を混ぜる
    this.fill.color.copy(blend(u.low.value, C(0.86, 0.82, 0.74), day * 0.75));
    this.fill.groundColor.setRGB(0.2, 0.2, 0.18).multiplyScalar(0.1 + day);
    this.fill.intensity = mix(0.35, 1.8, day);
    this.scene.fog.color.copy(blend(u.low.value, u.top.value, 0.12));
    this.scene.fog.density = far * (1 + gray * 1.2 + weather.rain * 5 + weather.snow * 9);
    this.exposure = mix(1.5, 0.86, day) - 0.1 * smooth(25, 60, deg);
    // 映り込みは、明るさが変わったときだけ作り直す
    if (Math.abs(minutes - this.made) > 8 || this.month !== month || this.weather !== weather) {
      this.weather = weather;
      this.made = minutes;
      this.month = month;
      this.floor.material.color.copy(blend(C(0.01, 0.012, 0.018), C(0.2, 0.2, 0.18), day));
      const old = this.env;
      u.clouds.value = 0.6;
      this.env = this.maker.fromScene(this.room, 0, 0.1, 100);
      this.scene.environment = this.env.texture;
      old?.dispose();
    }
    this.scene.environmentIntensity = mix(0.9, 0.62, day);
  }

  /** 影を、[at] の周り [size] m に作る。 */
  follow(camera, at, size, seconds) {
    this.dome.position.copy(camera.position);
    this.dome.scale.setScalar(100);
    this.material.uniforms.time.value = seconds;
    this.material.uniforms.clouds.value = 1;
    const s = this.sun, cam = s.shadow.camera;
    if (cam.right !== size) {
      cam.left = cam.bottom = -size;
      cam.right = cam.top = size;
      cam.near = 10;
      cam.far = 2600;
      cam.updateProjectionMatrix();
    }
    // 影の目を地面に固定して、動いたときのちらつきを防ぐ
    const step = size * 2 / s.shadow.mapSize.x;
    const z = this.from, x = new THREE.Vector3(0, 1, 0).cross(z).normalize(), y = z.clone().cross(x);
    const snap = v => Math.round(at.dot(v) / step) * step;
    const p = x.clone().multiplyScalar(snap(x)).addScaledVector(y, snap(y)).addScaledVector(z, at.dot(z));
    s.target.position.copy(p);
    s.position.copy(p).addScaledVector(z, 1300);
    s.target.updateMatrixWorld();
    s.shadow.bias = -0.0002;
    s.shadow.normalBias = step * 1.6;
  }
}
