// Plays several runs (all nations) with referenz/welt.js and writes every call with result and
// game state to godot/testdaten/welt_faelle.json. welt_test.gd replays the same calls with the same clock and
// the same randomness and compares.
// Usage: node werkzeuge/welt_golden.mjs
import fs from 'fs';
import path from 'path';
import { fileURLToPath } from 'url';
import { uhr, zufallStart, zufallStand } from './umgebung.mjs';
const hier = path.dirname(fileURLToPath(import.meta.url));
const W = await import('../referenz/welt.js');

// own randomness for picking the test steps (not Math.random, that belongs to welt.js)
let gs = 99;
const g = () => { gs = (gs * 1103515245 + 12345) % 2147483648; return gs / 2147483648; };
const gi = (a, b) => a + Math.floor(g() * (b - a + 1));
const gc = arr => arr[Math.floor(g() * arr.length)];

const HULLS = ['dd', 'cl', 'ca', 'bc', 'bb'];
const CALS = [76, 102, 120, 127, 152, 203, 254, 283, 305, 343, 356, 381, 406, 460];

const laeufe = [];
let schritte;
async function ruf(pfad, body = {}, vor = 0) {
    uhr.t += vor;
    let erg;
    try { erg = await W.handle(pfad, body); } catch (e) { erg = { _fehler: e.message }; }
    const stand = await W.saveForUpload();
    schritte.push({ vor, pfad, body, erg, stand, zufall: zufallStand() });
    return erg;
}

function zufallsEntwurf() {
    return { hull: gc(HULLS), displacement: gi(500, 80000), speed: gi(15, 42), main_cal: gc(CALS), main_turrets: gi(0, 6),
        main_barrels: gi(0, 5), sec_cal: gc([0, 76, 102, 127, 152, 200]), sec_count: gi(0, 26), torps: gi(0, 18), belt: gi(0, 520), deck: gi(0, 260) };
}

function bericht(st, bid, outcome) {
    const b = st.battles.find(x => x.id === bid);
    const ships = b.ship_ids.map(id => {
        const s = st.ships.find(x => x.id === id);
        const hp = gc([s.stats.hp, Math.round(s.stats.hp * g()), 0, s.stats.hp]);
        return { id, hp, hits: gi(0, 30), dealt: gi(0, 3000), kills: gi(0, 2), ammo_kg: gi(0, 60000), sunk_t: gi(0, 20000) };
    });
    const n = b.mission.enemies.length;
    const sunk = [...Array(n).keys()].filter(() => g() < 0.5);
    return { battle_id: bid, outcome, ships, enemies_sunk: sunk, foes: [...Array(n).keys()].map(i => ({ id: i, hp: gi(0, 500), hits: gi(0, 9), dealt: gi(0, 900) })),
        duration: gi(300, 5000), log: [{ t: 1, text: 'Feuer eröffnet', cls: 'x' }], flagship_sunk: g() < 0.3, merchants_escaped: gi(0, 6),
        batteries_destroyed: gi(0, 3), fire_mode: 'wirksam', tcross: gi(0, 2) };
}

for (const [lauf, nation] of ['de', 'gb', 'us', 'jp', 'fr', 'it'].entries()) {
    schritte = [];
    zufallStart(1000 + lauf);
    uhr.t = 1_800_000_000 + lauf * 1000;
    const start = { t: uhr.t, saat: 1000 + lauf };
    await ruf('newgame', { nation });
    await ruf('config');
    await ruf('state', {}, 30);
    for (let i = 0; i < 25; i++) await ruf('design/evaluate', { design: zufallsEntwurf() });
    for (const h of HULLS) await ruf('design/suggest', { hull: h, displacement: g() < 0.5 ? gi(500, 80000) : null });
    await ruf('design/save', { name: 'Testentwurf', design: { hull: 'dd', displacement: 1500, speed: 32, main_cal: 102, main_turrets: 3, main_barrels: 1, torps: 4, belt: 10, deck: 5 } });
    await ruf('build', { design_id: 3 });
    await ruf('build', { design_id: 1 }, 5);
    await ruf('upgrade', { building: 'steelworks' }, 60);
    await ruf('upgrade', { building: 'school' }, 10);
    await ruf('research', { key: 'feuerleitung' }, 10);
    await ruf('research', { key: 'kaliber' }, 10);
    await ruf('state', {}, 3 * 3600);
    await ruf('state', {}, 6 * 3600);
    await ruf('dev', { action: 'resources' });
    await ruf('research', { key: 'kaliber' });
    await ruf('state', {}, 13 * 3600);
    await ruf('ship/rename', { id: 1, name: 'Umbenannt' });
    // several battles with random reports
    for (let k = 0; k < 6; k++) {
        let st = await W.saveForUpload();
        if (k === 3) await ruf('dev', { action: 'fleet' });
        if (k === 4) { await ruf('dev', { action: 'stufen', stufe: 3 }); await ruf('dev', { action: 'landing' }); await ruf('dev', { action: 'convoy' }); }
        if (k === 5) { await ruf('dev', { action: 'coast' }); await ruf('dev', { action: 'night' }); await ruf('dev', { action: 'offensive' }); }
        st = await W.saveForUpload();
        const bereit = st.ships.filter(s => s.status === 'bereit').map(s => s.id);
        if (!bereit.length) { await ruf('dev', { action: 'finish' }); continue; }
        const ids = bereit.slice(0, gi(1, Math.min(12, bereit.length)));
        let erg;
        if (k === 2) erg = await ruf('exercise', { ship_ids: ids, enemy: gc([null, 'cl', 'dd']) });
        else {
            const m = gc(st.missions);
            erg = await ruf('battle/start', { mission_id: m.id, ship_ids: ids, fog: g() < 0.3 }, 20);
        }
        if (erg._fehler) continue;
        await ruf('battle/snapshot', { battle_id: erg.battle_id, snapshot: { x: 1 } }, 30);
        st = await W.saveForUpload();
        await ruf('battle/finish', bericht(st, erg.battle_id, gc(['victory', 'victory', 'defeat', 'retreat'])), 600);
        await ruf('battles');
        await ruf('battle/report', { id: erg.battle_id });
        await ruf('state', {}, gi(60, 20000));
    }
    await ruf('missions/refresh');
    await ruf('missions/stufe', { stufe: 2 });
    let st = await W.saveForUpload();
    const s1 = st.ships.find(s => s.status === 'bereit');
    if (s1) {
        await ruf('ship/refit_options', { id: s1.id });
        await ruf('ship/reserve', { id: s1.id });
        await ruf('ship/reserve', { id: s1.id }, 100);
        await ruf('ship/scrap', { id: s1.id }, 100);
    }
    await ruf('dev', { action: 'unlock' });
    await ruf('dev', { action: 'admiral' });
    await ruf('dev', { action: 'year10' });
    await ruf('dev', { action: 'year10' });
    await ruf('dev', { action: 'year10' });
    await ruf('state', {}, 3600);
    await ruf('design/evaluate', { design: { hull: 'bb', displacement: 70000, speed: 26, main_cal: 406, main_turrets: 4, main_barrels: 3, sec_cal: 152, sec_count: 12, torps: 0, belt: 330, deck: 120 } });
    // let the offensive run out
    await ruf('state', {}, 2 * 86400);
    await ruf('state', {}, 2 * 86400);
    await ruf('battle/abort', { battle_id: 99 });
    await ruf('dev', { action: 'quatsch' });
    await ruf('build', { design_id: 999 });
    laeufe.push({ nation, start, schritte });
}
fs.mkdirSync(path.join(hier, '../godot/testdaten'), { recursive: true });
fs.writeFileSync(path.join(hier, '../godot/testdaten/welt_faelle.json'), JSON.stringify(laeufe));
console.log(laeufe.map(l => `${l.nation}: ${l.schritte.length} Schritte, Fehler ${l.schritte.filter(s => s.erg?._fehler).length}`).join('\n'));
