// Sound: all sounds are created with the Web Audio API (no sound files needed).
// Heavy artillery lives on low frequencies: pressure wave (sine 25–70 Hz), dull muzzle blast
// (low-pass filtered noise) and a long rumble with reverb. High frequencies quickly sound like fireworks.

import { store } from './util.js';

class Sound {
    constructor() {
        this.ctx = null;
        this.volume = store.get('volume', 0.6);
        this.muted = store.get('muted', false);
        this.last = {};      // throttling per sound kind
        this.voices = 0;     // sounds playing at the same time
        this.sea = null;
    }

    // Browsers allow sound only after a user action – so create it on first use
    ensure() {
        if (!this.ctx) {
            const AC = window.AudioContext || window.webkitAudioContext;
            if (!AC) return null;
            const c = this.ctx = new AC();
            this.master = c.createGain();
            this.master.gain.value = this.muted ? 0 : this.volume;
            const comp = c.createDynamicsCompressor();
            comp.threshold.value = -20;
            comp.knee.value = 12;
            comp.ratio.value = 4;
            this.master.connect(comp).connect(c.destination);

            // Input: dry + reverb (wide water surface)
            this.input = c.createGain();
            this.input.connect(this.master);
            const reverb = c.createConvolver();
            reverb.buffer = this.impulse(3.5, 1.1);
            const wet = c.createGain();
            wet.gain.value = 0.55;
            this.input.connect(reverb).connect(wet).connect(this.master);

            const len = c.sampleRate * 2;
            this.noise = c.createBuffer(1, len, c.sampleRate);
            const data = this.noise.getChannelData(0);
            for (let i = 0; i < len; i++) data[i] = Math.random() * 2 - 1;
        }
        if (this.ctx.state === 'suspended') this.ctx.resume();
        return this.ctx;
    }

    // Impulse response for the reverb: decaying, darkened noise
    impulse(seconds, decay) {
        const c = this.ctx, len = Math.floor(c.sampleRate * seconds);
        const buf = c.createBuffer(2, len, c.sampleRate);
        for (let ch = 0; ch < 2; ch++) {
            const d = buf.getChannelData(ch);
            let y = 0;
            for (let i = 0; i < len; i++) {
                y = y * 0.92 + (Math.random() * 2 - 1) * 0.08;   // Low-pass: only a dull after-rumble
                d[i] = y * Math.exp(-(i / c.sampleRate) / decay) * 3;
            }
        }
        return buf;
    }

    setVolume(v) {
        this.volume = v;
        store.set('volume', v);
        if (this.master && !this.muted) this.master.gain.setTargetAtTime(v, this.ctx.currentTime, 0.05);
    }

    toggleMute() {
        this.muted = !this.muted;
        store.set('muted', this.muted);
        if (this.master) this.master.gain.setTargetAtTime(this.muted ? 0 : this.volume, this.ctx.currentTime, 0.05);
        return this.muted;
    }

    allow(kind, gapMs) {
        const now = performance.now();
        if (this.muted || this.voices > 24 || (this.last[kind] && now - this.last[kind] < gapMs)) return false;
        this.last[kind] = now;
        return !!this.ensure();
    }

    track(duration) {
        this.voices++;
        setTimeout(() => { this.voices--; }, duration * 1000 + 50);
    }

    noiseBurst({ duration, gain, freq = 400, freqEnd = null, q = 0.5, attack = 0.005, delay = 0, rate = 1 }) {
        const c = this.ctx, t = c.currentTime + delay;
        const src = c.createBufferSource();
        src.buffer = this.noise;
        src.playbackRate.value = rate * (0.9 + Math.random() * 0.2);
        const f = c.createBiquadFilter();
        f.type = 'lowpass';
        f.frequency.setValueAtTime(freq, t);
        if (freqEnd) f.frequency.exponentialRampToValueAtTime(freqEnd, t + duration);
        f.Q.value = q;
        const g = c.createGain();
        g.gain.setValueAtTime(0.0001, t);
        g.gain.exponentialRampToValueAtTime(gain, t + attack);
        g.gain.exponentialRampToValueAtTime(0.0001, t + duration);
        src.connect(f).connect(g).connect(this.input);
        src.start(t, Math.random() * 1.5);
        src.stop(t + duration + 0.05);
        this.track(duration + delay);
    }

    tone({ duration, gain, type = 'sine', freq, freqEnd = null, attack = 0.005, delay = 0 }) {
        const c = this.ctx, t = c.currentTime + delay;
        const o = c.createOscillator();
        o.type = type;
        o.frequency.setValueAtTime(freq, t);
        if (freqEnd) o.frequency.exponentialRampToValueAtTime(freqEnd, t + duration);
        const g = c.createGain();
        g.gain.setValueAtTime(0.0001, t);
        g.gain.exponentialRampToValueAtTime(gain, t + attack);
        g.gain.exponentialRampToValueAtTime(0.0001, t + duration);
        o.connect(g).connect(this.input);
        o.start(t);
        o.stop(t + duration + 0.05);
        this.track(duration + delay);
    }

    // Distance: quieter, duller and slightly delayed
    dist(att) {
        return { f: 0.3 + 0.7 * att, delay: (1 - att) * 0.25 };
    }

    // Gun thunder: large calibre = deeper, longer, louder
    gun(cal, att = 1) {
        if (att < 0.03 || !this.allow('gun', 70)) return;
        const k = Math.min(1, cal / 460);
        const { f, delay } = this.dist(att);
        // Pressure wave (sub-bass) and an overtone so it can be heard on small speakers too
        this.tone({ duration: 0.5 + 1.3 * k, gain: (0.5 + 0.6 * k) * att, freq: 75 - 40 * k, freqEnd: 24, attack: 0.004, delay });
        this.tone({ duration: 0.35 + 0.6 * k, gain: (0.22 + 0.15 * k) * att, type: 'triangle', freq: 180 - 70 * k, freqEnd: 60, attack: 0.004, delay });
        // Muzzle blast (dull)
        this.noiseBurst({ duration: 0.3 + 0.5 * k, gain: (0.6 + 0.5 * k) * att, freq: (1300 - 700 * k) * f, freqEnd: 70,
            attack: 0.003, delay, rate: 0.7 });
        // After-rumble
        this.noiseBurst({ duration: 1.5 + 2.5 * k, gain: (0.12 + 0.3 * k) * att, freq: 220 * f, freqEnd: 35,
            attack: 0.08, delay: delay + 0.05, rate: 0.5 });
    }

    splash(cal, att = 1) {
        if (att < 0.06 || !this.allow('splash', 140)) return;
        const k = Math.min(1, cal / 460);
        const { f, delay } = this.dist(att);
        // rising water column: soft noise with a slow attack
        this.noiseBurst({ duration: 0.9 + 0.9 * k, gain: (0.04 + 0.14 * k) * att, freq: (650 - 250 * k) * f, freqEnd: 150,
            attack: 0.15, delay, rate: 0.8 });
        if (k > 0.5) this.tone({ duration: 0.6, gain: 0.15 * k * att, freq: 50, freqEnd: 28, attack: 0.02, delay });
    }

    hit(cal, pen, att = 1) {
        if (att < 0.04 || !this.allow('hit', 90)) return;
        const k = Math.min(1, cal / 460);
        const { f, delay } = this.dist(att);
        // dull impact on steel
        this.tone({ duration: 0.35, gain: (0.18 + 0.2 * k) * att, type: 'triangle', freq: 140 - 50 * k, freqEnd: 60, delay });
        this.noiseBurst({ duration: 0.25, gain: 0.2 * att, freq: 700 * f, freqEnd: 120, delay });
        if (pen) {
            // Detonation inside the ship
            this.noiseBurst({ duration: 0.9 + k, gain: (0.35 + 0.45 * k) * att, freq: 380 * f, freqEnd: 40, attack: 0.01, delay: delay + 0.06, rate: 0.6 });
            this.tone({ duration: 0.8 + k, gain: (0.3 + 0.4 * k) * att, freq: 55, freqEnd: 22, delay: delay + 0.06 });
        }
    }

    explosion(size = 1, att = 1) {
        if (att < 0.03 || !this.allow('boom', 150)) return;
        const s = Math.min(1.5, size);
        const { f, delay } = this.dist(att);
        this.tone({ duration: 1.5 + s, gain: 0.8 * att, freq: 60, freqEnd: 18, attack: 0.01, delay });
        this.noiseBurst({ duration: 2 + 1.5 * s, gain: (0.6 + 0.3 * s) * att, freq: 320 * f, freqEnd: 30, attack: 0.02, delay, rate: 0.5 });
        this.noiseBurst({ duration: 3, gain: 0.18 * att, freq: 160, attack: 0.5, delay: delay + 0.3, rate: 0.4 });
    }

    torpedo(att = 1) {
        if (att < 0.05 || !this.allow('torp', 200)) return;
        const { f, delay } = this.dist(att);
        // Launch with compressed air: dull "whump" and a short hiss
        this.tone({ duration: 0.4, gain: 0.25 * att, freq: 90, freqEnd: 40, delay });
        this.noiseBurst({ duration: 0.7, gain: 0.12 * att, freq: 1200 * f, freqEnd: 300, attack: 0.04, delay });
    }

    // Ship's bell for messages (ship finished, research completed)
    bell() {
        if (!this.allow('bell', 400)) return;
        for (let i = 0; i < 2; i++) {
            this.tone({ duration: 1.6, gain: 0.1, freq: 587, delay: i * 0.35 });
            this.tone({ duration: 1.0, gain: 0.04, freq: 1468, delay: i * 0.35 });
        }
    }

    click() {
        if (!this.allow('click', 30)) return;
        this.tone({ duration: 0.05, gain: 0.04, type: 'triangle', freq: 500 });
    }

    // Sea noise as an endless loop that slowly swells and fades
    startSea() {
        if (this.sea || !this.ensure()) return;
        const c = this.ctx;
        const src = c.createBufferSource();
        src.buffer = this.noise;
        src.loop = true;
        src.playbackRate.value = 0.6;
        const f = c.createBiquadFilter();
        f.type = 'lowpass';
        f.frequency.value = 320;
        const g = c.createGain();
        g.gain.value = 0.07;
        const lfo = c.createOscillator();
        lfo.frequency.value = 0.11;
        const lfoGain = c.createGain();
        lfoGain.gain.value = 0.035;
        lfo.connect(lfoGain).connect(g.gain);
        src.connect(f).connect(g).connect(this.master);
        src.start();
        lfo.start();
        this.sea = { src, lfo };
    }

    stopSea() {
        if (!this.sea) return;
        try { this.sea.src.stop(); this.sea.lfo.stop(); } catch { /* already stopped */ }
        this.sea = null;
    }
}

export const sound = new Sound();
