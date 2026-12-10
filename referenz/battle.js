// 2D naval battle: movement, visibility, fire control, ballistics, armour penetration, torpedoes, AI, sound

import { api, fmt, esc, calName, hpBar, toast, cur } from './util.js';
import { drawTopShip, setupCanvas } from './shipdraw.js';
import { sound } from './audio.js';
// The translation is called tr here because t is used everywhere in this module as a variable (target, time, turret …)
import { t as tr } from './i18n.js';

const KN = 0.5144;                 // knots -> m/s
const MAP_W = 64000, MAP_H = 42000; // sea area in metres
const DT = 0.1;                    // simulation step in seconds of game time
const TORP_SPEED = 22, TORP_RANGE = 9000, TORP_RELOAD = 75, TORP_DAMAGE = 380;
const SPEEDS = [1, 2, 5, 10, 20];
const ORDERS = [[0, 'b.stop'], [0.25, '¼'], [0.5, '½'], [0.75, '¾'], [1, 'b.full']];
const SNAPSHOT_EVERY = 10;         // seconds of real time between snapshots
const SMOKE_DURATION = 60, SMOKE_COOLDOWN = 240, SMOKE_LIFE = 150;   // smoke screen (seconds of game time)
const SMOKE_MAX = 2;               // smoke screens per ship and battle
const BATTLE_LIMIT = 120 * 60;     // battle lasts at most 2 hours of game time, then it is decided by losses
const CONTACT_LOST = 180;          // this long without sighting the enemy: auto control heads for the presumed enemy position
const REC_DT = 3;                  // replay: one frame every 3 s of game time
const REC_MAX = 2500;              // at most this many frames (enough for more than 2 hours)
const REPLAY_SPEEDS = [1, 5, 20, 60];
const AMMO_NAMES = { auto: 'b.ammo.auto', ap: 'b.ammo.ap', he: 'b.ammo.he' };
const DC_NAMES = { auto: 'b.dc.auto', on: 'b.dc.on', off: 'b.dc.off' };
// Values every ship has (also added to snapshots of older versions)
const SHIP_DEFAULTS = {
    ammo: 'auto',          // ammunition choice
    dcMode: 'auto',        // damage control: auto | on | off
    dc: false,             // damage control active right now
    water: 0,              // flooding in % (100 % = ship capsizes)
    leaks: 0,              // open leaks
    smokeT: 0,             // remaining time during which smoke is laid
    smokeCd: 0,            // cooldown until the next smoke screen
    smokeLeft: SMOKE_MAX,  // remaining smoke screens
    smokeDrop: 0,
    lastAttacker: null,    // for sinkings by fire or flooding
    torpAttack: null,      // target of an ordered torpedo attack
    torpsLeft: null,       // torpedo supply: one tube load, no reloading at sea (null = still full)
    light: false,          // searchlight on (only at night)
    lit: 0,                // illuminated until this battle time (enemy searchlight)
    flareCd: 0,            // cooldown of the star shells
    tCross: null,          // "Crossing the T": { phase, side, seen, done } on the lead ship
    fireMode: 'effective', // fire discipline: free | effective | hold
    mainAmmo: null,        // main battery shells (null = still full, see ammoInit)
    secAmmo: null,         // secondary battery shells
    ammoKg: 0,             // weight of shells fired (for the resupply cost)
};
// Night battle
const LIGHT_RANGE = 6000;          // searchlight range (m)
const FLARE_RADIUS = 3500, FLARE_LIFE = 60, FLARE_COOLDOWN = 90, FLARE_RANGE = 12000;
const NIGHT_AIM = 0.6;             // accuracy against an unlit target at night
const MINIMAP_W = 220;     // width of the minimap in pixels (height by aspect ratio)
const COAST_DEPTH = 3500;  // strip of land at the map edge (m), the coastline wavers a little around it
const WITHDRAW_MAX = 12 * 60;   // a withdrawing enemy runs off for at most this long, then it is out of sight
const ZIGZAG_AMP = 0.6, ZIGZAG_PERIOD = 150;   // zigzag course: legs of ±35° around the course, change every 75 s
const LAND_TIME = 300;     // landing operation: seconds of disembarking in the landing zone
const LAND_ZONE_X = 0.52;  // landing zone (share of the map width), between the coastal batteries
const MINE_PER_M = 1 / 4000;   // probability of a mine hit per metre travelled in the minefield
const MINE_DAMAGE = 300;
const DEG = Math.PI / 180;
// Ammunition: supply per barrel by calibre (roughly as historically on board, also for coastal batteries),
// resupply in harbour costs money.
// Fire discipline: "effective" only fires from 75 % of maximum range, with low supply (under 25 %) only from 55 %.
const roundsPerBarrel = cal => (cal >= 280 ? 100 : cal >= 200 ? 150 : cal >= 120 ? 200 : 220);
const SEC_ROUNDS = 200;
const EFFECTIVE_RANGE = 0.75, SAVE_RANGE = 0.55, LOW_AMMO = 0.25;

const rand = (a, b) => a + Math.random() * (b - a);
const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
const gauss = () => {
    let u = 0, v = 0;
    while (!u) u = Math.random();
    while (!v) v = Math.random();
    return Math.sqrt(-2 * Math.log(u)) * Math.cos(2 * Math.PI * v);
};
const angDiff = (a, b) => {          // a - b, normalised to -PI..PI
    let d = (a - b) % (2 * Math.PI);
    if (d > Math.PI) d -= 2 * Math.PI;
    if (d < -Math.PI) d += 2 * Math.PI;
    return d;
};
const fmtT = t => `${Math.floor(t / 60)}:${String(Math.floor(t % 60)).padStart(2, '0')}`;
// fixed randomness for the terrain: the same terrain also after resuming a battle
const seeded = seed => () => {
    seed = (seed + 0x6D2B79F5) >>> 0;
    let t = seed;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};

// Penetration formulas (must match welt.js)
const penBelt = (g, r) => g.pen0 * (1 - 0.6 * Math.min(1, r / g.range));
const penDeck = (g, r) => g.pen0 * 0.28 * Math.pow(Math.min(1, r / g.range), 1.5);

// Bonuses from research (tech) and crew rank
function makeMods(tech = {}, rank = 0) {
    const t = k => tech[k] || 0;
    return {
        acc: (1 + 0.08 * t('feuerleitung')) * (1 + 0.05 * rank),
        pen: 1 + 0.05 * t('geschuetze'),
        reload: (1 - 0.04 * t('geschuetze')) * (1 - 0.06 * rank),   // rank −6 % per level (before: −3 %)
        armor: 1 + 0.06 * t('panzerstahl'),
        torp: 1 + 0.12 * t('torpedos'),
        optics: 1 + 0.08 * t('optik'),
    };
}

// Distance of a point from the segment a–b (landing route, minefields)
function segDist(x, y, a, b) {
    const dx = b.x - a.x, dy = b.y - a.y;
    const t = Math.max(0, Math.min(1, ((x - a.x) * dx + (y - a.y) * dy) / (dx * dx + dy * dy || 1)));
    return Math.hypot(x - a.x - t * dx, y - a.y - t * dy);
}

export function startBattle(data, root, onExit) {
    return new Battle(data, root, onExit);
}

// Replay of a recorded battle (data = { mission, replay })
export function startReplay(data, root, onExit) {
    return new Battle({ battle_id: null, mission: data.mission, ships: [], tech: {}, replay: data.replay }, root, onExit);
}

class Battle {
    constructor(data, root, onExit) {
        // Replay: starting position from the recording, after that only the frames are played
        this.replayMode = !!data.replay;
        if (this.replayMode) data = { ...data, snapshot: data.replay.start };
        this.id = data.battle_id;
        this.mission = data.mission;
        this.root = root;
        this.onExit = onExit;
        this.weather = this.mission.weather || { name: 'Klar', factor: 1 };
        // Fog of war (limited visibility) is optional, default: off
        this.fog = data.snapshot ? !!data.snapshot.fog : !!data.fog;
        this.night = !!this.mission.night;
        // Admiral: per rank +4 % hits and −3 % reload time for the whole force (setupAdmiral)
        this.admiral = data.admiral || null;
        this.admLevel = this.admiral ? this.admiral.level : -1;
        if (this.night) this.fog = true;   // at night visibility is always limited
        this.flares = [];
        this.buildTerrain();
        this.paused = false;
        this.ended = null;
        this.selected = new Set();
        this.visible = { player: new Set(), enemy: new Set() };
        this.lastContact = {};   // battle time of the last enemy sighting per side
        this.visT = 0;
        // Touch control: touch bar, help text and hints adapt
        this.touchUi = matchMedia('(pointer: coarse)').matches;
        this.touches = new Map();   // active fingers on the map
        this.orderMode = false;     // every tap is an order
        this.multiMode = false;     // like a held Shift key
        this.lastTouchT = -1e9;

        if (this.replayMode) {
            this.restore(data.snapshot);
            this.setupReplay(data.replay);
        } else if (data.snapshot) {
            this.restore(data.snapshot);
        } else {
            this.time = 0;
            this.speedIdx = 2;
            this.ships = [];
            this.shells = [];
            this.torps = [];
            this.log = [];
            this.lastKnown = { player: {}, enemy: {} };
            this.smoke = [];
            this.groups = {};
            this.uid = 0;
            const ranks = Object.fromEntries(data.ships.map(s => [s.id, s.rank || 0]));
            this.spawn(data.ships, 'player', data.tech, ranks);
            this.spawn(this.mission.enemies.map((e, i) => ({ ...e, id: i, hp: e.stats.hp })), 'enemy',
                this.mission.tech, Object.fromEntries(this.mission.enemies.map((e, i) => [i, e.rank || 0])));
            if (this.mission.merchants?.length) {
                this.spawn(this.mission.merchants.map((m, i) => ({ ...m, id: `m${i}`, hp: m.stats.hp })), 'player', {}, {});
            }
            this.arrangeConvoy();
            this.enemyBattleLine();
            this.spawnBatteries();
            this.setupNation(data.nation);
            this.setupAdmiral();
            this.addLog(tr('b.log.begin', { title: this.mission.title, region: this.mission.region_name || tr('b.unknown'), weather: this.weather.name }), 'warn');
        }
        this.fx = [];
        this.wind = { x: rand(-3, 3), y: rand(-3, 3) };   // drifts funnel smoke (m/s)
        const firstOwn = this.ships.find(s => s.side === 'player' && !s.sunk && !s.merchant);
        if (firstOwn) this.selected.add(firstOwn.uid);
        this.updateVisibility();

        this.buildDom();
        this.fitCamera();
        if (this.replayMode) this.applyReplay(0);
        if (!data.snapshot) {
            // Deployment phase: time stands still, orders are already possible
            this.setup = true;
            this.paused = true;
            this.showBriefing();
            this.updateTop();
        }
        this.last = performance.now();
        this.panelT = 0;
        this.snapT = data.snapshot ? SNAPSHOT_EVERY : 3;
        this.running = true;
        window.__battle = this;   // for tests and debugging in the browser console
        sound.startSea();
        requestAnimationFrame(t => this.frame(t));
    }

    // -----------------------------------------------------------------------
    // Deployment, snapshot
    // -----------------------------------------------------------------------

    spawn(list, side, tech, ranks) {
        const sorted = [...list].sort((a, b) => b.stats.displacement - a.stats.displacement);
        const n = sorted.length;
        // Starting distance 36 km (approach phase); shorter with fog of war in poor visibility (fog: about 22 km)
        const half = this.startHalf();
        sorted.forEach((src, i) => {
            const s = src.stats;
            const offset = (i - (n - 1) / 2) * 1400;
            const rank = ranks[src.id] || 0;
            this.ships.push({
                uid: ++this.uid,
                id: src.id,
                side,
                name: src.name,
                stats: s,
                L: s.length,
                B: s.beam,
                rank,
                mods: makeMods(tech, rank),
                x: MAP_W / 2 + (side === 'player' ? -half : half) + rand(-300, 300),
                y: MAP_H / 2 + offset + rand(-200, 200),
                heading: side === 'player' ? 0 : Math.PI,
                desired: side === 'player' ? 0 : Math.PI,
                v: s.speed * KN * 0.6,
                order: 1,
                hp: Math.min(src.hp ?? s.hp, s.hp),
                maxHp: s.hp,
                auto: true,
                follow: null,
                waypoint: null,
                target: null,
                manualTarget: false,
                aimTarget: null,
                aim: 0.35,
                engine: 1,
                fire: 0,
                firedT: 0,
                sunk: false,
                sunkAt: 0,
                turrets: s.turrets.map(t => ({
                    pos: t.pos, arc: t.arc, disabled: false,
                    angle: t.arc === 'aft' ? Math.PI : 0,
                    reload: rand(0, s.main.reload), canFire: false,
                })),
                secReload: s.sec ? rand(0, s.sec.reload) : 0,
                torpReload: rand(10, 30),
                thinkT: rand(0, 1),
                wake: [],
                hits: 0,
                dealt: 0,
                kills: 0,
                seen: false,
                aiSide: Math.random() < 0.5 ? 1 : -1,
                ...SHIP_DEFAULTS,
                merchant: !!s.merchant,
            });
        });
    }

    // Landing operation: transports start next to the own force, offset towards the coast, and each heads
    // for a landing site in the landing zone (between the enemy coastal batteries)
    landingRoute() {
        const toCoast = this.coast === 'north' ? -1 : 1;
        const zx = MAP_W * LAND_ZONE_X;
        const zone = { x: zx, y: this.coastY(zx) - toCoast * 1500 };
        // Transports wait with the own force, "beyond the horizon" for the enemy (invisible, see updateVisibility)
        const start = { x: Math.max(3000, MAP_W / 2 - this.startHalf() + 2000), y: MAP_H / 2 + toCoast * 7500 };
        return { start, zone };
    }

    arrangeLanding() {
        const { start, zone } = this.landingRoute();
        const toCoast = this.coast === 'north' ? -1 : 1;
        const list = this.ships.filter(s => s.merchant && s.side === 'player');
        const heading = Math.atan2(zone.y - start.y, zone.x - start.x);
        this.landZone = { x: zone.x, y: zone.y, r: 900 + list.length * 600 };
        this.landingHold = true;   // secure the sea first (as at Albion 1917), then land
        list.forEach((s, i) => {
            const sx = zone.x + (i - (list.length - 1) / 2) * 1200;
            Object.assign(s, {
                x: start.x - i * 900 * Math.cos(heading), y: start.y - i * 900 * Math.sin(heading) + (i % 2) * 500 * toCoast,
                heading, desired: heading, v: s.stats.speed * KN, auto: false,
                landSpot: { x: sx, y: this.coastY(sx) - toCoast * 1500 }, landT: null, landed: false, waiting: true,
            });
        });
    }

    // Convoy missions: freighters in line ahead, escort between the convoy and the enemy
    arrangeConvoy() {
        const type = this.mission.convoy;
        if (!type) return;
        if (type === 'landing') { if (this.coast) this.arrangeLanding(); return; }
        const side = type === 'escort' ? 'player' : 'enemy';
        const cx = type === 'escort' ? MAP_W * 0.3 : MAP_W * 0.62;
        const dir = type === 'escort' ? -1 : 1;             // -1: to the north, +1: to the south
        // 16 km route across the middle of the map: at 12–14 kn about 35–45 minutes of battle time
        const startY = MAP_H / 2 - dir * 8000;
        const exitY = MAP_H / 2 + dir * 8000;
        const heading = dir < 0 ? -Math.PI / 2 : Math.PI / 2;
        this.convoyExit = { x: cx, y: exitY, side };
        this.ships.filter(s => s.merchant).forEach((s, i) => {
            Object.assign(s, {
                x: cx + (i % 2) * 700, y: startY - dir * i * 900, heading, desired: heading,
                v: s.stats.speed * KN, auto: false, exit: { x: cx, y: exitY },
            });
        });
        this.ships.filter(s => s.side === side && !s.merchant).forEach((s, i) => {
            Object.assign(s, {
                x: cx + (type === 'escort' ? 3000 : -3000) + (i % 2) * 800,
                y: startY - dir * (i * 1300 + 500), heading, desired: heading,
            });
        });
    }

    gone(s) { return s.sunk || s.escaped || s.landed; }

    // The enemy approaches with battleships and cruisers in line ahead; destroyers stay free
    enemyBattleLine() {
        const line = this.ships.filter(s => s.side === 'enemy' && !s.merchant && s.stats.hull !== 'dd')
            .sort((a, b) => b.stats.displacement - a.stats.displacement);
        if (line.length < 2) return;
        line[0].follow = null;
        for (let i = 1; i < line.length; i++) {
            Object.assign(line[i], { follow: line[i - 1].uid, slot: null, auto: false });
        }
        this.snapFormation(true);
    }

    // -----------------------------------------------------------------------
    // Admiral: flagship, hit and reload bonus
    // -----------------------------------------------------------------------

    setupAdmiral() {
        const own = this.ships.filter(s => s.side === 'player' && !s.merchant);
        if (!this.admiral || !own.length) return;
        // the admiral commands from the largest ship
        own.reduce((a, b) => (b.stats.displacement > a.stats.displacement ? b : a)).flag = true;
        // Fire control and battle drill: per rank +4 % accuracy and −3 % reload time
        const lvl = Math.max(0, this.admLevel);
        own.forEach(s => { s.mods.acc *= 1 + 0.04 * lvl; s.mods.reload *= 1 - 0.03 * lvl; });
    }

    // Nation: strengths and weaknesses (armour, magazines, hits, reloading, torpedoes, optics), also for the enemy
    setupNation(n) {
        if (!n) return;
        for (const s of this.ships) {
            if (s.merchant || s.fixed) continue;
            const t = s.side === 'player' ? n : n.enemy;
            if (!t) continue;
            for (const k of ['armor', 'acc', 'reload', 'torp', 'optics']) s.mods[k] *= t[k] || 1;
            s.magazine = t.magazine || 1;
        }
    }

    admiralText() {
        if (!this.admiral) return `⚑ ${tr('b.noadmiral')}`;
        const a = this.admiral;
        return `⚑ ${tr('adm.lead')}: <b>${esc(a.rank)} ${esc(a.name)}</b>${a.skills?.length ? ` – ${a.skills.map(esc).join(', ')}` : ''}`;
    }

    // -----------------------------------------------------------------------
    // Replay: recording (one frame every REC_DT s) and playback
    // -----------------------------------------------------------------------

    startRecording() {
        const start = JSON.parse(JSON.stringify({ ...this.serialize(), rec: undefined, log: [] }));
        this.rec = { v: 1, dt: REC_DT, start, frames: [], nextT: this.time };
        this.recordFrame();
    }

    // Frame: per ship [x, y, course·100, structure, flags]; flags: 1 sunk, 2 escaped, 4 firing, 8 fire, 16 searchlight
    recordFrame() {
        const r = this.rec;
        if (!r || r.frames.length >= REC_MAX) return;
        const f = {
            t: Math.round(this.time * 10) / 10,
            s: this.ships.map(s => [Math.round(s.x), Math.round(s.y), Math.round(s.heading * 100), Math.round(s.hp),
                (s.sunk ? 1 : 0) | (s.escaped ? 2 : 0) | (s.firedT > 20 - REC_DT ? 4 : 0) | (s.fire > 0 ? 8 : 0) | (s.light ? 16 : 0)]),
        };
        if (this.smoke.length) f.sm = this.smoke.map(c => [Math.round(c.x), Math.round(c.y), Math.round(c.t), c.life]);
        if (this.flares.length) f.fl = this.flares.map(c => [Math.round(c.x), Math.round(c.y), Math.round(c.t), c.life]);
        r.frames.push(f);
        r.nextT = this.time + r.dt;
    }

    // Replay header bar: play/pause, speed, time slider, close
    buildReplayBar() {
        const r = this.root;
        r.classList.add('replay');
        const top = r.querySelector('.b-top');
        top.innerHTML = `
            <span class="title">▶ ${tr('ge.replay')}: ${esc(this.mission.title)}</span>
            <span class="clock r-clock"></span>
            <div class="b-speed">
                <button data-r="restart" title="${tr('b.r.restart')}">⏮</button>
                <button data-r="play" title="${tr('b.r.play')}">⏸</button>
                ${REPLAY_SPEEDS.map((s, i) => `<button data-r="speed" data-i="${i}">${s}×</button>`).join('')}
            </div>
            <input class="r-slider" type="range" min="0" max="${this.rend}" step="1" value="0" title="${tr('b.r.slider')}">
            <span class="spacer"></span>
            <button data-r="close" class="primary">${tr('common.close')}</button>`;
        top.addEventListener('click', e => {
            const b = e.target.closest('[data-r]');
            if (!b) return;
            if (b.dataset.r === 'play') { if (this.rtime >= this.rend) this.rtime = 0; this.rplaying = !this.rplaying; }
            if (b.dataset.r === 'restart') { this.rtime = 0; this.rplaying = true; }
            if (b.dataset.r === 'speed') this.rspeed = Number(b.dataset.i);
            if (b.dataset.r === 'close') { this.destroy(); this.onExit(null); return; }
            this.updateTop();
        });
        top.querySelector('.r-slider').addEventListener('input', e => { this.rtime = Number(e.target.value); });
        r.querySelector('.b-help').hidden = true;
    }

    updateReplayTop() {
        const r = this.root;
        r.querySelector('[data-r="play"]').textContent = this.rplaying ? '⏸' : '▶';
        r.querySelectorAll('[data-r="speed"]').forEach(b => b.classList.toggle('active', Number(b.dataset.i) === this.rspeed));
    }

    // Finish the recording: last frame and battle log (oldest message first)
    finishRecording() {
        if (!this.rec) return null;
        this.rec.nextT = 0;
        this.recordFrame();
        const { nextT, ...rec } = this.rec;
        return { ...rec, log: [...this.log].reverse().slice(-400).map(l => ({ t: Math.round(l.t), text: l.text, cls: l.cls || '' })) };
    }

    setupReplay(replay) {
        this.replay = replay;
        this.rtime = 0;
        this.rspeed = 1;          // index into REPLAY_SPEEDS
        this.rplaying = true;
        this.rend = replay.frames.length ? replay.frames[replay.frames.length - 1].t : 0;
        this.replayLog = [...(replay.log || [])].sort((a, b) => b.t - a.t);   // newest first, as in battle
        this.fog = false;          // everything is visible in the replay
        this.log = [];
        this.paused = true;
        this.selected.clear();
    }

    // State at replay time t: let positions glide between two frames
    applyReplay(t) {
        const fr = this.replay.frames;
        if (!fr.length) return;
        let i = 0;
        while (i + 1 < fr.length && fr[i + 1].t <= t) i++;
        const a = fr[i], b = fr[Math.min(i + 1, fr.length - 1)];
        const k = b.t > a.t ? clamp((t - a.t) / (b.t - a.t), 0, 1) : 0;
        this.ships.forEach((s, n) => {
            const p = a.s[n], q = b.s[n] || p;
            if (!p) return;
            const wasSunk = s.sunk;
            const ha = p[2] / 100, hb = q[2] / 100;
            Object.assign(s, {
                x: p[0] + (q[0] - p[0]) * k, y: p[1] + (q[1] - p[1]) * k,
                heading: ha + angDiff(hb, ha) * k, hp: p[3] + (q[3] - p[3]) * k,
                sunk: !!(p[4] & 1), escaped: !!(p[4] & 2), fire: p[4] & 8 ? 1 : 0, light: !!(p[4] & 16),
                firedT: p[4] & 4 ? 20 : 0, v: Math.hypot(q[0] - p[0], q[1] - p[1]) / Math.max(0.1, b.t - a.t),
            });
            if (s.sunk && !wasSunk) {
                s.sunkAt = a.t;
                this.fx.push({ type: 'boom', x: s.x, y: s.y, t: 0, life: 3, size: s.L * 2 });
            }
            if (!s.sunk && p[4] & 4 && Math.random() < 0.08) this.fx.push({ type: 'flash', x: s.x, y: s.y, t: 0, life: 0.6, size: s.stats.main?.cal || 150 });
            // Wake from the played positions
            if (!s.sunk && (!s.wake.length || this.time - s.wake[s.wake.length - 1].t > 3)) {
                s.wake.push({ x: s.x - Math.cos(s.heading) * s.L / 2, y: s.y - Math.sin(s.heading) * s.L / 2, t });
                if (s.wake.length > 40) s.wake.shift();
            }
        });
        this.smoke = (a.sm || []).map(([x, y, tt, life]) => ({ x, y, t: tt + (t - a.t), life }));
        this.flares = (a.fl || []).map(([x, y, tt, life]) => ({ x, y, t: tt + (t - a.t), life, side: 'player' }));
        // Jump back in time: reset wakes and effects
        if (t < this.time - 1) { this.ships.forEach(s => { s.wake = []; }); this.fx = []; }
        this.time = t;
        const n = this.replayLog.filter(l => l.t <= t).length;
        if (n !== this.log.length) { this.log = this.replayLog.filter(l => l.t <= t); this.logDirty = true; }
        this.updateVisibility();
    }

    replayStep(real) {
        if (this.rplaying) {
            const t = Math.min(this.rend, this.rtime + real * REPLAY_SPEEDS[this.rspeed]);
            if (t >= this.rend) this.rplaying = false;
            this.rtime = t;
        }
        for (const f of this.fx) f.t += real * REPLAY_SPEEDS[this.rspeed];
        this.fx = this.fx.filter(f => f.t < f.life);
        this.applyReplay(this.rtime);
        const slider = this.root.querySelector('.r-slider');
        if (slider && document.activeElement !== slider) slider.value = this.rtime;
        const clock = this.root.querySelector('.r-clock');
        if (clock) clock.textContent = `${fmtT(this.rtime)} / ${fmtT(this.rend)}`;
    }

    // half the starting distance of the fleets: 36 km; shorter with fog of war (fog about 22 km), at night 12–20 km
    startHalf() {
        if (this.night) return 6000 + 4000 * this.weather.factor;
        return this.fog ? 7000 + 11000 * this.weather.factor : 18000;
    }

    // -----------------------------------------------------------------------
    // Night: searchlights, star shells, visibility
    // -----------------------------------------------------------------------

    // Is the ship illuminated (enemy searchlight or star shell)? Always in daytime.
    isLit(s) {
        if (!this.night) return true;
        if (s.lit > this.time) return true;
        return this.flares.some(f => f.t > 3 && Math.hypot(f.x - s.x, f.y - s.y) < FLARE_RADIUS);
    }

    canFlare(s) { return this.night && !s.merchant && s.stats.hull !== 'dd'; }

    nightStep(dt) {
        for (const f of this.flares) f.t += dt;
        this.flares = this.flares.filter(f => f.t < f.life);
        for (const s of this.ships) {
            if (s.flareCd > 0) s.flareCd -= dt;
            if (!s.light || this.gone(s)) continue;
            const t = s.target ? this.byUid(s.target) : null;
            if (t && Math.hypot(t.x - s.x, t.y - s.y) <= LIGHT_RANGE) t.lit = this.time + 0.5;
        }
    }

    // Star shell onto a point (at most FLARE_RANGE away)
    fireFlare(s, x, y) {
        if (!this.canFlare(s) || s.flareCd > 0 || this.gone(s)) return false;
        const d = Math.hypot(x - s.x, y - s.y), k = d > FLARE_RANGE ? FLARE_RANGE / d : 1;
        this.flares.push({ x: s.x + (x - s.x) * k, y: s.y + (y - s.y) * k, t: 0, life: FLARE_LIFE, side: s.side });
        s.flareCd = FLARE_COOLDOWN;
        s.firedT = 20;   // firing gives away the position
        this.fx.push({ type: 'flash', x: s.x, y: s.y, t: 0, life: 0.6, size: 120 });
        sound.gun(120, this.att(s.x, s.y));
        if (s.side === 'player') this.addLog(tr('b.log.flare', { name: s.name }), '');
        else {
            // enemy star shell: report it when it is above own ships or the shooter can be seen
            const f = this.flares[this.flares.length - 1];
            const over = this.alive('player').find(o => Math.hypot(o.x - f.x, o.y - f.y) < FLARE_RADIUS);
            if (over || this.canSee('player', s)) this.addLog(`✨ ${over ? tr('b.log.enemyflare.over', { name: over.name }) : tr('b.log.enemyflare')}`, 'warn');
        }
        return true;
    }

    // Aim point for a star shell: target, otherwise last known enemy position, otherwise ahead
    flarePoint(s) {
        const t = s.target ? this.byUid(s.target) : null;
        if (t) {
            const k = this.lastKnown[s.side][t.uid];
            if (this.canSee(s.side, t)) return { x: t.x, y: t.y };
            if (k) return k;
        }
        const known = Object.values(this.lastKnown[s.side]).filter(k => Math.hypot(k.x - s.x, k.y - s.y) < FLARE_RANGE * 1.3)
            .sort((a, b) => b.t - a.t)[0];
        return known || { x: s.x + Math.cos(s.heading) * 8000, y: s.y + Math.sin(s.heading) * 8000 };
    }

    // AI at night (enemy and own auto control): large ships and coastal batteries light up their target up to 6 km,
    // visible targets farther away are lit with star shells; without sight they search with star shells
    aiNight(s, target) {
        if (s.merchant || s.stats.hull === 'dd') { s.light = false; return; }   // destroyers stay dark
        const visible = target && this.canSee(s.side, target);
        const dist = visible ? Math.hypot(target.x - s.x, target.y - s.y) : Infinity;
        const wasOn = s.light;
        s.light = dist <= LIGHT_RANGE;
        if (s.light && !wasOn && s.side === 'enemy' && this.canSee('player', s)) this.addLog(`🔦 ${tr('b.log.enemylight', { name: s.name })}`, 'warn');
        // target visible, but unlit and beyond searchlight range: light it up with star shells
        if (visible && s.flareCd <= 0 && dist > LIGHT_RANGE && dist <= FLARE_RANGE && !this.isLit(target)) {
            this.fireFlare(s, target.x, target.y);
            return;
        }
        if (!visible && s.flareCd <= 0) {
            const known = Object.values(this.lastKnown[s.side]).filter(k => this.time - k.t < 90 && Math.hypot(k.x - s.x, k.y - s.y) < FLARE_RANGE)
                .sort((a, b) => b.t - a.t)[0];
            if (known) this.fireFlare(s, known.x, known.y);
        }
    }

    nightText() {
        return `🌙 ${tr('b.night.help')}`;
    }

    // -----------------------------------------------------------------------
    // Terrain: coast, minefields, coastal batteries (from mission.terrain, fixed randomness)
    // -----------------------------------------------------------------------

    buildTerrain() {
        const ter = this.mission.terrain || {};
        const rnd = seeded(ter.seed || 1);
        this.coast = ter.coast || null;   // 'north' | 'south' | null
        this.coastPhase = [rnd() * 10, rnd() * 10];
        this.mines = [];
        // Minefields between the fleets; not on the starting positions and not on a convoy's route
        const half = this.startHalf();
        const starts = [MAP_W / 2 - half, MAP_W / 2 + half];
        const convoyX = this.mission.convoy === 'escort' ? MAP_W * 0.3 : this.mission.convoy === 'raid' ? MAP_W * 0.62 : null;
        const route = this.mission.convoy === 'landing' && this.coast ? this.landingRoute() : null;
        for (let i = 0, tries = 0; i < (ter.mines || 0) && tries < 200; tries++) {
            const r = 1500 + rnd() * 1300;
            const x = MAP_W * (0.3 + rnd() * 0.42);
            const y = 5500 + r + rnd() * (MAP_H - 11000 - 2 * r);
            if (starts.some(sx => Math.abs(sx - x) < r + 3000)) continue;
            if (convoyX !== null && Math.abs(convoyX - x) < r + 2500) continue;
            if (route && segDist(x, y, route.start, route.zone) < r + 3000) continue;
            if (this.onLand(x, y, r + 1500)) continue;
            if (this.mines.some(m => Math.hypot(m.x - x, m.y - y) < m.r + r + 1500)) continue;
            this.mines.push({ x, y, r });
            i++;
        }
    }

    // y of the coastline at position x (land lies north or south of it)
    coastY(x) {
        const [a, b] = this.coastPhase;
        const d = COAST_DEPTH + 450 * Math.sin(x / 5200 + a) + 250 * Math.sin(x / 1700 + b);
        return this.coast === 'north' ? d : MAP_H - d;
    }

    // Is the point on land (measured with distance `margin` to the coast)?
    onLand(x, y, margin = 0) {
        if (!this.coast) return false;
        const c = this.coastY(x);
        return this.coast === 'north' ? y < c + margin : y > c - margin;
    }

    // Distance to the coast (positive at sea)
    coastDist(x, y) {
        if (!this.coast) return Infinity;
        const c = this.coastY(x);
        return this.coast === 'north' ? y - c : c - y;
    }

    spawnBatteries() {
        const list = this.mission.terrain?.batteries || [];
        if (!list.length || !this.coast) return;
        const src = list.map((b, i) => ({ ...b, id: `k${i}`, hp: b.stats.hp }));
        const before = this.ships.length;
        this.spawn(src, 'enemy', this.mission.tech, Object.fromEntries(src.map(b => [b.id, b.rank || 0])));
        const toSea = this.coast === 'north' ? Math.PI / 2 : -Math.PI / 2;
        this.ships.slice(before).forEach((s, i) => {
            // spread over the enemy side, just behind the coastline (the minimap is at the top right)
            const x = MAP_W * (0.48 + 0.27 * (i + 0.5) / list.length);
            const y = this.coastY(x) + (this.coast === 'north' ? -150 : 150);
            Object.assign(s, { x, y, heading: toSea, desired: toSea, v: 0, order: 0, auto: false, fixed: true });
            s.turrets.forEach(t => { t.angle = 0; });
        });
    }

    mineAt(x, y) { return this.mines.find(m => Math.hypot(m.x - x, m.y - y) < m.r); }

    // Lay the course around minefields (unless the target itself lies in the field – then it was an own order).
    // Waypoints of the T manoeuvre do not count as an order into the field; a ship that gets in anyway (e.g. pushed
    // between coast and field) leaves by the shortest way; fast ships look further ahead.
    avoidMines(s) {
        if (!this.mines.length) return;
        const look = 2000 + s.v * 90;
        for (const m of this.mines) {
            const dx = m.x - s.x, dy = m.y - s.y, d = Math.hypot(dx, dy);
            if (s.waypoint && !s.tCross && Math.hypot(s.waypoint.x - m.x, s.waypoint.y - m.y) < m.r) continue;
            if (d < m.r) {
                // got in: get out with the smallest turn – outwards, at most 45° oblique (otherwise it circles in the field)
                const out = Math.atan2(-dy, -dx);
                const opts = [out, out + Math.PI / 4, out - Math.PI / 4];
                s.desired = opts.reduce((a, b) => Math.abs(angDiff(b, s.heading)) < Math.abs(angDiff(a, s.heading)) ? b : a);
                return;
            }
            if (d > m.r + look) continue;
            const R = m.r + 900;
            const ux = Math.cos(s.desired), uy = Math.sin(s.desired);
            if (dx * ux + dy * uy < 0 || Math.abs(dx * uy - dy * ux) >= R) continue;   // course does not cross the field
            const toC = Math.atan2(dy, dx), off = Math.asin(Math.min(1, R / d));
            const a = toC + off, b = toC - off;
            s.desired = Math.abs(angDiff(a, s.desired)) < Math.abs(angDiff(b, s.desired)) ? a : b;
        }
    }

    // Steaming through a minefield: a small risk per metre travelled
    mineStrike(s, dist) {
        if (!this.mines.length || s.sunk || !this.mineAt(s.x, s.y)) return;
        if (Math.random() >= dist * MINE_PER_M) return;
        const dmg = MINE_DAMAGE * rand(0.8, 1.2) * (1 - Math.min(s.stats.belt * s.mods.armor, 400) / 400 * 0.35);
        s.leaks += 2;
        s.engine = Math.max(0.4, s.engine * 0.9);
        this.fx.push({ type: 'boom', x: s.x, y: s.y, t: 0, life: 2.5, size: 250 });
        sound.explosion(0.6, this.att(s.x, s.y));
        this.addLog(`💥 ${tr('b.log.mine', { name: s.name, dmg: fmt(dmg) })}`, s.side === 'player' ? 'bad' : 'good');
        this.damage(s, dmg, null);
    }

    serialize() {
        return {
            v: 1, time: this.time, uid: this.uid, speedIdx: this.speedIdx, fog: this.fog,
            ships: this.ships.map(s => ({ ...s, wake: [] })),
            shells: this.shells, torps: this.torps, log: this.log.slice(0, 200), lastKnown: this.lastKnown,
            smoke: this.smoke, groups: this.groups, withdraw: !!this.withdraw, withdrawAt: this.withdrawAt ?? null, flares: this.flares, foeStart: this.foeStart ?? null,
            ownStart: this.ownStart ?? null, lastContact: this.lastContact, limitWarned: !!this.limitWarned, landingHold: !!this.landingHold,
            rec: this.rec || null,
        };
    }

    restore(snap) {
        Object.assign(this, {
            time: snap.time, uid: snap.uid, speedIdx: snap.speedIdx ?? 2, ships: snap.ships,
            shells: snap.shells || [], torps: snap.torps || [], log: snap.log || [],
            lastKnown: snap.lastKnown || { player: {}, enemy: {} },
            smoke: snap.smoke || [],
            groups: snap.groups || {},
            withdraw: !!snap.withdraw,
            withdrawAt: snap.withdrawAt ?? (snap.withdraw ? snap.time : null),
            flares: snap.flares || [],
        });
        // older snapshots: starting strength = full tonnage of all enemy warships
        this.foeStart = snap.foeStart ?? this.ships.filter(s => s.side === 'enemy' && !s.merchant && !s.fixed)
            .reduce((a, s) => a + s.stats.displacement, 0);
        this.ownStart = snap.ownStart ?? this.ships.filter(s => s.side === 'player' && !s.merchant)
            .reduce((a, s) => a + s.stats.displacement, 0);
        this.lastContact = snap.lastContact || {};
        this.limitWarned = !!snap.limitWarned;
        this.landingHold = !!snap.landingHold;
        if (this.mission.convoy === 'landing' && this.coast) this.landZone = (() => { const r = this.landingRoute(); return { ...r.zone, r: 900 + this.ships.filter(s => s.landSpot).length * 600 }; })();
        this.rec = snap.rec || null;   // continue a running recording (older snapshots: none)
        this.ships.forEach(s => { for (const [k, v] of Object.entries(SHIP_DEFAULTS)) if (s[k] === undefined) s[k] = v; });
        this.addLog(tr('b.log.resumed'), 'warn');
    }

    saveSnapshot() {
        if (this.ended) return;
        api('battle/snapshot', { battle_id: this.id, snapshot: this.serialize() }).catch(() => {});
    }

    // -----------------------------------------------------------------------
    // DOM & input
    // -----------------------------------------------------------------------

    buildDom() {
        const r = this.root;
        r.hidden = false;
        r.innerHTML = `
            <div class="b-top">
                <span class="title">${esc(this.mission.title)}</span>
                ${this.admiral ? `<span class="b-admiral" title="${esc(this.admiral.rank)} ${esc(this.admiral.name)}: ${esc((this.admiral.skills || []).join(', ') || tr('b.adm.noskills'))}">⚑ ${esc(this.admiral.short)} ${esc(this.admiral.name.split(' ').pop())}</span>` : ''}
                <span class="clock"></span>
                <span class="weather" title="${tr(this.fog ? 'b.weather.fog.tip' : 'b.weather.tip')}">${this.night ? `🌙 ${tr('b.night')} · ` : ''}☁ ${esc(this.weather.name)}${this.fog && !this.night ? ` · ${tr('b.limited')}` : ''}</span>
                <div class="b-speed">
                    <button data-b="pause" title="${tr('b.pause.tip')}">⏸</button>
                    ${SPEEDS.map((s, i) => `<button data-b="speed" data-i="${i}">${s}×</button>`).join('')}
                </div>
                <span class="b-pick">
                    <button data-b="all" title="${tr('b.pick.all.tip')}">${tr('b.pick.all')}</button>
                    <button data-b="type" data-t="capital" title="${tr('b.pick.capital.tip')}">${tr('b.pick.capital')}</button>
                    <button data-b="type" data-t="cruiser" title="${tr('b.pick.cruiser.tip')}">${tr('b.pick.cruiser')}</button>
                    <button data-b="type" data-t="dd" title="${tr('b.pick.dd.tip')}">${tr('hull.dd')}</button>
                </span>
                <span class="spacer"></span>
                <span class="b-sound">
                    <button data-b="mute" title="${tr('b.mute.tip')}"></button>
                    <input type="range" min="0" max="1" step="0.05" value="${sound.volume}" title="${tr('b.volume')}">
                </span>
                <button data-b="retreat" class="danger">${tr('outcome.retreat')}</button>
            </div>
            <div class="b-canvas-wrap">
                <canvas></canvas>
                <div class="b-follow" hidden></div>
                <div class="b-help">
                    <span class="mouse-help">${tr('b.help.mouse', { night: this.night ? tr('b.help.mouse.night') : '' })}</span>
                    <span class="touch-help">${tr('b.help.touch')}</span>
                </div>
                <div class="b-touch">
                    <button data-t="pause" title="${tr('b.t.pause')}">⏸</button>
                    <button data-t="order" title="${tr('b.t.order.tip')}">🎯 ${tr('b.t.order')}</button>
                    <button data-t="multi" title="${tr('b.t.multi.tip')}">⬚ ${tr('b.t.multi')}</button>
                    <button data-t="follow" title="${tr('b.t.follow')}">🎥</button>
                    <button data-t="zoomout" title="${tr('b.t.zoomout')}">−</button>
                    <button data-t="zoomin" title="${tr('b.t.zoomin')}">+</button>
                    <button data-t="help" title="${tr('b.t.help')}">?</button>
                </div>
            </div>
            <div class="b-side">
                <section class="b-groups"></section>
                <section class="b-sel"></section>
                <section class="b-fleet"></section>
                <section class="b-log"><h3>${tr('b.log')}</h3><ul></ul></section>
            </div>`;
        this.canvas = r.querySelector('canvas');
        this.wrap = r.querySelector('.b-canvas-wrap');
        this.logDirty = true;
        r.classList.toggle('touch-ui', this.touchUi);

        r.querySelector('.b-top').addEventListener('click', e => {
            const b = e.target.closest('[data-b]');
            if (!b) return;
            sound.ensure();
            if (b.dataset.b === 'pause' && !this.setup) this.paused = !this.paused;
            if (b.dataset.b === 'speed') { this.speedIdx = Number(b.dataset.i); this.paused = false; if (this.setup) this.startFight(); }
            if (b.dataset.b === 'all') this.selectAll();
            if (b.dataset.b === 'type') this.selectType(b.dataset.t, e.shiftKey || this.multiMode);
            if (b.dataset.b === 'mute') sound.toggleMute();
            if (b.dataset.b === 'retreat' && !this.ended && confirm(tr('b.retreat.confirm'))) {
                this.finish('retreat');
            }
            this.updateTop();
        });
        r.querySelector('.b-sound input').addEventListener('input', e => sound.setVolume(Number(e.target.value)));
        if (this.replayMode) this.buildReplayBar();
        // mousedown instead of click: the bar is rebuilt all the time, a click could get lost
        const side = r.querySelector('.b-side');
        side.addEventListener('mousedown', e => {
            // after a tap the browser still sends mouse events – do not handle them twice
            if (e.button === 0 && !this.recentTouch()) this.onSideClick(e.target, e.shiftKey, e.detail === 2);
        });
        // finger: handle only on release, so scrolling the bar triggers nothing
        side.addEventListener('pointerdown', e => {
            if (e.pointerType === 'mouse') return;
            this.useTouchUi();
            this.sideTap = { x: e.clientX, y: e.clientY, target: e.target };
        });
        side.addEventListener('pointercancel', () => { this.sideTap = null; });
        side.addEventListener('pointerup', e => {
            const t = this.sideTap;
            this.sideTap = null;
            if (!t || e.pointerType === 'mouse' || Math.hypot(e.clientX - t.x, e.clientY - t.y) > 10) return;
            this.lastTouchT = performance.now();
            const row = t.target.closest('[data-uid]');
            const now = performance.now();
            const dbl = !!row && this.lastRowTap?.uid === row.dataset.uid && now - this.lastRowTap.t < 400;
            this.lastRowTap = row ? { uid: row.dataset.uid, t: now } : null;
            this.onSideClick(t.target, this.multiMode, dbl);
        });

        r.querySelector('.b-touch').addEventListener('click', e => this.onTouchBar(e));

        const c = this.canvas;
        c.addEventListener('contextmenu', e => e.preventDefault());
        c.addEventListener('mousedown', e => { if (!this.recentTouch()) this.onMouseDown(e); });
        window.addEventListener('mousemove', this.onMove = e => { if (!this.recentTouch()) this.onMouseMove(e); });
        window.addEventListener('mouseup', this.onUp = e => { if (!this.recentTouch()) this.onMouseUp(e); });
        c.addEventListener('wheel', e => this.onWheel(e), { passive: false });
        // finger and pen (the mouse keeps using the mouse events above)
        c.addEventListener('pointerdown', e => this.onTouchDown(e));
        c.addEventListener('pointermove', e => this.onTouchMove(e));
        c.addEventListener('pointerup', e => this.onTouchUp(e, false));
        c.addEventListener('pointercancel', e => this.onTouchUp(e, true));
        c.addEventListener('dblclick', e => {
            if (this.recentTouch()) return;
            const p = this.mousePos(e);
            if (this.inMinimap(p)) return;
            const ship = this.shipAt(p.x, p.y);
            if (ship) this.followShip(ship);
        });
        window.addEventListener('keydown', this.onKey = e => this.onKeyDown(e));
        // save a snapshot when leaving the page (or switching to another tab)
        window.addEventListener('beforeunload', this.onUnload = () => this.saveSnapshot());
        document.addEventListener('visibilitychange', this.onHide = () => { if (document.hidden) this.saveSnapshot(); });
        this.updateTop();
    }

    // Briefing before the battle starts (does not fully cover the map, so orders can already be given)
    showBriefing() {
        const m = this.mission;
        const sideInfo = side => {
            const list = this.ships.filter(s => s.side === side && !s.merchant && !s.fixed);
            const t = list.reduce((a, s) => a + s.stats.displacement, 0);
            const kinds = {};
            list.forEach(s => { const k = tr(`hull.${s.stats.hull}`); kinds[k] = (kinds[k] || 0) + 1; });
            return { n: list.length, t, kinds: Object.entries(kinds).map(([k, n]) => `${n}× ${k}`).join(', ') };
        };
        const own = sideInfo('player'), foe = sideInfo('enemy');
        const merchants = this.ships.filter(s => s.merchant);
        const half = { n: Math.ceil(merchants.length / 2), of: merchants.length };
        const goal = m.convoy === 'landing' ? tr('b.goal.landing', { ...half, min: Math.round(LAND_TIME / 60) })
            : m.convoy === 'escort' ? tr('b.goal.escort', half)
            : m.convoy === 'raid' ? tr('b.goal.raid', half)
            : m.exercise ? tr('b.goal.exercise')
            : tr('b.goal.sink');
        const box = document.createElement('div');
        box.className = 'b-briefing';
        // Picture for the situation: night, convoy, landing, otherwise the battle lines; exercises without a picture
        const lage = m.exercise ? null : this.night ? 'nachtgefecht' : m.convoy === 'landing' ? 'landung'
            : m.convoy ? 'geleitzug' : 'crossing-the-t';
        box.innerHTML = `
            ${lage ? `<img class="b-brief-bild" src="bilder/ereignisse/${lage}.jpg" alt="">` : ''}
            <h2>${esc(m.title)}</h2>
            <p class="muted">${esc(m.region_name || '')} · ☁ ${esc(this.weather.name)}${this.fog ? ` · ${tr('b.limited')}` : ''}${(m.stufe || 1) > 1 ? ` · ${tr('stf.badge', { n: ['', 'I', 'II', 'III', 'IV', 'V'][m.stufe] })}` : ''}</p>
            <p><b>${tr('b.task')}</b> ${esc(goal)}</p>
            <table>
                <tr><td><b style="color:#8fd0ff">${tr('b.own')}</b></td><td class="num">${tr('b.ships', { n: own.n, t: fmt(own.t) })}</td></tr>
                <tr><td colspan="2"><small class="muted">${esc(own.kinds)}</small></td></tr>
                <tr><td><b style="color:#ff8a7a">${tr('b.foe')}</b></td><td class="num">${tr('b.ships', { n: foe.n, t: fmt(foe.t) })}</td></tr>
                <tr><td colspan="2"><small class="muted">${esc(foe.kinds)}</small></td></tr>
            </table>
            ${this.terrainText() ? `<p class="terrain-note">${this.terrainText()}</p>` : ''}
            <p class="muted"><small>${tr('b.brief.help', {
                course: tr(this.touchUi ? 'b.brief.course.touch' : 'b.brief.course.mouse'),
                target: tr(this.touchUi ? 'b.brief.target.touch' : 'b.brief.target.mouse'),
                km: fmt(this.startDistance() / 1000) })}</small></p>
            <div class="actions" style="justify-content:center">
                <button class="primary" data-start>⚓ ${tr('b.start')}${this.touchUi ? '' : ` (${tr('b.space')})`}</button>
                <button data-hide title="${tr('b.hide.tip')}">${tr('b.hide')}</button>
            </div>`;
        box.querySelector('[data-start]').addEventListener('click', () => this.startFight());
        box.querySelector('[data-hide]').addEventListener('click', () => {
            box.classList.toggle('mini');
            box.querySelector('[data-hide]').textContent = tr(box.classList.contains('mini') ? 'b.show' : 'b.hide');
        });
        this.wrap.appendChild(box);
        this.briefing = box;
    }

    // Note on coast, mines and batteries for the briefing
    terrainText() {
        const parts = [this.admiralText()];
        if (this.night) parts.push(this.nightText());
        if (this.coast) parts.push(`🏝 ${tr(this.coast === 'north' ? 'ge.coast.north' : 'ge.coast.south')} – ${tr('b.coast')}`);
        if (this.mines.length) parts.push(`✳ ${tr(this.mines.length > 1 ? 'ge.mines' : 'ge.mine', { n: this.mines.length })} ${tr('b.mines')}`);
        const forts = this.ships.filter(s => s.fixed);
        if (forts.length) parts.push(`🏰 ${tr(forts.length > 1 ? 'b.forts' : 'b.fort', { n: forts.length, cal: calName(forts[0].stats.main.cal), prize: `${fmt(2500)} ${cur()}` })}`);
        return parts.join('<br>');
    }

    startDistance() {
        const own = this.alive('player'), foe = this.alive('enemy').filter(s => !s.fixed);
        let best = Infinity;
        for (const a of own) for (const b of foe) best = Math.min(best, Math.hypot(a.x - b.x, a.y - b.y));
        return best === Infinity ? 0 : best;
    }

    startFight() {
        if (!this.setup) return;
        this.foeStart = this.strength('enemy');   // reference value for the enemy breaking off the battle
        this.ownStart = this.strength('player');  // and for the decision when the battle time runs out
        this.startRecording();                    // record the replay
        this.setup = false;
        this.paused = false;
        this.briefing?.remove();
        this.briefing = null;
        sound.ensure();
        this.addLog(tr('b.log.fire'), 'warn');
        this.updateTop();
        this.panelT = 0;
    }

    destroy() {
        this.running = false;
        sound.stopSea();
        window.removeEventListener('mousemove', this.onMove);
        window.removeEventListener('mouseup', this.onUp);
        window.removeEventListener('keydown', this.onKey);
        window.removeEventListener('beforeunload', this.onUnload);
        document.removeEventListener('visibilitychange', this.onHide);
        clearTimeout(this.pressTimer);
        this.root.classList.remove('touch-ui', 'help-open', 'replay');
        this.root.innerHTML = '';
        this.root.hidden = true;
    }

    fitScale() {
        const w = this.wrap.clientWidth || 800, h = this.wrap.clientHeight || 600;
        return Math.min(w / MAP_W, h / MAP_H) * 0.95;
    }

    fitCamera() {
        this.cam = { x: MAP_W / 2, y: MAP_H / 2, scale: this.fitScale() };
    }

    // Keep the camera within valid limits: no further out than the whole area, the map stays in view
    clampCamera() {
        this.cam.scale = clamp(this.cam.scale, this.fitScale(), 2);
        const halfW = this.canvas.clientWidth / 2 / this.cam.scale;
        const halfH = this.canvas.clientHeight / 2 / this.cam.scale;
        this.cam.x = halfW * 2 >= MAP_W ? MAP_W / 2 : clamp(this.cam.x, halfW, MAP_W - halfW);
        this.cam.y = halfH * 2 >= MAP_H ? MAP_H / 2 : clamp(this.cam.y, halfH, MAP_H - halfH);
    }

    toWorld(sx, sy) {
        const w = this.canvas.clientWidth, h = this.canvas.clientHeight;
        return { x: (sx - w / 2) / this.cam.scale + this.cam.x, y: (sy - h / 2) / this.cam.scale + this.cam.y };
    }

    toScreen(x, y) {
        const w = this.canvas.clientWidth, h = this.canvas.clientHeight;
        return { x: (x - this.cam.x) * this.cam.scale + w / 2, y: (y - this.cam.y) * this.cam.scale + h / 2 };
    }

    // Volume factor by distance to the screen centre
    att(x, y) {
        const d = Math.hypot(x - this.cam.x, y - this.cam.y);
        const ref = Math.max(8000, this.canvas.clientWidth / this.cam.scale * 0.5);
        return 1 / (1 + (d / ref) ** 2);
    }

    shown(s) {
        return s.side === 'player' || s.sunk || this.visible.player.has(s.uid);
    }

    shipAt(sx, sy) {
        let best = null, bestD = this.touchUi ? 30 : 18;  // pixel tolerance (fingers are less precise)
        for (const s of this.ships) {
            if (this.gone(s) || !this.shown(s)) continue;
            const p = this.toScreen(s.x, s.y);
            const d = Math.hypot(p.x - sx, p.y - sy) - (s.L / 2) * this.cam.scale;
            if (d < bestD) { bestD = d; best = s; }
        }
        return best;
    }

    mousePos(e) {
        const r = this.canvas.getBoundingClientRect();
        return { x: e.clientX - r.left, y: e.clientY - r.top };
    }

    // -----------------------------------------------------------------------
    // Minimap & camera
    // -----------------------------------------------------------------------

    minimapRect() {
        // on small screens at most 30 % of the map width and height
        const w = Math.round(Math.min(MINIMAP_W, this.canvas.clientWidth * 0.3, this.canvas.clientHeight * 0.3 * MAP_W / MAP_H));
        const h = w * MAP_H / MAP_W;
        return { x: this.canvas.clientWidth - w - 12, y: 12, w, h };
    }

    inMinimap(p) {
        const r = this.minimapRect();
        return p.x >= r.x && p.x <= r.x + r.w && p.y >= r.y && p.y <= r.y + r.h;
    }

    miniToWorld(p) {
        const r = this.minimapRect();
        return { x: clamp((p.x - r.x) / r.w, 0, 1) * MAP_W, y: clamp((p.y - r.y) / r.h, 0, 1) * MAP_H };
    }

    followShip(ship) {
        this.followUid = ship.uid;
        this.cam.scale = Math.max(this.cam.scale, this.fitScale() * 3);   // zoom in a little when following
        this.panelT = 0;
    }

    stopFollow() {
        this.followUid = null;
    }

    onMouseDown(e) {
        sound.ensure();
        const p = this.mousePos(e);
        if (e.button === 0 && this.inMinimap(p)) {
            this.stopFollow();
            this.miniDrag = true;
            const w = this.miniToWorld(p);
            this.cam.x = w.x; this.cam.y = w.y;
            this.clampCamera();
            return;
        }
        if (e.button === 2) return this.order(p);
        if (e.button === 0 && e.shiftKey) {
            // Shift + drag: selection box (a short Shift click adds a single ship)
            this.box = { sx: p.x, sy: p.y, ex: p.x, ey: p.y };
            return;
        }
        this.drag = { sx: p.x, sy: p.y, cx: this.cam.x, cy: this.cam.y, moved: false, shift: e.shiftKey };
    }

    onMouseMove(e) {
        if (this.box) {
            const p = this.mousePos(e);
            this.box.ex = p.x;
            this.box.ey = p.y;
            return;
        }
        if (this.miniDrag) {
            const w = this.miniToWorld(this.mousePos(e));
            this.cam.x = w.x; this.cam.y = w.y;
            this.clampCamera();
            return;
        }
        if (!this.drag) return;
        const p = this.mousePos(e);
        const dx = p.x - this.drag.sx, dy = p.y - this.drag.sy;
        if (Math.abs(dx) + Math.abs(dy) > 4) {
            if (!this.drag.moved) this.stopFollow();   // dragging the map stops following
            this.drag.moved = true;
        }
        if (this.drag.moved) {
            this.cam.x = this.drag.cx - dx / this.cam.scale;
            this.cam.y = this.drag.cy - dy / this.cam.scale;
            this.clampCamera();
        }
    }

    onMouseUp(e) {
        this.miniDrag = false;
        if (this.box) return this.finishBox();
        if (!this.drag) return;
        const d = this.drag;
        this.drag = null;
        if (d.moved || e.button !== 0) return;
        const ship = this.shipAt(d.sx, d.sy);
        if (!d.shift) this.selected.clear();
        if (ship) {
            if (d.shift && this.selected.has(ship.uid)) this.selected.delete(ship.uid);
            else this.selected.add(ship.uid);
        }
        this.panelT = 0;
    }

    // finish the selection box (Shift+drag or multi-select mode)
    finishBox() {
        const b = this.box;
        this.box = null;
        const x0 = Math.min(b.sx, b.ex), x1 = Math.max(b.sx, b.ex), y0 = Math.min(b.sy, b.ey), y1 = Math.max(b.sy, b.ey);
        if (x1 - x0 < 6 && y1 - y0 < 6) {
            // only clicked: add or remove a single ship
            const ship = this.shipAt(b.sx, b.sy);
            if (ship) {
                if (this.selected.has(ship.uid)) this.selected.delete(ship.uid); else this.selected.add(ship.uid);
            }
        } else {
            for (const s of this.ships) {
                if (s.side !== 'player' || s.merchant || this.gone(s)) continue;
                const p = this.toScreen(s.x, s.y);
                if (p.x >= x0 && p.x <= x1 && p.y >= y0 && p.y <= y1) this.selected.add(s.uid);
            }
        }
        this.panelT = 0;
    }

    onWheel(e) {
        e.preventDefault();
        this.zoomAt(this.mousePos(e), e.deltaY < 0 ? 1.2 : 1 / 1.2);
    }

    // Zoom while point p stays in its place on the screen
    zoomAt(p, f) {
        const before = this.toWorld(p.x, p.y);
        this.cam.scale = clamp(this.cam.scale * f, this.fitScale(), 2);
        const after = this.toWorld(p.x, p.y);
        this.cam.x += before.x - after.x;
        this.cam.y += before.y - after.y;
        this.clampCamera();
    }

    // -----------------------------------------------------------------------
    // Touch control
    // -----------------------------------------------------------------------

    recentTouch() {
        return performance.now() - this.lastTouchT < 800;
    }

    useTouchUi() {
        this.lastTouchT = performance.now();
        if (this.touchUi) return;
        this.touchUi = true;
        this.root.classList.add('touch-ui');
        this.panelT = 0;
    }

    onTouchBar(e) {
        const b = e.target.closest('[data-t]');
        if (!b) return;
        sound.ensure();
        const t = b.dataset.t;
        if (t === 'pause') { if (this.setup) this.startFight(); else this.paused = !this.paused; }
        if (t === 'order') { this.orderMode = !this.orderMode; if (this.orderMode) this.multiMode = false; }
        if (t === 'multi') { this.multiMode = !this.multiMode; if (this.multiMode) this.orderMode = false; }
        if (t === 'follow') {
            const sel = this.ships.find(s => this.selected.has(s.uid) && !s.sunk && this.shown(s));
            if (this.followUid || !sel) this.stopFollow(); else this.followShip(sel);
        }
        if (t === 'zoomin' || t === 'zoomout') {
            const c = { x: this.canvas.clientWidth / 2, y: this.canvas.clientHeight / 2 };
            this.zoomAt(c, t === 'zoomin' ? 1.4 : 1 / 1.4);
        }
        if (t === 'help') this.root.classList.toggle('help-open');
        this.updateTop();
    }

    // Distance and centre of two fingers (for zooming)
    pinchInfo() {
        const [a, b] = [...this.touches.values()];
        const m = { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
        return { m, d: Math.max(1, Math.hypot(a.x - b.x, a.y - b.y)) };
    }

    onTouchDown(e) {
        if (e.pointerType === 'mouse') return;
        e.preventDefault();
        this.useTouchUi();
        sound.ensure();
        this.canvas.setPointerCapture?.(e.pointerId);
        const p = this.mousePos(e);
        this.touches.set(e.pointerId, p);
        clearTimeout(this.pressTimer);
        if (this.touches.size >= 2) {
            // second finger: cancel tap/drag, zooming starts
            this.tap = null;
            this.box = null;
            this.miniDrag = false;
            if (this.touches.size === 2) {
                const { m, d } = this.pinchInfo();
                this.pinch = { d, scale: this.cam.scale, world: this.toWorld(m.x, m.y) };
            }
            return;
        }
        if (this.inMinimap(p)) {
            this.stopFollow();
            this.miniDrag = true;
            const w = this.miniToWorld(p);
            this.cam.x = w.x; this.cam.y = w.y;
            this.clampCamera();
            return;
        }
        this.tap = { sx: p.x, sy: p.y, cx: this.cam.x, cy: this.cam.y, moved: false };
        if (this.multiMode) this.box = { sx: p.x, sy: p.y, ex: p.x, ey: p.y };
        // long press: order (course into the water, target on an enemy)
        if (!this.orderMode) {
            this.pressTimer = setTimeout(() => {
                if (!this.tap || this.tap.moved || this.touches.size !== 1) return;
                this.tap = null;
                this.box = null;
                this.touchOrder(p);
                navigator.vibrate?.(25);
            }, 450);
        }
    }

    onTouchMove(e) {
        if (e.pointerType === 'mouse' || !this.touches.has(e.pointerId)) return;
        const p = this.mousePos(e);
        this.touches.set(e.pointerId, p);
        if (this.pinch && this.touches.size >= 2) {
            const { m, d } = this.pinchInfo();
            this.cam.scale = clamp(this.pinch.scale * d / this.pinch.d, this.fitScale(), 2);
            if (!this.followUid) {
                // the world point under the fingers stays under the fingers (zoom and pan at once)
                this.cam.x = this.pinch.world.x - (m.x - this.canvas.clientWidth / 2) / this.cam.scale;
                this.cam.y = this.pinch.world.y - (m.y - this.canvas.clientHeight / 2) / this.cam.scale;
            }
            this.clampCamera();
            return;
        }
        if (this.miniDrag) {
            const w = this.miniToWorld(p);
            this.cam.x = w.x; this.cam.y = w.y;
            this.clampCamera();
            return;
        }
        if (!this.tap) return;
        const dx = p.x - this.tap.sx, dy = p.y - this.tap.sy;
        if (!this.tap.moved && Math.hypot(dx, dy) > 10) {
            this.tap.moved = true;
            clearTimeout(this.pressTimer);
            if (!this.box) this.stopFollow();
        }
        if (!this.tap.moved) return;
        if (this.box) { this.box.ex = p.x; this.box.ey = p.y; return; }
        this.cam.x = this.tap.cx - dx / this.cam.scale;
        this.cam.y = this.tap.cy - dy / this.cam.scale;
        this.clampCamera();
    }

    onTouchUp(e, cancel) {
        if (e.pointerType === 'mouse' || !this.touches.has(e.pointerId)) return;
        this.lastTouchT = performance.now();
        this.touches.delete(e.pointerId);
        clearTimeout(this.pressTimer);
        this.miniDrag = false;
        if (this.pinch) {
            if (this.touches.size < 2) this.pinch = null;
            if (this.touches.size === 1) {
                // simply keep panning with the remaining finger
                const rest = [...this.touches.values()][0];
                this.tap = { sx: rest.x, sy: rest.y, cx: this.cam.x, cy: this.cam.y, moved: true };
            }
            return;
        }
        const t = this.tap;
        this.tap = null;
        if (this.box) {
            if (cancel) this.box = null; else this.finishBox();
            return;
        }
        if (!t || t.moved || cancel) return;
        const p = { x: t.sx, y: t.sy };
        if (this.orderMode) return this.touchOrder(p);
        const ship = this.shipAt(p.x, p.y);
        const now = performance.now();
        if (ship && this.lastTap?.uid === ship.uid && now - this.lastTap.t < 400) {
            this.followShip(ship);   // double tap
            this.lastTap = null;
        } else {
            this.lastTap = ship ? { uid: ship.uid, t: now } : null;
        }
        this.selected.clear();
        if (ship) this.selected.add(ship.uid);
        this.panelT = 0;
    }

    touchOrder(p) {
        if (!this.ownSelected().length) {
            toast(tr('b.tap.first'));
            return;
        }
        this.order(p);
    }

    onKeyDown(e) {
        if (e.target.tagName === 'INPUT') return;
        if (this.replayMode) {
            if (e.code === 'Space') { e.preventDefault(); if (this.rtime >= this.rend) this.rtime = 0; this.rplaying = !this.rplaying; this.updateTop(); }
            return;   // no keyboard orders in the replay
        }
        if (e.code === 'Space') { e.preventDefault(); if (this.setup) this.startFight(); else this.paused = !this.paused; }
        else if (e.key === 'a' || e.key === 'A') this.selectAll();
        else if (e.key === 'm' || e.key === 'M') sound.toggleMute();
        else if (e.key === 'f' || e.key === 'F') {
            const sel = this.ships.find(s => this.selected.has(s.uid) && !s.sunk && this.shown(s));
            if (this.followUid || !sel) this.stopFollow(); else this.followShip(sel);
        }
        else if (e.key === 't' || e.key === 'T') this.orderTorpedoAttack(this.ownSelected());
        else if ((e.key === 'l' || e.key === 'L') && this.night) this.toggleLight(this.ownSelected());
        else if ((e.key === 'g' || e.key === 'G') && this.night) this.orderFlares(this.ownSelected());
        else if (e.key === 'Escape') this.stopFollow();
        else if (/^Digit[1-9]$/.test(e.code)) {
            const n = Number(e.code.slice(5));
            if (e.shiftKey) this.saveGroup(n); else this.selectGroup(n);
        }
        else if (e.key === '+') this.speedIdx = Math.min(SPEEDS.length - 1, this.speedIdx + 1);
        else if (e.key === '-') this.speedIdx = Math.max(0, this.speedIdx - 1);
        else return;
        this.updateTop();
    }

    selectAll() {
        this.selected.clear();
        this.ships.filter(s => s.side === 'player' && !this.gone(s) && !s.merchant).forEach(s => this.selected.add(s.uid));
        this.panelT = 0;
    }

    // Quick select by ship type (with Shift: add to the selection)
    selectType(type, add) {
        const match = { capital: ['bb', 'bc'], cruiser: ['ca', 'cl'], dd: ['dd'] }[type] || [];
        if (!add) this.selected.clear();
        this.ships.filter(s => s.side === 'player' && !s.merchant && !this.gone(s) && match.includes(s.stats.hull))
            .forEach(s => this.selected.add(s.uid));
        this.panelT = 0;
    }

    // Groups 1–9: Shift+number stores, number selects, pressing twice centres the camera
    saveGroup(n) {
        const own = this.ownSelected();
        if (!own.length) { this.addLog(tr('b.group.select'), 'warn'); return; }
        this.groups[n] = own.map(s => s.uid);
        this.addLog(tr('b.log.groupsaved', { n, list: own.map(s => s.name).join(', ') }), '');
        this.panelT = 0;
    }

    selectGroup(n) {
        const ships = (this.groups[n] || []).map(uid => this.byUid(uid)).filter(Boolean);
        if (!ships.length) return;
        const now = performance.now();
        if (this.lastGroup && this.lastGroup.n === n && now - this.lastGroup.t < 450) {
            this.stopFollow();
            this.cam.x = ships.reduce((a, s) => a + s.x, 0) / ships.length;
            this.cam.y = ships.reduce((a, s) => a + s.y, 0) / ships.length;
            this.clampCamera();
        }
        this.lastGroup = { n, t: now };
        this.selected.clear();
        ships.forEach(s => this.selected.add(s.uid));
        this.panelT = 0;
    }

    groupsHtml() {
        const entries = Object.entries(this.groups)
            .map(([n, uids]) => [n, uids.map(uid => this.byUid(uid)).filter(Boolean)])
            .filter(([, ships]) => ships.length);
        return `<div class="b-group-bar">
            ${entries.map(([n, ships]) => `<button data-g="${n}" title="${esc(ships.map(s => s.name).join(', '))} – ${tr('b.group.key', { n })}">
                <b>${n}</b> <small>${tr(ships.length > 1 ? 'b.nships' : 'b.oneship', { n: ships.length })}</small></button>`).join('')}
            <button data-o="savegroup" title="${tr('b.group.save.tip')}">+ ${tr('b.group')}</button>
        </div>`;
    }

    ownSelected() {
        // freighters do not take orders
        return this.ships.filter(s => this.selected.has(s.uid) && s.side === 'player' && !this.gone(s) && !s.merchant);
    }

    order(p) {
        const own = this.ownSelected();
        if (!own.length || this.ended || this.replayMode) return;
        const hit = this.shipAt(p.x, p.y);
        if (hit && hit.side === 'enemy') {
            own.forEach(s => { s.target = hit.uid; s.manualTarget = true; });
            this.addLog(tr('b.log.target', { name: hit.name }), '');
            sound.click();
            return;
        }
        const w = this.toWorld(p.x, p.y);
        const ids = new Set(own.map(s => s.uid));
        // ships in line ahead behind a selected ship keep following their leader
        const movers = own.filter(s => !(s.follow && ids.has(s.follow)));
        const cx = movers.reduce((a, s) => a + s.x, 0) / movers.length;
        const cy = movers.reduce((a, s) => a + s.y, 0) / movers.length;
        movers.forEach(s => {
            const wx = movers.length > 1 ? w.x + (s.x - cx) * 0.6 : w.x;
            const wy = movers.length > 1 ? w.y + (s.y - cy) * 0.6 : w.y;
            let y = clamp(wy, 500, MAP_H - 500);
            if (this.onLand(wx, y, 600)) y = this.coastY(wx) + (this.coast === 'north' ? 700 : -700);   // target on land: up to just off the coast
            s.waypoint = { x: clamp(wx, 500, MAP_W - 500), y };
            s.auto = false;
            s.follow = null;
            s.torpAttack = null;
            s.tCross = null;
        });
        if (this.mineAt(w.x, w.y)) this.addLog(tr('b.log.minecourse'), 'warn');
        this.snapHeading(movers);
        this.fx.push({ type: 'marker', x: w.x, y: w.y, t: 0, life: 1.2 });
        sound.click();
    }

    // Torpedo attack: ships with torpedo tubes head for their current target, fire abeam and turn away
    orderTorpedoAttack(own) {
        const boats = own.filter(s => s.stats.torps > 0 && this.torpsLeft(s) > 0);
        if (!boats.length) { this.addLog(tr(own.some(s => s.stats.torps > 0) ? 'b.torp.empty' : 'b.torp.none'), 'warn'); return; }
        let ordered = 0;
        for (const s of boats) {
            const t = s.target ? this.byUid(s.target) : null;
            if (!t || t.side === s.side || t.fixed) continue;
            s.torpAttack = t.uid;
            s.follow = null;
            s.waypoint = null;
            ordered++;
        }
        if (!ordered) this.addLog(tr('b.torp.target', { how: tr(this.touchUi ? 'b.torp.target.touch' : 'b.torp.target.mouse') }), 'warn');
        else {
            const t = this.byUid(boats.find(s => s.torpAttack).torpAttack);
            this.addLog(tr('b.log.torpattack', { ships: tr(ordered > 1 ? 'b.nships' : 'b.oneship', { n: ordered }), name: t ? t.name : tr('b.target') }), '');
            sound.click();
        }
    }

    formLine(own) {
        if (own.length < 2) return;
        const lead = [...own].sort((a, b) => b.stats.displacement - a.stats.displacement)[0];
        const rest = own.filter(s => s !== lead)
            .sort((a, b) => Math.hypot(a.x - lead.x, a.y - lead.y) - Math.hypot(b.x - lead.x, b.y - lead.y));
        lead.follow = null;
        lead.slot = null;
        let prev = lead;
        for (const s of rest) {
            s.follow = prev.uid;
            s.slot = null;
            s.auto = false;
            s.waypoint = null;
            s.torpAttack = null;
            prev = s;
        }
        this.addLog(tr('b.log.line', { name: lead.name }), '');
        this.snapFormation();
    }

    // Formation of the selected ships for the buttons: exactly one lead ship, all others follow
    // within the selection – line ahead (no sideways offset) or line abreast (side by side), otherwise none
    formationOf(own) {
        if (own.length < 2) return null;
        const uids = new Set(own.map(s => s.uid));
        const followers = own.filter(s => s.follow);
        if (followers.length !== own.length - 1 || !followers.every(s => uids.has(s.follow))) return null;
        if (followers.every(s => !s.slot)) return 'line';
        if (followers.every(s => s.slot && s.slot.along === 0)) return 'abreast';
        return null;
    }

    // "Crossing the T": line ahead behind the largest ship, which runs across the front of the enemy line.
    // The advantage comes from the firing arcs: broadside to the enemy all own turrets fire, enemy ships heading
    // towards us only with the forward ones. During deployment the force is at once across the enemy course.
    orderTCross(own) {
        const ships = own.filter(s => !s.merchant && !s.fixed);
        if (!ships.length) return;
        const geo = this.tGeometry(ships[0].side);
        if (!geo) { this.addLog(tr('b.tcross.nofoe'), 'warn'); return; }
        if (ships.length > 1) this.formLine(ships);
        const lead = [...ships].sort((a, b) => b.stats.displacement - a.stats.displacement)[0];
        ships.forEach(s => { s.tCross = null; });
        Object.assign(lead, { auto: false, waypoint: null, torpAttack: null, order: 1,
            tCross: { phase: this.setup ? 'cross' : 'approach', seen: this.time, done: false } });
        if (this.setup) {
            // at once across the enemy course, on the side where the force already is
            const side = Math.sign((lead.x - geo.px) * geo.nx + (lead.y - geo.py) * geo.ny) || 1;
            lead.tCross.side = side;
            lead.heading = lead.desired = Math.atan2(-geo.ny * side, -geo.nx * side);
            lead.wake = [];
            this.snapFormation();
        }
        this.addLog(tr('b.log.tstart', { name: lead.name }), '');
        sound.click();
    }

    // Situation of the visible enemy force: mean course, lead ship, crossing point ahead of it, sideways direction
    tGeometry(side, from = null) {
        // during deployment the reported approach direction of the enemy counts, afterwards only what can be seen
        const foes = this.alive(this.foeSide(side)).filter(f => !f.fixed && !f.merchant && (this.setup || this.canSee(side, f)));
        if (!foes.length) return null;
        const h = Math.atan2(foes.reduce((a, f) => a + Math.sin(f.heading), 0), foes.reduce((a, f) => a + Math.cos(f.heading), 0));
        const ux = Math.cos(h), uy = Math.sin(h);
        const head = foes.reduce((a, f) => (f.x * ux + f.y * uy > a.x * ux + a.y * uy ? f : a));
        const ref = from || this.alive(side).find(s => !s.merchant && !s.fixed) || head;
        const ahead = clamp(Math.hypot(head.x - ref.x, head.y - ref.y) * 0.45, 5000, 11000);
        return { h, ux, uy, nx: -uy, ny: ux, head, px: head.x + ux * ahead, py: head.y + uy * ahead };
    }

    tCrossStep(s) {
        const c = s.tCross;
        if (s.follow || this.setup) return;
        const geo = this.tGeometry(s.side, s);
        if (!geo) {
            if (this.time - c.seen > 60) this.endTCross(s, 'b.log.tlost');
            return;
        }
        c.seen = this.time;
        const { px, py, nx, ny, ux, uy, h, head } = geo;
        c.side ??= Math.sign((s.x - px) * nx + (s.y - py) * ny) || 1;
        const lateral = ((s.x - px) * nx + (s.y - py) * ny) * c.side;   // > 0: still on the approach side
        const point = (k) => {
            let x = clamp(px + nx * c.side * k, 1500, MAP_W - 1500), y = clamp(py + ny * c.side * k, 1500, MAP_H - 1500);
            if (this.onLand(x, y, 600)) y = this.coastY(x) + (this.coast === 'north' ? 1500 : -1500);
            for (const m of this.mines) {   // do not put a waypoint into a minefield
                const d = Math.hypot(x - m.x, y - m.y);
                if (d < m.r + 800) { const f = (m.r + 800) / (d || 1); x = m.x + (x - m.x) * f; y = m.y + (y - m.y) * f; }
            }
            return { x, y };
        };
        if (c.phase === 'approach') {
            // sideways ahead of the enemy's lead; if the force is already in front of it, cross right away
            const entry = point(5000);
            if (Math.hypot(entry.x - s.x, entry.y - s.y) < 2500 || (lateral < 5000 && (s.x - head.x) * ux + (s.y - head.y) * uy > 4000)) c.phase = 'cross';
            else s.waypoint = entry;
        }
        if (c.phase === 'cross') {
            s.waypoint = point(-8000);
            const rel = Math.abs(angDiff(s.heading, h));
            const front = (s.x - head.x) * ux + (s.y - head.y) * uy > 0;
            if (!c.done && rel > 60 * DEG && rel < 120 * DEG && front && Math.hypot(head.x - s.x, head.y - s.y) < Math.min(s.stats.main.range, 22000)) {
                c.done = true;
                this.tCrossed = (this.tCrossed || 0) + 1;
                this.addLog(`⊥ ${tr('b.log.tcrossed')}`, 'good');
            }
            if (lateral < -6000) this.endTCross(s, 'b.log.tdone');
        }
    }

    // after the manoeuvre auto control takes over again (the force stays in line ahead behind the lead ship)
    endTCross(s, key) {
        s.tCross = null;
        s.waypoint = null;
        s.auto = true;
        this.addLog(tr(key, { name: s.name }), '');
    }

    // During deployment ships take their formation position at once (the force already approaches in formation)
    snapFormation(force = false) {
        if (!this.setup && !force) return;
        // several passes so that line-ahead chains (follower follows leader) resolve completely
        for (let pass = 0; pass < this.ships.length; pass++) {
            for (const s of this.ships) {
                if (!s.follow || this.gone(s)) continue;
                const lead = this.byUid(s.follow);
                if (!lead) continue;
                const slot = s.slot || { along: -(lead.L / 2 + s.L / 2 + 500), across: 0 };
                const cx = Math.cos(lead.heading), cy = Math.sin(lead.heading);
                s.x = clamp(lead.x + cx * slot.along - cy * slot.across, 500, MAP_W - 500);
                s.y = clamp(lead.y + cy * slot.along + cx * slot.across, 500, MAP_H - 500);
                s.heading = s.desired = lead.heading;
                s.v = lead.v;
                s.wake = [];
            }
        }
    }

    // During deployment a course order points in the new direction at once (approach course)
    snapHeading(ships) {
        if (!this.setup) return;
        for (const s of ships) {
            if (!s.waypoint) continue;
            s.heading = s.desired = Math.atan2(s.waypoint.y - s.y, s.waypoint.x - s.x);
            s.wake = [];
        }
        this.snapFormation();
    }

    // Line abreast: all ships side by side, alternately right and left of the lead ship
    formAbreast(own) {
        if (own.length < 2) return;
        const lead = [...own].sort((a, b) => b.stats.displacement - a.stats.displacement)[0];
        const px = -Math.sin(lead.heading), py = Math.cos(lead.heading);   // sideways direction (starboard)
        const rest = own.filter(s => s !== lead)
            .sort((a, b) => ((a.x - lead.x) * px + (a.y - lead.y) * py) - ((b.x - lead.x) * px + (b.y - lead.y) * py));
        lead.follow = null;
        lead.slot = null;
        const spacing = 900;
        // fill left (negative) and right (positive), ordered by the current sideways position
        const left = rest.slice(0, Math.floor(rest.length / 2)).reverse();
        const right = rest.slice(Math.floor(rest.length / 2));
        left.forEach((s, i) => Object.assign(s, { follow: lead.uid, slot: { along: 0, across: -(i + 1) * spacing } }));
        right.forEach((s, i) => Object.assign(s, { follow: lead.uid, slot: { along: 0, across: (i + 1) * spacing } }));
        rest.forEach(s => Object.assign(s, { auto: false, waypoint: null, torpAttack: null }));
        this.addLog(tr('b.log.abreast', { name: lead.name }), '');
        this.snapFormation();
    }

    // target: clicked element, add: add to the selection (Shift), dbl: double click
    onSideClick(target, add, dbl) {
        const row = target.closest('[data-uid]');
        if (row) {
            const s = this.ships.find(x => x.uid === Number(row.dataset.uid));
            if (!s || !this.shown(s)) return;
            if (!add) this.selected.clear();
            this.selected.add(s.uid);
            if (dbl) this.followShip(s);
            this.panelT = 0;
            return;
        }
        const g = target.closest('[data-g]');
        if (g) {
            this.selectGroup(Number(g.dataset.g));
            return;
        }
        const b = target.closest('[data-o]');
        if (!b || b.disabled) return;
        sound.click();
        if (b.dataset.o === 'savegroup') {
            const free = [1, 2, 3, 4, 5, 6, 7, 8, 9].find(n => !(this.groups[n] || []).some(uid => this.byUid(uid)));
            if (free) this.saveGroup(free); else this.addLog(tr('b.group.full'), 'warn');
            return;
        }
        const own = this.ownSelected();
        const o = b.dataset.o;
        // own course and formation orders end a running T manoeuvre
        if (['auto', 'turn', 'line', 'abreast', 'break', 'torp', 'tcancel'].includes(o)) {
            own.forEach(s => { s.tCross = null; });
            if (o === 'tcancel') this.addLog(tr('b.log.tcancel'), '');
        }
        if (o === 'tcross') this.orderTCross(own);
        if (o === 'landhold') {
            this.landingHold = !this.landingHold;
            this.addLog(tr(this.landingHold ? 'b.log.landhold' : 'b.log.landgo'), 'warn');
        }
        if (o === 'speed') own.forEach(s => { s.order = Number(b.dataset.v); });
        if (o === 'auto') {
            const on = !own.every(s => s.auto);
            own.forEach(s => { if (!s.follow) { s.auto = on; if (on) { s.waypoint = null; s.zigManual = false; } } });
        }
        if (o === 'freetarget') own.forEach(s => { s.manualTarget = false; });
        if (o === 'zigzag') {
            const on = !own.every(s => s.zigzag);
            own.forEach(s => { s.zigzag = on; s.zigManual = true; });   // own order: auto zigzag stays quiet
            this.addLog(tr(on ? 'b.log.zigzag.on' : 'b.log.zigzag.off', { n: own.length }), '');
        }
        if (o === 'turn') {
            const d = Number(b.dataset.v) * DEG;
            own.forEach(s => {
                if (s.follow) return;
                s.auto = false;
                s.waypoint = null;
                s.desired = s.heading + d;
                if (this.setup) s.heading = s.desired;   // at once during deployment
            });
            this.snapFormation();
        }
        if (o === 'ammo') own.forEach(s => { s.ammo = b.dataset.v; });
        if (o === 'dc') own.forEach(s => { s.dcMode = b.dataset.v; });
        if (o === 'fire') own.forEach(s => { s.fireMode = b.dataset.v; });
        if (o === 'smoke') {
            const laid = own.filter(s => this.laySmoke(s));
            if (!laid.length) this.addLog(tr('b.smoke.none'), 'warn');
        }
        if (o === 'torp') this.orderTorpedoAttack(own);
        if (o === 'light') this.toggleLight(own);
        if (o === 'flare') this.orderFlares(own);
        if (o === 'torpcancel') own.forEach(s => { s.torpAttack = null; });
        if (o === 'follow') {
            const s = own[0] || this.ships.find(x => this.selected.has(x.uid) && !x.sunk);
            if (this.followUid) this.stopFollow(); else if (s) this.followShip(s);
        }
        if (o === 'line') this.formLine(own);
        if (o === 'abreast') this.formAbreast(own);
        if (o === 'break') {
            own.forEach(s => { s.follow = null; });
            this.ships.forEach(s => { if (s.follow && own.some(x => x.uid === s.follow)) s.follow = null; });
            this.addLog(tr('b.log.break'), '');
        }
        if (o === 'center') {
            this.stopFollow();
            this.cam.x = own.reduce((a, s) => a + s.x, 0) / own.length;
            this.cam.y = own.reduce((a, s) => a + s.y, 0) / own.length;
            this.clampCamera();
        }
        this.panelT = 0;
    }

    // -----------------------------------------------------------------------
    // Main loop
    // -----------------------------------------------------------------------

    frame(t) {
        if (!this.running) return;
        const real = Math.min(0.1, (t - this.last) / 1000);
        this.last = t;
        if (this.replayMode) this.replayStep(real);
        else if (!this.paused && !this.ended) {
            let sim = real * SPEEDS[this.speedIdx];
            while (sim > 1e-6) {
                const h = Math.min(DT, sim);
                this.step(h);
                sim -= h;
                if (this.ended) break;
            }
            this.snapT -= real;
            if (this.snapT <= 0) { this.saveSnapshot(); this.snapT = SNAPSHOT_EVERY; }
        }
        this.render();
        this.panelT -= real;
        if (this.panelT <= 0) { this.updatePanel(); this.panelT = 0.25; }
        requestAnimationFrame(tt => this.frame(tt));
    }

    alive(side) { return this.ships.filter(s => !this.gone(s) && (!side || s.side === side)); }

    byUid(uid) { return this.ships.find(s => s.uid === uid && !this.gone(s)); }

    foeSide(side) { return side === 'player' ? 'enemy' : 'player'; }

    canSee(side, ship) { return this.visible[side].has(ship.uid); }

    step(dt) {
        this.time += dt;
        if (this.rec && this.time >= this.rec.nextT) this.recordFrame();
        this.visT -= dt;
        if (this.visT <= 0) { this.updateVisibility(); this.checkWithdrawal(); this.visT = 1; }
        // order alternately forwards/backwards so that no side systematically fires first
        this.stepNo = (this.stepNo || 0) + 1;
        const order = this.stepNo % 2 ? this.ships : [...this.ships].reverse();
        for (const s of order) {
            if (this.gone(s)) continue;
            s.thinkT -= dt;
            if (s.thinkT <= 0) { this.think(s); s.thinkT = 1; }
            if (s.firedT > 0) s.firedT -= dt;
            if (s.tCross) this.tCrossStep(s);
            if (!s.fixed) this.steer(s, dt);   // coastal batteries are fixed and have no torpedoes
            this.guns(s, dt);
            if (!s.fixed) this.torpedoes(s, dt);
            this.systems(s, dt);
        }
        for (const c of this.smoke) c.t += dt;
        this.smoke = this.smoke.filter(c => c.t < c.life);
        if (this.night) this.nightStep(dt);
        this.updateShells(dt);
        this.updateTorps(dt);
        for (const f of this.fx) f.t += dt;
        this.fx = this.fx.filter(f => f.t < f.life);
        this.checkEnd();
    }

    // -----------------------------------------------------------------------
    // Ship systems: fire, flooding, damage control, smoke screen
    // -----------------------------------------------------------------------

    systems(s, dt) {
        // Damage control: in auto mode on flooding or fire
        if (s.dcMode === 'on') s.dc = true;
        else if (s.dcMode === 'off') s.dc = false;
        else if (!s.dc && (s.water > 15 || s.leaks >= 2 || (s.fire > 0 && s.hp < s.maxHp * 0.6))) s.dc = true;
        else if (s.dc && s.water < 3 && s.leaks === 0 && s.fire <= 0) s.dc = false;

        if (s.fire > 0) {
            s.fire -= dt * (s.dc ? 3 : 1);
            this.damage(s, s.maxHp * 0.0007 * dt, null);   // about 2 % of structure per 30 s of fire
        }
        if (s.fixed) return;   // coastal battery: no flooding, no funnel, no smoke
        if (s.leaks > 0 || s.water > 0) {
            // large ships flood more slowly
            const rate = 0.35 * Math.pow(5000 / s.stats.displacement, 0.3);   // % per second and leak
            s.water = Math.max(0, s.water + s.leaks * rate * dt - (s.dc ? 0.15 : 0.03) * dt);
            if (s.leaks > 0 && Math.random() < dt / (s.dc ? 20 : 90)) s.leaks--;
            if (s.water >= 100 && !s.sunk) {
                this.addLog(tr('b.log.capsize', { name: s.name }), s.side === 'player' ? 'bad' : 'good');
                this.damage(s, s.hp + 1, null);
            }
        }
        // Funnel smoke: darker at high speed or on fire
        s.puffT = (s.puffT ?? rand(0, 1.5)) - dt;
        if (s.puffT <= 0) {
            const off = s.L * 0.05;
            this.fx.push({
                type: 'puff', x: s.x + Math.cos(s.heading) * off, y: s.y + Math.sin(s.heading) * off, t: 0, life: 30,
                dark: s.fire > 0 || s.v > s.stats.speed * KN * 0.8, size: Math.min(1.6, 0.6 + s.stats.displacement / 30000),
            });
            s.puffT = 1.4 + Math.random() * 0.6;
        }
        if (s.smokeCd > 0) s.smokeCd -= dt;
        if (s.smokeT > 0) {
            s.smokeT -= dt;
            s.smokeDrop -= dt;
            if (s.smokeDrop <= 0) {
                this.smoke.push({ x: s.x - Math.cos(s.heading) * s.L / 2, y: s.y - Math.sin(s.heading) * s.L / 2, t: 0, life: SMOKE_LIFE });
                s.smokeDrop = 2.5;
            }
        }
    }

    canSmoke(s) { return (s.stats.hull === 'dd' || s.stats.hull === 'cl') && s.smokeLeft > 0; }

    laySmoke(s) {
        if (!this.canSmoke(s) || s.smokeCd > 0 || s.sunk) return false;
        s.smokeT = SMOKE_DURATION;
        s.smokeCd = SMOKE_COOLDOWN;
        s.smokeLeft--;   // smoke supply: at most SMOKE_MAX screens per battle
        if (s.side === 'player' || this.canSee('player', s)) {
            this.addLog(tr('b.log.smoke', { name: s.name }) + (s.side === 'player' ? ` ${tr('b.left', { n: s.smokeLeft })}` : ''), s.side === 'player' ? '' : 'warn');
        }
        return true;
    }

    smokeRadius(c) {
        const grow = Math.min(1, c.t / 20);                         // smoke billows up
        const fade = c.t > c.life - 30 ? (c.life - c.t) / 30 : 1;   // and drifts away at the end
        return (150 + 350 * grow) * fade;
    }

    // Is there a smoke cloud on the line of sight between a and b?
    smokeBlocks(a, b) {
        const dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy || 1;
        for (const c of this.smoke) {
            const t = clamp(((c.x - a.x) * dx + (c.y - a.y) * dy) / len2, 0, 1);
            const px = a.x + dx * t - c.x, py = a.y + dy * t - c.y;
            const r = this.smokeRadius(c);
            if (px * px + py * py < r * r) return true;
        }
        return false;
    }

    // Ammunition: automatically armour-piercing shells if they penetrate the belt, otherwise high-explosive shells
    ammoFor(s, target, dist) {
        if (s.ammo !== 'auto') return s.ammo;
        const g = s.stats.main;
        const pen = penBelt(g, dist) * s.mods.pen, belt = target.stats.belt * target.mods.armor;
        // AP would pass straight through a small ship without detonating -> better HE shells
        if (g.cal >= 203 && target.stats.displacement < 12000 && pen > belt * 4) return 'he';
        if (pen >= belt * 1.1) return 'ap';
        // belt stops AP: against thin armour HE works fully, against thick armour only AP (deck, ship ends)
        return g.pen0 * 0.18 * s.mods.pen >= belt ? 'he' : 'ap';
    }

    // -----------------------------------------------------------------------
    // Breaking off: if the enemy is clearly inferior, it runs off to its map edge
    // -----------------------------------------------------------------------

    // fill the ammunition supply on first use (also for snapshots of older versions)
    ammoInit(s) {
        if (s.mainAmmo !== null && s.mainAmmo !== undefined) return;
        s.mainAmmoMax = roundsPerBarrel(s.stats.main.cal) * s.stats.main_turrets * s.stats.main_barrels;
        s.secAmmoMax = s.stats.sec_count ? SEC_ROUNDS * s.stats.sec_count : 0;
        s.mainAmmo = s.mainAmmoMax;
        s.secAmmo = s.secAmmoMax;
    }

    // greatest distance at which the ship (or coastal battery) fires according to its fire discipline
    fireRange(s, g) {
        if (s.fireMode === 'free') return g.range;
        if (s.fireMode === 'hold') return 0;
        return g.range * (s.mainAmmo < s.mainAmmoMax * LOW_AMMO ? SAVE_RANGE : EFFECTIVE_RANGE);
    }

    // out of ammunition: no more shells and no torpedoes – auto control turns away
    dry(s) {
        if (s.fixed || s.merchant) return false;
        this.ammoInit(s);
        return s.mainAmmo <= 0 && !(s.secAmmo > 0) && this.torpsLeft(s) <= 0;
    }

    strength(side) {
        return this.alive(side).filter(s => !s.merchant && !s.fixed)
            .reduce((a, s) => a + s.stats.displacement * Math.max(0, s.hp) / s.maxHp, 0);
    }

    // Zigzag pays off when the ship is under fire but cannot fire effectively itself (approach, out of ammunition)
    // or is badly damaged. In its own gunnery duel it keeps a straight course (course changes disturb fire control).
    autoZig(s, target) {
        const d = target ? Math.hypot(target.x - s.x, target.y - s.y) : Infinity;
        const canShoot = !!target && s.mainAmmo !== 0 && d <= this.fireRange(s, s.stats.main);
        const underFire = this.alive(this.foeSide(s.side)).some(f => !f.merchant && f.target === s.uid && f.stats.main
            && Math.hypot(f.x - s.x, f.y - s.y) <= f.stats.main.range);
        return underFire && (!canShoot || s.hp / s.maxHp < 0.35);
    }

    checkWithdrawal() {
        if (this.withdraw || this.time < 300) return;
        const foe = this.strength('enemy'), own = this.strength('player');
        // withdraw only when the enemy has lost half of its starting strength and is clearly inferior –
        // otherwise a force that is smaller from the start (e.g. in the grace period) would flee without a fight
        this.foeStart ??= foe;
        if (foe > 0 && foe < this.foeStart * 0.5 && foe < own * 0.6) {
            this.withdraw = true;
            this.withdrawAt = this.time;
            this.addLog(tr('b.log.foeretreat'), 'good');
            for (const s of this.alive('enemy')) {
                if (s.merchant || s.fixed) continue;
                Object.assign(s, { follow: null, slot: null, auto: true, torpAttack: null, waypoint: null });
            }
        }
    }

    // -----------------------------------------------------------------------
    // Visibility: depends on ship size, weather, optics; muzzle flashes give away the position
    // -----------------------------------------------------------------------

    signature(ship) {
        const w = this.weather.factor;
        if (!this.night) return (10000 + ship.L * 60) * w * (ship.firedT > 0 ? 1.4 : 1);
        // Night: dark ships are seen only at a few kilometres – lights and fire give them away from far off
        let sig = (1500 + ship.L * 15) * w;   // destroyer ~3 km, battleship ~5.5 km (up to +40 % with optics research)
        if (ship.firedT > 0) sig = Math.max(sig, 16000 * w);   // muzzle flash
        if (ship.fire > 0) sig = Math.max(sig, 12000 * w);     // fire on board
        if (ship.light) sig = Math.max(sig, 20000 * w);        // own searchlight
        if (this.isLit(ship)) sig = Math.max(sig, 15000 * w);  // lit up or under a star shell
        return sig;
    }

    updateVisibility() {
        if (!this.fog) {
            // Without fog of war all ships are always visible
            for (const side of ['player', 'enemy']) {
                this.visible[side] = new Set(this.alive(this.foeSide(side)).filter(f => !f.waiting).map(f => { f.seen = true; return f.uid; }));
            }
            return;
        }
        for (const side of ['player', 'enemy']) {
            const obs = this.alive(side);
            const set = new Set();
            for (const f of this.alive(this.foeSide(side))) {
                if (f.waiting) continue;   // waiting transports of a landing: beyond the horizon
                const sig = this.signature(f);
                if (obs.some(o => Math.hypot(f.x - o.x, f.y - o.y) <= Math.max(this.night ? 1500 : 3000, sig * o.mods.optics))) {
                    set.add(f.uid);
                    this.lastKnown[side][f.uid] = { x: f.x, y: f.y, t: this.time, name: f.name };
                    if (side === 'player' && !f.seen) {
                        f.seen = true;
                        this.addLog(tr('b.log.sighted', { type: tr(`hull.${f.stats.hull}`), name: f.name }), 'warn');
                    }
                }
            }
            this.visible[side] = set;
            if (set.size) this.lastContact[side] = this.time;
        }
    }

    // -----------------------------------------------------------------------
    // Command & AI
    // -----------------------------------------------------------------------

    pickTarget(s) {
        const foes = this.alive(this.foeSide(s.side)).filter(f => this.canSee(s.side, f));
        let best = null, bestScore = Infinity;
        for (const f of foes) {
            const score = this.targetScore(s, f);
            if (score < bestScore) { bestScore = score; best = f; }
        }
        return best;
    }

    // smaller = more worthwhile target
    targetScore(s, f) {
        const d = Math.hypot(f.x - s.x, f.y - s.y);
        // close and large preferred; in convoy missions the freighters are the real target, coastal batteries come last –
        // except in a landing: then the own force has to silence the batteries
        const fixed = this.mission.convoy === 'landing' && s.side === 'player' ? 1 : 2.5;
        return d / (1 + f.stats.displacement / 60000) * (f.merchant ? 0.6 : f.fixed ? fixed : 1);
    }

    // Transports of a landing: head for the landing site (unless "transports hold"), disembark there for LAND_TIME seconds
    thinkTransport(s) {
        if (s.landT !== null && s.landT !== undefined) {
            s.order = 0;
            if (this.time - s.landT >= LAND_TIME) {
                s.landed = true;
                s.v = 0;
                this.selected.delete(s.uid);
                this.addLog(`⚓ ${tr('b.log.landed', { name: s.name })}`, 'good');
            }
            return;
        }
        if (this.landingHold && !this.alive('enemy').some(f => !f.fixed && !f.merchant)) {
            this.landingHold = false;   // enemy force beaten: the landing starts by itself
            this.addLog(tr('b.log.landauto'), 'good');
        }
        if (this.landingHold) { s.order = 0; return; }
        s.waiting = false;
        const d = Math.hypot(s.landSpot.x - s.x, s.landSpot.y - s.y);
        if (d < 500) {
            s.landT = this.time;
            s.order = 0;
            this.addLog(tr('b.log.unloading', { name: s.name, min: Math.round(LAND_TIME / 60) }), 'warn');
            return;
        }
        s.desired = Math.atan2(s.landSpot.y - s.y, s.landSpot.x - s.x);
        s.order = d < 2500 ? 0.5 : 1;
    }

    think(s) {
        if (s.merchant && s.landSpot) return this.thinkTransport(s);
        if (s.merchant) {
            // freighters stubbornly head for their exit
            if (!s.exit) s.exit = { x: s.x, y: s.side === 'player' ? 1200 : MAP_H - 1200 };
            if (Math.hypot(s.exit.x - s.x, s.exit.y - s.y) < 900) {
                s.escaped = true;
                this.selected.delete(s.uid);
                this.addLog(tr('b.log.merchantout', { name: s.name }), s.side === 'player' ? 'good' : 'bad');
            } else {
                s.desired = Math.atan2(s.exit.y - s.y, s.exit.x - s.x);
                s.order = 1;
            }
            return;
        }
        let target = s.target ? this.byUid(s.target) : null;
        if (!target) s.manualTarget = false;
        if (!s.manualTarget) {
            if (target && !this.canSee(s.side, target)) target = null;
            const t = this.pickTarget(s);
            if (t && (!target || t.uid !== target.uid)) {
                // change target only if the new target is clearly closer (do not keep resetting fire control)
                const dNew = Math.hypot(t.x - s.x, t.y - s.y);
                const dOld = target ? Math.hypot(target.x - s.x, target.y - s.y) : Infinity;
                if (dNew < dOld * 0.75) target = t;
            }
            s.target = target ? target.uid : null;
        }
        // Night: enemy AI and own ships on auto control use searchlights and star shells
        // (unless the player switched this ship's searchlight manually)
        if (this.night && (s.side === 'enemy' || (s.auto && !s.lightManual))) this.aiNight(s, target);
        if (s.fixed) return;   // coastal battery: only target choice (and searchlight at night)
        // Auto zigzag: enemy AI and own ships on auto control, unless the player switched it manually
        if ((s.side === 'enemy' || s.auto) && !s.zigManual) s.zigzag = this.autoZig(s, target);
        // Enemy breaks off the battle: run off to the nearest map edge (north, east or south), keep firing
        if (this.withdraw && s.side === 'enemy') {
            const exits = [{ d: s.y, h: -Math.PI / 2, edge: 'north' }, { d: MAP_W - s.x, h: 0 }, { d: MAP_H - s.y, h: Math.PI / 2, edge: 'south' }]
                .filter(e => e.edge !== this.coast);   // not over land
            const exit = exits.sort((a, b) => a.d - b.d)[0];
            if (exit.d < 1500) {
                s.escaped = true;
                this.selected.delete(s.uid);
                this.addLog(tr('b.log.escaped', { type: tr(`hull.${s.stats.hull}`), name: s.name }), 'warn');
                return;
            }
            s.desired = exit.h;
            s.order = 1;
            return;
        }
        // Ordered torpedo attack: intercept course, turn abeam at firing distance
        if (s.torpAttack) {
            const t = this.byUid(s.torpAttack);
            if (!t || !this.canSee(s.side, t)) {
                if (s.side === 'player') {
                    const was = this.ships.find(x => x.uid === s.torpAttack);
                    this.addLog(tr('b.log.torpend', { name: s.name, why: was && was.sunk ? tr('b.log.torpend.sunk', { name: was.name }) : tr('b.log.torpend.lost') }), '');
                }
                s.torpAttack = null;
            } else {
                const lp = this.leadPoint(s, t, TORP_SPEED);
                const brg = Math.atan2(lp.y - s.y, lp.x - s.x);
                // close in to just below firing distance (65 % of the running distance), then turn
                if (Math.hypot(t.x - s.x, t.y - s.y) > TORP_RANGE * s.mods.torp * 0.6) {
                    s.desired = brg + Math.sin(this.time / 14 + s.uid) * 0.45;   // zigzag during the run-in
                } else {
                    const a = angDiff(brg + Math.PI / 2, s.heading), b = angDiff(brg - Math.PI / 2, s.heading);
                    s.desired = Math.abs(a) < Math.abs(b) ? brg + Math.PI / 2 : brg - Math.PI / 2;
                }
                s.order = 1;
                s.waypoint = null;
                return;
            }
        }
        // Damaged destroyers and light cruisers on auto control lay smoke and run off
        if (s.auto && !s.follow && s.hp < s.maxHp * 0.6 && target && Math.hypot(target.x - s.x, target.y - s.y) < 14000) {
            this.laySmoke(s);
        }
        if (!s.auto || s.follow) return;

        let hdg;
        if (!target || !this.canSee(s.side, target)) {
            // Search: towards the last known enemy position or towards the enemy side
            const known = Object.entries(this.lastKnown[s.side])
                .filter(([uid]) => this.byUid(Number(uid)))
                .map(([, k]) => k).sort((a, b) => b.t - a.t)[0];
            let goal = known || { x: s.side === 'player' ? MAP_W * 0.75 : MAP_W * 0.25, y: MAP_H / 2 };
            // Contact lost (e.g. at night or behind smoke): head for the presumed position of the enemy force
            if (this.time - (this.lastContact[s.side] ?? 0) > CONTACT_LOST) {
                const foes = this.alive(this.foeSide(s.side)).filter(f => !f.fixed && !f.merchant);
                if (foes.length) goal = { x: foes.reduce((a, f) => a + f.x, 0) / foes.length, y: foes.reduce((a, f) => a + f.y, 0) / foes.length };
            }
            hdg = Math.atan2(goal.y - s.y, goal.x - s.x);
            if (Math.hypot(goal.x - s.x, goal.y - s.y) < 2000) hdg = s.heading + 0.5;
        } else {
            const dx = target.x - s.x, dy = target.y - s.y;
            const dist = Math.hypot(dx, dy);
            const bearing = Math.atan2(dy, dx);
            const torpBoat = s.stats.torps > 0 && this.torpsLeft(s) > 0 && (s.stats.hull === 'dd' || s.stats.hull === 'cl');
            let want = torpBoat && s.torpReload <= 0 ? 5500 : clamp(s.stats.main.range * 0.6, 6000, 19000);
            if (torpBoat && s.torpReload > 0) want = Math.max(want, 11000);
            if (!torpBoat) {
                // close enough that the own shells penetrate the enemy's belt
                const g = s.stats.main, p0 = g.pen0 * s.mods.pen, belt = target.stats.belt * target.mods.armor;
                // × 0.75: the belt is still penetrated at the outer edge of the broadside band (× 1.15)
                if (p0 > belt) want = Math.min(want, Math.max(4000, g.range * (1 - belt / p0) / 0.6 * 0.75));
            }

            // keep the side for the broadside stable
            const sideA = angDiff(bearing + Math.PI / 2, s.heading), sideB = angDiff(bearing - Math.PI / 2, s.heading);
            if (Math.abs(sideA) + 0.6 < Math.abs(sideB)) s.aiSide = 1;
            else if (Math.abs(sideB) + 0.6 < Math.abs(sideA)) s.aiSide = -1;

            if (this.dry(s)) hdg = bearing + Math.PI;                              // out of ammunition: run off
            else if (s.smokeT > 0 && s.hp < s.maxHp * 0.6) hdg = bearing + Math.PI;   // run off behind the smoke screen
            else if (dist > want * 1.15) {
                hdg = bearing + s.aiSide * 0.35;
                // light ships approach in a zigzag so the enemy's lead calculation fails
                if (torpBoat) hdg = bearing + Math.sin(this.time / 14 + s.uid) * 0.5;
            }
            // only torpedo carriers or badly damaged ships open the distance – otherwise hold the broadside
            else if (dist < want * 0.75 && (torpBoat || s.hp < s.maxHp * 0.5)) hdg = bearing + Math.PI - s.aiSide * 0.7;
            else hdg = bearing + s.aiSide * Math.PI / 2;
        }

        // avoid the map edge
        const m = 3500;
        if (s.x < m || s.x > MAP_W - m || s.y < m || s.y > MAP_H - m || this.coastDist(s.x, s.y) < 2500) {
            const toCenter = Math.atan2(MAP_H / 2 - s.y, MAP_W / 2 - s.x);
            if (Math.abs(angDiff(hdg, toCenter)) > Math.PI / 2) hdg = toCenter + s.aiSide * 0.6;
        }
        s.desired = hdg;
        s.order = 1;
    }

    leaderOf(s) {
        let lead = s.follow ? this.ships.find(x => x.uid === s.follow) : null;
        while (lead && lead.sunk) lead = lead.follow ? this.ships.find(x => x.uid === lead.follow) : null;
        if (!lead) s.follow = null;
        else s.follow = lead.uid;
        return lead;
    }

    steer(s, dt) {
        const maxV = s.stats.speed * KN * s.engine * (0.55 + 0.45 * s.hp / s.maxHp) * (1 - s.water / 160);
        let targetV = maxV * s.order;
        const lead = s.follow ? this.leaderOf(s) : null;
        if (lead) {
            // Keep station: line ahead behind the leader, line abreast beside the lead ship
            const slot = s.slot || { along: -(lead.L / 2 + s.L / 2 + 500), across: 0 };
            const cx = Math.cos(lead.heading), cy = Math.sin(lead.heading);
            const stx = lead.x + cx * slot.along - cy * slot.across;
            const sty = lead.y + cy * slot.along + cx * slot.across;
            const ahead = (s.x - stx) * cx + (s.y - sty) * cy;   // > 0: too far ahead
            s.desired = Math.atan2(sty + cy * 600 - s.y, stx + cx * 600 - s.x);
            targetV = clamp(lead.v - ahead * 0.02 + (Math.hypot(s.x - stx, s.y - sty) > 1500 ? maxV : 0), 0, maxV);
        } else if (s.waypoint) {
            const dx = s.waypoint.x - s.x, dy = s.waypoint.y - s.y;
            if (Math.hypot(dx, dy) < Math.max(250, s.L)) s.waypoint = null;
            else s.desired = Math.atan2(dy, dx);
        }
        this.avoidMines(s);
        const acc = s.stats.speed * KN / (s.v < targetV ? 60 : 35);
        s.v += clamp(targetV - s.v, -acc * dt, acc * dt);

        // Zigzag course: swings around the desired course. The enemy predicts from the old course (hits less often),
        // but the own course changes also disturb the own fire control (s.aim, below). Following ships swing with the leader.
        const zig = s.zigzag && !lead && !this.mineAt(s.x, s.y) ? ZIGZAG_AMP * Math.sign(Math.sin(2 * Math.PI * this.time / ZIGZAG_PERIOD + s.uid)) : 0;
        s.zigTo = s.desired + zig;   // course actually steered (for the enemy firing solution)
        const diff = angDiff(s.zigTo, s.heading);
        const rate = s.stats.turn_rate * DEG * (0.25 + 0.75 * Math.min(1, s.v / (s.stats.speed * KN * 0.5)));
        s.heading += clamp(diff, -rate * dt, rate * dt);
        if (Math.abs(diff) > 0.05) s.aim = Math.max(0.35, s.aim - 0.025 * dt);  // a course change disturbs fire control

        s.x += Math.cos(s.heading) * s.v * dt;
        s.y += Math.sin(s.heading) * s.v * dt;
        this.mineStrike(s, s.v * dt);
        if (s.x < 200 || s.x > MAP_W - 200 || s.y < 200 || s.y > MAP_H - 200) {
            s.x = clamp(s.x, 200, MAP_W - 200);
            s.y = clamp(s.y, 200, MAP_H - 200);
            s.desired = Math.atan2(MAP_H / 2 - s.y, MAP_W / 2 - s.x);
            s.waypoint = null;
        }
        // do not run aground: hold at the coast and turn away
        if (this.coast && this.coastDist(s.x, s.y) < 300) {
            const c = this.coastY(s.x);
            s.y = this.coast === 'north' ? c + 300 : c - 300;
            s.desired = this.coast === 'north' ? Math.PI / 2 : -Math.PI / 2;
            s.waypoint = null;
        }
        s.wakeT = (s.wakeT || 0) - dt;
        if (s.wakeT <= 0 && s.v > 1) {
            s.wake.push({ x: s.x - Math.cos(s.heading) * s.L / 2, y: s.y - Math.sin(s.heading) * s.L / 2, t: this.time });
            if (s.wake.length > 40) s.wake.shift();
            s.wakeT = 3;
        }
    }

    // -----------------------------------------------------------------------
    // Artillery & ballistics
    // -----------------------------------------------------------------------

    leadPoint(s, target, speed) {
        let px = target.x, py = target.y, T = 0;
        for (let i = 0; i < 3; i++) {
            T = Math.hypot(px - s.x, py - s.y) / speed;
            px = target.x + Math.cos(target.heading) * target.v * T;
            py = target.y + Math.sin(target.heading) * target.v * T;
        }
        return { x: px, y: py, T };
    }

    arcOk(arc, rb) {
        const a = Math.abs(rb);
        if (arc === 'fore') return a <= 150 * DEG;
        if (arc === 'aft') return a >= 30 * DEG;
        return a >= 25 * DEG && a <= 155 * DEG;
    }

    guns(s, dt) {
        const g = s.stats.main;
        let target = s.target ? this.byUid(s.target) : null;
        if (target && !this.canSee(s.side, target)) target = null;   // not visible: no fire
        s.smokeBlocked = !!target && this.smokeBlocks(s, target);
        if (s.smokeBlocked) target = null;                           // behind a smoke screen: no fire
        if (target && s.aimTarget !== target.uid) { s.aimTarget = target.uid; s.aim = 0.35; }
        let aim = null, dist = 0;
        if (target) {
            dist = Math.hypot(target.x - s.x, target.y - s.y);
            aim = this.leadPoint(s, target, g.velocity * 0.6);
            // Target zigzagging: every course change invalidates the shooter's firing solution ("salvo chasing")
            if (target.zigzag && Math.abs(angDiff(target.zigTo ?? target.desired, target.heading)) > 0.05) s.aim = Math.max(0.35, s.aim - 0.008 * dt);
        }
        const turnRate = g.turn_rate * DEG * dt;
        // damage control ties up crew: slower reloading, worse aiming
        const reloadMul = (1 + (1 - s.hp / s.maxHp) * 0.4) * s.mods.reload * (s.dc ? 1.5 : 1);
        // at night an unlit target is hit much less often
        const dcAim = (s.dc ? 0.85 : 1) * (target && !this.isLit(target) ? NIGHT_AIM : 1);
        const ammo = target ? this.ammoFor(s, target, dist) : 'ap';
        s.ammoNow = ammo;
        this.ammoInit(s);
        const maxD = this.fireRange(s, g);
        for (const t of s.turrets) {
            t.reload -= dt;
            t.canFire = false;
            if (t.disabled) continue;
            let want = t.arc === 'aft' ? Math.PI : 0;
            let rb = 0;
            if (aim) {
                rb = angDiff(Math.atan2(aim.y - s.y, aim.x - s.x), s.heading);
                if (this.arcOk(t.arc, rb)) want = rb;
            }
            t.angle += clamp(angDiff(want, t.angle), -turnRate, turnRate);
            if (!aim || dist > g.range || !this.arcOk(t.arc, rb)) continue;
            t.canFire = Math.abs(angDiff(rb, t.angle)) < 2 * DEG;
            if (dist > maxD || s.mainAmmo <= 0) continue;   // fire discipline or out of ammunition
            if (t.canFire && t.reload <= 0) {
                const n = Math.min(s.stats.main_barrels, s.mainAmmo);
                this.fireSalvo(s, t, aim, dist, g, n, s.aim * s.mods.acc * dcAim, ammo);
                this.useAmmo(s, n, g);
                t.reload = g.reload * reloadMul * rand(0.95, 1.05);
                s.aim = Math.min(1.6, s.aim + 0.05);
            }
        }
        // Secondary battery: fires on its own at the nearest visible target in range
        if (s.stats.sec && s.stats.sec_count) {
            s.secReload -= dt;
            if (s.secReload <= 0) {
                const sg = s.stats.sec;
                const foe = this.pickTarget(s);
                if (foe && !this.smokeBlocks(s, foe)) {
                    const d = Math.hypot(foe.x - s.x, foe.y - s.y);
                    const secMax = s.fireMode === 'hold' ? 0 : s.fireMode === 'free' ? sg.range : sg.range * EFFECTIVE_RANGE;
                    // in proportion to structure: shot-up casemates fall silent
                    const n = Math.min(Math.round(Math.ceil(s.stats.sec_count / 2) * s.hp / s.maxHp), s.secAmmo);
                    if (d <= secMax && n > 0) {
                        const lp = this.leadPoint(s, foe, sg.velocity * 0.6);
                        // the secondary battery fires HE shells
                        const secNight = this.isLit(foe) ? 1 : NIGHT_AIM;
                        this.fireSalvo(s, null, lp, d, sg, n, 0.7 * s.mods.acc * (s.dc ? 0.85 : 1) * secNight, 'he');
                        s.secAmmo -= n;
                        s.ammoKg += n * sg.shell_kg;
                    }
                }
                s.secReload = sg.reload * reloadMul;
            }
        }
    }

    // use up the main battery supply; own ships report "low" and "out of ammunition"
    useAmmo(s, n, g) {
        const before = s.mainAmmo;
        s.mainAmmo = Math.max(0, s.mainAmmo - n);
        s.ammoKg += n * g.shell_kg;
        if (s.side !== 'player') return;
        const low = s.mainAmmoMax * LOW_AMMO;
        if (before >= low && s.mainAmmo < low && s.mainAmmo > 0) this.addLog(tr('b.log.ammolow', { name: s.name, n: s.mainAmmo }), 'warn');
        if (before > 0 && s.mainAmmo <= 0) this.addLog(tr('b.log.ammoout', { name: s.name }), 'bad');
    }

    fireSalvo(s, turret, aim, dist, g, barrels, quality, ammo = 'ap') {
        let ox = s.x, oy = s.y;
        if (turret) {
            const off = (0.5 - turret.pos) * s.L;
            ox += Math.cos(s.heading) * off;
            oy += Math.sin(s.heading) * off;
        }
        const len = Math.hypot(aim.x - ox, aim.y - oy) || 1;
        const ux = (aim.x - ox) / len, uy = (aim.y - oy) / len;
        quality *= 0.55 + 0.45 * this.weather.factor;    // haze and fog make aiming harder
        // large ships have larger rangefinders and steadier platforms (destroyer ×0.86 … battleship ×1.2)
        quality *= 0.85 + 0.35 * Math.min(1, s.stats.displacement / 40000);
        const sigmaR = (22 + dist * 0.013) / quality;   // spread in the direction of fire (m)
        const sigmaL = sigmaR * 0.4;                     // sideways spread
        const salvoErr = gauss() * sigmaR * 0.5;         // common error of the salvo
        for (let i = 0; i < barrels; i++) {
            const er = salvoErr + gauss() * sigmaR * 0.6;
            const el = gauss() * sigmaL;
            const x1 = aim.x + ux * er - uy * el;
            const y1 = aim.y + uy * er + ux * el;
            const range = Math.hypot(x1 - ox, y1 - oy);
            this.shells.push({
                x0: ox, y0: oy, x1, y1, t: -i * 0.15, T: range / (g.velocity * 0.6),
                g, range, side: s.side, owner: s.uid, big: g.cal >= 200, penMul: s.mods.pen, ammo,
            });
        }
        s.firedT = 20;
        this.fx.push({ type: 'flash', x: ox, y: oy, t: 0, life: 0.6, size: g.cal });
        sound.gun(g.cal, this.att(ox, oy));
    }

    updateShells(dt) {
        const keep = [];
        for (const sh of this.shells) {
            sh.t += dt;
            if (sh.t < sh.T) { keep.push(sh); continue; }
            const victim = this.ships.find(v => !this.gone(v) && v.side !== sh.side && this.inHull(v, sh.x1, sh.y1, 1));
            if (victim) this.shellHit(sh, victim);
            else {
                this.fx.push({ type: 'splash', x: sh.x1, y: sh.y1, t: 0, life: 2.5, size: sh.g.cal });
                sound.splash(sh.g.cal, this.att(sh.x1, sh.y1));
            }
        }
        this.shells = keep;
    }

    inHull(v, x, y, grow) {
        const dx = x - v.x, dy = y - v.y;
        const c = Math.cos(v.heading), s = Math.sin(v.heading);
        const along = dx * c + dy * s, across = -dx * s + dy * c;
        const a = (v.L / 2) * grow, b = (v.B / 2) * grow;
        return (along * along) / (a * a) + (across * across) / (b * b) <= 1;
    }

    shellHit(sh, v) {
        const g = sh.g, r = sh.range;
        const shooter = this.ships.find(x => x.uid === sh.owner);
        const dx = sh.x1 - v.x, dy = sh.y1 - v.y;
        const along = dx * Math.cos(v.heading) + dy * Math.sin(v.heading);
        const ends = Math.abs(along) > v.L * 0.3;
        const penMul = sh.penMul || 1;

        const deckChance = clamp(Math.pow(r / g.range, 2) * 0.8, 0.04, 0.75);
        const deck = Math.random() < deckChance;
        let armor, pen, zone;
        if (deck) {
            armor = v.stats.deck * v.mods.armor;
            pen = penDeck(g, r) * penMul;
            zone = 'deck';
        } else {
            // Angle of impact: if the target is angled (bow/stern to the enemy), the belt is effectively thicker
            const dir = Math.atan2(sh.y1 - sh.y0, sh.x1 - sh.x0);
            const cosI = Math.abs(Math.sin(angDiff(dir, v.heading)));
            armor = v.stats.belt * v.mods.armor / Math.max(0.25, cosI);
            pen = penBelt(g, r) * penMul;
            zone = 'belt';
        }
        if (ends && !deck) { armor *= 0.35; zone = 'ends'; }
        const he = sh.ammo === 'he';
        if (he) pen = g.pen0 * 0.18 * penMul;   // HE shells only penetrate thin armour

        let dmg = g.damage * rand(0.8, 1.2);
        let result, fireChance = 0;
        if (he) {
            // HE shell: detonates on impact, destroys superstructure and starts fires
            if (pen >= armor) { dmg *= 0.9; result = 'Durchschlag'; fireChance = 0.3; }
            else {
                // Splinter effect: noticeable against thin armour, hardly against thick armour
                dmg *= 0.35 * clamp(pen / Math.max(1, armor), 0.15, 1);
                result = 'Splitterwirkung';
                fireChance = 0.12;
            }
            if (ends) dmg *= 0.6;
        } else if (pen >= armor) {
            if (pen > armor * 4 && v.stats.displacement < 12000 && g.cal >= 203) {
                dmg *= 0.35;
                result = 'Durchschuss ohne Detonation';
            } else {
                result = 'Durchschlag';
            }
            if (ends) dmg *= 0.5;   // Bow and stern: little that is vital, limited damage
            // Belt hit at the waterline: leak
            if (!deck && Math.random() < (ends ? 0.15 : 0.25)) {
                v.leaks++;
                if (v.side === 'player' || (shooter && shooter.side === 'player')) this.addLog(tr('b.log.leak', { name: v.name }), v.side === 'player' ? 'bad' : 'good');
            }
        } else {
            dmg *= 0.08;
            result = 'abgeprallt';
        }
        if (shooter) { shooter.hits++; shooter.dealt += Math.min(dmg, v.hp); v.lastAttacker = shooter.uid; }
        // small HE shells start fires less often (12.7 cm: ×0.42, 20.3 cm: ×0.68, from 30 cm: ×1)
        if (fireChance && Math.random() < fireChance * Math.min(1, g.cal / 300)) {
            if (v.fire <= 0 && (v.side === 'player' || (shooter && shooter.side === 'player'))) {
                this.addLog(tr('b.log.fireonboard', { name: v.name }), v.side === 'player' ? 'bad' : 'good');
            }
            v.fire = Math.max(v.fire, 0) + 30;
        }
        const penetrated = result === 'Durchschlag' || result === 'Durchschuss ohne Detonation';
        this.fx.push({ type: 'hit', x: sh.x1, y: sh.y1, t: 0, life: 1.4, size: g.cal, pen: penetrated });
        sound.hit(g.cal, penetrated, this.att(sh.x1, sh.y1));

        const involved = v.side === 'player' || (shooter && shooter.side === 'player');
        if (result === 'Durchschlag' && g.cal >= 150 && involved && dmg > v.maxHp * 0.03) {
            const what = tr(he ? 'b.log.he' : 'b.log.pen', { cal: calName(g.cal), zone: tr(`b.zone.${zone}`) });
            this.addLog(`${shooter ? shooter.name : '?'} → ${v.name}: ${what} (−${fmt(dmg)})`, v.side === 'player' ? 'bad' : 'good');
        }
        if (result === 'Durchschlag' && (!he || Math.random() < 0.5)) this.critical(v, g, deck, shooter);
        this.damage(v, dmg, shooter);
    }

    critical(v, g, deck, shooter) {
        const roll = Math.random();
        const cls = v.side === 'player' ? 'bad' : 'good';
        // unsafe magazines (magazine > 1, Britain): explode more often and already from 20.3 cm shells
        // (10.12.2026: with x1.5 from 28 cm only, the weakness had no effect in any test battle)
        const mag = v.magazine || 1;
        if (g.cal >= (mag > 1 ? 203 : 280) && roll < (deck ? 0.008 : 0.003) * mag) {
            this.addLog(`💥 ${tr('b.log.magazine', { name: v.name })}`, cls);
            this.fx.push({ type: 'boom', x: v.x, y: v.y, t: 0, life: 4, size: 900 });
            sound.explosion(1.5, this.att(v.x, v.y));
            this.damage(v, v.hp + 1, shooter);
            return;
        }
        if (roll > 0.14) return;
        const kind = Math.floor(Math.random() * (v.stats.torps && (v.tubesOut || 0) < v.stats.torps ? 4 : 3));   // 3: torpedo tubes
        if (kind === 3) return this.tubesHit(v, Math.max(1, Math.round(v.stats.torps / 4)));
        if (kind === 0) {
            const t = v.turrets.filter(x => !x.disabled);
            if (t.length) {
                t[Math.floor(Math.random() * t.length)].disabled = true;
                this.addLog(tr('b.log.turret', { name: v.name }), cls);
            }
        } else if (kind === 1) {
            v.engine = Math.max(0.4, v.engine * 0.8);
            this.addLog(tr('b.log.engine', { name: v.name }), cls);
        } else {
            if (v.fire <= 0) this.addLog(tr('b.log.fireonboard', { name: v.name }), cls);
            v.fire = Math.max(v.fire, 0) + 45;
        }
    }

    damage(v, dmg, shooter) {
        if (v.sunk) return;
        // a sinking by fire or flooding counts for the last attacker
        if (!shooter && v.lastAttacker) shooter = this.ships.find(x => x.uid === v.lastAttacker) || null;
        v.hp -= dmg;
        if (v.hp <= 0) {
            v.hp = 0;
            v.sunk = true;
            v.sunkAt = this.time;
            if (shooter) shooter.kills++;
            // tonnage sunk per ship, coastal batteries do not count
            if (shooter && !v.fixed) shooter.sunkT = (shooter.sunkT || 0) + v.stats.displacement;
            this.fx.push({ type: 'boom', x: v.x, y: v.y, t: 0, life: 3, size: v.L * 2 });
            sound.explosion(Math.min(1.5, v.stats.displacement / 30000 + 0.4), this.att(v.x, v.y));
            const by = shooter ? ` ${tr('b.log.by', { name: shooter.name })}` : '';
            this.addLog(tr(v.fixed ? 'b.log.destroyed' : 'b.log.sunk', { type: tr(`hull.${v.stats.hull}`), name: v.name }) + by, v.side === 'player' ? 'bad' : 'good');
            if (v.flag && this.admiral) this.addLog(`⚑ ${tr('b.log.flagship', { admiral: `${this.admiral.rank} ${this.admiral.name}` })}`, 'bad');
            this.selected.delete(v.uid);
        } else this.wear(v);
    }

    // Wear from damage: the less structure, the more turrets and torpedo tubes fail –
    // below 60 % the turrets start (at 25 % on average just under half), below 50 % the tubes. Coastal batteries
    // and freighters excepted.
    wear(v) {
        if (v.fixed || v.merchant || !v.maxHp) return;
        const frac = v.hp / v.maxHp;
        v.wearR ??= Math.random();   // a fixed random share per ship: on average exactly the target value fails
        const tu = v.turrets.filter(x => !x.disabled);
        const tOut = v.turrets.length - tu.length;
        const tWant = v.turrets.length * clamp((0.6 - frac) / 0.6, 0, 1) * 0.8;
        if (tu.length && tOut < Math.floor(tWant + v.wearR)) {
            tu[Math.floor(Math.random() * tu.length)].disabled = true;
            this.addLog(tr('b.log.turret', { name: v.name }), v.side === 'player' ? 'bad' : 'good');
        }
        if (v.stats.torps) {
            const out = v.tubesOut || 0;
            const want = v.stats.torps * clamp((0.5 - frac) / 0.5, 0, 1) * 0.8;
            if (out < v.stats.torps && out < Math.floor(want + v.wearR)) this.tubesHit(v, Math.max(1, Math.round(v.stats.torps / 4)));
        }
    }

    // torpedo tubes destroyed: their torpedoes are lost
    tubesHit(v, n) {
        v.tubesOut = Math.min(v.stats.torps, (v.tubesOut || 0) + n);
        v.torpsLeft = Math.min(this.torpsLeft(v), v.stats.torps - v.tubesOut);
        this.addLog(tr('b.log.tubes', { name: v.name }), v.side === 'player' ? 'bad' : 'good');
    }

    // -----------------------------------------------------------------------
    // Torpedoes
    // -----------------------------------------------------------------------

    torpsLeft(s) { return s.torpsLeft ?? s.stats.torps; }

    torpedoes(s, dt) {
        if (!s.stats.torps || this.torpsLeft(s) <= 0) return;
        s.torpReload -= dt;
        if (s.torpReload > 0) return;
        const range = TORP_RANGE * s.mods.torp;
        // only at medium range: the supply is enough for two spreads
        let target = null, best = range * 0.65;
        const ordered = s.torpAttack ? this.byUid(s.torpAttack) : null;
        if (ordered) {
            // in an ordered attack fire only at the ordered target
            const d = Math.hypot(ordered.x - s.x, ordered.y - s.y);
            if (d >= best || !this.canSee(s.side, ordered) || this.smokeBlocks(s, ordered)) return;
            target = ordered;
        } else {
            for (const f of this.alive(this.foeSide(s.side))) {
                if (f.fixed || !this.canSee(s.side, f) || this.smokeBlocks(s, f)) continue;   // torpedoes do not run onto land
                const d = Math.hypot(f.x - s.x, f.y - s.y);
                if (d < best) { best = d; target = f; }
            }
        }
        if (!target) return;
        const lp = this.leadPoint(s, target, TORP_SPEED);
        const dir = Math.atan2(lp.y - s.y, lp.x - s.x);
        const rb = Math.abs(angDiff(dir, s.heading));
        if (rb < 35 * DEG || rb > 145 * DEG) return;   // tubes fire abeam
        const n = Math.min(this.torpsLeft(s), Math.max(1, Math.round((s.stats.torps - (s.tubesOut || 0)) / 2)));
        s.torpsLeft = this.torpsLeft(s) - n;
        for (let i = 0; i < n; i++) {
            const spread = (i - (n - 1) / 2) * 2.2 * DEG;
            this.torps.push({ x: s.x, y: s.y, h: dir + spread, left: range, side: s.side, owner: s.uid, mul: s.mods.torp });
        }
        s.torpReload = TORP_RELOAD;
        sound.torpedo(this.att(s.x, s.y));
        if (ordered) {
            // after the attack turn away and gain distance
            s.torpAttack = null;
            const away = Math.atan2(s.y - target.y, s.x - target.x);
            s.waypoint = { x: clamp(s.x + Math.cos(away) * 6000, 500, MAP_W - 500), y: clamp(s.y + Math.sin(away) * 6000, 500, MAP_H - 500) };
            s.auto = false;
            if (s.side === 'player') this.addLog(tr('b.log.turnaway', { name: s.name }), '');
        }
        if (s.side === 'player' || target.side === 'player') {
            const rest = s.side === 'player' ? ` ${s.torpsLeft ? tr('b.left', { n: s.torpsLeft }) : tr('b.allspent')}` : '';
            this.addLog(tr('b.log.torps', { name: s.name, n, target: target.name }) + rest, s.side === 'player' ? '' : 'warn');
        }
    }

    updateTorps(dt) {
        const keep = [];
        for (const t of this.torps) {
            t.x += Math.cos(t.h) * TORP_SPEED * dt;
            t.y += Math.sin(t.h) * TORP_SPEED * dt;
            t.left -= TORP_SPEED * dt;
            if (t.left <= 0 || this.onLand(t.x, t.y)) continue;   // torpedo runs aground
            const v = this.ships.find(x => !this.gone(x) && x.side !== t.side && this.inHull(x, t.x, t.y, 1.05));
            if (!v) { keep.push(t); continue; }
            const shooter = this.ships.find(x => x.uid === t.owner);
            const dmg = TORP_DAMAGE * (t.mul || 1) * rand(0.8, 1.2)
                * (1 - Math.min(v.stats.belt * v.mods.armor, 400) / 400 * 0.35);
            v.engine = Math.max(0.4, v.engine * 0.9);
            v.leaks += 2;   // torpedo hits tear large leaks
            if (shooter) { shooter.hits++; shooter.dealt += Math.min(dmg, v.hp); v.lastAttacker = shooter.uid; }
            this.fx.push({ type: 'boom', x: t.x, y: t.y, t: 0, life: 2.5, size: 250 });
            sound.explosion(0.6, this.att(t.x, t.y));
            this.addLog(tr('b.log.torphit', { name: v.name, dmg: fmt(dmg) }), v.side === 'player' ? 'bad' : 'good');
            this.damage(v, dmg, shooter);
        }
        this.torps = keep;
    }

    // -----------------------------------------------------------------------
    // End of battle
    // -----------------------------------------------------------------------

    checkEnd() {
        if (this.ended) return;
        const warships = side => this.alive(side).filter(s => !s.merchant && !s.fixed);   // coastal batteries do not count
        const type = this.mission.convoy;
        if (!warships('player').length) return this.finish('defeat');
        if (this.checkTimeLimit(type)) return;
        // Auto retreat: if the whole own force is on auto control and clearly inferior (under 35 %
        // of starting strength and under half of the enemy), it breaks off the battle like the "Retreat" button
        if (!this.mission.exercise && this.time > 600 && warships('player').every(s => s.auto)) {
            const own = this.strength('player'), foe = this.strength('enemy');
            if (own < (this.ownStart || own) * 0.35 && own < foe * 0.5) {
                this.addLog(tr('b.log.autoretreat'), 'bad');
                return this.finish('retreat', tr('b.end.autoretreat'));
            }
        }
        // The withdrawing enemy escapes after WITHDRAW_MAX instead of forcing a long pursuit
        if (this.withdraw && warships('enemy').length && this.time - (this.withdrawAt ?? this.time) > WITHDRAW_MAX) {
            for (const s of warships('enemy')) { s.escaped = true; this.selected.delete(s.uid); }
            this.addLog(tr('b.log.foegone'), 'warn');
        }
        // both sides out of ammunition: the forces separate, decided as when the battle time runs out
        const fighting = side => warships(side).some(s => !this.dry(s));
        if (warships('enemy').length && !fighting('player') && !fighting('enemy')) {
            this.addLog(tr('b.log.alldry'), 'warn');
            return this.endByPoints(type);
        }
        if (type === 'escort') {
            // End when no freighter is under way any more or all attackers are sunk
            const m = this.ships.filter(s => s.merchant && s.side === 'player');
            if (!warships('enemy').length) m.filter(s => !this.gone(s)).forEach(s => { s.escaped = true; });
            if (m.some(s => !this.gone(s))) return;
            this.finish(m.filter(s => s.escaped).length >= m.length / 2 ? 'victory' : 'defeat');
        } else if (type === 'landing') {
            // End when no transport is under way any more; without defenders (batteries too) the rest land at once
            const m = this.ships.filter(s => s.merchant && s.side === 'player');
            if (!this.alive('enemy').length) {
                m.filter(s => !this.gone(s)).forEach(s => { s.landed = true; s.v = 0; this.addLog(`⚓ ${tr('b.log.landed', { name: s.name })}`, 'good'); });
            }
            if (m.some(s => !this.gone(s))) return;
            this.finish(m.filter(s => s.landed).length >= m.length / 2 ? 'victory' : 'defeat');
        } else if (type === 'raid') {
            // End when no enemy freighter is under way any more
            const m = this.ships.filter(s => s.merchant && s.side === 'enemy');
            if (m.some(s => !this.gone(s))) return;
            this.finish(m.filter(s => s.sunk).length >= m.length / 2 ? 'victory' : 'defeat');
        } else if (!this.alive('enemy').some(s => !s.fixed)) {
            this.finish('victory');
        }
    }

    // Battle time is limited: after 2 hours the forces separate; it is decided by proportional losses
    checkTimeLimit(type) {
        const limit = BATTLE_LIMIT + (this.mission.convoy === 'landing' ? 30 * 60 : 0);   // landing: 30 min more
        if (!this.limitWarned && this.time >= limit - 15 * 60) {
            this.limitWarned = true;
            this.addLog(tr('b.log.15min'), 'warn');
        }
        if (this.time < limit) return false;
        this.addLog(tr(this.night ? 'b.log.limit.night' : 'b.log.limit'), 'warn');
        return this.endByPoints(type);
    }

    // Decision without destruction: convoy by freighters brought through or sunk, otherwise by losses
    endByPoints(type) {
        if (type === 'landing') {
            // landing: only what has disembarked by then counts
            const all = this.ships.filter(s => s.merchant && s.side === 'player');
            this.finish(all.filter(s => s.landed).length >= all.length / 2 ? 'victory' : 'defeat');
            return true;
        }
        if (type) {
            // convoy: freighters still under way get through
            const m = this.ships.filter(s => s.merchant && !this.gone(s));
            m.forEach(s => { s.escaped = true; });
            const side = type === 'escort' ? 'player' : 'enemy';
            const all = this.ships.filter(s => s.merchant && s.side === side);
            const ok = type === 'escort' ? all.filter(s => s.escaped).length >= all.length / 2 : all.filter(s => s.sunk).length >= all.length / 2;
            this.finish(ok ? 'victory' : 'defeat');
            return true;
        }
        const ownLoss = 1 - this.strength('player') / (this.ownStart || 1);
        const foeLoss = 1 - this.strength('enemy') / (this.foeStart || 1);
        this.finish(foeLoss > ownLoss ? 'victory' : 'retreat', tr(foeLoss > ownLoss ? 'b.end.points' : 'b.end.draw'));
        return true;
    }

    async finish(outcome, word = null) {
        if (this.ended) return;
        this.ended = outcome;
        word ??= tr(`b.end.${outcome}`);
        this.addLog(tr('b.log.end', { word }), outcome === 'victory' ? 'good' : 'bad');
        const report = s => ({ id: s.id, hp: s.hp, hits: s.hits, dealt: s.dealt, kills: s.kills, ammo_kg: Math.round(s.ammoKg || 0), sunk_t: Math.round(s.sunkT || 0) });
        const payload = {
            battle_id: this.id,
            outcome,
            duration: this.time,
            ships: this.ships.filter(s => s.side === 'player' && !s.merchant).map(report),
            foes: this.ships.filter(s => s.side === 'enemy' && !s.fixed).map(report),
            enemies_sunk: this.ships.filter(s => s.side === 'enemy' && !s.fixed && s.sunk).map(s => s.id),
            batteries_destroyed: this.ships.filter(s => s.fixed && s.sunk).length,
            flagship_sunk: this.ships.some(s => s.flag && s.sunk),
            replay: this.finishRecording(),
            merchants_escaped: this.ships.filter(s => s.merchant && s.side === 'player' && (s.escaped || s.landed)).length,
            log: [...this.log].reverse(),
            // for the battle statistics: fire discipline of the lead ship at the end, successful T manoeuvres
            fire_mode: (this.ships.find(s => s.side === 'player' && !s.merchant && !s.sunk) || this.ships.find(s => s.side === 'player'))?.fireMode,
            tcross: this.tCrossed || 0,
        };
        let result = null, error = null;
        try { result = await api('battle/finish', payload); } catch (e) { error = e.message; }
        if (outcome === 'victory') sound.bell();
        this.showResult(outcome, result, error);
    }

    showResult(outcome, result, error) {
        const title = tr(`b.title.${outcome}`);
        const own = this.ships.filter(s => s.side === 'player' && !s.merchant);
        const foes = this.ships.filter(s => s.side === 'enemy' && !s.fixed);
        const forts = this.ships.filter(s => s.fixed);
        const ownMerchants = this.ships.filter(s => s.side === 'player' && s.merchant);
        const row = s => `<tr class="${s.sunk ? 'muted' : ''}">
            <td>${esc(s.name)}</td><td>${tr(`hull.${s.stats.hull}`)}</td>
            <td>${s.sunk ? `<b style="color:var(--bad)">${tr('rep.sunk')}</b>` : s.escaped ? `<span class="muted">${tr('b.escaped')}</span>` : hpBar(s.hp, s.maxHp)}</td>
            <td class="num">${s.hits}</td><td class="num">${fmt(s.dealt)}</td>
            ${s.side === 'player' ? `<td class="num">${result && result.xp[s.name] !== undefined ? `+${result.xp[s.name]}` : '–'}</td>` : ''}</tr>`;
        const cc = result ? result.control_change : 0;
        const box = document.createElement('div');
        box.className = 'b-result';
        // Picture for the outcome (exercise without a picture)
        const bild = result?.exercise ? null : outcome === 'victory' ? (this.mission.convoy === 'landing' ? 'landung' : 'sieg')
            : outcome === 'defeat' ? 'niederlage' : null;
        box.innerHTML = `
            <div class="card">
                ${bild ? `<img class="b-res-bild" src="bilder/ereignisse/${bild}.jpg" alt="">` : ''}
                <h2>${title}</h2>
                <p class="muted" style="text-align:center">${tr('b.res.summary', { min: Math.floor(this.time / 60), n: foes.filter(s => s.sunk).length, of: foes.length })}</p>
                ${(() => {   // Tonnage balance
                    const sunkT = foes.filter(s => s.sunk).reduce((a, s) => a + s.stats.displacement, 0);
                    const lostT = own.filter(s => s.sunk).reduce((a, s) => a + s.stats.displacement, 0);
                    return `<p style="text-align:center">${tr('b.res.tonnage', { sunk: `<b>${fmt(sunkT)} t</b>`, lost: `<b>${fmt(lostT)} t</b>` })}${lostT
                        ? ` · ${tr('b.res.ratio', { r: `<b>${fmt(sunkT / lostT, 1)} : 1</b>` })}` : ''}</p>`;
                })()}
                ${result?.exercise ? `<p style="text-align:center">${tr('b.res.exercise')}</p>` : ''}
                ${result && !result.exercise ? `<p style="text-align:center">${tr('b.res.prize', { money: `<b>${fmt(result.money)} ${cur()}</b>`, steel: `<b>${fmt(result.steel)}</b>` })} ·
                    ${tr('res.prestige')} ${result.prestige >= 0 ? '+' : ''}${result.prestige}
                    ${result.fog_bonus ? `<br><small class="free-ok">${tr('b.res.fogbonus')}</small>` : ''}
                    ${(result.stufe || 1) > 1 ? `<br><small>${tr('stf.res', { n: ['', 'I', 'II', 'III', 'IV', 'V'][result.stufe], r: fmt(result.lohn, 1) })}</small>` : ''}
                    ${result.stufe_neu ? `<br><small class="free-ok">🔓 ${tr('stf.res.neu', { n: ['', 'I', 'II', 'III', 'IV', 'V'][result.stufe_neu] })}</small>` : ''}
                    ${result.admiral ? `<br><small>⚑ ${esc(result.admiral.rank)} ${esc(result.admiral.name)}: ${tr('b.res.admxp', { n: result.admiral.xp })}${result.admiral.promoted ? ` – <b class="free-ok">${tr('b.res.promoted')}</b>` : ''}${result.admiral.wounded ? ` – <b style="color:var(--bad)">${tr('b.res.wounded')}</b>` : ''}</small>` : ''}
                    ${cc ? `<br>${tr('b.res.influence', { region: esc(this.mission.region_name || '') })} <b style="color:var(--${cc > 0 ? 'good' : 'bad'})">${cc > 0 ? '+' : ''}${fmt(cc)} %</b>` : ''}
                    ${result.ammo_cost ? `<br><small>${tr('b.res.ammo', { n: `${fmt(result.ammo_cost)} ${cur()}`, t: fmt(result.ammo_t) })}</small>` : ''}
                    ${result.damaged.length ? `<br><small>${tr('b.res.repair', { list: result.damaged.map(esc).join(', ') })}</small>` : ''}</p>` : ''}
                ${forts.length ? `<p style="text-align:center">${tr('b.res.forts', { n: `<b>${forts.filter(s => s.sunk).length}`, of: `${forts.length}</b>` })}
                    ${result?.batteries ? `<small>(+${fmt(result.batteries * 2500)} ${cur()}, +${result.batteries} ${tr('res.prestige')})</small>` : ''}</p>` : ''}
                ${ownMerchants.length ? `<p style="text-align:center">${tr(this.mission.convoy === 'landing' ? 'b.res.landing' : 'b.res.convoy',
                    { n: `<b>${ownMerchants.filter(s => s.escaped || s.landed).length}`, of: `${ownMerchants.length}</b>` })}</p>` : ''}
                ${error ? `<div class="notice">${tr('b.res.error', { error: esc(error) })}</div>` : ''}
                <h3>${tr('rep.own')}</h3>
                <div class="table-wrap"><table><thead><tr><th>${tr('col.name')}</th><th>${tr('col.type')}</th><th>${tr('col.condition')}</th><th class="num">${tr('rep.col.hits')}</th><th class="num">${tr('rep.col.damage')}</th><th class="num">${tr('rep.col.xp')}</th></tr></thead>
                <tbody>${own.map(row).join('')}</tbody></table></div>
                <h3 style="margin-top:12px">${tr('rep.enemy')}</h3>
                <div class="table-wrap"><table><thead><tr><th>${tr('col.name')}</th><th>${tr('col.type')}</th><th>${tr('col.condition')}</th><th class="num">${tr('rep.col.hits')}</th><th class="num">${tr('rep.col.damage')}</th></tr></thead>
                <tbody>${foes.map(row).join('')}</tbody></table></div>
                <div class="actions" style="justify-content:center"><button class="primary" data-exit>${tr('b.res.back')}</button></div>
            </div>`;
        box.querySelector('[data-exit]').addEventListener('click', () => {
            this.destroy();
            this.onExit(result);
        });
        this.root.appendChild(box);   // over the whole battle screen (on a phone the map is small)
    }

    addLog(text, cls) {
        this.log.unshift({ t: this.time, text, cls });
        if (this.log.length > 400) this.log.pop();
        this.logDirty = true;
    }

    // -----------------------------------------------------------------------
    // Sidebar
    // -----------------------------------------------------------------------

    updateTop() {
        if (this.replayMode) return this.updateReplayTop();
        const r = this.root;
        r.querySelector('[data-b="pause"]').classList.toggle('active', this.paused);
        r.querySelectorAll('[data-b="speed"]').forEach(b =>
            b.classList.toggle('active', !this.paused && Number(b.dataset.i) === this.speedIdx));
        r.querySelector('[data-b="mute"]').textContent = sound.muted ? '🔇' : '🔊';
        const tp = r.querySelector('[data-t="pause"]');
        tp.textContent = this.setup || this.paused ? '▶' : '⏸';
        tp.classList.toggle('active', this.paused && !this.setup);
        r.querySelector('[data-t="order"]').classList.toggle('active', this.orderMode);
        r.querySelector('[data-t="multi"]').classList.toggle('active', this.multiMode);
        r.querySelector('[data-t="follow"]').classList.toggle('active', !!this.followUid);
        r.querySelector('[data-t="help"]').classList.toggle('active', r.classList.contains('help-open'));
    }

    updatePanel() {
        if (!this.replayMode) {
            this.root.querySelector('.clock').textContent = this.setup ? tr('b.clock.setup')
                : tr('b.clock', { t: fmtT(this.time) }) + (this.paused ? ` · ${tr('b.clock.paused')}` : '');
        }
        this.updateTop();   // among other things, camera following can end by dragging the map

        // only rebuild the group bar when it has changed
        const gh = this.groupsHtml();
        const gEl = this.root.querySelector('.b-groups');
        if (gEl.dataset.html !== gh) { gEl.innerHTML = gh; gEl.dataset.html = gh; }

        const sel = this.ships.filter(x => this.selected.has(x.uid) && !x.sunk && this.shown(x));
        const selEl = this.root.querySelector('.b-sel');
        if (!sel.length) {
            selEl.innerHTML = `<h3>${tr('b.sel.none')}</h3><small class="muted">${tr(this.touchUi ? 'b.sel.none.touch' : 'b.sel.none.mouse')}</small>`;
        } else if (sel.length > 1) {
            const own = sel.filter(x => x.side === 'player');
            selEl.innerHTML = `<h3>${tr('b.sel.n', { n: sel.length })}</h3>${this.ordersHtml(own)}`;
        } else {
            selEl.innerHTML = this.shipInfoHtml(sel[0]);
        }

        const list = side => this.ships.filter(x => x.side === side).map(x => {
            const hidden = side === 'enemy' && !this.shown(x);
            const form = x.follow ? ` · ${tr(x.slot ? 'b.abreast' : 'b.line')}` : '';
            return `<div class="row ${this.selected.has(x.uid) ? 'sel' : ''} ${x.sunk ? 'dead' : ''} ${hidden ? 'hidden-ship' : ''}" data-uid="${x.uid}" title="${tr('b.row.tip')}">
                <span class="${side === 'enemy' ? 'enemy' : ''}">${esc(x.name)} <small>${tr(`hull.${x.stats.hull}`)}${form}</small></span>
                ${x.escaped ? `<small style="color:var(--good)">${tr('b.safe')}</small>`
                    : hidden ? `<small class="muted">${tr(x.seen ? 'b.outofsight' : 'b.notsighted')}</small>` : hpBar(x.hp, x.maxHp)}
            </div>`;
        }).join('');
        this.root.querySelector('.b-fleet').innerHTML =
            `<h3>${tr('b.own')}</h3>${list('player')}<h3 style="margin-top:8px">${tr('b.foe')}</h3>${list('enemy')}`;

        if (this.logDirty) {
            this.root.querySelector('.b-log ul').innerHTML = this.log.slice(0, 120).map(l =>
                `<li class="${l.cls || ''}"><time>${fmtT(l.t)}</time>${esc(l.text)}</li>`).join('');
            this.logDirty = false;
        }
    }

    ordersHtml(own) {
        if (!own.length || this.replayMode) return '';   // no orders in the replay
        const order = own[0].order;
        const auto = own.every(s => s.auto || s.follow);
        const inLine = own.some(s => s.follow) || this.ships.some(s => s.follow && own.some(o => o.uid === s.follow));
        const smokers = own.filter(s => this.canSmoke(s));
        const smokeReady = smokers.some(s => s.smokeCd <= 0);
        const form = this.formationOf(own);
        const landing = this.mission.convoy === 'landing' && this.ships.some(s => s.landSpot && !this.gone(s) && s.landT == null)
            ? `<div class="b-orders"><button data-o="landhold" class="${this.landingHold ? 'active' : ''}" title="${tr('b.o.landhold.tip')}">
                ${this.landingHold ? `▶ ${tr('b.o.landgo')}` : `⚓ ${tr('b.o.landhold')}`}</button></div>` : '';
        return `${landing}
            <div class="b-orders">${ORDERS.map(([v, l]) =>
                `<button data-o="speed" data-v="${v}" class="${Math.abs(order - v) < 0.01 ? 'active' : ''}">${tr(l)}</button>`).join('')}</div>
            <div class="b-orders">
                <button data-o="turn" data-v="-45" title="${tr('b.port', { n: 45 })}">⟲ 45°</button>
                <button data-o="turn" data-v="-90" title="${tr('b.port', { n: 90 })}">⟲ 90°</button>
                <button data-o="turn" data-v="90" title="${tr('b.starboard', { n: 90 })}">90° ⟳</button>
                <button data-o="turn" data-v="45" title="${tr('b.starboard', { n: 45 })}">45° ⟳</button>
            </div>
            <div class="b-orders">
                <button data-o="auto" class="${auto ? 'active' : ''}" title="${tr('b.o.auto.tip')}">${tr('b.o.auto')}</button>
                <button data-o="zigzag" class="${own.every(s => s.zigzag) ? 'active' : ''}" title="${tr('b.o.zigzag.tip')}">⚡ ${tr('b.o.zigzag')}</button>
                <button data-o="freetarget" class="${own.every(s => !s.manualTarget) ? 'active' : ''}" title="${tr('b.o.free.tip')}">${tr('b.o.free')}</button>
                <button data-o="center">${tr('b.o.center')}</button>
            </div>
            <div class="b-orders">
                ${own.length > 1 ? `<button data-o="line" class="${form === 'line' ? 'active' : ''}" title="${tr('b.o.line.tip')}">${tr('b.line')}</button>
                    <button data-o="abreast" class="${form === 'abreast' ? 'active' : ''}" title="${tr('b.o.abreast.tip')}">${tr('b.abreast')}</button>` : ''}
                ${own.some(s => s.tCross) ? `<button data-o="tcancel" class="active" title="${tr('b.o.tcancel.tip')}">⊥ ${tr('b.o.trunning')} ✕</button>`
                    : `<button data-o="tcross" title="${tr('b.o.tcross.tip')}">⊥ ${tr('b.o.tcross')}</button>`}
                ${inLine ? `<button data-o="break">${tr('b.o.break')}</button>` : ''}
                ${own.some(s => s.stats.torps > 0 && this.torpsLeft(s) > 0) ? (own.some(s => s.torpAttack)
                    ? `<button data-o="torpcancel" class="active" title="${tr('b.o.torpcancel.tip')}">${tr('b.o.torpcancel')} ✕</button>`
                    : `<button data-o="torp" title="${tr('b.o.torp.tip')}">${tr('b.o.torp')}</button>`) : ''}
                <button data-o="follow" class="${this.followUid ? 'active' : ''}" title="${tr('b.o.follow.tip')}">${tr('b.o.follow')}</button>
                ${smokers.length ? `<button data-o="smoke" ${smokeReady ? '' : 'disabled'} title="${tr('b.o.smoke.tip', { n: SMOKE_DURATION })}">
                    ${tr('b.o.smoke')} ×${smokers.reduce((a, s) => a + s.smokeLeft, 0)}${smokeReady ? '' : ` (${Math.ceil(Math.min(...smokers.map(s => s.smokeCd)))} s)`}</button>` : ''}
            </div>
            ${this.night ? this.nightOrdersHtml(own) : ''}
            <div class="b-orders" title="${tr('b.o.ammo.tip')}">
                <small class="muted">${tr('b.o.ammo')}</small>
                ${[['auto', 'b.dc.auto'], ['ap', 'b.ammo.ap.short'], ['he', 'b.ammo.he.short']].map(([v, l]) =>
                    `<button data-o="ammo" data-v="${v}" class="${own.every(s => s.ammo === v) ? 'active' : ''}">${tr(l)}</button>`).join('')}
            </div>
            <div class="b-orders" title="${tr('b.o.fire.tip', { eff: Math.round(EFFECTIVE_RANGE * 100), save: Math.round(SAVE_RANGE * 100) })}">
                <small class="muted">${tr('b.o.fire')}</small>
                ${[['free', 'b.fire.free'], ['effective', 'b.fire.effective'], ['hold', 'b.fire.hold']].map(([v, l]) =>
                    `<button data-o="fire" data-v="${v}" class="${own.every(s => s.fireMode === v) ? 'active' : ''}">${tr(l)}</button>`).join('')}
            </div>
            <div class="b-orders" title="${tr('b.o.dc.tip')}">
                <small class="muted">${tr('b.o.dc')}</small>
                ${Object.entries(DC_NAMES).map(([v, l]) =>
                    `<button data-o="dc" data-v="${v}" class="${own.every(s => s.dcMode === v) ? 'active' : ''}">${tr(l)}</button>`).join('')}
            </div>`;
    }

    nightOrdersHtml(own) {
        const flarers = own.filter(s => this.canFlare(s));
        const ready = flarers.some(s => s.flareCd <= 0);
        const cd = flarers.length ? Math.ceil(Math.min(...flarers.map(s => s.flareCd))) : 0;
        return `<div class="b-orders">
            <button data-o="light" class="${own.length && own.every(s => s.light) ? 'active' : ''}"
                title="${tr('b.o.light.tip', { km: LIGHT_RANGE / 1000 })}">🔦 ${tr('b.o.light')}</button>
            ${flarers.length ? `<button data-o="flare" ${ready ? '' : 'disabled'}
                title="${tr('b.o.flare.tip', { s: FLARE_LIFE, km: FLARE_RADIUS / 1000 })}">
                ✨ ${tr('b.o.flare')}${ready ? '' : ` (${cd} s)`}</button>` : ''}
        </div>`;
    }

    toggleLight(own) {
        if (!this.night || !own.length) return;
        const on = !own.every(s => s.light);
        own.forEach(s => { s.light = on; s.lightManual = true; });   // from now on the player decides, not auto control
        this.addLog(on ? tr('b.log.lighton', { list: own.map(s => s.name).join(', ') }) : tr('b.log.lightoff'), '');
    }

    orderFlares(own) {
        const fired = own.filter(s => this.canFlare(s) && s.flareCd <= 0).filter(s => { const p = this.flarePoint(s); return this.fireFlare(s, p.x, p.y); });
        if (!fired.length) this.addLog(tr('b.flare.none'), 'warn');
    }

    shipInfoHtml(s) {
        if (this.replayMode) {
            // Replay: only what the recording contains
            const hdgR = ((s.heading / DEG) % 360 + 450) % 360;
            return `<h3>${s.flag ? '⚑ ' : ''}${esc(s.name)} <small>${tr(`hull.${s.stats.hull}`)}${s.side === 'enemy' ? ` · <span style="color:var(--bad)">${tr('b.enemy')}</span>` : ''}</small></h3>
                ${hpBar(s.hp, s.maxHp)}
                <dl class="kv" style="margin-top:6px">
                    <dt>${tr('b.i.struct')}</dt><dd>${fmt(s.hp)} / ${fmt(s.maxHp)}</dd>
                    <dt>${tr('col.speed')}</dt><dd>${fmt(s.v / KN, 1)} kn</dd>
                    <dt>${tr('b.i.course')}</dt><dd>${fmt(hdgR)}°</dd>
                    ${s.sunk ? `<dt style="color:var(--bad)">${tr('col.condition')}</dt><dd>${tr('rep.sunk')}</dd>` : s.fire > 0 ? `<dt style="color:var(--bad)">${tr('b.i.fire')}</dt><dd>🔥</dd>` : ''}
                </dl>
                <small class="muted">${s.stats.main_turrets}×${s.stats.main_barrels} ${calName(s.stats.main.cal)}</small>`;
        }
        const target = s.target ? this.byUid(s.target) : null;
        const tVisible = target && this.canSee(s.side, target);
        const dist = target ? Math.hypot(target.x - s.x, target.y - s.y) : 0;
        const g = s.stats.main;
        const hdg = ((s.heading / DEG) % 360 + 450) % 360;   // 0° = north
        const turretState = t => {
            if (t.disabled) return `<span style="color:var(--bad)">${tr('b.tu.out')}</span>`;
            if (t.reload > 0) return tr('b.tu.reload', { n: Math.ceil(t.reload) });
            if (s.smokeBlocked) return tr('b.tu.smoke');
            if (!tVisible) return tr('b.tu.notarget');
            if (dist > g.range) return tr('b.tu.range');
            if (s.mainAmmo <= 0) return `<span style="color:var(--bad)">${tr('b.tu.noammo')}</span>`;
            if (dist > this.fireRange(s, g)) return s.fireMode === 'hold' ? tr('b.tu.hold') : tr('b.tu.waiting', { km: fmt(this.fireRange(s, g) / 1000, 1) });
            return t.canFire ? `<span style="color:var(--good)">${tr('b.tu.ready')}</span>` : tr('b.tu.training');
        };
        const arcName = { fore: tr('b.arc.fore'), mid: tr('b.arc.mid'), aft: tr('b.arc.aft') };
        const lead = s.follow ? this.byUid(s.follow) : null;
        const view = Math.round(this.weather.factor * s.mods.optics * 100);
        return `
            <h3>${s.flag ? '⚑ ' : ''}${esc(s.name)} <small>${tr(`hull.${s.stats.hull}`)}${s.flag ? ` · ${tr('b.flagship')}` : ''}${s.side === 'enemy' ? ` · <span style="color:var(--bad)">${tr('b.enemy')}</span>` : ''}</small></h3>
            ${hpBar(s.hp, s.maxHp)}
            <dl class="kv" style="margin-top:6px">
                <dt>${tr('b.i.struct')}</dt><dd>${fmt(s.hp)} / ${fmt(s.maxHp)}</dd>
                <dt>${tr('col.crew')}</dt><dd>${s.rank !== undefined ? tr(`rank.${s.rank}`) : '–'}</dd>
                <dt>${tr('col.speed')}</dt><dd>${fmt(s.v / KN, 1)} / ${s.stats.speed} kn</dd>
                <dt>${tr('b.i.course')}</dt><dd>${fmt(hdg)}°${lead ? ` · ${tr('b.i.follows', { name: esc(lead.name) })}` : ''}</dd>
                <dt>${tr('col.armour')}</dt><dd>${s.stats.belt} / ${s.stats.deck} mm</dd>
                <dt>${tr('b.target')}</dt><dd>${target ? `${esc(target.name)} · ${fmt(dist / 1000, 1)} km${tVisible ? '' : ` (${tr('b.outofsight')})`}` : '–'}</dd>
                <dt>${tr('b.i.fc')}</dt><dd>${Math.round(s.aim / 1.6 * 100)} %</dd>
                ${s.side === 'player' && this.fog ? `<dt>${tr('b.i.view')}</dt><dd>${view} %</dd>` : ''}
                ${s.stats.torps ? `<dt>${tr('de.torpedoes')}</dt><dd>${tr('b.i.torps', { n: this.torpsLeft(s), of: s.stats.torps })} · ${!this.torpsLeft(s) ? tr('b.i.spent') : s.torpReload > 0 ? tr('b.tu.reload', { n: Math.ceil(s.torpReload) }) : tr('adm.ready')}${s.torpAttack && this.byUid(s.torpAttack) ? ` · ${tr('b.i.attack', { name: esc(this.byUid(s.torpAttack).name) })}` : ''}${s.tubesOut ? ` · <span style="color:var(--bad)">${tr('b.i.tubesout', { n: s.tubesOut })}</span>` : ''}</dd>` : ''}
                ${s.mainAmmoMax ? `<dt style="${s.mainAmmo < s.mainAmmoMax * LOW_AMMO ? 'color:var(--warn)' : ''}">${tr('b.i.rounds')}</dt><dd>${fmt(s.mainAmmo)} / ${fmt(s.mainAmmoMax)}${s.secAmmoMax ? ` · ${tr('b.i.secrounds', { n: fmt(s.secAmmo) })}` : ''}</dd>` : ''}
                <dt>${tr('b.i.ammo')}</dt><dd>${s.ammo === 'auto' ? `${tr('b.dc.auto')} (${tr(s.ammoNow === 'he' ? 'b.ammo.he.short' : 'b.ammo.ap.short')})` : tr(AMMO_NAMES[s.ammo])}</dd>
                ${s.fire > 0 ? `<dt style="color:var(--bad)">${tr('b.i.fire')}</dt><dd>🔥</dd>` : ''}
                ${s.water > 0.5 || s.leaks ? `<dt style="color:var(--accent)">${tr('b.i.flooding')}</dt><dd>${fmt(s.water)} %${s.leaks ? ` · ${tr(s.leaks > 1 ? 'b.i.leaks' : 'b.i.leak', { n: s.leaks })}` : ''}</dd>` : ''}
                ${s.dc ? `<dt style="color:var(--warn)">${tr('b.i.dc')}</dt><dd>${tr('b.i.active')}</dd>` : ''}
                ${s.smokeT > 0 ? `<dt>${tr('b.o.smoke')}</dt><dd>${tr('b.i.smoking')}</dd>` : ''}
                ${s.engine < 1 ? `<dt style="color:var(--warn)">${tr('b.i.engine')}</dt><dd>${Math.round(s.engine * 100)} %</dd>` : ''}
            </dl>
            <small class="muted">${s.stats.main_turrets}×${s.stats.main_barrels} ${calName(g.cal)}, ${tr('b.i.range', { km: fmt(g.range / 1000, 1) })}</small>
            <ol class="turret-list">${s.turrets.map(t => `<li>${arcName[t.arc]}: ${turretState(t)}</li>`).join('')}</ol>
            ${s.merchant ? `<p class="muted">${tr('b.i.merchant')}</p>`
                : s.side === 'player' ? this.ordersHtml([s]) : ''}`;
    }

    // -----------------------------------------------------------------------
    // Drawing
    // -----------------------------------------------------------------------

    // Night: darken the map, star shells and searchlight beams above
    drawNight(ctx, w, h, sc) {
        ctx.fillStyle = 'rgba(2,6,16,.62)';
        ctx.fillRect(0, 0, w, h);
        ctx.save();
        ctx.globalCompositeOperation = 'lighter';
        for (const f of this.flares) {
            const rise = Math.min(1, f.t / 3), fade = f.t > f.life - 15 ? (f.life - f.t) / 15 : 1;
            const a = 0.22 * rise * fade;
            const p = this.toScreen(f.x, f.y), r = Math.max(8, FLARE_RADIUS * sc);
            const g = ctx.createRadialGradient(p.x, p.y, 0, p.x, p.y, r);
            g.addColorStop(0, `rgba(255,240,200,${a})`);
            g.addColorStop(0.6, `rgba(255,225,170,${a * 0.5})`);
            g.addColorStop(1, 'rgba(255,220,160,0)');
            ctx.fillStyle = g;
            ctx.beginPath(); ctx.arc(p.x, p.y, r, 0, Math.PI * 2); ctx.fill();
            ctx.fillStyle = `rgba(255,250,230,${0.9 * fade})`;   // the flare itself
            ctx.beginPath(); ctx.arc(p.x, p.y, 2.5, 0, Math.PI * 2); ctx.fill();
        }
        for (const s of this.ships) {
            if (!s.light || this.gone(s) || !this.shown(s)) continue;
            const t = s.target ? this.byUid(s.target) : null;
            const dir = t && Math.hypot(t.x - s.x, t.y - s.y) <= LIGHT_RANGE ? Math.atan2(t.y - s.y, t.x - s.x) : s.heading;
            const len = (t && Math.hypot(t.x - s.x, t.y - s.y) <= LIGHT_RANGE ? Math.hypot(t.x - s.x, t.y - s.y) + 300 : LIGHT_RANGE) * sc;
            const p = this.toScreen(s.x, s.y), spread = 2.5 * DEG;
            const g = ctx.createLinearGradient(p.x, p.y, p.x + Math.cos(dir) * len, p.y + Math.sin(dir) * len);
            g.addColorStop(0, 'rgba(255,250,215,.45)');
            g.addColorStop(1, 'rgba(255,250,215,.05)');
            ctx.fillStyle = g;
            ctx.beginPath();
            ctx.moveTo(p.x, p.y);
            ctx.lineTo(p.x + Math.cos(dir - spread) * len, p.y + Math.sin(dir - spread) * len);
            ctx.lineTo(p.x + Math.cos(dir + spread) * len, p.y + Math.sin(dir + spread) * len);
            ctx.closePath();
            ctx.fill();
        }
        ctx.restore();
    }

    // Coast (land with beach line) and minefields (red hatching)
    drawTerrain(ctx, sc) {
        if (this.coast) {
            const edge = this.coast === 'north' ? -30000 : MAP_H + 30000;
            const line = [];
            for (let x = -30000; x <= MAP_W + 30000; x += 400) line.push(this.toScreen(x, this.coastY(x)));
            ctx.beginPath();
            let p = this.toScreen(-30000, edge);
            ctx.moveTo(p.x, p.y);
            for (const q of line) ctx.lineTo(q.x, q.y);
            p = this.toScreen(MAP_W + 30000, edge);
            ctx.lineTo(p.x, p.y);
            ctx.closePath();
            ctx.fillStyle = '#34402f';
            ctx.fill();
            ctx.beginPath();
            line.forEach((q, i) => (i ? ctx.lineTo(q.x, q.y) : ctx.moveTo(q.x, q.y)));
            ctx.strokeStyle = 'rgba(214,196,140,.75)';
            ctx.lineWidth = Math.max(1.5, 150 * sc);
            ctx.stroke();
            ctx.lineWidth = 1;
        }
        for (const m of this.mines) {
            const p = this.toScreen(m.x, m.y), r = m.r * sc;
            ctx.save();
            ctx.beginPath(); ctx.arc(p.x, p.y, r, 0, Math.PI * 2);
            ctx.fillStyle = 'rgba(224,108,95,.08)';
            ctx.fill();
            ctx.clip();
            ctx.strokeStyle = 'rgba(224,108,95,.22)';
            ctx.beginPath();
            for (let d = -r * 2; d < r * 2; d += 10) { ctx.moveTo(p.x + d - r, p.y + r); ctx.lineTo(p.x + d + r, p.y - r); }
            ctx.stroke();
            ctx.restore();
            ctx.strokeStyle = 'rgba(224,108,95,.7)';
            ctx.setLineDash([6, 5]);
            ctx.beginPath(); ctx.arc(p.x, p.y, r, 0, Math.PI * 2); ctx.stroke();
            ctx.setLineDash([]);
            if (r > 22) {
                ctx.fillStyle = 'rgba(240,165,154,.9)';
                ctx.font = '11px Segoe UI, sans-serif';
                ctx.textAlign = 'center';
                ctx.fillText(`✳ ${tr('b.minefield')}`, p.x, p.y + 4);
                ctx.textAlign = 'left';
            }
        }
    }

    // Coastal battery from above: concrete bunker with two twin turrets (coordinates in the rotated system)
    drawBattery(ctx, s, px) {
        const L = s.L * px, B = s.B * px;
        ctx.fillStyle = '#6f716a';
        ctx.strokeStyle = '#c9c4b2';
        ctx.lineWidth = 1;
        ctx.fillRect(-L / 2, -B / 2, L, B);
        ctx.strokeRect(-L / 2, -B / 2, L, B);
        for (const t of s.turrets) {
            const ty = (t.pos - 0.5) * B * 1.2;   // turrets side by side along the coast
            ctx.fillStyle = t.disabled ? '#3a3a38' : '#55504a';
            ctx.beginPath(); ctx.arc(0, ty, Math.max(2.5, B * 0.22), 0, Math.PI * 2); ctx.fill();
            if (t.disabled) continue;
            ctx.strokeStyle = '#2b2a28';
            ctx.lineWidth = Math.max(1, B * 0.06);
            for (const off of [-0.07, 0.07]) {
                const a = t.angle;
                ctx.beginPath();
                ctx.moveTo(-Math.sin(a) * off * B, ty + Math.cos(a) * off * B);
                ctx.lineTo(Math.cos(a) * L * 0.45 - Math.sin(a) * off * B, ty + Math.sin(a) * L * 0.45 + Math.cos(a) * off * B);
                ctx.stroke();
            }
            ctx.lineWidth = 1;
        }
    }

    drawMinimap(ctx, w, h) {
        const r = this.minimapRect();
        const k = r.w / MAP_W;
        const P = (x, y) => ({ x: r.x + x * k, y: r.y + y * k });
        ctx.save();
        ctx.fillStyle = 'rgba(8,24,40,.88)';
        ctx.fillRect(r.x, r.y, r.w, r.h);
        ctx.strokeStyle = 'rgba(208,171,92,.6)';
        ctx.lineWidth = 1;
        ctx.strokeRect(r.x + 0.5, r.y + 0.5, r.w - 1, r.h - 1);
        ctx.beginPath();
        ctx.rect(r.x, r.y, r.w, r.h);
        ctx.clip();
        if (this.coast) {
            ctx.beginPath();
            const edge = this.coast === 'north' ? 0 : MAP_H;
            let q = P(0, edge);
            ctx.moveTo(q.x, q.y);
            for (let x = 0; x <= MAP_W; x += 2000) { q = P(x, this.coastY(x)); ctx.lineTo(q.x, q.y); }
            q = P(MAP_W, edge);
            ctx.lineTo(q.x, q.y);
            ctx.fillStyle = '#3d4a35';
            ctx.fill();
        }
        for (const m of this.mines) {
            const q = P(m.x, m.y);
            ctx.strokeStyle = 'rgba(224,108,95,.8)';
            ctx.beginPath(); ctx.arc(q.x, q.y, Math.max(2, m.r * k), 0, Math.PI * 2); ctx.stroke();
        }
        for (const c of this.smoke) {
            const p = P(c.x, c.y);
            ctx.fillStyle = 'rgba(200,205,212,.35)';
            ctx.beginPath(); ctx.arc(p.x, p.y, Math.max(1.5, this.smokeRadius(c) * k), 0, Math.PI * 2); ctx.fill();
        }
        for (const s of this.ships) {
            if (this.gone(s) || !this.shown(s)) continue;
            const p = P(s.x, s.y);
            const size = s.stats.displacement > 15000 ? 3 : s.stats.displacement > 5000 ? 2.4 : 1.8;
            ctx.fillStyle = s.side === 'player' ? '#8fd0ff' : '#ff8a7a';
            ctx.beginPath(); ctx.arc(p.x, p.y, size, 0, Math.PI * 2); ctx.fill();
            if (this.selected.has(s.uid)) {
                ctx.strokeStyle = '#ffffff';
                ctx.beginPath(); ctx.arc(p.x, p.y, size + 2, 0, Math.PI * 2); ctx.stroke();
            }
        }
        // visible section
        const a = this.toWorld(0, 0), b = this.toWorld(w, h);
        const pa = P(clamp(a.x, 0, MAP_W), clamp(a.y, 0, MAP_H)), pb = P(clamp(b.x, 0, MAP_W), clamp(b.y, 0, MAP_H));
        ctx.strokeStyle = 'rgba(255,255,255,.75)';
        ctx.strokeRect(pa.x, pa.y, pb.x - pa.x, pb.y - pa.y);
        ctx.restore();
    }

    render() {
        const { ctx, w, h } = setupCanvas(this.canvas);
        if (this.followUid) {
            const f = this.byUid(this.followUid);
            if (f) { this.cam.x = f.x; this.cam.y = f.y; } else this.stopFollow();
        }
        this.clampCamera();   // e.g. after the window was resized
        const fl = this.root.querySelector('.b-follow');
        const fs = this.followUid ? this.byUid(this.followUid) : null;
        fl.hidden = !fs;
        if (fs) fl.textContent = `🎥 ${tr('b.follow', { name: fs.name })} – ${tr(this.touchUi ? 'b.follow.touch' : 'b.follow.mouse')}`;
        const sc = this.cam.scale;

        // open sea fills the whole window
        const tl = this.toScreen(0, 0), br = this.toScreen(MAP_W, MAP_H);
        const sea = ctx.createLinearGradient(0, 0, 0, h);
        sea.addColorStop(0, '#123a5a');
        sea.addColorStop(1, '#0d2c46');
        ctx.fillStyle = sea;
        ctx.fillRect(0, 0, w, h);
        // haze/fog
        if (this.weather.factor < 1) {
            ctx.fillStyle = `rgba(185,198,210,${(1 - this.weather.factor) * 0.28})`;
            ctx.fillRect(0, 0, w, h);
        }
        ctx.strokeStyle = 'rgba(208,171,92,.35)';
        ctx.setLineDash([10, 8]);
        ctx.strokeRect(tl.x, tl.y, br.x - tl.x, br.y - tl.y);
        ctx.setLineDash([]);

        // grid every 5 km
        ctx.strokeStyle = 'rgba(255,255,255,.06)';
        ctx.fillStyle = 'rgba(255,255,255,.25)';
        ctx.lineWidth = 1;
        ctx.font = '10px Segoe UI, sans-serif';
        ctx.beginPath();
        for (let x = 0; x <= MAP_W; x += 5000) {
            const p = this.toScreen(x, 0);
            ctx.moveTo(p.x, tl.y); ctx.lineTo(p.x, br.y);
        }
        for (let y = 0; y <= MAP_H; y += 5000) {
            const p = this.toScreen(0, y);
            ctx.moveTo(tl.x, p.y); ctx.lineTo(br.x, p.y);
        }
        ctx.stroke();
        for (let x = 0; x <= MAP_W; x += 10000) {
            const p = this.toScreen(x, 0);
            ctx.fillText(`${x / 1000} km`, p.x + 3, tl.y + 12);
        }
        this.drawTerrain(ctx, sc);
        if (this.night) this.drawNight(ctx, w, h, sc);

        // Wake
        for (const s of this.ships) {
            if (!this.shown(s)) continue;
            for (const wk of s.wake) {
                const age = this.time - wk.t;
                if (age > 120) continue;
                const p = this.toScreen(wk.x, wk.y);
                ctx.fillStyle = `rgba(200,225,245,${0.18 * (1 - age / 120)})`;
                ctx.beginPath();
                ctx.arc(p.x, p.y, Math.max(1, s.B * 0.6 * sc + age * 0.02), 0, Math.PI * 2);
                ctx.fill();
            }
        }

        // Last known positions of enemies that are not visible
        ctx.font = '10px Segoe UI, sans-serif';
        ctx.textAlign = 'center';
        for (const [uid, k] of Object.entries(this.lastKnown.player)) {
            const s = this.byUid(Number(uid));
            if (!s || this.shown(s)) continue;
            const age = this.time - k.t;
            if (age > 120) continue;
            const p = this.toScreen(k.x, k.y);
            const a = 0.6 * (1 - age / 120);
            ctx.strokeStyle = `rgba(240,165,154,${a})`;
            ctx.setLineDash([3, 3]);
            ctx.beginPath(); ctx.arc(p.x, p.y, 9, 0, Math.PI * 2); ctx.stroke();
            ctx.setLineDash([]);
            ctx.fillStyle = `rgba(240,165,154,${a})`;
            ctx.fillText('?', p.x, p.y + 3);
            ctx.fillText(`${k.name} (vor ${Math.round(age)} s)`, p.x, p.y - 13);
        }
        ctx.textAlign = 'left';

        // Convoy destination
        const ex = this.convoyExit || (() => {
            const m = this.ships.find(s => s.merchant && s.exit);
            return m ? { x: m.exit.x, y: m.exit.y, side: m.side } : null;
        })();
        if (ex) {
            const a = this.toScreen(ex.x - 4000, ex.y), b = this.toScreen(ex.x + 4000, ex.y);
            ctx.strokeStyle = ex.side === 'player' ? 'rgba(111,191,115,.7)' : 'rgba(224,108,95,.7)';
            ctx.lineWidth = 2;
            ctx.setLineDash([12, 6]);
            ctx.beginPath(); ctx.moveTo(a.x, a.y); ctx.lineTo(b.x, b.y); ctx.stroke();
            ctx.setLineDash([]);
            ctx.lineWidth = 1;
            ctx.fillStyle = ctx.strokeStyle;
            ctx.font = '11px Segoe UI, sans-serif';
            ctx.textAlign = 'center';
            ctx.fillText(tr(ex.side === 'player' ? 'b.convoy.own' : 'b.convoy.enemy'), (a.x + b.x) / 2, a.y - 6);
            ctx.textAlign = 'left';
        }

        // Landing zone (landing operation) and progress of the disembarking transports
        if (this.landZone) {
            const z = this.landZone, c = this.toScreen(z.x, z.y), e = this.toScreen(z.x + z.r, z.y);
            ctx.strokeStyle = 'rgba(111,191,115,.7)';
            ctx.lineWidth = 2;
            ctx.setLineDash([10, 6]);
            ctx.beginPath(); ctx.ellipse(c.x, c.y, Math.max(8, e.x - c.x), Math.max(5, (e.x - c.x) * 0.45), 0, 0, Math.PI * 2); ctx.stroke();
            ctx.setLineDash([]);
            ctx.lineWidth = 1;
            ctx.fillStyle = ctx.strokeStyle;
            ctx.font = '11px Segoe UI, sans-serif';
            ctx.textAlign = 'center';
            ctx.fillText(tr('b.landing.zone'), c.x, c.y + (this.coast === 'north' ? Math.max(5, (e.x - c.x) * 0.45) + 14 : -Math.max(5, (e.x - c.x) * 0.45) - 6));
            for (const s of this.ships) {
                if (!s.landSpot || s.sunk || (s.landT == null && !s.landed)) continue;
                const p = this.toScreen(s.x, s.y);
                const pct = s.landed ? 100 : Math.min(99, Math.floor((this.time - s.landT) / LAND_TIME * 100));
                ctx.fillText(`⚓ ${pct} %`, p.x, p.y - 12);
            }
            ctx.textAlign = 'left';
        }

        // Formation lines
        ctx.strokeStyle = 'rgba(111,191,115,.35)';
        ctx.setLineDash([2, 4]);
        for (const s of this.ships) {
            if (s.sunk || !s.follow) continue;
            const lead = this.byUid(s.follow);
            if (!lead) continue;
            const a = this.toScreen(s.x, s.y), b = this.toScreen(lead.x, lead.y);
            ctx.beginPath(); ctx.moveTo(a.x, a.y); ctx.lineTo(b.x, b.y); ctx.stroke();
        }
        ctx.setLineDash([]);

        // Selection: range, course, target
        for (const s of this.ships) {
            if (s.sunk || !this.selected.has(s.uid) || !this.shown(s)) continue;
            const p = this.toScreen(s.x, s.y);
            ctx.setLineDash([6, 6]);
            ctx.strokeStyle = s.side === 'player' ? 'rgba(111,191,115,.35)' : 'rgba(224,108,95,.35)';
            ctx.beginPath();
            ctx.arc(p.x, p.y, s.stats.main.range * sc, 0, Math.PI * 2);
            ctx.stroke();
            if (s.waypoint) {
                const q = this.toScreen(s.waypoint.x, s.waypoint.y);
                ctx.strokeStyle = 'rgba(255,255,255,.5)';
                ctx.beginPath(); ctx.moveTo(p.x, p.y); ctx.lineTo(q.x, q.y); ctx.stroke();
                ctx.setLineDash([]);
                ctx.beginPath(); ctx.arc(q.x, q.y, 5, 0, Math.PI * 2); ctx.stroke();
            }
            const ta = s.torpAttack ? this.byUid(s.torpAttack) : null;
            if (ta && this.shown(ta)) {
                const q = this.toScreen(ta.x, ta.y);
                ctx.setLineDash([8, 4]);
                ctx.strokeStyle = 'rgba(120,220,255,.85)';
                ctx.lineWidth = 1.5;
                ctx.beginPath(); ctx.moveTo(p.x, p.y); ctx.lineTo(q.x, q.y); ctx.stroke();
                ctx.lineWidth = 1;
                ctx.setLineDash([]);
                ctx.fillStyle = 'rgba(120,220,255,.95)';
                ctx.font = 'bold 11px Segoe UI, sans-serif';
                ctx.fillText('T', (p.x + q.x) / 2 + 4, (p.y + q.y) / 2 - 4);
            }
            const t = s.target ? this.byUid(s.target) : null;
            if (t && this.shown(t)) {
                const q = this.toScreen(t.x, t.y);
                ctx.setLineDash([3, 5]);
                ctx.strokeStyle = s.manualTarget ? 'rgba(255,120,100,.8)' : 'rgba(255,120,100,.4)';
                ctx.beginPath(); ctx.moveTo(p.x, p.y); ctx.lineTo(q.x, q.y); ctx.stroke();
            }
            ctx.setLineDash([]);
        }

        // Ships
        for (const s of this.ships) {
            const age = s.sunk ? this.time - s.sunkAt : 0;
            if ((s.sunk && age > 40) || s.escaped) continue;
            if (!this.shown(s)) continue;
            const p = this.toScreen(s.x, s.y);
            const px = Math.max(sc, 26 / s.L);   // minimum size so that small ships stay visible
            ctx.save();
            ctx.globalAlpha = s.sunk ? Math.max(0, 0.6 - age / 60) : 1;
            ctx.translate(p.x, p.y);
            ctx.rotate(s.heading);
            if (s.fixed) this.drawBattery(ctx, s, px);
            else drawTopShip(ctx, s, px, s.side === 'player'
                ? { hull: '#8ea5bd', edge: '#dce7f2', deck: '#b8a07c', turret: '#5d6c7b' }
                : { hull: '#a8807a', edge: '#f0c9c2', deck: '#b8a07c', turret: '#6b5552' });
            ctx.restore();
            if (s.sunk) continue;

            if (this.selected.has(s.uid)) {
                ctx.strokeStyle = s.side === 'player' ? '#6fbf73' : '#e06c5f';
                ctx.lineWidth = 1.5;
                ctx.beginPath();
                ctx.arc(p.x, p.y, (s.L / 2) * px + 6, 0, Math.PI * 2);
                ctx.stroke();
            }
            if (s.fire > 0) {
                for (let i = 0; i < 3; i++) {
                    ctx.fillStyle = `rgba(255,${120 + Math.random() * 80 | 0},40,${0.5 + Math.random() * 0.4})`;
                    ctx.beginPath();
                    ctx.arc(p.x + rand(-1, 1) * s.L * px * 0.25, p.y + rand(-1, 1) * 3, 2 + Math.random() * 3, 0, Math.PI * 2);
                    ctx.fill();
                }
            }
            // Name and condition
            const ly = p.y - (s.L / 2) * px * 0.5 - 18;
            ctx.font = '11px Segoe UI, sans-serif';
            ctx.textAlign = 'center';
            ctx.fillStyle = s.side === 'player' ? '#dfe8f2' : '#f3c2ba';
            ctx.fillText(s.flag ? `⚑ ${s.name}` : s.name, p.x, ly);
            const f = s.hp / s.maxHp;
            ctx.fillStyle = 'rgba(0,0,0,.6)';
            ctx.fillRect(p.x - 20, ly + 3, 40, 4);
            ctx.fillStyle = f > 0.6 ? '#6fbf73' : f > 0.3 ? '#e0b54f' : '#e06c5f';
            ctx.fillRect(p.x - 20, ly + 3, 40 * f, 4);
            if (s.water > 0.5) {   // flooding as a blue bar
                ctx.fillStyle = 'rgba(0,0,0,.6)';
                ctx.fillRect(p.x - 20, ly + 8, 40, 3);
                ctx.fillStyle = '#5b9bd5';
                ctx.fillRect(p.x - 20, ly + 8, 40 * Math.min(1, s.water / 100), 3);
            }
            ctx.textAlign = 'left';
        }

        // Smoke screens
        for (const c of this.smoke) {
            const p = this.toScreen(c.x, c.y);
            const r = Math.max(4, this.smokeRadius(c) * sc);
            const a = 0.55 * Math.min(1, c.t / 5) * (c.t > c.life - 30 ? (c.life - c.t) / 30 : 1);
            const g = ctx.createRadialGradient(p.x, p.y, 0, p.x, p.y, r);
            g.addColorStop(0, `rgba(205,210,215,${a})`);
            g.addColorStop(0.7, `rgba(185,190,198,${a * 0.75})`);
            g.addColorStop(1, 'rgba(180,185,195,0)');
            ctx.fillStyle = g;
            ctx.beginPath(); ctx.arc(p.x, p.y, r, 0, Math.PI * 2); ctx.fill();
        }

        // Torpedoes (enemy ones only visible near own ships)
        ctx.lineWidth = 1.5;
        for (const t of this.torps) {
            if (t.side === 'enemy' && !this.alive('player').some(o => Math.hypot(o.x - t.x, o.y - t.y) < 4000)) continue;
            const p = this.toScreen(t.x, t.y);
            const len = Math.max(6, 60 * sc);
            ctx.strokeStyle = t.side === 'player' ? 'rgba(170,230,255,.8)' : 'rgba(255,190,170,.85)';
            ctx.beginPath();
            ctx.moveTo(p.x, p.y);
            ctx.lineTo(p.x - Math.cos(t.h) * len, p.y - Math.sin(t.h) * len);
            ctx.stroke();
        }

        // Shells (with trajectory: shadow on the water, projectile above)
        for (const sh of this.shells) {
            if (sh.t < 0) continue;
            const f = sh.t / sh.T;
            const x = sh.x0 + (sh.x1 - sh.x0) * f, y = sh.y0 + (sh.y1 - sh.y0) * f;
            const p = this.toScreen(x, y);
            const hgt = 4 * Math.min(60, sh.range * sc * 0.18 + 6) * f * (1 - f);
            const size = sh.big ? 2 : 1.2;
            ctx.fillStyle = 'rgba(0,0,0,.35)';
            ctx.beginPath(); ctx.arc(p.x, p.y, size, 0, Math.PI * 2); ctx.fill();
            ctx.fillStyle = sh.ammo === 'he' ? '#ffab5c' : sh.side === 'player' ? '#fff3c4' : '#ffd0b0';
            ctx.beginPath(); ctx.arc(p.x, p.y - hgt, size, 0, Math.PI * 2); ctx.fill();
        }

        // Funnel smoke (below the other effects, drifted by the wind)
        for (const fx of this.fx) {
            if (fx.type !== 'puff') continue;
            const k = fx.t / fx.life;
            const p = this.toScreen(fx.x + this.wind.x * fx.t, fx.y + this.wind.y * fx.t);
            const r = Math.max(1.5, (20 + 110 * k) * fx.size * sc);
            ctx.fillStyle = fx.dark ? `rgba(45,45,50,${0.32 * (1 - k)})` : `rgba(150,155,160,${0.22 * (1 - k)})`;
            ctx.beginPath(); ctx.arc(p.x, p.y, r, 0, Math.PI * 2); ctx.fill();
        }

        // Effects
        for (const fx of this.fx) {
            const p = this.toScreen(fx.x, fx.y);
            const k = fx.t / fx.life;
            if (fx.type === 'splash') {
                const r = Math.max(3, fx.size * 0.12 * sc * 4) * (0.4 + k);
                ctx.strokeStyle = `rgba(230,245,255,${0.8 * (1 - k)})`;
                ctx.lineWidth = 1.5;
                ctx.beginPath(); ctx.arc(p.x, p.y, r, 0, Math.PI * 2); ctx.stroke();
                ctx.fillStyle = `rgba(230,245,255,${0.35 * (1 - k)})`;
                ctx.beginPath(); ctx.arc(p.x, p.y, r * 0.5, 0, Math.PI * 2); ctx.fill();
                // Water column: rises and collapses again
                const rise = Math.sin(Math.PI * Math.min(1, k / 0.7));
                if (rise > 0.02) {
                    const zoomF = clamp(sc * 40, 0.6, 1.4);   // grow with the zoom, but limited
                    const hgt = (4 + fx.size * 0.04) * zoomF * rise;
                    const cw = Math.max(1.2, (1.5 + fx.size * 0.006) * zoomF);
                    const col = ctx.createLinearGradient(0, p.y - hgt, 0, p.y);
                    col.addColorStop(0, `rgba(255,255,255,${0.15 * (1 - k)})`);
                    col.addColorStop(1, `rgba(235,245,255,${0.85 * (1 - k)})`);
                    ctx.fillStyle = col;
                    ctx.beginPath();
                    ctx.ellipse(p.x, p.y - hgt / 2, cw, hgt / 2, 0, 0, Math.PI * 2);
                    ctx.fill();
                }
            } else if (fx.type === 'hit') {
                const r = Math.max(4, fx.size * 0.02) * (0.5 + k);
                ctx.fillStyle = fx.pen ? `rgba(255,160,60,${1 - k})` : `rgba(255,240,200,${0.8 * (1 - k)})`;
                ctx.beginPath(); ctx.arc(p.x, p.y, r, 0, Math.PI * 2); ctx.fill();
            } else if (fx.type === 'flash') {
                ctx.fillStyle = `rgba(255,220,150,${0.9 * (1 - k)})`;
                ctx.beginPath(); ctx.arc(p.x, p.y, Math.max(2, fx.size * 0.012) * (1 + k), 0, Math.PI * 2); ctx.fill();
                ctx.fillStyle = `rgba(160,160,160,${0.3 * (1 - k)})`;
                ctx.beginPath(); ctx.arc(p.x + 4 * k, p.y - 4 * k, 3 + 6 * k, 0, Math.PI * 2); ctx.fill();
            } else if (fx.type === 'boom') {
                const r = Math.max(8, fx.size * sc) * (0.3 + k);
                ctx.fillStyle = `rgba(255,${140 + 80 * (1 - k) | 0},60,${0.85 * (1 - k)})`;
                ctx.beginPath(); ctx.arc(p.x, p.y, r, 0, Math.PI * 2); ctx.fill();
                ctx.fillStyle = `rgba(40,40,40,${0.5 * (1 - k)})`;
                ctx.beginPath(); ctx.arc(p.x, p.y - r * 0.3, r * 0.7, 0, Math.PI * 2); ctx.fill();
            } else if (fx.type === 'marker') {
                ctx.strokeStyle = `rgba(111,191,115,${1 - k})`;
                ctx.lineWidth = 2;
                ctx.beginPath(); ctx.arc(p.x, p.y, 4 + 14 * k, 0, Math.PI * 2); ctx.stroke();
            }
        }

        // Selection box
        if (this.box) {
            const b = this.box;
            ctx.fillStyle = 'rgba(111,191,115,.12)';
            ctx.strokeStyle = 'rgba(111,191,115,.9)';
            ctx.lineWidth = 1;
            ctx.fillRect(Math.min(b.sx, b.ex), Math.min(b.sy, b.ey), Math.abs(b.ex - b.sx), Math.abs(b.ey - b.sy));
            ctx.strokeRect(Math.min(b.sx, b.ex) + 0.5, Math.min(b.sy, b.ey) + 0.5, Math.abs(b.ex - b.sx), Math.abs(b.ey - b.sy));
        }

        this.drawMinimap(ctx, w, h);

        // Scale
        const km = sc * 1000;
        const len = km > 60 ? 1 : km > 12 ? 5 : 10;
        ctx.strokeStyle = 'rgba(255,255,255,.6)';
        ctx.fillStyle = 'rgba(255,255,255,.7)';
        ctx.lineWidth = 1;
        ctx.beginPath();
        ctx.moveTo(w - 20 - len * km, h - 32); ctx.lineTo(w - 20, h - 32);   // above the help line
        ctx.stroke();
        ctx.textAlign = 'right';
        ctx.fillText(`${len} km`, w - 20, h - 38);
        ctx.textAlign = 'left';
    }
}
