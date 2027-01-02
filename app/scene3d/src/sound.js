// 走る音。録音は使わず、速さと力のかけ方からその場で作る。メロディもこのアプリのために作ったもの。

import {clamp, mix} from './geo.js';

const note = k => 440 * 2 ** ((k - 69) / 12);

export class Sound {
  constructor() {
    this.on = false;
    this.beat = 0;
    this.v = 0;
    this.push = 0;
  }

  async toggle() {
    this.on = !this.on;
    if (this.on && !this.ctx) this._make();
    if (this.on) await this.ctx.resume();
    this.out?.gain.setTargetAtTime(this.on ? 0.8 : 0, this.ctx.currentTime, 0.08);
    if (!this.on) setTimeout(() => { if (!this.on) this.ctx?.suspend(); }, 400);
    return this.on;
  }

  _make() {
    const c = this.ctx = new (window.AudioContext || window.webkitAudioContext)();
    this.out = c.createGain();
    this.out.gain.value = 0;
    const limit = c.createDynamicsCompressor();
    this.out.connect(limit).connect(c.destination);
    const long = c.sampleRate * 3, white = c.createBuffer(1, long, c.sampleRate), brown = c.createBuffer(1, long, c.sampleRate);
    const a = white.getChannelData(0), b = brown.getChannelData(0);
    let last = 0;
    for (let i = 0; i < long; i++) {
      a[i] = Math.random() * 2 - 1;
      last = (last + 0.02 * a[i]) / 1.02;
      b[i] = last * 3.5;
    }
    // 端をなめらかにつなぐ
    for (const d of [a, b]) for (let i = 0; i < 2000; i++) d[long - 1 - i] = mix(d[i], d[long - 1 - i], i / 2000);
    this.white = white;
    const loop = (buffer, type, f, q = 0.7) => {
      const s = c.createBufferSource(), n = c.createBiquadFilter(), g = c.createGain();
      s.buffer = buffer;
      s.loop = true;
      n.type = type;
      n.frequency.value = f;
      n.Q.value = q;
      g.gain.value = 0;
      s.connect(n).connect(g).connect(this.out);
      s.start();
      return {n, g};
    };
    const tone = (type, cut) => {
      const o = c.createOscillator(), n = c.createBiquadFilter(), g = c.createGain();
      o.type = type;
      n.type = 'lowpass';
      n.frequency.value = cut;
      g.gain.value = 0;
      o.connect(n).connect(g).connect(this.out);
      o.start();
      return {o, n, g};
    };
    this.roll = loop(brown, 'lowpass', 400);
    this.hiss = loop(white, 'bandpass', 2500, 0.5);
    this.rain = loop(white, 'highpass', 2600, 0.3);
    this.town = loop(brown, 'lowpass', 240);
    this.jet = loop(white, 'bandpass', 900, 0.4);
    this.whine = tone('sawtooth', 3200);
    this.hum = tone('triangle', 900);
    this.engine = tone('sawtooth', 320);
    this.engine2 = tone('square', 180);
  }

  /** インバーターの音の高さ。速さが上がると、刻みを落としながら何段かに分けて上がる。 */
  static whine(v) {
    const f = v * 1.35;
    if (v < 9) return 520;
    for (const [to, k] of [[18, 45], [30, 27], [48, 15], [72, 9], [1e9, 5]]) if (v < to) return f * k;
  }

  /** エンジンの音の高さ。変速のたびに、上がって落ちる。 */
  static turn(kind, v) {
    if (v < 1) return 30;
    const gear = kind === 'bus' ? [0, 14, 28, 45] : [0, 35, 65], i = gear.findLastIndex(g => v >= g);
    const top = gear[i + 1] ?? gear[i] * 2.4;
    return 34 + clamp((v - gear[i]) / (top - gear[i]), 0, 1) * 42 + (i ? 10 : 0);
  }

  /** [s] は {kind, diesel, v（km/h）, far（m）, inside, rain, city, steel, dt, stop, started, arrived}。 */
  update(s) {
    if (!this.on || !this.ctx || this.ctx.state !== 'running') { this.v = s.v; return; }
    const t = this.ctx.currentTime, set = (p, v, slow = 0.06) => p.setTargetAtTime(v, t, slow);
    const force = clamp((s.v - this.v) / Math.max(s.dt, 0.004) / 2.5, -1, 1); // km/h/s を 2.5 で割る
    this.push = mix(this.push, Math.abs(s.v - this.v) < 30 ? force : 0, clamp(s.dt * 3, 0, 1));
    this.v = s.v;
    const near = s.inside ? 0.75 : 22 / (22 + s.far), v = s.v, run = clamp(v / 90, 0, 1.3), work = Math.abs(this.push);
    const rail = s.kind === 'rail', air = s.kind === 'air';
    set(this.roll.g.gain, air ? 0 : near * (rail ? 0.75 : 0.25) * run ** 1.3);
    set(this.roll.n.frequency, 130 + v * (s.inside ? 4 : 9));
    set(this.hiss.g.gain, air ? 0 : near * 0.05 * run ** 2);
    const electric = rail && !s.diesel;
    set(this.whine.o.frequency, clamp(Sound.whine(v), 60, 4200), 0.03);
    set(this.whine.n.frequency, s.inside ? 1500 : 3200);
    set(this.whine.g.gain, electric && v > 0.5 ? near * (0.012 + 0.06 * work) * clamp(1.5 - v / 110, 0.25, 1) : 0);
    set(this.hum.o.frequency, 60 + v * 7.5);
    set(this.hum.g.gain, electric && v > 2 ? near * (0.02 + 0.05 * work) : 0);
    const motor = s.diesel || s.kind === 'bus';
    // 変速。速さの段ごとに、回転が上がって落ちる
    const turn = Sound.turn(s.kind, v);
    set(this.engine.o.frequency, turn, 0.12);
    set(this.engine2.o.frequency, turn * 0.5, 0.12);
    set(this.engine.n.frequency, 220 + 500 * Math.max(0, this.push));
    set(this.engine.g.gain, motor ? near * (0.12 + 0.2 * Math.max(0, this.push)) : 0);
    set(this.engine2.g.gain, motor ? near * 0.08 : 0);
    set(this.jet.g.gain, air ? near * 2.2 * (0.12 + 0.35 * clamp(v / 300, 0, 1)) : 0);
    set(this.jet.n.frequency, s.inside ? 380 : 700 + clamp(v, 0, 300) * 2);
    set(this.rain.g.gain, s.rain ? (s.inside ? 0.05 : 0.11) : 0);
    set(this.town.g.gain, air ? 0 : 0.1 * s.city);
    // レールの継ぎ目。25 m ごとに、台車の 2 つの車輪が続けて鳴る
    if (rail && v > 4 && near > 0.03) {
      this.beat += v / 3.6 * s.dt;
      if (this.beat > 25) {
        this.beat %= 25;
        const gap = 2.1 / (v / 3.6), next = 13.6 / (v / 3.6);
        for (const at of [0, gap, next, next + gap]) if (at < 2) this._knock(t + at, near * clamp(0.12 + run * 0.25, 0, 0.35), s.steel);
      }
    }
    if (s.arrived) this._chime([76, 72], 0.24, near * 0.14);
    if (s.leaving && rail) this._chime([67, 71, 74, 79, 76, 79], 0.2, near * 0.12);
  }

  _knock(at, loud, steel) {
    const c = this.ctx, s = c.createBufferSource(), n = c.createBiquadFilter(), g = c.createGain();
    s.buffer = this.white;
    n.type = 'bandpass';
    n.frequency.value = steel ? 520 : 260;
    n.Q.value = steel ? 2.5 : 1.2;
    g.gain.setValueAtTime(0, at);
    g.gain.linearRampToValueAtTime(loud, at + 0.004);
    g.gain.exponentialRampToValueAtTime(0.0005, at + 0.09);
    s.connect(n).connect(g).connect(this.out);
    s.start(at, Math.random() * 2, 0.12);
  }

  _chime(keys, gap, loud) {
    const c = this.ctx, t = c.currentTime + 0.05;
    keys.forEach((k, i) => {
      for (const [many, part] of [[1, 1], [2, 0.3], [3, 0.1]]) {
        const o = c.createOscillator(), g = c.createGain(), at = t + i * gap;
        o.frequency.value = note(k) * many;
        g.gain.setValueAtTime(0, at);
        g.gain.linearRampToValueAtTime(loud * part, at + 0.01);
        g.gain.exponentialRampToValueAtTime(0.0003, at + 0.9);
        o.connect(g).connect(this.out);
        o.start(at);
        o.stop(at + 1);
      }
    });
  }
}
