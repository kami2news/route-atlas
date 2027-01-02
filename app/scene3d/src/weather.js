// 天気。空と光の暗さ、ぬれた地面、積もる雪、降る雨と雪。

import * as THREE from 'three';

export const SKIES = {
  clear: {gray: 0, rain: 0, snow: 0},
  cloud: {gray: 0.85, rain: 0, snow: 0},
  rain: {gray: 1, rain: 1, snow: 0},
  snow: {gray: 0.95, rain: 0, snow: 1},
};

/** 材質が読む値。[wet] はぬれ、[snow] は積もり。どれも 0〜1。 */
export const ground = {wet: {value: 0}, snow: {value: 0}};

/** 上を向いた面に雪を載せる式。[up] は上向きの度合い、[at] は場所。 */
export const SNOW = `
  vec3 snowy(vec3 c, float up, vec2 at, float much) {
    float patchy = 0.5 + 0.5 * sin(at.x * 0.37 + sin(at.y * 0.23) * 2.0) * sin(at.y * 0.31);
    return mix(c, vec3(0.78, 0.82, 0.88) * (0.94 + 0.06 * patchy), clamp(much * smoothstep(0.35, 0.75, up) * (0.86 + 0.14 * patchy), 0.0, 1.0));
  }`;

const SIZE = [46, 26, 46];

/** カメラの周りの箱の中だけに降らせる。粒は地面に対して動くので、走ると斜めに流れる。 */
function drops(kind, count) {
  const rain = kind === 'rain', n = rain ? count * 2 : count;
  const pos = new Float32Array(n * 3), more = new Float32Array(n * 2);
  for (let i = 0; i < count; i++) {
    const p = [Math.random(), Math.random(), Math.random()], r = Math.random();
    for (let k = 0; k < (rain ? 2 : 1); k++) {
      const j = rain ? i * 2 + k : i;
      pos.set(p, j * 3);
      more.set([k, r], j * 2);
    }
  }
  const g = new THREE.BufferGeometry();
  g.setAttribute('position', new THREE.BufferAttribute(pos, 3));
  g.setAttribute('more', new THREE.BufferAttribute(more, 2));
  const m = new THREE.ShaderMaterial({
    transparent: true, depthWrite: false,
    uniforms: {time: {value: 0}, eye: {value: new THREE.Vector3()}, size: {value: new THREE.Vector3(...SIZE)}, light: {value: 1}, px: {value: 800}},
    vertexShader: `attribute vec2 more; uniform float time, px; uniform vec3 eye, size; varying float a;
      void main() {
        vec3 v = ${rain ? 'vec3(1.2, -15.0 - 4.0 * more.y, 0.5)' : 'vec3(0.7 + 0.5 * sin(time * 0.7 + more.y * 40.0), -1.1 - 0.6 * more.y, 0.4)'};
        vec3 p = position * size + v * time;
        p = mod(p - eye, size) - size * 0.5;
        ${rain ? 'p -= normalize(v) * more.x * 0.55;' : ''}
        a = 1.0 - smoothstep(0.3, 0.5, length(p.xz) / size.x);
        vec4 q = viewMatrix * vec4(p + eye, 1.0);
        gl_Position = projectionMatrix * q;
        ${rain ? '' : 'gl_PointSize = clamp(px * (0.018 + 0.016 * more.y) / max(0.5, -q.z), 1.5, 14.0);'}
      }`,
    fragmentShader: `varying float a; uniform float light;
      void main() { ${rain ? '' : 'if (length(gl_PointCoord - 0.5) > 0.5) discard;'}
        gl_FragColor = vec4(vec3(${rain ? '0.75, 0.8, 0.88' : '0.95, 0.97, 1.0'}) * light, a * ${rain ? '0.3' : '0.85'});
        #include <colorspace_fragment>
      }`,
  });
  const o = rain ? new THREE.LineSegments(g, m) : new THREE.Points(g, m);
  o.frustumCulled = false;
  o.renderOrder = 60;
  o.visible = false;
  return o;
}

export class Weather {
  constructor(scene) {
    this.rain = drops('rain', 5200);
    this.snow = drops('snow', 5200);
    scene.add(this.rain, this.snow);
    this.now = SKIES.clear;
  }

  set(name) {
    this.now = SKIES[name] || SKIES.clear;
    ground.wet.value = this.now.rain;
    ground.snow.value = this.now.snow;
  }

  /** [hidden] は、トンネルの中など、降らない所。 */
  update(camera, seconds, night, hidden, height) {
    for (const [o, v] of [[this.rain, this.now.rain], [this.snow, this.now.snow]]) {
      o.visible = v > 0 && !hidden;
      if (!o.visible) continue;
      const u = o.material.uniforms;
      u.time.value = seconds;
      u.eye.value.copy(camera.position);
      u.light.value = 0.95 - 0.62 * night;
      u.px.value = height;
    }
  }
}
