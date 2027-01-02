// 路線アトラスの 3D。アプリが作った場面（parent.routeAtlasScene）を、実在の地形と街の中で走らせる。

import * as THREE from 'three';
import {EffectComposer} from 'three/examples/jsm/postprocessing/EffectComposer.js';
import {RenderPass} from 'three/examples/jsm/postprocessing/RenderPass.js';
import {GTAOPass} from 'three/examples/jsm/postprocessing/GTAOPass.js';
import {UnrealBloomPass} from 'three/examples/jsm/postprocessing/UnrealBloomPass.js';
import {OutputPass} from 'three/examples/jsm/postprocessing/OutputPass.js';
import {clamp, hash, mix, origin, setOrigin, smooth, toWorld} from './geo.js';
import {loading} from './dem.js';
import {Path, Run} from './line.js';
import {Sky} from './sky.js';
import {Terrain, ripple} from './terrain.js';
import {Crowd, ghost, night, stuff} from './shape.js';
import {MODELS, fleetOf} from './vehicles.js';
import {Weather} from './weather.js';
import {Sound} from './sound.js';
import {Corridor, Tracks, halfStation} from './track.js';
import {Buildings} from './buildings.js';
import {Town} from './town.js';
import {Eye} from './camera.js';
import {cut, late} from './facade.js';

const $ = id => document.getElementById(id);

/** 画質。[縮尺の上限, 影の細かさ, 街の広さ, 建物の広さ, 車の多さ, 隅の陰, 光のにじみ, 地形の細かさ] */
const LEVELS = {
  low: {ratio: 1, shadow: 1024, town: 330, build: 650, cars: 0.35, ao: false, post: false, detail: 0.7},
  middle: {ratio: 1.5, shadow: 2048, town: 650, build: 1300, cars: 0.8, ao: false, post: true, detail: 1},
  high: {ratio: 2, shadow: 4096, town: 950, build: 2000, cars: 1.2, ao: true, post: true, detail: 1.25},
};

function rgb(hex) {
  return new THREE.Color(hex).toArray();
}

class Scene {
  constructor(data) {
    this.lines = data.lines.map(l => {
      const line = {...l, color: rgb(l.color), tint: rgb(l.paint || l.color), hex: l.color};
      line.fleet = fleetOf(l);
      line.long = line.fleet.long || 20;
      line.diesel = l.mode === 'rail' && l.design?.power === 'diesel';
      // 車両のまん中から、運転席までの長さ
      line.front = l.mode === 'rail' ? l.cars * line.long / 2 - (line.small ? 0.6 : 0.1) : l.mode === 'bus' ? [5.2, 9.1, 5.8][l.design?.size || 0] : 17.5 * (line.fleet.scale || 1);
      line.path = new Path(line);
      line.runs = l.runs.map(r => new Run(line, r, l.patterns));
      return line;
    });
    this.minutes = data.minutes;
    this.month = data.month || 4;
    this.playing = !matchMedia('(prefers-reduced-motion: reduce)').matches;
    this.rate = 1 / 60; // 実際の 1 秒で進む分
    this.index = 0;
    this.labels = [];
    this.frames = 0;
    this.seconds = 0;
  }

  get line() { return this.lines[this.index]; }

  start(index) {
    const box = $('map');
    const r = this.renderer = new THREE.WebGLRenderer({antialias: true, powerPreference: 'high-performance'});
    r.shadowMap.enabled = true;
    r.shadowMap.type = THREE.PCFShadowMap;
    r.toneMapping = THREE.NeutralToneMapping;
    r.info.autoReset = false;
    const c = r.domElement;
    c.tabIndex = 0;
    c.setAttribute('role', 'application');
    c.setAttribute('aria-label', '3D の街。矢印キーで回り込み、＋と−で寄る');
    box.append(c);
    c.addEventListener('webglcontextlost', e => {
      e.preventDefault();
      this.stopped = true;
      fail('3D の表示が止まりました', '端末の描く力が足りなくなりました。いったん閉じて、画質を「軽い」にして開き直してください。');
    });
    this.world = new THREE.Scene();
    this.eye = new Eye(c);
    setOrigin(...this.lines[index].path.point(0));
    this.sky = new Sky(r, this.world);
    this.terrain = new Terrain(this.world, r);
    this.corridor = new Corridor(this.lines);
    this.terrain.carve = (...a) => this.corridor.carve(...a);
    this.models = Object.fromEntries(Object.entries(MODELS).map(([k, f]) => [k, f()]));
    this.buildings = new Buildings(this.world, this.corridor);
    this.town = new Town(this.world, this.corridor, this.buildings, this.terrain, this.models, this.month);
    this.tracks = new Tracks(this.world, this.lines, this.corridor, this.terrain);
    this.crowds = {person: this._crowd(this.models.person, 700)};
    this.under = {};
    for (const line of this.lines) {
      const {key, make} = line.fleet;
      for (const [part, shape] of Object.entries(make)) {
        const name = line.fleet[part] = `${key}/${part}`;
        if (this.crowds[name]) continue;
        const g = shape(), max = {far: 1200, middle: 500, power: 300, one: 160}[part] || 120;
        this.crowds[name] = this._crowd(g, max);
        if (line.mode === 'rail' && part !== 'far') this.under[name] = this._crowd(g, 60, ghost);
      }
    }
    this.weather = new Weather(this.world);
    this.sound = new Sound();
    this.beam = new THREE.SpotLight(0xfff2d8, 0, 260, 0.34, 0.7, 1.6);
    this.world.add(this.beam, this.beam.target);
    this.pick(index);
    this.setQuality('auto');
    new ResizeObserver(() => this._size()).observe(box);
    let last = performance.now();
    const frame = now => {
      if (this.stopped) return;
      requestAnimationFrame(frame);
      const real = (now - last) / 1000, dt = clamp(real, 0, 0.1);
      last = now;
      if (this.playing) this.minutes += clamp(real, 0, 0.5) * this.rate;
      this.seconds += dt;
      this._keep();
      this.tick(dt);
      this._tune(real);
    };
    requestAnimationFrame(frame);
  }

  _crowd(geometry, max, material = stuff) {
    const c = new Crowd(geometry, max, material, material === stuff);
    c.mesh.renderOrder = material === stuff ? 10 : 9;
    if (material !== stuff) c.mesh.receiveShadow = false;
    this.world.add(c.mesh);
    return c;
  }

  setWeather(name) {
    this.weather.set(name);
    this._light = null;
  }

  setMonth(m) {
    this.month = m;
    this.town.setMonth(m);
    this._light = null;
  }

  // ---- 便を選ぶ ----

  pick(i) {
    this.index = i;
    const runs = this.line.runs;
    this.follow(runs.find(r => r.start <= this.minutes && r.end > this.minutes) ||
        runs.find(r => r.start > this.minutes) || runs[0]);
    this.eye.far = {rail: 78, bus: 30, air: 85}[this.line.mode];
    this.eye.setView(this.eye.view);
  }

  /** 便を追う。まだ先の便なら、出る少し前まで時計を進める。 */
  follow(run) {
    this.run = run;
    if (run && (run.end <= this.minutes || run.start > this.minutes + 1)) this.minutes = Math.max(300, run.start - 0.2);
    this.eye.heading = null;
    this.eye.spot = null;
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

  // ---- 画質 ----

  setQuality(v) {
    this.auto = v === 'auto';
    if (this.auto) v = matchMedia('(pointer: coarse)').matches || navigator.hardwareConcurrency <= 4 ? 'low' : 'middle';
    this._level(v);
    this.changes = 0;
  }

  _level(name) {
    this.level = name;
    const q = this.q = LEVELS[name], s = this.sky.sun.shadow;
    s.mapSize.set(q.shadow, q.shadow);
    s.map?.dispose();
    s.map = null;
    this.terrain.detail = q.detail;
    this.composer?.dispose();
    this.composer = null;
    this.settled = this.seconds;
    this.slow = [];
    this._size();
  }

  _size() {
    const box = $('map'), w = box.clientWidth, h = box.clientHeight;
    if (!w || !h) return;
    const ratio = Math.min(devicePixelRatio, this.q.ratio);
    this.renderer.setPixelRatio(ratio);
    this.renderer.setSize(w, h);
    this.eye.camera.aspect = w / h;
    if (!this.q.post) return;
    if (!this.composer) {
      const target = new THREE.WebGLRenderTarget(w * ratio, h * ratio, {type: THREE.HalfFloatType, samples: 4});
      const c = this.composer = new EffectComposer(this.renderer, target);
      c.addPass(new RenderPass(this.world, this.eye.camera));
      if (this.q.ao) {
        const ao = new GTAOPass(this.world, this.eye.camera, w, h);
        ao.updateGtaoMaterial({radius: 2.2, distanceExponent: 1.4, thickness: 2, scale: 1.1, samples: 12});
        ao.blendIntensity = 0.85;
        const draw = ao.render.bind(ao);
        ao.render = (...a) => {
          // 空と、遠い街には掛けない
          this.sky.dome.visible = false;
          draw(...a);
          this.sky.dome.visible = true;
        };
        c.addPass(ao);
      }
      this.bloom = new UnrealBloomPass(new THREE.Vector2(w, h), 0.2, 0.55, 1);
      c.addPass(this.bloom);
      c.addPass(new OutputPass());
    }
    this.composer.setPixelRatio(ratio);
    this.composer.setSize(w, h);
  }

  /** 自動のとき、描く速さを見て画質を変える。 */
  _tune(real) {
    if (!this.auto || document.hidden || loading() > 6 || this.seconds - this.settled < 6 || this.changes >= 4) return;
    this.slow.push(real);
    if (this.slow.length < 90) return;
    const middle = this.slow.sort((a, b) => a - b)[45];
    this.slow = [];
    const order = ['low', 'middle', 'high'], i = order.indexOf(this.level);
    // 高い画質は 40 コマ、ほかは 27 コマを下回ったら下げる
    if (middle > (i === 2 ? 1 / 40 : 1 / 27) && i > 0) { this.changes += 2; this._level(order[i - 1]); }
    else if (middle < 1 / 75 && i < 2 && this.changes === 0) { this.changes++; this._level(order[i + 1]); }
  }

  // ---- 1 コマ ----

  tick(dt) {
    const path = this.line.path, run = this.run, camera = this.eye.camera;
    const now = run ? run.where(this.minutes) : {d: 0, next: 1, moving: false};
    const front = run && !run.down ? -1 : 1;
    const p = path.point(now.d), focus = this.eye.free ? [this.eye.free.x, this.eye.free.y] : p;
    if (Math.hypot(...toWorld(...focus)) > 1500) {
      setOrigin(...focus);
      for (const o of [this.terrain, this.town, this.tracks, this.buildings]) o.settleAll();
    }
    const air = this.line.mode === 'air', h = path.height(now.d), high = air ? clamp(h / 3000, 0, 1) : 0;
    this.eye.update(this, now, front, dt);
    // 空の色は、時計が動いたぶんだけ直す
    if (this._light !== Math.floor(this.minutes * 4)) {
      this._light = Math.floor(this.minutes * 4);
      const far = mix(0.000085, 0.000023, high);
      this.sky.set(this.minutes, focus[1], this.month, focus[0], far, this.weather.now);
      night.value = this.sky.night;
      const t = this.minutes / 60;
      late.value = t < 6.5 ? 0.22 : t < 17 ? 0.35 : t < 22 ? 0.72 : mix(0.72, 0.16, clamp((t - 22) / 2.5, 0, 1));
      this.renderer.toneMappingExposure = this.sky.exposure;
    }
    const near = this.eye.free ? this.eye.free.far : this.eye.view === 'follow' ? this.eye.far : 110;
    const size = Math.round(clamp(near * 1.7, 130, 1100) / 30) * 30, at = new THREE.Vector3();
    camera.getWorldDirection(at);
    at.multiplyScalar(size * 0.55).add(camera.position);
    at.y = this.eye.look.y;
    if (this.eye.view === 'follow') at.lerp(this.eye.look, 0.6);
    this.sky.follow(camera, at, size, this.seconds);
    ripple.value = this.seconds;

    this.frames++;
    if (this.seconds - (this._walked ?? -1) > 0.12) {
      this._walked = this.seconds;
      this.terrain.update(camera, focus[0], focus[1], air ? 100000 : 36000);
      const reach = high > 0.25 ? 0 : 1;
      this.buildings.update(focus[0], focus[1], this.q.build * reach);
      this.left = this.town.update(focus[0], focus[1], this.q.town * reach);
    }
    if (this.frames % 3 === 0 || dt > 0.06) this.tracks.update(focus[0], focus[1], high < 0.3 ? this.q.build + 300 : 0);
    this.town.drive(this.playing ? dt * Math.min(4, this.rate * 60) : 0, focus[0], focus[1], high > 0.25 ? 0 : this.q.cars);
    this._place(now, front);
    this._people(focus);
    const deep = air ? 0 : path.depth(now.d);
    this.weather.update(camera, this.seconds, night.value, (this.eye.view === 'cab' || this.eye.view === 'side') && deep > 4 || high > 0.6, this.renderer.domElement.height);
    this._hear(now, dt, deep, high);
    const dark = Math.max(night.value, this.weather.now.gray * 0.35) * (air ? 0 : 1);
    this.beam.intensity = dark * 260;
    if (dark > 0.01) {
      const ahead = this.line.front, a = path.point(now.d + front * ahead), b = path.point(now.d + front * (ahead + 60));
      const [x, z] = toWorld(...a), [u, v] = toWorld(...b);
      this.beam.position.set(x, path.height(now.d + front * ahead) + 2, z);
      this.beam.target.position.set(u, path.height(now.d + front * (ahead + 60)), v);
      this.beam.target.updateMatrixWorld();
    }
    if (this.bloom) {
      this.bloom.strength = mix(0.1, 0.5, night.value);
      this.bloom.threshold = mix(1.4, 0.75, night.value);
    }
    this.renderer.info.reset();
    if (this.composer) this.composer.render(dt); else this.renderer.render(this.world, camera);
    this._signs();
    this._hud(now);
    if (!this.ready && (this.terrain.group.children.length > 8 || this.seconds > 15)) {
      this.ready = true;
      $('wait').hidden = true;
    }
    this._note();
  }

  _place(now, front) {
    for (const c of Object.values(this.crowds)) c.begin();
    for (const c of Object.values(this.under)) c.begin();
    const t = this.minutes, eye = this.eye.camera.position, look = this.eye.camera.getWorldDirection(new THREE.Vector3());
    for (const line of this.lines) {
      const reach = line.mode === 'air' ? 60000 : 4500, path = line.path, rail = line.mode === 'rail';
      for (const run of line.runs) {
        const mine = run === this.run;
        if (!mine && (t < run.start - 0.5 || t > run.end + 0.25)) continue;
        const at = mine ? now : run.where(t), way = run.down ? 1 : -1;
        const [x, z] = toWorld(...path.point(at.d));
        if (Math.hypot(x - eye.x, z - eye.z) > reach) continue;
        const long = line.long, fleet = line.fleet, size = fleet.scale || 1;
        const cars = rail ? line.cars : fleet.rear ? 2 : 1;
        const side = line.mode === 'air' || line.single ? 0 : 2; // 左側通行
        for (let c = 0; c < cars; c++) {
          if (mine && c === 0 && this.eye.view === 'cab') continue;
          const back = rail ? long * (c - (cars - 1) / 2) : fleet.rear ? [-3.9, 5.9][c] : 0;
          const d = at.d - way * back, e = line.mode === 'air' ? 60 : rail ? long / 2 - 2.95 : fleet.rear ? 2.6 : 3;
          const [ax, az] = toWorld(...path.point(d - e)), [bx, bz] = toWorld(...path.point(d + e));
          const ah = path.height(d - e), bh = path.height(d + e);
          let yaw = Math.atan2(-(bz - az), bx - ax), up = Math.atan2(bh - ah, Math.hypot(bx - ax, bz - az));
          if (way < 0) { yaw += Math.PI; up = -up; }
          const end = c === 0 ? 'head' : c === cars - 1 ? 'tail' : line.small ? (c < cars / 2 ? 'head' : 'tail') : c % 3 === 1 ? 'power' : 'middle';
          const shape = fleet[!rail ? fleet.rear ? ['front', 'rear'][c] : 'one' : end];
          const px = (ax + bx) / 2 - Math.sin(yaw) * side, pz = (az + bz) / 2 - Math.cos(yaw) * side, py = (ah + bh) / 2 + (line.mode === 'bus' ? 0.03 : 0);
          const off = Math.hypot(px - eye.x, pz - eye.z);
          // 後ろの車両は描かない。遠い車両は簡単な形にする
          if (off > 90 && (px - eye.x) * look.x + (py - eye.y) * look.y + (pz - eye.z) * look.z < -30) continue;
          this.crowds[fleet.far && off > 330 ? fleet.far : shape].put(px, py, pz, yaw, up, line.tint, size);
          // 地下の車両は、地面を透かして見せる
          if (rail && this.eye.view !== 'cab' && (mine || off < 700) && path.depth(d) > 4) this.under[shape].put(px, py, pz, yaw, up, line.tint);
        }
      }
    }
    for (const c of Object.values(this.crowds)) c.end();
    for (const c of Object.values(this.under)) c.end();
  }

  /** 走る音。時計の速さに関わらず、その時刻の速さで鳴らす。 */
  _hear(now, dt, deep, high) {
    const run = this.run, line = this.line, t = this.minutes;
    if (!this.sound.on || !run) return;
    const v = Math.abs(run.where(t + 1 / 240).d - run.where(t - 1 / 240).d) / 0.5 * 3.6;
    const stopped = !now.moving, key = `${run.start}/${now.next}`;
    const arrived = stopped && !this._rest, leaving = stopped && this.playing && !this._rang && run.where(t + this.rate * 1.6).moving;
    this._rest = stopped;
    if (leaving) this._rang = key;
    if (now.moving) this._rang = null;
    const eye = this.eye.camera.position, [x, z] = toWorld(...line.path.point(now.d)), half = line.mode === 'rail' ? line.cars * line.long / 2 : 5;
    this.sound.update({
      kind: line.mode, diesel: line.diesel, v: this.playing ? v : 0, dt,
      far: Math.max(0, Math.hypot(x - eye.x, line.path.height(now.d) - eye.y, z - eye.z) - half), inside: this.eye.view === 'cab',
      rain: this.weather.now.rain && deep < 4, city: high > 0.05 || deep > 4 ? 0 : 1, steel: line.path.depth(now.d) < -3.5,
      arrived: arrived && this.playing, leaving,
    });
  }

  /** ホームで待つ人。時間帯の混み方で数を変える。 */
  _people(focus) {
    const c = this.crowds.person, hour = clamp(Math.floor(this.minutes / 60) - 5, 0, 19);
    c.begin();
    const tone = [[0.1, 0.11, 0.14], [0.5, 0.5, 0.5], [0.12, 0.18, 0.35], [0.6, 0.56, 0.48], [0.35, 0.12, 0.12], [0.16, 0.24, 0.17], [0.72, 0.72, 0.7]];
    for (const line of this.lines) {
      if (line.mode === 'air') continue;
      const path = line.path, half = halfStation(line) - 6, rail = line.mode === 'rail';
      for (const [i, s] of path.stop.entries()) {
        const m = path.point(s);
        if (Math.hypot(m[0] - focus[0], m[1] - focus[1]) / origin.unit > 420) continue;
        const load = (line.flow[Math.min(i, line.flow.length - 1)] || 0) * (line.rate[hour] || 0);
        const n = Math.round(clamp(load * (rail ? 46 : 9), 1, rail ? 70 : 8));
        for (let k = 0; k < n; k++) {
          const a = hash(i * 31 + k, s), b = hash(k * 7.7, i + 3), e = k % 2 || line.single ? 1 : -1;
          const d = s + (rail ? (a * 2 - 1) * half * (line.small ? 0.5 : 0.85) : (a - 0.5) * 4);
          const [x, z] = toWorld(...path.point(d)), [u, v] = toWorld(...path.point(d + 2)), yaw = Math.atan2(-(v - z), u - x);
          const o = e * (rail ? (line.single ? 0 : 2) + (line.small ? 1.8 : 2.7) + b * (line.small ? 0.9 : 1.5) : 4.8 + b * 0.8);
          c.put(x - Math.sin(yaw) * o, path.height(d) + (rail ? (line.small ? 0.32 : 1.08) : 0.16), z - Math.cos(yaw) * o, yaw + (e > 0 ? Math.PI / 2 : -Math.PI / 2) * -1 + (b - 0.5), 0,
              tone[Math.floor(hash(k, s) * tone.length)], 0.94 + b * 0.12);
        }
      }
    }
    c.end();
  }

  /** 停留所の名前を、画面の上に重ねる。 */
  _signs() {
    const box = $('signs'), w = box.clientWidth, h = box.clientHeight, v = new THREE.Vector3(), eye = this.eye.camera;
    const list = [];
    if (this.frames % 2) return;
    for (const line of this.lines) {
      for (const [k, name] of line.stops.entries()) {
        const [mx, my] = line.path.point(line.path.stop[k]), [x, z] = toWorld(mx, my);
        const d = Math.hypot(x - eye.position.x, z - eye.position.z);
        if (d > 5000 || d < 45) continue;
        const high = line.mode === 'air' ? 30 : Math.max(0, line.path.depth(line.path.stop[k])) + 13;
        v.set(x, line.path.height(line.path.stop[k]) + high + d * 0.012, z).project(eye);
        if (v.z > 1 || Math.abs(v.x) > 1 || Math.abs(v.y) > 1) continue;
        list.push([d, name, (v.x + 1) * w / 2, (1 - v.y) * h / 2, line.hex]);
      }
    }
    list.sort((a, b) => a[0] - b[0]);
    const put = [];
    for (const s of list) {
      if (put.length >= 14) break;
      if (put.every(o => Math.abs(o[2] - s[2]) > 64 || Math.abs(o[3] - s[3]) > 24)) put.push(s);
    }
    while (this.labels.length < put.length) {
      const e = document.createElement('div');
      e.className = 'sign';
      box.append(e);
      this.labels.push(e);
    }
    this.labels.forEach((e, i) => {
      const s = put[i];
      e.hidden = !s;
      if (!s) return;
      if (e.textContent !== s[1]) e.textContent = s[1];
      e.style.borderColor = s[4];
      e.style.opacity = mix(1, 0.55, smooth(800, 4000, s[0]));
      e.style.transform = `translate(${Math.round(s[2])}px, ${Math.round(s[3])}px) translate(-50%, -100%)`;
    });
  }

  _note() {
    if (this.frames % 20) return;
    const n = loading() + (this.left || 0);
    const text = this.ready && n > 3 ? '街を読み込んでいます' : '';
    if ($('note').textContent !== text) $('note').textContent = text;
    $('note').hidden = !text;
  }

  _hud(now) {
    const run = this.run, line = this.line, t = this.minutes;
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
    // 前後 0.5 秒で進む長さから出す。時計が止まっていても、その時刻の速さが分かる
    const speed = Math.abs(run.where(t + 1 / 120).d - run.where(t - 1 / 120).d) * 3.6;
    const load = line.flow[Math.min(from, now.next ?? from)] * line.rate[hour];
    text('state', [
      now.next === null ? `${line.stops[run.to]} に到着`
          : wait > 0 ? `${line.stops[run.from]} で発車待ち`
          : now.moving ? `次は ${line.stops[now.next]}` : `${line.stops[from]} に停車中`,
      `時速 ${Math.round(speed)}\u00a0km`,
      load > 0 ? `混雑 ${Math.round(load * 100)}\u00a0%` : '',
      this.playing ? '' : '時計は停止中',
    ].filter(Boolean).join('・'));
  }
}

// ---- 操作 ----

function fail(title, body) {
  $('wait').hidden = true;
  $('error').hidden = false;
  $('error-title').textContent = title;
  $('error-body').textContent = body;
}

const clockText = t => {
  const m = Math.floor(t);
  return `${Math.floor(m / 60)}:${String(m % 60).padStart(2, '0')}`;
};
let dragging = false;

function segmented(id, run) {
  const all = [...$(id).querySelectorAll('button')];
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
  const index = clamp(data.line, 0, scene.lines.length - 1);
  const pick = $('line');
  for (const [i, l] of scene.lines.entries()) pick.add(new Option(l.name, i));
  pick.value = index;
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
  $('quality').onchange = () => scene.setQuality($('quality').value);
  const time = $('time');
  time.oninput = () => {
    dragging = true;
    scene.minutes = +time.value;
    time.style.setProperty('--km1-fill', `${(time.value - 300) / 12}%`);
    $('clock').textContent = clockText(+time.value);
    const runs = scene.line.runs, t = scene.minutes;
    // 同じ時刻に走る便へ乗り換える。なければ、時計はそのままで次の便を待つ
    scene.run = runs.find(r => r.start <= t && r.end > t) || runs.find(r => r.start > t) || runs[0];
  };
  time.onchange = () => { dragging = false; scene.follow(scene.run); };
  segmented('view', v => scene.eye.setView(v));
  segmented('ground', v => scene.terrain.setKind(v));
  const looks = $('looks'), open = $('open-looks');
  const show = on => { looks.hidden = !on; open.setAttribute('aria-expanded', on); };
  open.onclick = () => show(looks.hidden);
  looks.onkeydown = e => { if (e.key === 'Escape') { show(false); open.focus(); } };
  $('sky').onchange = () => scene.setWeather($('sky').value);
  const start = scene.month;
  $('season').onchange = () => scene.setMonth(+$('season').value || start);
  $('sound').onclick = async () => {
    try {
      const on = await scene.sound.toggle();
      $('sound').textContent = on ? '音を止める' : '音を出す';
    } catch {
      $('sound').textContent = '音を出せません';
      $('sound').disabled = true;
    }
  };
  scene.start(index);
  if (data.run >= 0 && scene.line.runs[data.run]) scene.follow(scene.line.runs[data.run]);
}

let data = null;
try {
  data = JSON.parse(parent.routeAtlasScene);
} catch {
  // 直接開いたときなど、場面が渡されていない
}
open3d(data);
export {stuff, cut};
