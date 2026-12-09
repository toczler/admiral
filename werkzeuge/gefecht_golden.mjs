// Runs referenz/battle.js without a UI (both sides on auto control) and writes the course of the battle to
// godot/testdaten/gefecht_faelle.json. gefecht_test.gd computes the same battles with the same randomness.
// Usage: node werkzeuge/gefecht_golden.mjs
import fs from 'fs';
import path from 'path';
import { fileURLToPath, pathToFileURL } from 'url';
import { uhr, zufallStart, zufallStand } from './umgebung.mjs';
const hier = path.dirname(fileURLToPath(import.meta.url));
const W = await import('../referenz/welt.js');

// battle.js without imports as a module with stand-ins
let src = fs.readFileSync(path.join(hier, '../referenz/battle.js'), 'utf8');
src = src.replace(/^import .*$/gm, '');
const stub = `
import { t as tr, LOCALE } from '../referenz/i18n.js';
export let gemeldet = null;
const api = async (p, body) => { gemeldet = body; return null; };
const fmt = (n, digits = 0) => Number(n).toLocaleString(LOCALE, { maximumFractionDigits: digits, minimumFractionDigits: digits });
const esc = s => String(s ?? ''); const calName = c => \`\${(c / 10).toLocaleString(LOCALE)} cm\`;
const hpBar = () => ''; const toast = () => {}; const cur = () => 'ℳ';
const drawTopShip = () => {}; const setupCanvas = () => {};
const sound = new Proxy({}, { get: () => () => {} });
`;
fs.mkdirSync(path.join(hier, '../.tmp'), { recursive: true });
const ziel = path.join(hier, '../.tmp/battle_node.mjs');
fs.writeFileSync(ziel, stub + src + '\nexport { Battle };\n');
const B = await import(pathToFileURL(ziel).href);

function bauen(data) {
    const b = Object.create(B.Battle.prototype);
    Object.assign(b, { replayMode: false, id: data.battle_id, mission: data.mission, root: null,
        weather: data.mission.weather || { name: 'Klar', factor: 1 }, fog: !!data.fog, night: !!data.mission.night,
        admiral: data.admiral || null });
    b.admLevel = b.admiral ? b.admiral.level : -1;
    if (b.night) b.fog = true;
    b.flares = [];
    b.buildTerrain();
    Object.assign(b, { paused: false, ended: null, selected: new Set(), visible: { player: new Set(), enemy: new Set() }, lastContact: {}, visT: 0 });
    Object.assign(b, { time: 0, speedIdx: 2, ships: [], shells: [], torps: [], log: [], lastKnown: { player: {}, enemy: {} }, smoke: [], groups: {}, uid: 0 });
    const ranks = Object.fromEntries(data.ships.map(s => [s.id, s.rank || 0]));
    b.spawn(data.ships, 'player', data.tech, ranks);
    b.spawn(b.mission.enemies.map((e, i) => ({ ...e, id: i, hp: e.stats.hp })), 'enemy', b.mission.tech,
        Object.fromEntries(b.mission.enemies.map((e, i) => [i, e.rank || 0])));
    if (b.mission.merchants?.length) b.spawn(b.mission.merchants.map((m, i) => ({ ...m, id: `m${i}`, hp: m.stats.hp })), 'player', {}, {});
    b.arrangeConvoy(); b.enemyBattleLine(); b.spawnBatteries(); b.setupNation(data.nation); b.setupAdmiral();
    b.addLog(tr0('b.log.begin', { title: b.mission.title, region: b.mission.region_name || tr0('b.unknown'), weather: b.weather.name }), 'warn');
    b.fx = [];
    b.wind = { x: a(-3, 3), y: a(-3, 3) };
    const first = b.ships.find(s => s.side === 'player' && !s.sunk && !s.merchant);
    if (first) b.selected.add(first.uid);
    b.updateVisibility();
    b.setup = true; b.paused = true;
    b.updateTop = () => {}; b.showResult = () => {}; b.att = () => 1;
    return b;
}
const { t: tr0 } = await import('../referenz/i18n.js');
const a = (x, y) => x + Math.random() * (y - x);
const zustand = b => ({ t: b.time, n: b.log.length, s: b.ships.map(s => [s.x, s.y, s.heading, s.hp, s.v, s.sunk ? 1 : 0]) });

const faelle = [];
uhr.t = 1_800_000_000;
zufallStart(4242);
await W.handle('newgame', { nation: 'de' });
await W.handle('dev', { action: 'resources' });
const plaene = [
    ['normal', null], ['fleet', null], ['night', null], ['coast', null], ['landing', null], ['convoy', 'escort'], ['convoy', 'raid'],
    ['exercise', null], ['fleet', 'nebel'], ['unlock', null], ['offensive', null], ['normal', 'nebel'],
];
for (const [i, [art, extra]] of plaene.entries()) {
    if (art === 'fleet') await W.handle('dev', { action: 'fleet' });
    if (art === 'unlock') { await W.handle('dev', { action: 'unlock' }); await W.handle('dev', { action: 'fleet' }); }
    if (['night', 'coast', 'landing', 'offensive'].includes(art)) { try { await W.handle('dev', { action: art }); } catch { /* ignore */ } }
    if (art === 'convoy') await W.handle('dev', { action: 'convoy' });
    await W.handle('dev', { action: 'finish' });
    const st = await W.saveForUpload();
    const ids = st.ships.filter(s => s.status === 'bereit').map(s => s.id).slice(0, 12);
    let m = st.missions[st.missions.length - 1];
    if (art === 'convoy') m = st.missions.find(x => x.data.convoy === extra) || m;
    if (art === 'offensive') m = st.missions.find(x => x.data.defense) || m;
    if (art === 'landing') m = st.missions.find(x => x.data.convoy === 'landing') || m;
    if (art === 'night') m = st.missions.find(x => x.data.night) || m;
    let data;
    try {
        data = art === 'exercise' ? await W.handle('exercise', { ship_ids: ids }) : await W.handle('battle/start', { mission_id: m.id, ship_ids: ids });
    } catch (e) { console.log(art, 'übersprungen:', e.message); continue; }
    data.fog = extra === 'nebel';
    const saat = 7000 + i;
    zufallStart(saat);
    const b = bauen(JSON.parse(JSON.stringify(data)));
    b.startFight();
    const frames = [zustand(b)];
    let n = 0;
    while (!b.ended && n < 40000) { b.step(0.1); n++; if (n % 100 === 0) frames.push(zustand(b)); }
    frames.push(zustand(b));
    faelle.push({ art, data, saat, schritte: n, frames, payload: { ...B.gemeldet, replay: undefined, log: B.gemeldet?.log?.slice(0, 30) }, zufall: zufallStand() });
    console.log(`${art}${extra ? '/' + extra : ''}: ${n} Schritte (${Math.round(b.time / 60)} min), ${b.ended}, Schiffe ${b.ships.length}`);
    // Finish the battle in the world so the ships are free again
    await W.handle('battle/abort', { battle_id: data.battle_id });
}
fs.mkdirSync(path.join(hier, '../godot/testdaten'), { recursive: true });
fs.writeFileSync(path.join(hier, '../godot/testdaten/gefecht_faelle.json'), JSON.stringify(faelle));
