// 見る位置。追う・前を見る・沿線から・自由に見る。

import * as THREE from 'three';
import {clamp, mix, origin, toWorld} from './geo.js';
import {ground, groundRaw, SEA} from './dem.js';
import {cut} from './facade.js';

const angle = (a, b) => Math.atan2(Math.sin(b - a), Math.cos(b - a));

export class Eye {
  constructor(element) {
    this.camera = new THREE.PerspectiveCamera(42, 1, 1, 60000);
    this.view = 'follow';
    this.turn = 0.62; // 車両から見た、カメラの向き
    this.tilt = 0.2;
    this.far = 90;
    this.heading = null;
    this.free = null;
    this.spot = null;
    this.look = new THREE.Vector3();
    this._handle(element);
  }

  setView(v) {
    this.view = v;
    this.spot = null;
    this.free = null;
    this.heading = null;
    this.lift = undefined;
  }

  _handle(box) {
    const down = new Map();
    let pinch = 0;
    const gap = () => { const [a, b] = [...down.values()]; return Math.hypot(a[0] - b[0], a[1] - b[1]); };
    box.addEventListener('pointerdown', e => {
      down.set(e.pointerId, [e.clientX, e.clientY]);
      box.setPointerCapture(e.pointerId);
      if (down.size === 2) pinch = gap();
    });
    box.addEventListener('pointermove', e => {
      const p = down.get(e.pointerId);
      if (!p) return;
      const dx = e.clientX - p[0], dy = e.clientY - p[1];
      down.set(e.pointerId, [e.clientX, e.clientY]);
      if (down.size === 2) {
        const g = gap();
        this.zoom(pinch / Math.max(1, g));
        pinch = g;
        this.orbit(-dx * 0.003, dy * 0.002);
      } else if (this.free && !(e.buttons & 2) && !e.ctrlKey && !e.shiftKey) this.pan(dx, dy);
      else this.orbit(-dx * 0.006, dy * 0.004);
    });
    for (const t of ['pointerup', 'pointercancel']) box.addEventListener(t, e => down.delete(e.pointerId));
    box.addEventListener('contextmenu', e => e.preventDefault());
    box.addEventListener('wheel', e => { e.preventDefault(); this.zoom(Math.exp(clamp(e.deltaY, -200, 200) * 0.002)); }, {passive: false});
    box.addEventListener('keydown', e => {
      const act = {ArrowLeft: () => this.orbit(-0.12, 0), ArrowRight: () => this.orbit(0.12, 0), ArrowUp: () => this.orbit(0, 0.06),
        ArrowDown: () => this.orbit(0, -0.06), '+': () => this.zoom(0.85), ';': () => this.zoom(0.85), '-': () => this.zoom(1.18)}[e.key];
      if (act) { e.preventDefault(); act(); }
    });
  }

  orbit(turn, tilt) {
    const o = this.free || this;
    o.turn += turn;
    o.tilt = clamp(o.tilt + tilt, -0.05, 1.5);
  }
  zoom(by) {
    const o = this.free || this;
    o.far = clamp(o.far * by, 14, this.free ? 12000 : 3000);
  }
  pan(dx, dy) {
    const f = this.free, k = f.far * 0.0017, c = Math.cos(f.turn), s = Math.sin(f.turn);
    const r = dx * k, u = dy * k / Math.max(0.35, Math.sin(f.tilt));
    // 画面の右は (s, c)、奥は (-c, s)（東・南）
    f.x += (s * -r + c * -u) * -1 * origin.unit * 1;
    f.y += (c * -r - s * -u) * -1 * origin.unit * 1;
  }

  /** [now] は便の位置、[front] は道のりの向き。 */
  update(scene, now, front, dt) {
    const {line} = scene, path = line.path, mode = line.mode, cam = this.camera;
    const at = d => { const p = path.point(d), [x, z] = toWorld(...p); return new THREE.Vector3(x, path.height(d), z); };
    const level = (x, z) => { const g = groundRaw(origin.x + x * origin.unit, origin.y + z * origin.unit); return g === undefined || g === SEA ? 0 : g; };
    const a = at(now.d - 15), b = at(now.d + 15);
    let yaw = Math.atan2(-(b.z - a.z), b.x - a.x);
    if (front < 0) yaw += Math.PI;
    this.heading = this.heading === null ? yaw : this.heading + angle(this.heading, yaw) * Math.min(1, dt * 1.8);
    const head = at(now.d), deep = mode === 'air' ? 0 : path.depth(now.d);
    let fov = 42, near = 1;
    cut.r.value = 0;
    if (this.view === 'free') {
      if (!this.free) {
        const p = path.point(now.d);
        this.free = {x: p[0], y: p[1], turn: this.heading + Math.PI + 0.7, tilt: 0.55, far: mode === 'air' ? 3000 : 420};
      }
      const f = this.free, [x, z] = toWorld(f.x, f.y), y = ground(f.x, f.y) + 4, r = Math.cos(f.tilt) * f.far;
      cam.position.set(x + Math.cos(f.turn) * r, y + Math.sin(f.tilt) * f.far, z - Math.sin(f.turn) * r);
      cam.position.y = Math.max(cam.position.y, level(cam.position.x, cam.position.z) + 2);
      this.look.set(x, y, z);
      near = clamp(f.far * 0.01, 0.5, 20);
    } else if (this.view === 'cab') {
      const ahead = mode === 'rail' ? (line.small ? line.cars * 10 - 0.6 : line.cars * 10 - 0.1) : mode === 'bus' ? 5.2 : 17.5;
      const side = mode === 'air' || line.single ? 0 : mode === 'bus' ? 2 : 2;
      const p = at(now.d + front * ahead), q = at(now.d + front * (ahead + 45)), dir = Math.atan2(-(q.z - p.z), q.x - p.x);
      const shift = v => { v.x -= Math.sin(dir) * side; v.z -= Math.cos(dir) * side; return v; };
      shift(p).y += mode === 'air' ? 5.6 : 2.55;
      shift(q).y += mode === 'air' ? 2 : 1.5;
      cam.position.copy(p);
      this.look.copy(q);
      fov = 52;
      near = 0.3;
    } else if (this.view === 'side' && mode !== 'air') {
      this._side(scene, now, front, at, level, deep);
      fov = this.fov;
      near = 0.5;
    } else {
      const t = this.heading + Math.PI + this.turn;
      const base = deep > 6 ? head.y + deep : head.y; // 地下なら、地面の上から見る
      this.look.set(head.x, base + (mode === 'air' ? 4 : 2), head.z);
      // 建物に隠れるなら、見えるところまでカメラを上げる
      let need = this.tilt;
      if (mode !== 'air') {
        const clear = v => {
          const c = Math.cos(v), s = Math.sin(v);
          for (let q = 10; q < this.far + 6; q += 7) {
            const x = head.x + Math.cos(t) * c * q, z = head.z - Math.sin(t) * c * q;
            if (scene.buildings.top(origin.x + x * origin.unit, origin.y + z * origin.unit) > this.look.y + s * q - 1) return false;
          }
          return true;
        };
        while (need < 1.3 && !clear(need)) need += 0.05;
      }
      this.lift = this.lift === undefined ? need : this.lift + (need - this.lift) * Math.min(1, dt * (need > this.lift ? 2.2 : 0.7));
      const tilt = Math.max(this.tilt, this.lift), flat = Math.cos(tilt) * this.far;
      cam.position.set(head.x + Math.cos(t) * flat, this.look.y + Math.sin(tilt) * this.far, head.z - Math.sin(t) * flat);
      cam.position.y = Math.max(cam.position.y, level(cam.position.x, cam.position.z) + 1.6);
      cut.r.value = mode === 'air' ? 0 : Math.min(16, this.far * 0.1);
      cut.from.value.copy(cam.position);
      cut.to.value.copy(this.look);
      near = clamp(this.far * 0.02, 0.5, 20);
    }
    cam.near = near;
    cam.far = mode === 'air' ? 130000 : 45000;
    cam.fov = mix(cam.fov, fov * (cam.aspect < 0.8 ? 1.25 : 1), Math.min(1, dt * 6));
    cam.updateProjectionMatrix();
    cam.lookAt(this.look);
    cam.updateMatrixWorld();
  }

  /** 線路わきに立って、近づいて過ぎ去る車両を見送る。過ぎたら、先の場所へ移る。 */
  _side(scene, now, front, at, level, deep) {
    const {line, buildings} = scene, path = line.path, half = line.mode === 'rail' ? line.cars * 10 : 6;
    const s = this.spot, gone = s && (front * (now.d - s.d) > half + 130 || front * (s.d - now.d) > 900 || s.run !== scene.run);
    if (!s || gone) {
      const base = clamp(now.d + front * (half + 240), 0, path.length);
      let pick = null;
      for (let k = 0; k < 14 && !pick; k++) {
        const d = clamp(base + (k >> 1) * 22 * (k % 2 ? 1 : -1) * 0.8, 0, path.length), side = (Math.floor(d / 90) + k) % 2 ? 1 : -1;
        if (path.depth(d) > 3) continue;
        const a = at(d - 5), b = at(d + 5), t = Math.atan2(-(b.z - a.z), b.x - a.x), high = path.depth(d) < -3.5;
        const off = (line.single ? 4 : 6.5) + (high ? 13 : 4.5) + (k % 3) * 2, p = at(d);
        const x = p.x - Math.sin(t) * off * side, z = p.z - Math.cos(t) * off * side;
        if (buildings.has(origin.x + x * origin.unit, origin.y + z * origin.unit) && k < 12) continue;
        pick = {d, run: scene.run, m: [origin.x + x * origin.unit, origin.y + z * origin.unit], y: Math.max(p.y + (high ? 3.2 : 1.9), level(x, z) + 1.7)};
      }
      // 地下ばかりなら、追う見方と同じにする
      const p = path.point(base);
      this.spot = pick || {d: base, run: scene.run, m: p, y: at(base).y + Math.max(0, deep) + 25};
      this.eased = null;
    }
    const [x, z] = toWorld(...this.spot.m), cam = this.camera;
    cam.position.set(x, this.spot.y, z);
    const nose = clamp(front * (this.spot.d - now.d), -half, half);
    const aim = at(now.d + front * nose);
    aim.y += 1.8 + Math.max(0, deep > 6 ? deep : 0);
    this.eased = aim;
    this.look.copy(aim);
    this.fov = clamp(3200 / Math.max(40, cam.position.distanceTo(aim)), 16, 50);
  }
}
