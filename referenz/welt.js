// Game world: economy, design, shipyard, research, missions, campaign, battle evaluation.
// Runs completely in the browser; the game state lives in IndexedDB (fallback: localStorage).
// Progress while away is computed from the clock when the game is opened (tick).
// Language: messages, biographies and service records are stored as keys with values
// and translated only when shown; fixed data texts (sea areas, research …) via tx().

import { t as tr, tx, render, LOCALE } from './i18n.js';

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------

const params = new URLSearchParams(location.search);
export const GAME_SPEED = Math.max(0.1, Number(params.get('tempo')) || 1);   // ?tempo=10 for testing
export const TEST_MODE = params.has('test') || ['localhost', '127.0.0.1'].includes(location.hostname);
// test helpers also for test and admin accounts of the browser version (set by the account module from the account status)
let devAllowed = TEST_MODE;
export const allowDev = on => { devAllowed = TEST_MODE || !!on; };
// With ?test=1 a separate test save game – so the test helpers never change the real game.
// Every number (or short word) is its own slot: ?test=2, ?test=3 …; ?test without a value = slot 1
export const TEST_SAVE = params.has('test')
    ? (String(params.get('test')).toLowerCase().replace(/[^a-z0-9]/g, '').slice(0, 12) || '1') : null;
const SAVE_VERSION = 2;   // 2: long-term economy (unlocks, build times) – older saves start anew

class GameError extends Error {}

// ---------------------------------------------------------------------------
// Game data
// ---------------------------------------------------------------------------

const HULLS = {
    dd: { name: 'Zerstörer', min_t: 600, max_t: 2800, length: 118, lb: 10.5, struct: 0.32, speed: [26, 40], max_cal: 152, min_cal: 76,
        turrets: [1, 5], barrels: [1, 2], sec: [0, 0], sec_cal: 0, torps: [0, 16], belt_max: 25, deck_max: 20 },
    cl: { name: 'Leichter Kreuzer', min_t: 2500, max_t: 11000, length: 190, lb: 9.8, struct: 0.38, speed: [24, 37], max_cal: 152, min_cal: 102,
        turrets: [2, 5], barrels: [1, 3], sec: [0, 8], sec_cal: 127, torps: [0, 12], belt_max: 120, deck_max: 60 },
    ca: { name: 'Schwerer Kreuzer', min_t: 7000, max_t: 20000, length: 210, lb: 9.3, struct: 0.37, speed: [24, 35], max_cal: 254, min_cal: 152,
        turrets: [2, 5], barrels: [1, 3], sec: [0, 12], sec_cal: 127, torps: [0, 12], belt_max: 200, deck_max: 100 },
    bc: { name: 'Schlachtkreuzer', min_t: 16000, max_t: 50000, length: 265, lb: 8.4, struct: 0.34, speed: [25, 34], max_cal: 406, min_cal: 254,
        turrets: [2, 5], barrels: [1, 4], sec: [0, 20], sec_cal: 152, torps: [0, 8], belt_max: 350, deck_max: 150 },
    bb: { name: 'Schlachtschiff', min_t: 16000, max_t: 75000, length: 270, lb: 7.0, struct: 0.36, speed: [18, 32], max_cal: 460, min_cal: 254,
        turrets: [2, 5], barrels: [1, 4], sec: [0, 24], sec_cal: 152, torps: [0, 4], belt_max: 500, deck_max: 250 },
};
const HULL_ORDER = ['dd', 'cl', 'ca', 'bc', 'bb'];
const CALIBERS = [76, 102, 120, 127, 152, 203, 254, 283, 305, 343, 356, 381, 406, 460];

// Turret positions: share of the length from the bow, arc of fire, superfiring
const TURRET_LAYOUTS = {
    1: [[0.22, 'fore', false]],
    2: [[0.22, 'fore', false], [0.80, 'aft', false]],
    3: [[0.20, 'fore', false], [0.30, 'fore', true], [0.80, 'aft', false]],
    4: [[0.20, 'fore', false], [0.30, 'fore', true], [0.70, 'aft', true], [0.80, 'aft', false]],
    5: [[0.17, 'fore', false], [0.27, 'fore', true], [0.52, 'mid', false], [0.72, 'aft', true], [0.83, 'aft', false]],
};

const SHIPYARD_MAX_T = [0, 12000, 25000, 40000, 55000, 80000];   // per shipyard level (start: level 1)
const MAX_SORTIE = 12;            // at most this many warships per side and battle
const UPKEEP_PER_T = 0.0015;      // upkeep in ℳ per minute and ton (reserve: 25 %)
const RESERVE_FACTOR = 0.25;
const ACTIVATION_MIN = 60;
const REFIT_COST = 0.5;
const REPAIR_FACTOR = 0.3;        // repair: share of the build time for a total loss
// completion messages per status: key and values (see addEvent)
const TIMED_STATUS = {
    bau: (s, r) => ['ev.launched', { type: { k: `hull.${s.hull}` }, name: r.name }],
    reparatur: (s, r) => ['ev.repaired', { name: r.name }],
    munition: () => null,   // Rearming: no message of its own, the ship is simply ready afterwards
    umbau: (s, r) => ['ev.refitted', { name: r.name, design: r.design_name }],
    aktivierung: (s, r) => ['ev.reactivated', { name: r.name }],
};
// economy designed for 2–3 months of play
const STEEL_PER_LEVEL = 8;        // t of steel per minute and steelworks level
const BASE_INCOME = 150;          // ℳ per minute
const PRESTIGE_INCOME = 1;        // ℳ per minute and point of prestige
const PRIZE_PER_T = 0.8;          // bounty per enemy ton sunk
const VICTORY_PER_T = 0.5;        // victory bounty per ton of the enemy force
const AMMO_PRICE_PER_KG = 0.02;   // ammunition resupply per kg of shells fired
const MAX_LEVEL = { steelworks: 10, shipyard: SHIPYARD_MAX_T.length - 1, docks: 5, school: 5, lab: 5 };
// Sailors: the naval school trains them, every ship needs a crew
const SAILORS_PER_LEVEL = 1;      // sailors per minute and school level
const START_SAILORS = 600;
const RESCUED = 1 / 3;            // share of the crew rescued when a ship sinks
const crewFor = disp => Math.round((40 + disp * 0.03) / 10) * 10;

// Unlocks: every level has its own cost, duration (minutes) and needs prestige from battles
const HULL_UNLOCKS = [
    { label: 'Schwerer Kreuzer', hull: 'ca', money: 60000, minutes: 12 * 60, prestige: 30, year: 1900 },
    { label: 'Schlachtkreuzer', hull: 'bc', money: 250000, minutes: 3 * 1440, prestige: 150, year: 1908 },
    { label: 'Schlachtschiff', hull: 'bb', money: 500000, minutes: 6 * 1440, prestige: 400, year: 1906 },
];
const BASE_HULLS = ['dd', 'cl'];
const BASE_MAX_CAL = 152;
const CALIBER_UNLOCKS = [
    { label: '20,3 cm', cal: 203, money: 40000, minutes: 8 * 60, prestige: 10, year: 1900 },
    { label: '25,4 cm', cal: 254, money: 90000, minutes: 18 * 60, prestige: 40, year: 1900 },
    { label: '28,3 und 30,5 cm', cal: 305, money: 160000, minutes: 36 * 60, prestige: 100, year: 1904 },
    { label: '34,3 und 35,6 cm', cal: 356, money: 260000, minutes: 60 * 60, prestige: 220, year: 1910 },
    { label: '38,1 cm', cal: 381, money: 380000, minutes: 84 * 60, prestige: 350, year: 1913 },
    { label: '40,6 cm', cal: 406, money: 520000, minutes: 6 * 1440, prestige: 500, year: 1920 },
    { label: '46 cm', cal: 460, money: 700000, minutes: 8 * 1440, prestige: 700, year: 1937 },
];

const TECHS = {
    schiffstypen: { name: 'Schiffstypen', desc: 'Schaltet größere Schiffstypen frei', kind: 'Freischaltung', levels: HULL_UNLOCKS },
    kaliber: { name: 'Geschützkaliber', desc: 'Schaltet größere Kaliber für die Hauptartillerie frei', kind: 'Freischaltung', levels: CALIBER_UNLOCKS },
    feuerleitung: { name: 'Feuerleitung', desc: '+8 % Treffgenauigkeit je Stufe', kind: 'Gefecht' },
    geschuetze: { name: 'Geschütztechnik', desc: '+5 % Durchschlag und −4 % Nachladezeit je Stufe', kind: 'Gefecht' },
    panzerstahl: { name: 'Panzerstahl', desc: '+6 % Schutzwirkung der Panzerung je Stufe', kind: 'Gefecht' },
    torpedos: { name: 'Torpedotechnik', desc: '+12 % Torpedoreichweite und -wirkung je Stufe', kind: 'Gefecht' },
    optik: { name: 'Optik & Entfernungsmesser', desc: '+8 % Sichtweite je Stufe', kind: 'Gefecht' },
    maschinenbau: { name: 'Maschinenbau', desc: '−6 % Maschinengewicht je Stufe', kind: 'Konstruktion' },
    rumpfbau: { name: 'Rumpfbau', desc: '−3 % Rumpfgewicht je Stufe', kind: 'Konstruktion' },
};
const TECH_MAX = 5;
for (const t of Object.values(TECHS)) t.max = t.levels ? t.levels.length : TECH_MAX;

// What the state of the unlocks allows (also applies to the enemies)
const allowedHulls = tech => [...BASE_HULLS, ...HULL_UNLOCKS.slice(0, tech.schiffstypen || 0).map(u => u.hull)];
const maxCaliber = tech => (tech.kaliber || 0) ? CALIBER_UNLOCKS[Math.min(tech.kaliber, CALIBER_UNLOCKS.length) - 1].cal : BASE_MAX_CAL;
const BATTLE_TECHS = ['feuerleitung', 'geschuetze', 'panzerstahl', 'torpedos', 'optik'];

const RANKS = [[0, 'Grün'], [100, 'Geübt'], [250, 'Erfahren'], [500, 'Veteran'], [900, 'Elite']];
const WEATHER = [['Klar', 1.0, 4], ['Leichter Dunst', 0.82, 3], ['Diesig', 0.65, 2], ['Nebel', 0.45, 1]];

const REGIONS = {
    heimat: { name: 'Heimatgewässer', x: 800, y: 470, income: 0, home: 'player', start: 100, nb: ['kueste', 'ostsee', 'skagerrak'] },
    ostsee: { name: 'Westliche Ostsee', x: 930, y: 360, income: 25, start: 70, nb: ['heimat', 'skagerrak'] },
    kueste: { name: 'Helgoländer Bucht', x: 650, y: 480, income: 30, start: 65, nb: ['heimat', 'dogger', 'skagerrak'] },
    skagerrak: { name: 'Skagerrak', x: 770, y: 280, income: 35, start: 45, nb: ['heimat', 'ostsee', 'kueste', 'nordsee'] },
    dogger: { name: 'Doggerbank', x: 500, y: 410, income: 40, start: 35, nb: ['kueste', 'nordsee', 'kanal'] },
    nordsee: { name: 'Nördliche Nordsee', x: 580, y: 240, income: 45, start: 25, nb: ['skagerrak', 'dogger', 'shetland', 'nordmeer'] },
    kanal: { name: 'Ärmelkanal', x: 370, y: 530, income: 50, start: 15, nb: ['dogger', 'atlantik'] },
    shetland: { name: 'Shetland-Passage', x: 400, y: 130, income: 45, start: 15, nb: ['nordsee', 'nordmeer', 'atlantik'] },
    nordmeer: { name: 'Nordmeer', x: 700, y: 80, income: 35, start: 25, nb: ['nordsee', 'shetland'] },
    atlantik: { name: 'Feindliche Heimatgewässer', x: 170, y: 330, income: 100, home: 'enemy', start: 0, nb: ['kanal', 'shetland'] },
};
const CONTROL_THRESHOLD = 60;
const MISSION_VERSION = 6;   // 5: coast, minefields, coastal batteries; 6: new reload times

// Terrain per sea area: coast at the north or south edge of the battle map, number of minefields
const TERRAIN = {
    ostsee: { coast: 'south', mines: 2 },
    kueste: { coast: 'south', mines: 3 },
    skagerrak: { coast: 'north', mines: 2 },
    dogger: { coast: null, mines: 1 },
    nordsee: { coast: null, mines: 0 },
    kanal: { coast: 'north', mines: 3 },
    shetland: { coast: 'north', mines: 1 },
    nordmeer: { coast: 'south', mines: 0 },
    atlantik: { coast: 'north', mines: 3 },
};
const BATTERY_NAMES = ['Fort Duncan', 'Fort Albert', 'Battery Grange', 'Fort Rowner', 'Battery Langdon', 'Fort Victoria'];
// Admirals: lead the force, gain experience, improve auto control with their rank
const ADMIRAL_RANKS = [[0, 'Kommodore', 'Kom.'], [150, 'Konteradmiral', 'KAdm.'], [400, 'Vizeadmiral', 'VAdm.'],
    [800, 'Admiral', 'Adm.'], [1500, 'Großadmiral', 'GAdm.']];
// Effect per rank: fire control and battle drill of the whole force (+4 % hits, −3 % reload time per rank)
const admiralSkillRef = l => ({ k: 'adm.skill', p: { acc: 4 * l, reload: 3 * l } });
const admiralSkills = level => (level ? [render('adm.skill', admiralSkillRef(level).p)] : []);
const ADMIRAL_NAMES = ['Albrecht Brandt', 'Friedrich Kessler', 'Otto Landmann', 'Karl Wendhausen', 'Wilhelm Sternberg',
    'Heinrich Vollmer', 'Ernst Rahden', 'Paul Treskow'];
const ADMIRAL_AT_PRESTIGE = [0, 60, 200];   // from this prestige on another admiral is appointed
const WOUND_HOURS = 12;                     // time out when the admiral is wounded as the flagship sinks
const admiralLevel = xp => ADMIRAL_RANKS.reduce((lvl, [need], i) => (xp >= need ? i : lvl), 0);

// Grace period and help
const EASE_FROM = 30, EASE_TO = 150, EASE_MIN = 0.69;   // enemy strength ×0.69 up to prestige 30, then rising to ×1 at 150
const easeIn = () => EASE_MIN + (1 - EASE_MIN) * clamp((S.player.prestige - EASE_FROM) / (EASE_TO - EASE_FROM), 0, 1);
const EMERGENCY_EVERY = 24 * 3600;   // emergency programme at most once a day (seconds)
const FOG_BONUS = 0.25, FOG_PRESTIGE = 2;   // bonus for a victory with limited visibility (fog of war or night)
const NIGHT_CHANCE = 0.25;    // share of missions at night
// Rearming after battle: refilling the full main battery magazine takes REARM_MIN
// minutes, in proportion to use; every naval school level (better trained sailors) saves 10 %
const REARM_MIN = 60;
const rearmRounds = cal => (cal >= 280 ? 100 : cal >= 200 ? 150 : cal >= 120 ? 200 : 220);   // like roundsPerBarrel in battle.js
function rearmSeconds(stats, ammoKg) {
    const full = rearmRounds(stats.main.cal) * stats.main_turrets * stats.main_barrels * stats.main.shell_kg;
    const frac = full > 0 ? clamp(ammoKg / full, 0, 1) : 0;
    return frac * REARM_MIN * 60 * (1 - 0.1 * (S.player.school - 1)) / GAME_SPEED;
}
// Decorations by tonnage sunk, deliberately invented – real decorations were never given by tonnage;
// thresholds multiplied by five (after 6 battles the Golden Anchor was almost reached)
const ORDEN = [[100000, 'Bronzener Anker', 5], [250000, 'Silberner Anker', 10], [500000, 'Goldener Anker', 15],
    [1000000, 'Goldener Anker mit Eichenlaub', 20], [2000000, 'Großkreuz der Admiralität', 30]];
// Mission levels: selectable I–V. Higher level = stronger enemy (feind × fleet strength), but more
// prize money, steel and prestige (lohn) and more experience (half the surcharge). STUFE_SIEGE victories
// on the highest unlocked level unlock the next one.
const STUFEN = [null, { feind: 1, lohn: 1 }, { feind: 1.25, lohn: 1.4 }, { feind: 1.5, lohn: 1.9 }, { feind: 1.8, lohn: 2.6 }, { feind: 2.2, lohn: 3.5 }];
const STUFE_MAX = 5, STUFE_SIEGE = 3;
const stufeOf = m => clamp(Math.round(m?.stufe || 1), 1, STUFE_MAX);
// Research establishment: every level above 1 shortens new research by 10 %
const LAB_STEP = 0.1;
const labFactor = () => 1 - LAB_STEP * ((S.player.lab || 1) - 1);
const BATTERY_PRIZE = 2500;   // ℳ per destroyed coastal battery (plus 1 prestige)
// Landing operation: transports bring troops to an enemy coast
const LANDING_PRIZE = 4000;   // ℳ per transport that has disembarked
const LANDING_CHANCE = 0.25;  // share of missions in enemy-held coastal areas
const LANDING_CONTROL = 40;   // influence for a successful landing (otherwise +25 for a victory)

// Coastal battery: fixed, two twin turrets, concrete instead of armour steel
function batteryStats(cal) {
    const main = gunStats(cal);
    return {
        hull: 'kb', hull_name: 'Küstenbatterie', displacement: 5000, length: 80, beam: 50, speed: 0, shp: 0,
        hp: 500 + cal, belt: Math.round(cal * 0.9), deck: Math.round(cal * 0.4),
        main, main_turrets: 2, main_barrels: 2, main_guns: 4,
        turrets: [{ pos: 0.3, arc: 'fore', superfiring: false }, { pos: 0.7, arc: 'fore', superfiring: false }],
        sec: null, sec_count: 0, torps: 0, broadside_kg: Math.round(4 * main.shell_kg), turn_rate: 0,
        weights: {}, cost: 0, steel: 0, crew: 0, build_min: 0, fixed: true,
    };
}
const OFFENSIVE_EVERY = 24 * 60;      // minutes: once a day (÷ GAME_SPEED, ±20 %)
const OFFENSIVE_DEADLINE = 12 * 60;   // minutes until the deadline
const OFFENSIVE_LOSS = 25;

const MERCHANT_NAMES = ['Hansa-Stern', 'Elise Woermann', 'Kap Arkona', 'Nordland', 'Marie Rickmers', 'Bremerhaven',
    'Emden', 'Lübeck', 'Ostfriesland', 'Seestern', 'Glückauf', 'Hamburg', 'Westerland', 'Rostock'];
const ENEMY_MERCHANT_NAMES = ['City of Leeds', 'Clan Macleod', 'Port Elliot', 'Sutherland', 'Baron Ardrossan',
    'Ocean Pride', 'Cardiff Trader', 'King Malcolm', 'Silverbelle', 'Dunvegan Castle'];

// ---------------------------------------------------------------------------
// Nations: selectable for a new game, two opponents each share a map from opposite directions.
// Theatres: North Sea (DE/GB), Pacific (USA/Japan), Mediterranean (France/Italy) – same
// connections between sea areas, own names, own weather. Strengths/weaknesses via the same knobs:
// armor (armour effect), build (build time), magazine (magazine explosion), income (state budget),
// acc (hits), reload (reload time), torp (torpedo range and effect), optics (visibility)
// ---------------------------------------------------------------------------

const THEATRES = {
    nordsee: { id: 'nordsee', name: 'Nordsee', desc: 'Raue See, oft Dunst und Nebel', weather: [4, 3, 2, 1], sea: ['17476b', '0b2236'] },
    pazifik: { id: 'pazifik', name: 'Pazifik', desc: 'Weite Wasser, meist klare Sicht', weather: [7, 3, 1, 0.4], sea: ['145a85', '08243f'] },
    mittelmeer: { id: 'mittelmeer', name: 'Mittelmeer', desc: 'Ruhige See, fast immer klar', weather: [8, 3, 0.8, 0.2], sea: ['1a6a8f', '0a2a45'] },
};

const NATIONS = {
    de: {
        id: 'de', name: 'Deutsches Kaiserreich', short: 'Deutschland', navy: 'Kaiserliche Marine', flag: '🇩🇪',
        currency: 'ℳ', currencyName: 'Mark', theatre: 'nordsee', rival: 'gb',
        ownMerchants: MERCHANT_NAMES, admirals: ADMIRAL_NAMES,
        forts: ['Batterie Hornum', 'Fort Kugelbake', 'Batterie Wangerooge', 'Fort Grimmershörn', 'Batterie Langlütjen', 'Fort Brinkamahof'],
        armor: 1.08, build: 1.10, magazine: 1,
        bonus: 'Krupp-Panzerstahl: +8 % Schutzwirkung der Panzerung',
        weakness: 'Kleinere Werftindustrie: Schiffbau dauert 10 % länger',
        regionNames: {},
        mirror: false,
        starters: ['Z-Klasse 1', 'Kreuzer-Klasse A'],
        landing: 'Unternehmen Albion (1917)',   // historical model for landing operations
    },
    gb: {
        id: 'gb', name: 'Vereinigtes Königreich', short: 'Großbritannien', navy: 'Royal Navy', flag: '🇬🇧',
        currency: '£', currencyName: 'Pfund', theatre: 'nordsee', rival: 'de',
        ownMerchants: ENEMY_MERCHANT_NAMES,
        admirals: ['Edward Hastings', 'Arthur Pemberton', 'George Whitcombe', 'Henry Ashford', 'Charles Wainwright',
            'Frederick Mallory', 'Richard Thornbury', 'William Carrick'],
        forts: BATTERY_NAMES,
        armor: 1, build: 0.85, magazine: 5,   // 10.12.2026: 1.5 (and 2) from 28 cm had no effect in test battles, a fleet battle has only ~8 eligible hits; x5 from 20.3 cm = ~0.2 explosions per fleet battle
        bonus: 'Größte Werftindustrie der Welt: Schiffbau 15 % schneller',
        weakness: 'Unsichere Munitionskammern: Kammerexplosionen fünfmal so wahrscheinlich, schon ab 20,3 cm',
        // sea areas from the British point of view (same connections, map mirrored)
        regionNames: {
            heimat: 'Heimatgewässer', ostsee: 'Irische See', kueste: 'Themsemündung', skagerrak: 'Firth of Forth',
            dogger: 'Doggerbank', nordsee: 'Nördliche Nordsee', kanal: 'Helgoländer Bucht', shetland: 'Skagerrak',
            nordmeer: 'Norwegische See', atlantik: 'Feindliche Heimatgewässer',
        },
        mirror: true,
        starters: ['A-Klasse', 'Town-Klasse'],
        landing: 'Gallipoli (1915)',   // historical model for landing operations
    },
    us: {
        id: 'us', name: 'Vereinigte Staaten', short: 'USA', navy: 'United States Navy', flag: '🇺🇸',
        currency: '$', currencyName: 'Dollar', theatre: 'pazifik', rival: 'jp',
        ownMerchants: ['Liberty Bell', 'Golden Gate', 'Oregon Trader', 'Pacific Star', 'Lone Star', 'Columbia',
            'Seattle Spirit', 'President Taft', 'Matsonia', 'Manoa', 'Hawaiian', 'City of Honolulu'],
        admirals: ['Henry Caldwell', 'Thomas Whitfield', 'James Harlan', 'Robert Ashby', 'William Prescott',
            'Charles Benning', 'George Halloway', 'Frank Morrow'],
        forts: ['Fort Kamehameha', 'Battery Harlow', 'Fort Mills', 'Battery Hearn', 'Fort Hughes', 'Battery Way'],
        armor: 1, build: 1, magazine: 1, income: 1.15, optics: 0.9,
        bonus: 'Größte Volkswirtschaft: Staatshaushalt +15 %',
        weakness: 'Wenig Übung in schlechter Sicht: −10 % Sichtweite',
        regionNames: {
            heimat: 'Heimatgewässer', ostsee: 'Westküste', kueste: 'Hawaii', skagerrak: 'Golf von Alaska',
            dogger: 'Marshallinseln', nordsee: 'Midway', kanal: 'Marianen', shetland: 'Bonininseln',
            nordmeer: 'Alëuten', atlantik: 'Feindliche Heimatgewässer',
        },
        mirror: false,
        starters: ['Bainbridge-Klasse', 'Chester-Klasse'],
        landing: 'Veracruz (1914)',   // historical model for landing operations
    },
    jp: {
        id: 'jp', name: 'Kaiserreich Japan', short: 'Japan', navy: 'Kaiserlich Japanische Marine', flag: '🇯🇵',
        currency: '¥', currencyName: 'Yen', theatre: 'pazifik', rival: 'us',
        ownMerchants: ['Hikawa Maru', 'Asama Maru', 'Tatsuta Maru', 'Kamakura Maru', 'Heian Maru', 'Hie Maru',
            'Nitta Maru', 'Yawata Maru', 'Terukuni Maru', 'Yasukuni Maru', 'Taiyo Maru', 'Shinyo Maru'],
        admirals: ['Takeo Yamashiro', 'Kenji Ozawa', 'Hiroshi Kurita', 'Saburo Nishimura', 'Ichiro Takagi',
            'Shiro Kondo', 'Masao Abe', 'Goro Hara'],
        forts: ['Festung Tateyama', 'Batterie Kannonzaki', 'Festung Futtsu', 'Batterie Jogashima', 'Festung Yura', 'Batterie Shimonoseki'],
        armor: 1, build: 1, magazine: 1, torp: 1.2, income: 0.95,   // before: 0.9
        bonus: 'Langlanze-Torpedos: +20 % Torpedoreichweite und -wirkung',
        weakness: 'Kleine Volkswirtschaft: Staatshaushalt −5 %',
        regionNames: {
            heimat: 'Heimatgewässer', ostsee: 'Japanisches Meer', kueste: 'Bonininseln', skagerrak: 'Kurilen',
            dogger: 'Marianen', nordsee: 'Wake', kanal: 'Hawaii', shetland: 'Midway',
            nordmeer: 'Alëuten', atlantik: 'Feindliche Heimatgewässer',
        },
        mirror: true,
        starters: ['Kamikaze-Klasse', 'Tone-Klasse'],
        landing: 'Tsingtau (1914)',   // historical model for landing operations
    },
    fr: {
        id: 'fr', name: 'Französische Republik', short: 'Frankreich', navy: 'Marine nationale', flag: '🇫🇷',
        currency: '₣', currencyName: 'Franc', theatre: 'mittelmeer', rival: 'it',
        ownMerchants: ['Ville d’Alger', 'Gouverneur Général', 'Lamoricière', 'Djenné', 'Président Dal Piaz', 'El Mansour',
            'Ville d’Oran', 'Sidi Brahim', 'Chanzy', 'Timgad', 'Mustapha', 'Marsa'],
        admirals: ['Louis Darnand', 'Henri Castex', 'Pierre Lacaze', 'Jean Moreau', 'Émile Guépratte',
            'Charles Ravel', 'Georges Fournier', 'Paul Ronarc’h'],
        forts: ['Fort Lamalgue', 'Batterie du Cap Brun', 'Fort Saint-Louis', 'Batterie de Cépet', 'Fort Balaguier', 'Batterie du Mourillon'],
        armor: 1, build: 1, magazine: 1, reload: 0.92, acc: 0.95,
        bonus: 'Schnellfeuernde Geschütze: Nachladezeit −8 %',
        weakness: 'Veraltete Feuerleitung: −5 % Treffgenauigkeit',
        regionNames: {
            heimat: 'Heimatgewässer', ostsee: 'Golf du Lion', kueste: 'Balearen', skagerrak: 'Korsika',
            dogger: 'Algerische Küste', nordsee: 'Ligurisches Meer', kanal: 'Straße von Sizilien', shetland: 'Tyrrhenisches Meer',
            nordmeer: 'Straße von Bonifacio', atlantik: 'Feindliche Heimatgewässer',
        },
        mirror: true,
        starters: ['Bouclier-Klasse', 'Gloire-Klasse'],
        landing: 'Alhucemas (1925)',   // historical model for landing operations
    },
    it: {
        id: 'it', name: 'Königreich Italien', short: 'Italien', navy: 'Regia Marina', flag: '🇮🇹',
        currency: '₤', currencyName: 'Lira', theatre: 'mittelmeer', rival: 'fr',
        ownMerchants: ['Città di Napoli', 'Principessa Mafalda', 'Duca degli Abruzzi', 'Città di Genova', 'Lombardia',
            'Calabria', 'Sicilia', 'Venezia', 'Palermo', 'Città di Tripoli', 'Giulio Cesare', 'Ausonia'],
        admirals: ['Alberto Ferraris', 'Carlo Bergamini', 'Luigi Rizzo', 'Paolo Thaon', 'Umberto Cagni',
            'Enrico Millo', 'Giovanni Sechi', 'Ernesto Burzagli'],
        forts: ['Forte Santa Teresa', 'Batteria Castellana', 'Forte Pozzuoli', 'Batteria Vittoria', 'Forte Maddalena', 'Batteria Mameli'],
        armor: 0.95, build: 1, magazine: 1, acc: 1.08,   // before: 0.92
        bonus: 'Präzise Ansaldo-Geschütze: +8 % Treffgenauigkeit',
        weakness: 'Leichte Panzerung zugunsten der Fahrt: −5 % Schutzwirkung',
        regionNames: {
            heimat: 'Heimatgewässer', ostsee: 'Adria', kueste: 'Golf von Neapel', skagerrak: 'Golf von Tarent',
            dogger: 'Straße von Sizilien', nordsee: 'Tyrrhenisches Meer', kanal: 'Balearen', shetland: 'Ligurisches Meer',
            nordmeer: 'Straße von Bonifacio', atlantik: 'Feindliche Heimatgewässer',
        },
        mirror: false,
        starters: ['Soldato-Klasse', 'Quarto-Klasse'],
        landing: 'Tripolis (1911)',   // historical model for landing operations
    },
};
// derived: enemy name, merchant ships of both sides, coastal batteries = the enemy's fortresses
for (const n of Object.values(NATIONS)) {
    const r = NATIONS[n.rival];
    Object.assign(n, { enemyName: r.short, merchants: n.ownMerchants, enemyMerchants: r.ownMerchants, batteries: r.forts });
}

// Ship names by type: capital ships carry country/royal names, cruisers city/river names,
// destroyers animal and short names. The enemy uses the names of the other nation.
NATIONS.de.names = {
    capital: ['Brandenburg', 'Thüringen', 'Sachsen', 'Westfalen', 'Pommern', 'Hessen', 'Rheinland', 'Nordmark',
        'Ostfriesland', 'Oldenburg', 'Posen', 'Helgoland', 'Kaiser', 'König', 'Markgraf', 'Derfflinger', 'Seydlitz', 'Moltke'],
    cruiser: ['Hansa', 'Victoria', 'Hagen', 'Elbe', 'Weser', 'Donau', 'Mosel', 'Ems', 'Oder', 'Saar', 'Lahn', 'Ruhr',
        'Brummer', 'Emden', 'Dresden', 'Karlsruhe', 'Königsberg', 'Nürnberg', 'Stralsund', 'Kolberg'],
    light: ['Adler', 'Falke', 'Greif', 'Sturm', 'Blitz', 'Orkan', 'Kormoran', 'Seeadler', 'Wolf', 'Iltis', 'Möwe',
        'Condor', 'Albatros', 'Wiking', 'Triton', 'Poseidon', 'Luchs', 'Jaguar', 'Tiger', 'Panther', 'Leopard', 'Habicht'],
};
NATIONS.gb.names = {
    capital: ['Dreadnought', 'Bellerophon', 'Temeraire', 'St Vincent', 'Collingwood', 'Neptune', 'Colossus', 'Hercules',
        'Orion', 'Monarch', 'Conqueror', 'Thunderer', 'Lion', 'Princess Royal', 'Queen Mary', 'Tiger', 'Iron Duke',
        'Marlborough', 'Benbow', 'Emperor of India', 'Warspite', 'Valiant', 'Barham', 'Malaya', 'Revenge', 'Royal Oak',
        'Ramillies', 'Resolution', 'Agincourt', 'Indomitable', 'Inflexible', 'Sovereign'],
    cruiser: ['Arethusa', 'Galatea', 'Inconstant', 'Phaeton', 'Caroline', 'Comus', 'Dauntless', 'Intrepid', 'Mercury',
        'Avenger', 'Defiance', 'Vigilant', 'Gallant', 'Resolute', 'Centurion', 'Implacable', 'Formidable', 'Courageous'],
    light: ['Acheron', 'Ariel', 'Laforey', 'Lance', 'Legion', 'Swordfish', 'Kestrel', 'Harrier', 'Corsair', 'Hotspur',
        'Tempest', 'Lookout', 'Lydiard', 'Musketeer', 'Hardy', 'Garland', 'Shark', 'Sparrowhawk', 'Ardent', 'Fortune'],
};
NATIONS.us.names = {
    capital: ['South Carolina', 'Michigan', 'Delaware', 'North Dakota', 'Florida', 'Utah', 'Wyoming', 'Arkansas', 'New York',
        'Texas', 'Nevada', 'Oklahoma', 'Pennsylvania', 'Arizona', 'New Mexico', 'Mississippi', 'Idaho', 'Tennessee',
        'California', 'Colorado', 'Maryland', 'West Virginia', 'Washington', 'Lexington'],
    cruiser: ['Chester', 'Birmingham', 'Salem', 'Omaha', 'Milwaukee', 'Cincinnati', 'Raleigh', 'Detroit', 'Richmond',
        'Concord', 'Trenton', 'Marblehead', 'Memphis', 'Pensacola', 'Salt Lake City', 'Northampton', 'Chicago', 'Houston',
        'Augusta', 'Portland', 'Indianapolis'],
    light: ['Bainbridge', 'Hopkins', 'Lawrence', 'Truxtun', 'Whipple', 'Worden', 'Perkins', 'Sterett', 'McCall',
        'Burrows', 'Warrington', 'Mayrant', 'Monaghan', 'Trippe', 'Walke', 'Ammen', 'Patterson', 'Fanning', 'Jarvis',
        'Henley', 'Paulding', 'Drayton'],
};
NATIONS.jp.names = {
    capital: ['Satsuma', 'Aki', 'Kawachi', 'Settsu', 'Fusō', 'Yamashiro', 'Ise', 'Hyūga', 'Nagato', 'Mutsu', 'Kaga',
        'Tosa', 'Amagi', 'Akagi', 'Kongō', 'Hiei', 'Haruna', 'Kirishima', 'Ibuki', 'Kurama', 'Ikoma', 'Tsukuba'],
    cruiser: ['Tone', 'Chikuma', 'Yahagi', 'Hirado', 'Tenryū', 'Tatsuta', 'Kuma', 'Tama', 'Kitakami', 'Ōi', 'Kiso',
        'Nagara', 'Isuzu', 'Natori', 'Yura', 'Kinu', 'Abukuma', 'Sendai', 'Jintsū', 'Naka', 'Furutaka', 'Kako', 'Aoba'],
    light: ['Kamikaze', 'Asakaze', 'Harukaze', 'Shirakumo', 'Asashio', 'Umikaze', 'Yamakaze', 'Sakura', 'Tachibana',
        'Kaba', 'Kiri', 'Sugi', 'Kashiwa', 'Matsu', 'Momo', 'Hinoki', 'Kaede', 'Isokaze', 'Hamakaze', 'Tanikaze',
        'Minekaze', 'Fubuki'],
};
NATIONS.fr.names = {
    capital: ['Danton', 'Voltaire', 'Mirabeau', 'Diderot', 'Condorcet', 'Vergniaud', 'Courbet', 'Jean Bart', 'France',
        'Paris', 'Bretagne', 'Provence', 'Lorraine', 'Normandie', 'Languedoc', 'Flandre', 'Gascogne', 'Béarn',
        'Dunkerque', 'Strasbourg', 'Richelieu', 'Clemenceau'],
    cruiser: ['Gloire', 'Gueydon', 'Montcalm', 'Dupleix', 'Desaix', 'Kléber', 'Léon Gambetta', 'Jules Ferry', 'Victor Hugo',
        'Jules Michelet', 'Ernest Renan', 'Edgar Quinet', 'Waldeck-Rousseau', 'Duguay-Trouin', 'Lamotte-Picquet',
        'Primauguet', 'Suffren', 'Colbert', 'Foch', 'Dupleix II'],
    light: ['Bouclier', 'Casque', 'Dague', 'Boutefeu', 'Fourche', 'Cimeterre', 'Commandant Rivière', 'Bisson', 'Renaudin',
        'Mangini', 'Magon', 'Protet', 'Enseigne Roux', 'Arquebuse','Bourrasque', 'Orage', 'Ouragan',
        'Tempête', 'Simoun', 'Mistral', 'Tramontane', 'Typhon'],
};
NATIONS.it.names = {
    capital: ['Dante Alighieri', 'Giulio Cesare', 'Conte di Cavour', 'Leonardo da Vinci', 'Andrea Doria', 'Caio Duilio',
        'Francesco Caracciolo', 'Cristoforo Colombo', 'Marcantonio Colonna', 'Francesco Morosini', 'Littorio',
        'Vittorio Veneto', 'Roma', 'Impero', 'Regina Elena', 'Napoli'],
    cruiser: ['Quarto', 'Nino Bixio', 'Marsala', 'Taranto', 'Bari', 'Brindisi', 'Trento', 'Trieste', 'Bolzano', 'Zara',
        'Fiume', 'Gorizia', 'Pola', 'Alberico da Barbiano', 'Bartolomeo Colleoni', 'Giovanni delle Bande Nere',
        'Luigi Cadorna', 'Armando Diaz', 'Raimondo Montecuccoli', 'Eugenio di Savoia'],
    light: ['Soldato', 'Bersagliere', 'Corazziere', 'Granatiere', 'Alpino', 'Fuciliere', 'Artigliere', 'Lanciere',
        'Ascaro', 'Carabiniere', 'Garibaldino', 'Pontiere', 'Folgore', 'Baleno', 'Lampo', 'Fulmine', 'Freccia', 'Dardo',
        'Saetta', 'Strale', 'Turbine', 'Aquilone'],
};
const nameClass = hull => (hull === 'bb' || hull === 'bc' ? 'capital' : hull === 'ca' || hull === 'cl' ? 'cruiser' : 'light');

// pick a free name matching the type (random with rng, otherwise in order);
// if all names of the group are taken, with a number ("Adler 2")
function pickName(names, hull, used, rng = null) {
    const list = names[nameClass(hull)];
    const free = list.filter(n => !used.has(n));
    let name = free.length ? (rng ? rng.choice(free) : free[0]) : null;
    for (let i = 2; !name; i++) name = list.map(x => `${x} ${i}`).find(x => !used.has(x)) || null;
    used.add(name);
    return name;
}

// ---------------------------------------------------------------------------
// Era: game years from 1900, one game year = 2 real days
// ---------------------------------------------------------------------------

const YEAR_START = 1900;
const DAYS_PER_YEAR = 2;
const yearSeconds = () => DAYS_PER_YEAR * 86400 / GAME_SPEED;
const gameYear = () => YEAR_START + Math.floor(Math.max(0, now() - (S?.player?.started ?? now())) / yearSeconds());
const nextYearAt = () => (S.player.started ?? now()) + (gameYear() - YEAR_START + 1) * yearSeconds();
const WAR = [1914, 1918], TREATY = [1922, 1936];
const TREATY_T = 35000, TREATY_COST = 1.25, WAR_INCOME = 1.2;
const atWar = () => gameYear() >= WAR[0] && gameYear() <= WAR[1];
const treaty = () => gameYear() >= TREATY[0] && gameYear() < TREATY[1];

// Current events: messages, some with an effect (war economy, naval treaty)
const ERA_EVENTS = [
    { year: 1904, text: 'Russisch-Japanischer Krieg: Die Seeschlachten im Fernen Osten zeigen den Wert schwerer Geschütze auf große Entfernung.' },
    { year: 1906, text: 'HMS Dreadnought läuft vom Stapel – das erste „All-Big-Gun“-Schlachtschiff. Ab jetzt können Schlachtschiffe erforscht werden.' },
    { year: 1908, text: 'Mit HMS Invincible entsteht ein neuer Typ: der Schlachtkreuzer. Er kann jetzt erforscht werden.' },
    { year: 1910, text: 'Das Wettrüsten zur See beschleunigt sich: Kaliber von 34,3 und 35,6 cm werden möglich.' },
    { year: 1913, text: 'Ölfeuerung und 38,1-cm-Geschütze: Die schnellen Schlachtschiffe der Queen-Elizabeth-Klasse setzen neue Maßstäbe.' },
    { year: 1914, text: '⚔ Der Große Krieg beginnt. Kriegswirtschaft: Der Staatshaushalt steigt um 20 % (bis 1918).' },
    { year: 1916, text: 'Skagerrakschlacht: die größte Seeschlacht des Krieges. Die Admiralitäten ziehen ihre Lehren.' },
    { year: 1918, text: 'Waffenstillstand. Die Kriegswirtschaft endet, der Staatshaushalt sinkt wieder.' },
    { year: 1920, text: 'Nach dem Krieg: 40,6-cm-Geschütze werden möglich (Colorado- und Nagato-Klasse).' },
    { year: 1922, text: 'Washingtoner Flottenvertrag: Schiffe über 35 000 t kosten 25 % mehr (bis 1936).' },
    { year: 1930, text: 'Londoner Flottenkonferenz: Die Vertragsgrenzen bleiben bestehen.' },
    { year: 1936, text: 'Die Flottenverträge laufen aus – große Schlachtschiffe kosten wieder den normalen Preis.' },
    { year: 1937, text: 'Wettrüsten der Superschlachtschiffe: 46-cm-Geschütze werden möglich (Yamato-Klasse).' },
];

const nat = () => NATIONS[S?.player?.nation] || NATIONS.de;
const enemyNat = () => NATIONS[nat().rival];
const theatre = () => THEATRES[nat().theatre];
// Combat values of a nation for battle.js (missing knobs = 1)
const combatMods = n => ({ armor: n.armor || 1, magazine: n.magazine || 1, acc: n.acc || 1, reload: n.reload || 1,
    torp: n.torp || 1, optics: n.optics || 1 });
const regionName = key => nat().regionNames[key] || REGIONS[key].name;

const MISSION_TYPES = {
    easy: { pool: ['dd', 'cl'], titles: ['Zerstörervorstoß abwehren', 'Leichte Kräfte stellen', 'Vorpostenlinie sichern'] },
    medium: { pool: ['cl', 'ca', 'dd'], titles: ['Kreuzergefecht', 'Aufklärungsverband angreifen', 'Geleitzug abfangen'] },
    hard: { pool: ['bb', 'bc', 'ca', 'dd'], titles: ['Entscheidungsschlacht', 'Schlachtflotte stellen', 'Feindliches Geschwader vernichten'] },
};

const TEST_FLEET = [
    ['bb', 45000, 'Testklasse Schlachtschiff', 2],
    ['bc', 32000, 'Testklasse Schlachtkreuzer', 1],
    ['ca', 13000, 'Testklasse Schwerer Kreuzer', 2],
    ['cl', 7000, 'Testklasse Leichter Kreuzer', 2],
    ['dd', 1800, 'Testklasse Zerstörer', 4],
];

// ---------------------------------------------------------------------------
// Helper functions
// ---------------------------------------------------------------------------

const now = () => Date.now() / 1000;
const r1 = x => Math.round(x * 10) / 10;
const r2 = x => Math.round(x * 100) / 100;
const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
const sum = (arr, f = x => x) => arr.reduce((a, x) => a + f(x), 0);
const clone = x => JSON.parse(JSON.stringify(x));

// Random generator, optionally with a fixed seed (the starting fleet should always be the same)
class Rng {
    constructor(seed) {
        this.s = seed === undefined ? null : seed >>> 0;
    }
    random() {
        if (this.s === null) return Math.random();
        // mulberry32
        this.s = (this.s + 0x6D2B79F5) >>> 0;
        let t = this.s;
        t = Math.imul(t ^ (t >>> 15), t | 1);
        t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
        return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    }
    uniform(a, b) { return a + (b - a) * this.random(); }
    randint(a, b) { return a + Math.floor(this.random() * (b - a + 1)); }
    choice(arr) { return arr[Math.floor(this.random() * arr.length)]; }
    sample(arr, k) {
        const a = [...arr];
        for (let i = a.length - 1; i > 0; i--) {
            const j = Math.floor(this.random() * (i + 1));
            [a[i], a[j]] = [a[j], a[i]];
        }
        return a.slice(0, k);
    }
    choices(arr, weights) {
        const total = sum(weights);
        let x = this.random() * total;
        for (let i = 0; i < arr.length; i++) { x -= weights[i]; if (x < 0) return arr[i]; }
        return arr[arr.length - 1];
    }
}

function rankOf(xp) {
    let idx = 0;
    RANKS.forEach(([need], i) => { if (xp >= need) idx = i; });
    return idx;
}

// ---------------------------------------------------------------------------
// Design: weights, costs, combat values
// ---------------------------------------------------------------------------

function gunStats(cal) {
    const mass = 0.0145 * (cal / 10) ** 3;
    return {
        cal,
        shell_kg: r1(mass),
        velocity: cal <= 152 ? 850 : cal <= 305 ? 800 : 780,
        range: Math.round(9000 + cal * 70),
        // closer to historical rates of fire (15.2 cm ≈ 11 s, 30.5 cm ≈ 27 s, 38.1 cm ≈ 38 s, 46 cm ≈ 53 s)
        reload: r1(6 + 2.2 * (cal / 100) ** 2),
        pen0: Math.round(cal * 1.55),
        // damage almost proportional to shell weight (exponent 0.9)
        damage: r1(0.8 * mass ** 0.9),
        turn_rate: r1(Math.max(4, 25 - cal * 0.045)),
    };
}

const penBelt = (g, r) => g.pen0 * (1 - 0.6 * Math.min(1, r / g.range));
const penDeck = (g, r) => g.pen0 * 0.28 * Math.min(1, r / g.range) ** 1.5;
const turretWeight = (cal, barrels) => 0.0042 * cal ** 2 * (1 + 0.65 * (barrels - 1));

function toInt(d, key, def = 0) {
    const v = Number(d?.[key]);
    return Number.isFinite(v) ? Math.round(v) : def;
}

function normalizeDesign(d = {}) {
    const hullKey = HULLS[d.hull] ? d.hull : 'dd';
    const h = HULLS[hullKey];
    const mainCals = CALIBERS.filter(c => c >= h.min_cal && c <= h.max_cal);
    let mainCal = toInt(d, 'main_cal', mainCals[0]);
    if (!mainCals.includes(mainCal)) mainCal = mainCals.reduce((b, c) => Math.abs(c - mainCal) < Math.abs(b - mainCal) ? c : b);
    const secCals = CALIBERS.filter(c => c <= h.sec_cal);
    let secCal = toInt(d, 'sec_cal', secCals.length ? secCals[secCals.length - 1] : 0);
    if (secCals.length && !secCals.includes(secCal)) secCal = secCals.reduce((b, c) => Math.abs(c - secCal) < Math.abs(b - secCal) ? c : b);
    return {
        hull: hullKey,
        displacement: clamp(toInt(d, 'displacement', h.min_t), h.min_t, h.max_t),
        speed: clamp(toInt(d, 'speed', h.speed[0]), ...h.speed),
        main_cal: mainCal,
        main_turrets: clamp(toInt(d, 'main_turrets', h.turrets[0]), ...h.turrets),
        main_barrels: clamp(toInt(d, 'main_barrels', 1), ...h.barrels),
        sec_cal: secCals.length ? secCal : 0,
        sec_count: secCals.length ? clamp(toInt(d, 'sec_count', 0), ...h.sec) : 0,
        torps: clamp(toInt(d, 'torps', 0), ...h.torps),
        belt: clamp(toInt(d, 'belt', 0), 0, h.belt_max),
        deck: clamp(toInt(d, 'deck', 0), 0, h.deck_max),
    };
}

function evaluateDesign(raw, tech = {}) {
    const d = normalizeDesign(raw);
    const h = HULLS[d.hull];
    const disp = d.displacement;
    const length = h.length * (disp / h.max_t) ** (1 / 3);
    const beam = length / h.lb;
    const beltHeight = 2 + length / 45;
    const shp = 0.0055 * disp ** (2 / 3) * d.speed ** 3 * (7.5 / h.lb) ** 0.5;
    const beltPerMm = 2 * 0.6 * length * beltHeight / 1000 * 7.85;
    const deckPerMm = 0.6 * length * beam * 0.85 / 1000 * 7.85;
    const engineMul = 1 - 0.06 * (tech.maschinenbau || 0);
    const hullMul = 1 - 0.03 * (tech.rumpfbau || 0);

    const w = {
        'Rumpf': disp * h.struct * hullMul,
        'Maschine': shp * 0.024 * (disp / 20000) ** 0.1 * engineMul,
        'Hauptartillerie': d.main_turrets * turretWeight(d.main_cal, d.main_barrels),
        'Mittelartillerie': d.sec_count * 0.003 * d.sec_cal ** 2,
        'Torpedos': d.torps * 6,
        'Gürtelpanzer': beltPerMm * d.belt,
        'Deckpanzer': deckPerMm * d.deck,
        'Turmpanzer': d.main_turrets * d.main_cal * Math.max(d.belt, 25) / 1000 * 4,
        'Ausrüstung & Brennstoff': disp * 0.12,
    };
    const total = sum(Object.values(w));
    const free = disp - total;
    const cost = w['Rumpf'] + w['Maschine'] * 3 + w['Hauptartillerie'] * 4 + w['Mittelartillerie'] * 3
        + w['Torpedos'] * 5 + (w['Gürtelpanzer'] + w['Deckpanzer'] + w['Turmpanzer']) * 2 + w['Ausrüstung & Brennstoff'];
    const main = gunStats(d.main_cal);
    const sec = d.sec_count ? gunStats(d.sec_cal) : null;
    const guns = d.main_turrets * d.main_barrels;
    const errors = free < 0 ? [tr('err.overweight', { n: Math.round(-free) })] : [];
    if (!allowedHulls(tech).includes(d.hull)) errors.push(tr('err.hull.locked', { type: tr(`hull.${d.hull}`) }));
    if (d.main_cal > maxCaliber(tech)) errors.push(tr('err.cal.locked', { cal: (d.main_cal / 10).toLocaleString(LOCALE) }));

    const stats = {
        hull: d.hull, hull_name: h.name, displacement: disp,
        length: r1(length), beam: r1(beam), speed: d.speed, shp: Math.round(shp),
        hp: Math.round(disp * 0.1 + 60), belt: d.belt, deck: d.deck,
        main, main_turrets: d.main_turrets, main_barrels: d.main_barrels, main_guns: guns,
        turrets: TURRET_LAYOUTS[d.main_turrets].map(([pos, arc, superfiring]) => ({ pos, arc, superfiring })),
        sec, sec_count: d.sec_count, torps: d.torps,
        broadside_kg: Math.round(guns * main.shell_kg),
        pen_10km: [Math.round(penBelt(main, 10000)), Math.round(penDeck(main, 10000))],
        pen_20km: [Math.round(penBelt(main, 20000)), Math.round(penDeck(main, 20000))],
        turn_rate: r2(2.6 * Math.sqrt(150 / length)),
        weights: Object.fromEntries(Object.entries(w).map(([k, v]) => [k, Math.round(v)])),
        weight_total: Math.round(total), free: Math.round(free),
        belt_per_mm: r2(beltPerMm), deck_per_mm: r2(deckPerMm),
        // Naval treaty 1922–1936: ships over 35,000 t cost 25 % more
        cost: Math.round(cost * (disp > TREATY_T && treaty() ? TREATY_COST : 1) / 10) * 10, steel: Math.round(disp * 0.4), crew: crewFor(disp),
        // destroyer ~1.5 h, battleship 45,000 t ~30 h; nation: Germany +10 %, Great Britain −15 %
        build_min: r1((30 + disp / 25) * nat().build / GAME_SPEED),
        valid: !errors.length,
    };
    return [d, stats, errors];
}

// Sensible design for enemies, the starting fleet and the design suggestion
function autoDesign(hullKey, rng, disp = null, tech = {}) {
    const h = HULLS[hullKey];
    const ev = x => evaluateDesign(x, tech);
    if (disp === null || disp === undefined) disp = rng.uniform(h.min_t, h.min_t + (h.max_t - h.min_t) * 0.75);
    disp = Math.round(clamp(disp, h.min_t, h.max_t) / 100) * 100;
    const [smin, smax] = h.speed;
    const speed = Math.round(smin + (smax - smin) * rng.uniform(0.4, 0.8));
    let turrets, barrels;
    if (hullKey === 'dd') {
        turrets = rng.randint(2, 4);
        barrels = disp > 1800 && rng.random() < 0.5 ? 2 : 1;
    } else {
        turrets = rng.randint(Math.max(h.turrets[0], 2), Math.min(h.turrets[1], ['bb', 'bc'].includes(hullKey) ? 4 : 5));
        barrels = rng.randint(Math.max(1, h.barrels[1] - 1), h.barrels[1]);
    }
    const gunBudget = disp * (hullKey === 'dd' ? 0.16 : 0.18);
    // only unlocked calibres (if need be the hull's smallest, then evaluateDesign reports the lock)
    const allCals = CALIBERS.filter(c => c >= h.min_cal && c <= h.max_cal);
    const cals = allCals.filter(c => c <= maxCaliber(tech)).length ? allCals.filter(c => c <= maxCaliber(tech)) : allCals.slice(0, 1);
    let cal;
    for (;;) {   // largest calibre that fits the budget; if need be fewer turrets
        const fitting = cals.filter(c => turrets * turretWeight(c, barrels) <= gunBudget);
        if (fitting.length || turrets <= h.turrets[0]) { cal = fitting.length ? fitting[fitting.length - 1] : cals[0]; break; }
        turrets--;
    }
    let [d, s] = ev({
        hull: hullKey, displacement: disp, speed, main_cal: cal, main_turrets: turrets, main_barrels: barrels,
        sec_cal: h.sec_cal, sec_count: Math.floor(Math.floor(h.sec[1] / 2) / 2) * 2,
        torps: ['dd', 'cl'].includes(hullKey) ? Math.floor(h.torps[1] / 2) : rng.choice([0, Math.floor(h.torps[1] / 2)]),
        belt: 0, deck: 0,
    });
    while (s.free < 0 && d.speed > smin) { d.speed--; [d, s] = ev(d); }
    while (s.free < 0 && d.sec_count > 0) { d.sec_count -= 2; [d, s] = ev(d); }
    while (s.free < 0 && d.main_turrets > h.turrets[0]) { d.main_turrets--; [d, s] = ev(d); }
    const budget = Math.max(0, s.free * 0.9);
    d.belt = Math.floor(Math.min(h.belt_max, budget * 0.6 / s.belt_per_mm) / 5) * 5;
    d.deck = Math.floor(Math.min(h.deck_max, budget * 0.4 / s.deck_per_mm) / 5) * 5;
    [d, s] = ev(d);
    // turret armour grows with the belt – remove surplus weight again
    while (s.free < 0 && (d.belt > 0 || d.deck > 0)) {
        d.belt = Math.max(0, d.belt - 5);
        d.deck = Math.max(0, d.deck - (d.deck > d.belt * 0.3 ? 5 : 0));
        [d, s] = ev(d);
    }
    while (s.free < 0 && d.speed > smin) { d.speed--; [d, s] = ev(d); }
    return [d, s];
}

// Troop transports of a landing operation: larger and a bit faster than freighters (often converted liners)
function transport(name, rng) {
    const m = merchant(name, rng);
    const disp = rng.choice([6000, 8000, 10000]);
    const length = r1(80 + disp * 0.011);
    Object.assign(m.stats, { hull: 'tr', hull_name: 'Truppentransporter', displacement: disp, length, beam: r1(length / 7.5),
        speed: rng.choice([13, 14, 15, 16]), hp: Math.round(disp * 0.12 + 80) });   // large steamers, many compartments
    return m;
}

function merchant(name, rng) {
    const disp = rng.choice([4000, 5000, 6000, 8000]);
    const length = r1(70 + disp * 0.012);
    return {
        name, design: null, rank: 0, merchant: true,
        stats: {
            hull: 'mc', hull_name: 'Frachter', merchant: true, displacement: disp, length, beam: r1(length / 7),
            speed: rng.choice([12, 13, 14]), shp: 3000, hp: Math.round(disp * 0.08 + 60), belt: 0, deck: 0,
            main: gunStats(76), main_turrets: 0, main_barrels: 0, main_guns: 0, turrets: [], sec: null, sec_count: 0,
            torps: 0, turn_rate: 1.5, cost: 0, steel: 0, build_min: 0,
        },
    };
}

// ---------------------------------------------------------------------------
// Game state
// ---------------------------------------------------------------------------

let S = null;   // the whole game state

function emptyState() {
    return {
        app: 'admiralitaet', version: SAVE_VERSION,
        player: null, designs: [], ships: [], missions: [], battles: [], events: [], regions: {},
        seq: { design: 0, ship: 0, mission: 0, battle: 0, event: 0, admiral: 0 }, admirals: [],
    };
}

// ---------------------------------------------------------------------------
// Admiralty staff
// ---------------------------------------------------------------------------

function newAdmiral() {
    const used = new Set(S.admirals.map(a => a.name));
    const name = nat().admirals.find(n => !used.has(n)) || `Admiral ${S.admirals.length + 1}`;
    const a = { id: nextId('admiral'), name, xp: 0, battles: 0, wins: 0, wounded_until: null };
    writeBiography(a);
    S.admirals.push(a);
    return a;
}

// Biography (invented, matching the nation and game year) and service record (grows with every battle)
const BIRTHPLACES = {
    de: ['Kiel', 'Wilhelmshaven', 'Danzig', 'Hamburg', 'Bremen', 'Stettin', 'Lübeck', 'Rostock', 'Königsberg', 'Flensburg'],
    gb: ['Portsmouth', 'Plymouth', 'Edinburgh', 'Chatham', 'Bristol', 'Liverpool', 'Glasgow', 'Dover', 'Southampton', 'Belfast'],
    us: ['Boston', 'Norfolk', 'Baltimore', 'Philadelphia', 'San Francisco', 'San Diego', 'Charleston', 'Annapolis', 'Seattle', 'New Orleans'],
    jp: ['Kure', 'Sasebo', 'Yokosuka', 'Maizuru', 'Kagoshima', 'Nagasaki', 'Hiroshima', 'Tokio', 'Sendai', 'Kanazawa'],
    fr: ['Brest', 'Toulon', 'Lorient', 'Cherbourg', 'Rochefort', 'Marseille', 'Bordeaux', 'Saint-Malo', 'Nantes', 'Le Havre'],
    it: ['La Spezia', 'Tarent', 'Neapel', 'Venedig', 'Genua', 'Livorno', 'Palermo', 'Ancona', 'Brindisi', 'Messina'],
};
const NAVAL_SCHOOL = { de: 'Marineakademie Kiel', gb: 'Royal Naval College, Dartmouth', us: 'Naval Academy, Annapolis',
    jp: 'Marineakademie Etajima', fr: 'École navale, Brest', it: 'Accademia Navale, Livorno' };
const TRAITS = ['gilt als besonnener Taktiker', 'gilt als Draufgänger', 'ist ein Meister der Artillerie',
    'ist bei den Mannschaften beliebt', 'gilt als strenger Ausbilder', 'ist für seine Nachtgefechtsübungen bekannt'];
const pick = arr => arr[Math.floor(Math.random() * arr.length)];

function writeBiography(a) {
    const n = nat(), year = gameYear();
    const born = year - (44 + Math.floor(Math.random() * 9));
    const squadron = pick(['I.', 'II.', 'III.', 'IV.']);
    a.born = born;
    a.birthplace = pick(BIRTHPLACES[n.id] || BIRTHPLACES.de);
    a.trait = pick(TRAITS);
    a.bio = [
        { year: born, k: 'bio.born', p: { place: a.birthplace } },
        { year: born + 15, k: 'bio.cadet', p: { school: NAVAL_SCHOOL[n.id] || NAVAL_SCHOOL.de } },
        { year: born + 27, k: 'bio.tb', p: { name: pick(n.names.light) } },
        { year: born + 35, k: 'bio.cruiser', p: { name: pick(n.names.cruiser) } },
        { year: born + 41, k: 'bio.staff', p: { sq: squadron } },
        { year, k: 'bio.commodore' },
    ];
    a.log = a.log || [];
}

// Retirement: at 68 an admiral retires; his chief of staff succeeds him with half the experience
const RETIRE_AGE = 68;
function retireAdmirals() {
    for (const a of S.admirals) {
        if (!a.born || gameYear() - a.born < RETIRE_AGE || admiralBusy(a.id)) continue;
        const old = { name: a.name, rank: ADMIRAL_RANKS[admiralLevel(a.xp)][1], battles: a.battles, wins: a.wins };
        const used = new Set(S.admirals.map(x => x.name));
        a.name = nat().admirals.find(n => !used.has(n)) || `${a.name} d. J.`;
        a.xp = Math.round(a.xp / 2);
        Object.assign(a, { battles: 0, wins: 0, wounded_until: null, log: [] });
        writeBiography(a);
        const newRank = { x: ADMIRAL_RANKS[admiralLevel(a.xp)][1] };
        a.bio[a.bio.length - 1] = { year: gameYear(), k: 'bio.succeeds', p: { rank: { x: old.rank }, name: old.name, newrank: newRank } };
        admiralNote(a, 'log.takeover', { name: old.name, battles: old.battles, wins: old.wins });
        addEvent('ev.retire', { rank: { x: old.rank }, name: old.name, age: RETIRE_AGE, next: a.name, newrank: newRank });
    }
}

function admiralNote(a, k, p) {
    a.log = a.log || [];
    a.log.push({ year: gameYear(), t: now(), k, p });
    if (a.log.length > 60) a.log.splice(0, a.log.length - 60);
}

// With growing prestige the admiralty appoints more admirals
function appointAdmirals() {
    const target = ADMIRAL_AT_PRESTIGE.filter(p => S.player.prestige >= p).length;
    while (S.admirals.length < target) {
        const a = newAdmiral();
        addEvent('ev.appointed', { name: a.name });
    }
}

const admiralBusy = id => S.battles.some(b => !b.finished && b.admiral_id === id);

function admiralView(a) {
    const level = admiralLevel(a.xp);
    return {
        id: a.id, name: a.name, xp: Math.round(a.xp), level, rank: tx(ADMIRAL_RANKS[level][1]), short: tx(ADMIRAL_RANKS[level][2]),
        level_xp: ADMIRAL_RANKS[level][0], next_xp: level + 1 < ADMIRAL_RANKS.length ? ADMIRAL_RANKS[level + 1][0] : null,
        battles: a.battles, wins: a.wins, sunk_t: a.sunk_t || 0, wounded_until: a.wounded_until, busy: admiralBusy(a.id),
        available: !a.wounded_until && !admiralBusy(a.id), skills: admiralSkills(level),
        born: a.born, age: a.born ? gameYear() - a.born : null, birthplace: a.birthplace, trait: tx(a.trait),
        bio: (a.bio || []).map(entryView), log: [...(a.log || [])].reverse().map(entryView),
    };
}

// requested admiral, otherwise the most experienced available one (or none if all are wounded)
function pickAdmiral(id) {
    if (id) {
        const a = S.admirals.find(x => x.id === Number(id));
        if (!a) throw new GameError(tr('err.admiral'));
        if (a.wounded_until) throw new GameError(tr('err.admiral.wounded', { name: a.name }));
        return a;
    }
    return S.admirals.filter(a => !a.wounded_until).sort((x, y) => y.xp - x.xp)[0] || null;
}

const nextId = kind => ++S.seq[kind];

// Message as a key with values (translated only when shown, see render in i18n.js)
function addEvent(k, p) {
    S.events.push({ id: nextId('event'), t: now(), k, ...(p ? { p } : {}) });
    if (S.events.length > 300) S.events.splice(0, S.events.length - 300);
}
// Display: new entries via keys, older save games have finished German text
const entryView = e => ({ ...e, text: e.k ? render(e.k, e.p) : e.text });

function freeShipName(hull) {
    return pickName(nat().names, hull, new Set(S.ships.map(s => s.name)));
}

function newGame(nation = 'de') {
    S = emptyState();
    const t = now();
    S.player = {
        nation: NATIONS[nation] ? nation : 'de', started: t, era_seen: YEAR_START,
        money: 60000, steel: 12000, sailors: START_SAILORS, last_tick: t, steelworks: 1, shipyard: 1, docks: 1, school: 1, lab: 1, stufe: 1, stufe_max: 1, stufe_siege: 0,
        prestige: 0, wins: 0, losses: 0, tech: {}, research: null, construction: null, next_offensive: null, yard_v2: true,
    };
    for (const [k, r] of Object.entries(REGIONS)) S.regions[k] = r.start;
    const rng = new Rng(7);
    const classes = nat().starters;
    const starters = [['dd', 1400, classes[0]], ['cl', 5500, classes[1]]];
    for (const [hull, disp, cls] of starters) {
        const [d, s] = autoDesign(hull, rng, disp);
        S.designs.push({ id: nextId('design'), name: cls, design: d, stats: s, created: t });
    }
    for (const [hull, disp, cls] of [starters[0], starters[0], starters[1]]) {
        const [d, s] = autoDesign(hull, rng, disp);
        addShip({ name: freeShipName(hull), design_name: cls, design: d, stats: s, status: 'bereit', hp: s.hp });
    }
    const adm = newAdmiral();
    addEvent('ev.start', { navy: { x: nat().navy }, name: adm.name, enemy: { x: nat().enemyName } });
    addEvent('ev.start.research');
    generateMissions();
}

function addShip(fields) {
    const ship = { id: nextId('ship'), ready_at: null, build_total: null, created: now(), xp: 0, battles: 0, kills: 0,
        crew: crewFor(fields.stats.displacement), ...fields };
    S.ships.push(ship);
    return ship;
}

const shipById = id => S.ships.find(s => s.id === Number(id));
const removeShip = id => { S.ships = S.ships.filter(s => s.id !== Number(id)); };
const getTech = () => Object.fromEntries(Object.keys(TECHS).map(k => [k, Number(S.player.tech?.[k] || 0)]));

// Adapt older save games to new rules
function migrate() {
    S.seq ||= { design: 0, ship: 0, mission: 0, battle: 0, event: 0 };
    for (const [k, r] of Object.entries(REGIONS)) if (S.regions[k] === undefined) S.regions[k] = r.start;
    if (S.player.offensive_every !== OFFENSIVE_EVERY) {
        S.player.next_offensive = null;
        S.player.offensive_every = OFFENSIVE_EVERY;
    }
    if (S.missions.some(m => (m.data.v || 1) < MISSION_VERSION)) generateMissions();
    // Nation: earlier save games play Germany
    S.player.nation ??= 'de';
    // Era: game start = oldest message; admirals get a biography
    if (S.player.started === undefined) {
        S.player.started = Math.min(now(), ...S.events.map(e => e.t));
        S.player.era_seen = gameYear();
    }
    for (const a of S.admirals || []) if (!a.bio) writeBiography(a);
    // Admiralty staff
    S.seq.admiral ??= 0;
    if (!S.admirals) {
        S.admirals = [];
        appointAdmirals();
    }
    // Sailors and naval school: crews are already on board
    if (S.player.sailors === undefined) {
        S.player.sailors = START_SAILORS;
        S.player.school = 1;
        for (const s of S.ships) s.crew ??= crewFor(s.stats.displacement);
    }
    S.player.lab ??= 1;   // Research establishment
    S.player.stufe ??= 1; S.player.stufe_max ??= 1; S.player.stufe_siege ??= 0;   // Mission levels
    // shipyard levels counted anew (formerly start at level 2 = 12,000 t, now level 1)
    if (!S.player.yard_v2) {
        S.player.shipyard = Math.max(1, S.player.shipyard - 1);
        if (S.player.construction?.kind === 'shipyard') S.player.construction.level--;
        S.player.yard_v2 = true;
    }
}

// ---------------------------------------------------------------------------
// Economy
// ---------------------------------------------------------------------------

const regionIncome = () => sum(Object.entries(REGIONS), ([k, r]) => (S.regions[k] ?? 0) >= CONTROL_THRESHOLD ? r.income : 0);
const upkeepPerMin = () => sum(S.ships.filter(s => s.status !== 'bau'),
    s => s.stats.displacement * UPKEEP_PER_T * (s.status === 'reserve' ? RESERVE_FACTOR : 1));
// State budget; during the war 1914–1918 war economy +20 %
const baseIncome = () => (BASE_INCOME + PRESTIGE_INCOME * S.player.prestige) * (atWar() ? WAR_INCOME : 1) * (nat().income || 1);
const incomePerMin = () => (baseIncome() + regionIncome() - upkeepPerMin()) * GAME_SPEED;
const steelPerMin = () => STEEL_PER_LEVEL * S.player.steelworks * GAME_SPEED;
const sailorsPerMin = () => SAILORS_PER_LEVEL * S.player.school * GAME_SPEED;
const round100 = x => Math.round(x / 100) * 100;

// Expansion from level `level` to the next: cost and duration grow with the level
function upgradeCost(kind, level) {
    const c = {
        steelworks: { money: 15000 * level ** 1.5, steel: 1500 * level ** 1.4, minutes: 60 * level ** 1.7 },
        // the shipyard counts from level 1 = 12,000 t; costs as before from "level 2", hence level + 1
        shipyard: { money: 40000 * (level + 1) ** 1.6, steel: 6000 * (level + 1) ** 1.5, minutes: 360 * (level + 1) ** 1.7 },
        docks: { money: 30000 * level ** 1.6, steel: 4000 * level ** 1.5, minutes: 240 * level ** 1.7 },
        school: { money: 20000 * level ** 1.6, steel: 1000 * level ** 1.4, minutes: 180 * level ** 1.7 },
        lab: { money: 30000 * level ** 1.6, steel: 1500 * level ** 1.4, minutes: 240 * level ** 1.7 },
    }[kind];
    if (!c) throw new GameError(tr('err.building'));
    return { money: round100(c.money), steel: round100(c.steel), minutes: r1(c.minutes / GAME_SPEED) };
}

// Research up to level `level`: unlocks from the table, otherwise growing with the level
function researchCost(key, level) {
    const u = TECHS[key].levels?.[level - 1];
    const f = labFactor();
    if (u) return { money: u.money, minutes: r1(u.minutes * f / GAME_SPEED), prestige: u.prestige, label: tx(u.label), year: u.year || YEAR_START };
    return { money: round100(15000 * level ** 1.8), minutes: r1(90 * level ** 2 * f / GAME_SPEED), prestige: 0, label: tr('fo.level', { n: level }) };
}

// Advance economy, build orders, research and campaign up to now (also for offline time)
function tick() {
    const t = now();
    const p = S.player;
    const dt = Math.max(0, t - p.last_tick);
    p.money += incomePerMin() * dt / 60;
    p.steel += steelPerMin() * dt / 60;
    p.sailors += sailorsPerMin() * dt / 60;
    p.last_tick = t;
    for (const s of S.ships) {
        if (TIMED_STATUS[s.status] && s.ready_at !== null && s.ready_at <= t) {
            const ev = TIMED_STATUS[s.status](s.stats, s);
            if (ev) addEvent(...ev);
            Object.assign(s, { status: 'bereit', ready_at: null, hp: s.stats.hp });
        }
    }
    if (p.research && p.research.until <= t) {
        p.tech = { ...getTech(), [p.research.key]: p.research.level };
        const u = TECHS[p.research.key].levels?.[p.research.level - 1];
        if (u) addEvent('ev.research.unlock', { label: { x: u.label } });
        else addEvent('ev.research.done', { tech: { x: TECHS[p.research.key].name }, level: p.research.level });
        p.research = null;
    }
    const c = p.construction;
    if (c && c.until <= t) {
        p[c.kind] = c.level;
        addEvent('ev.upgrade.done', { building: { k: `bld.${c.kind}` }, level: c.level });
        p.construction = null;
    }
    emergencyFleet(t);
    // Current events: new game year and historical events
    const year = gameYear();
    if (year > (p.era_seen ?? YEAR_START)) {
        for (let y = (p.era_seen ?? YEAR_START) + 1; y <= year; y++) {
            for (const e of ERA_EVENTS.filter(e => e.year === y)) addEvent('ev.era', { year: y, text: { x: e.text } });
        }
        addEvent('ev.year', { year });
        p.era_seen = year;
    }
    retireAdmirals();
    for (const a of S.admirals) {
        if (a.wounded_until && a.wounded_until <= t) {
            a.wounded_until = null;
            addEvent('ev.healed', { rank: { x: ADMIRAL_RANKS[admiralLevel(a.xp)][1] }, name: a.name });
            admiralNote(a, 'log.healed');
        }
    }
    appointAdmirals();
    // treat stalled battles as aborted after 24 hours
    for (const b of S.battles) if (!b.finished && b.started < t - 24 * 3600) abortBattle(b.id);
    campaignTick(t);
}

// Emergency programme: if no ship is available any more (none being built, repaired or in reserve either),
// the admiralty assigns two destroyers at most once a day – nobody is left without a fleet
function emergencyFleet(t) {
    const p = S.player;
    if (S.ships.some(s => ['bereit', 'bau', 'reparatur', 'munition', 'umbau', 'aktivierung', 'gefecht', 'reserve'].includes(s.status))) return;
    if (p.emergency_at && t - p.emergency_at < EMERGENCY_EVERY / GAME_SPEED) return;
    p.emergency_at = t;
    const rng = new Rng();
    for (let i = 0; i < 2; i++) {
        const [d, s] = autoDesign('dd', rng, 1400, getTech());
        addShip({ name: freeShipName('dd'), design_name: tr('ev.emergency.class'), design: d, stats: s, status: 'bereit', hp: s.hp });
    }
    addEvent('ev.emergency');
}

// ---------------------------------------------------------------------------
// Missions & campaign
// ---------------------------------------------------------------------------

function fleetTonnage() {
    const tons = S.ships.filter(s => !['bau', 'reserve'].includes(s.status)).map(s => s.stats.displacement).sort((a, b) => b - a);
    return sum(tons.slice(0, MAX_SORTIE));
}

function frontierRegions() {
    const out = Object.entries(REGIONS).filter(([k, r]) => r.home !== 'player' && (S.regions[k] ?? 0) < 100
        && ((S.regions[k] ?? 0) >= 50 || r.nb.some(n => (S.regions[n] ?? 0) >= 50))).map(([k]) => k);
    return out.length ? out : Object.keys(REGIONS).filter(k => REGIONS[k].home !== 'player');
}

function makeMission(key, rng, { defense = false, convoy = null } = {}) {
    const strength = Math.max(3000, fleetTonnage());
    const tech = getTech();
    const xps = S.ships.filter(s => s.status !== 'bau').map(s => s.xp || 0);
    const ownRank = xps.length ? Math.round(sum(xps, rankOf) / xps.length) : 0;
    const region = REGIONS[key];
    const enemyHome = region.home === 'enemy';
    const danger = 100 - (S.regions[key] ?? 0);
    let kind, factor;
    if (defense) { kind = 'medium'; factor = 0.8; }
    else if (convoy) { kind = danger < 45 ? 'easy' : 'medium'; factor = (0.35 + danger / 100 * 0.6) * (convoy === 'landing' ? 0.8 : 1); }
    else {
        kind = danger < 45 ? 'easy' : danger < 70 ? 'medium' : 'hard';
        factor = 0.4 + danger / 100 * 0.9 + (enemyHome ? 0.25 : 0);
    }
    // Mission level: chosen level, at most the unlocked one
    const stufe = clamp(S.player.stufe || 1, 1, S.player.stufe_max || 1);
    // Grace period: up to prestige 30 only about two thirds of the enemy strength, from prestige 150 full strength
    const budget = strength * factor * STUFEN[stufe].feind * easeIn() * rng.uniform(0.85, 1.15);
    const tpl = MISSION_TYPES[kind];
    let enemies = [], total = 0;
    // enemy research = own state, easy missions one level below, only the home fleet above
    const offset = { easy: -1, medium: 0, hard: 0 }[kind] + (enemyHome ? 1 : 0);
    const enemyTech = Object.fromEntries(Object.keys(TECHS).map(k => [k, clamp(tech[k] + offset, 0, TECHS[k].max)]));
    // Ship types: in medium and hard missions the enemy is one type ahead
    // Ship types: only in hard missions and after the grace period the enemy is one type ahead
    enemyTech.schiffstypen = clamp(tech.schiffstypen + ((kind === 'hard' && S.player.prestige >= EASE_FROM) || stufe >= 4 ? 1 : 0), 0, TECHS.schiffstypen.max);
    const enemyHulls = allowedHulls(enemyTech).filter(k => HULLS[k].min_cal <= maxCaliber(enemyTech));
    const crewLo = ownRank + { easy: -1, medium: 0, hard: 0 }[kind] + (enemyHome ? 1 : 0) + Math.floor((stufe - 1) / 2);
    const usedNames = new Set();
    const poolWanted = defense || convoy === 'landing' ? ['bc', 'ca', 'cl', 'dd'] : convoy ? ['ca', 'cl', 'dd'] : tpl.pool;
    const poolAll = poolWanted.filter(k => enemyHulls.includes(k)).length ? poolWanted.filter(k => enemyHulls.includes(k)) : ['dd', 'cl'];
    const maxEnemies = Math.min(MAX_SORTIE, ({ easy: 6, medium: 8 }[kind] ?? MAX_SORTIE) + stufe - 1);
    while (total < budget * 0.9 && enemies.length < maxEnemies) {
        const remaining = budget - total;
        const pool = poolAll.filter(k => HULLS[k].min_t <= remaining);
        if (!pool.length) break;
        const hull = rng.choice(pool);
        const h = HULLS[hull];
        const [d, s] = autoDesign(hull, rng, rng.uniform(h.min_t, Math.min(h.max_t, remaining)), enemyTech);
        const bonus = kind === 'hard' && rng.random() < 0.3 ? 1 : 0;
        enemies.push({ name: pickName(enemyNat().names, hull, usedNames, rng), design: d, stats: s, rank: clamp(crewLo + bonus, 0, RANKS.length - 1) });
        total += s.displacement;
    }
    if (!enemies.length) {
        const [d, s] = autoDesign('dd', rng, 900, enemyTech);
        enemies.push({ name: pickName(enemyNat().names, 'dd', usedNames, rng), design: d, stats: s, rank: clamp(crewLo, 0, RANKS.length - 1) });
        total = s.displacement;
    }
    const weather = rng.choices(WEATHER, theatre().weather);
    let merchants = [];
    if (convoy === 'escort') merchants = rng.sample(nat().merchants, rng.randint(4, 6)).map(n => merchant(n, rng));
    else if (convoy === 'landing') merchants = rng.sample(nat().merchants, rng.randint(4, 5)).map(n => transport(n, rng));
    else if (convoy === 'raid') {
        const ships = rng.sample(nat().enemyMerchants, rng.randint(4, 6)).map(n => merchant(n, rng));
        enemies = enemies.concat(ships);
        total += sum(ships, m => m.stats.displacement);
    }
    // Terrain: coast, minefields and (in enemy-held coastal waters) coastal batteries
    const ter = TERRAIN[key] || { coast: null, mines: 0 };
    const mines = ter.mines ? clamp(ter.mines + (danger > 70 ? 1 : 0) + rng.randint(-1, 0), 0, 4) : 0;
    let batteries = [];
    if (ter.coast && (danger >= 50 || convoy === 'landing')) {
        const n = enemyHome ? 3 : danger >= 85 ? 3 : danger >= 65 || convoy === 'landing' ? 2 : 1;
        const cal = clamp(maxCaliber(enemyTech), 152, 381);
        batteries = rng.sample(nat().batteries, n).map(name => ({ name, stats: batteryStats(cal), rank: clamp(crewLo, 0, RANKS.length - 1) }));
    }
    const terrain = { coast: ter.coast, mines, batteries, seed: rng.randint(1, 2 ** 30) };
    const night = rng.random() < NIGHT_CHANCE;   // Night battle: limited visibility, searchlights, star shells
    // the title is a data text (tx), the description a key with values (missionView)
    let title, desc_k, desc_p;
    const region_p = { x: regionName(key) };
    if (defense) {
        title = rng.choice(['Gegenoffensive abwehren', 'Feindvorstoß stoppen', 'Feindlicher Gegenangriff']);
        [desc_k, desc_p] = ['m.defense', { region: region_p, loss: OFFENSIVE_LOSS }];
    } else if (convoy === 'escort') {
        title = 'Geleitzug schützen';
        [desc_k, desc_p] = ['m.escort', { region: region_p, n: merchants.length }];
    } else if (convoy === 'landing') {
        title = 'Landung decken';
        [desc_k, desc_p] = ['m.landing', { region: region_p, n: merchants.length, model: { x: nat().landing } }];
    } else if (convoy === 'raid') {
        title = 'Feindlichen Geleitzug abfangen';
        [desc_k, desc_p] = ['m.raid', { region: region_p }];
    } else {
        title = rng.choice(tpl.titles);
        [desc_k, desc_p] = ['m.normal', { region: region_p, n: Math.round(danger) }];
    }
    return {
        v: MISSION_VERSION, key: kind, title, region: key, region_name: regionName(key), desc_k, desc_p, defense, convoy, merchants, terrain, night,
        weather: { name: weather[0], factor: weather[1] },
        tech: Object.fromEntries(BATTLE_TECHS.map(k => [k, enemyTech[k]])),
        enemies, tonnage: Math.round(total), reward: round100(total * (PRIZE_PER_T + VICTORY_PER_T) * STUFEN[stufe].lohn), stufe,
    };
}

function addMission(data) {
    S.missions.push({ id: nextId('mission'), data });
}

// Create new normal missions; running counter-offensives remain
function generateMissions() {
    S.missions = S.missions.filter(m => m.data.defense);
    const rng = new Rng();
    const front = frontierRegions();
    const picked = rng.sample(front, Math.min(3, front.length)).sort((a, b) => (S.regions[b] ?? 0) - (S.regions[a] ?? 0));
    for (const key of picked) {
        // a good third of the missions are convoys: protect them in own waters, otherwise intercept
        let convoy = null;
        if (canLand(key) && rng.random() < LANDING_CHANCE) convoy = 'landing';
        else if (rng.random() < 0.35 && !REGIONS[key].home) convoy = (S.regions[key] ?? 0) >= 50 ? 'escort' : 'raid';
        addMission(makeMission(key, rng, { convoy }));
    }
}

// landing only on enemy-held coasts (not in the own home waters)
const canLand = key => !!TERRAIN[key]?.coast && REGIONS[key].home !== 'player' && (S.regions[key] ?? 0) < CONTROL_THRESHOLD;

const activeBattleMissionIds = () => new Set(S.battles.filter(b => !b.finished).map(b => b.mission.id));

function launchOffensive(t) {
    const owned = Object.keys(REGIONS).filter(k => !REGIONS[k].home && (S.regions[k] ?? 0) >= CONTROL_THRESHOLD);
    const front = owned.filter(k => REGIONS[k].nb.some(n => (S.regions[n] ?? 0) < CONTROL_THRESHOLD));
    const targets = front.length ? front : owned;
    if (!targets.length) return null;
    const key = targets.reduce((a, b) => (S.regions[b] ?? 0) < (S.regions[a] ?? 0) ? b : a);
    const mission = makeMission(key, new Rng(), { defense: true });
    mission.deadline = t + OFFENSIVE_DEADLINE * 60 / GAME_SPEED;
    addMission(mission);
    const minutes = Math.round(OFFENSIVE_DEADLINE / GAME_SPEED);
    const frist = minutes >= 120 ? { k: 'ev.hours', p: { n: Math.round(minutes / 60) } } : { k: 'ev.minutes', p: { n: minutes } };
    addEvent('ev.alarm', { region: { x: regionName(key) }, time: frist });
    return key;
}

function campaignTick(t) {
    const busy = activeBattleMissionIds();
    for (const m of [...S.missions]) {
        if (m.data.defense && (m.data.deadline ?? t + 1) <= t && !busy.has(m.id)) {
            S.missions = S.missions.filter(x => x !== m);
            addEvent('ev.offensive.lost', { region: { x: m.data.region_name }, loss: OFFENSIVE_LOSS });
            changeControl(m.data.region, -OFFENSIVE_LOSS);
        }
    }
    const p = S.player;
    if (p.next_offensive === null || p.next_offensive === undefined) {
        p.next_offensive = t + OFFENSIVE_EVERY * 60 / GAME_SPEED;
        return;
    }
    if (t >= p.next_offensive) {
        if (!S.missions.some(m => m.data.defense)) launchOffensive(t);
        p.next_offensive = t + OFFENSIVE_EVERY * 60 / GAME_SPEED * (0.8 + Math.random() * 0.4);
    }
}

function changeControl(key, delta) {
    if (!REGIONS[key] || REGIONS[key].home === 'player') return 0;
    const old = S.regions[key] ?? 0;
    const val = clamp(old + delta, 0, 100);
    S.regions[key] = val;
    const name = { x: regionName(key) };
    if (old < CONTROL_THRESHOLD && val >= CONTROL_THRESHOLD) {
        addEvent('ev.control.won', { region: name, income: REGIONS[key].income, cur: nat().currency });
        if (REGIONS[key].home === 'enemy') addEvent('ev.campaign.won');
        if (Object.values(S.regions).every(v => v >= CONTROL_THRESHOLD)) addEvent('ev.allcontrol');
    } else if (val < CONTROL_THRESHOLD && old >= CONTROL_THRESHOLD) {
        addEvent('ev.control.lost', { region: name });
    }
    return val - old;
}

// ---------------------------------------------------------------------------
// Views
// ---------------------------------------------------------------------------

function shipView(r) {
    const stats = clone(r.stats);
    // gun values depend only on the calibre -> always by the current rules
    stats.main = gunStats(stats.main.cal);
    if (stats.sec) stats.sec = gunStats(stats.sec.cal);
    const xp = r.xp || 0;
    const rank = rankOf(xp);
    return {
        id: r.id, name: r.name, design_name: r.design_name, status: r.status, hp: Math.round(r.hp), max_hp: stats.hp,
        ready_at: r.ready_at, build_total: r.build_total, stats, xp: Math.round(xp), rank, rank_name: tr(`rank.${rank}`),
        next_xp: rank + 1 < RANKS.length ? RANKS[rank + 1][0] : null, battles: r.battles || 0, kills: r.kills || 0, sunk_t: r.sunk_t || 0,
        crew: r.crew ?? crewFor(stats.displacement),
    };
}

function apiState() {
    tick();
    const p = S.player;
    const tech = getTech();
    const buildings = {};
    for (const kind of ['steelworks', 'shipyard', 'docks', 'school', 'lab']) {
        const lvl = p[kind];
        buildings[kind] = { level: lvl, max: MAX_LEVEL[kind], cost: lvl < MAX_LEVEL[kind] ? upgradeCost(kind, lvl) : null };
    }
    buildings.steelworks.value = steelPerMin();
    buildings.shipyard.value = SHIPYARD_MAX_T[p.shipyard];
    buildings.shipyard.next = p.shipyard < MAX_LEVEL.shipyard ? SHIPYARD_MAX_T[p.shipyard + 1] : null;
    buildings.docks.value = p.docks;
    buildings.school.value = sailorsPerMin();
    buildings.lab.value = Math.round((1 - labFactor()) * 100);
    const ships = S.ships.map(shipView);
    const battle = S.battles.find(b => !b.finished);
    return {
        now: now(), game_speed: GAME_SPEED,
        player: {
            money: p.money, steel: p.steel, income: incomePerMin(),
            base_income: baseIncome() * GAME_SPEED,
            region_income: regionIncome() * GAME_SPEED, upkeep: upkeepPerMin() * GAME_SPEED,
            steel_rate: steelPerMin(), sailors: p.sailors, sailor_rate: sailorsPerMin(),
            prestige: p.prestige, wins: p.wins, losses: p.losses, sunk_t: p.sunk_t || 0, lost_t: p.lost_t || 0,
            orden: ORDEN.filter(([g]) => (p.sunk_t || 0) >= g).map(([g, n]) => ({ t: g, name: tx(n) })),
            stufe: p.stufe || 1, stufe_max: p.stufe_max || 1, stufe_siege: p.stufe_siege || 0, stufe_noetig: STUFE_SIEGE, stufen: STUFEN.slice(1),
            orden_next: (([g, n] = []) => g ? { t: g, name: tx(n) } : null)(ORDEN.find(([g]) => (p.sunk_t || 0) < g)),
        },
        buildings,
        construction: p.construction,
        unlocks: { hulls: allowedHulls(tech), max_cal: maxCaliber(tech) },
        admirals: S.admirals.map(admiralView),
        era: {
            year: gameYear(), next_year_at: nextYearAt(), days_per_year: DAYS_PER_YEAR / GAME_SPEED,
            war: atWar(), treaty: treaty(),
            past: ERA_EVENTS.filter(e => e.year <= gameYear()).reverse().map(e => ({ ...e, text: tx(e.text) })),
            next: [ERA_EVENTS.find(e => e.year > gameYear())].filter(Boolean).map(e => ({ ...e, text: tx(e.text) }))[0] || null,
        },
        upkeep_per_kt: UPKEEP_PER_T * 1000 * GAME_SPEED,
        docks_used: ships.filter(s => ['bau', 'umbau'].includes(s.status)).length,
        designs: S.designs.map(r => { const [d, s, errors] = evaluateDesign(r.design, tech); return { id: r.id, name: r.name, design: d, stats: s, errors }; }),
        ships,
        missions: S.missions.map(m => ({ ...missionView(m.data), id: m.id })),
        active_battle: battle ? { id: battle.id, resumable: !!battle.snapshot } : null,
        events: [...S.events].reverse().slice(0, 25).map(e => ({ t: e.t, k: e.k, text: entryView(e).text })),
        tech,
        research: p.research,
        research_costs: Object.fromEntries(Object.keys(TECHS).map(k => [k, tech[k] < TECHS[k].max ? researchCost(k, tech[k] + 1) : null])),
        regions: Object.fromEntries(Object.entries(S.regions).map(([k, v]) => [k, r1(v)])),
        campaign_won: Object.entries(REGIONS).some(([k, r]) => r.home === 'enemy' && (S.regions[k] ?? 0) >= CONTROL_THRESHOLD),
        next_offensive: p.next_offensive,
    };
}

// Mission for display: title, sea area, weather and description in the chosen language
function missionView(d) {
    return { ...d, title: tx(d.title), region_name: tx(d.region_name),
        desc: d.desc_k ? render(d.desc_k, d.desc_p) : tx(d.desc), weather: d.weather && { ...d.weather, name: tx(d.weather.name) } };
}

// Nation without name lists (for the UI)
const nationView = n => ({ id: n.id, name: tx(n.name), short: tx(n.short), navy: tx(n.navy), flag: n.flag, currency: n.currency,
    currencyName: tx(n.currencyName), enemyName: tx(n.enemyName), rival: n.rival, bonus: tx(n.bonus), weakness: tx(n.weakness),
    theatre: { ...THEATRES[n.theatre], name: tx(THEATRES[n.theatre].name), desc: tx(THEATRES[n.theatre].desc) } });

// Research in the chosen language (name, description, area, levels)
const techsView = () => Object.fromEntries(Object.entries(TECHS).map(([k, x]) => [k, { ...x, name: tx(x.name), desc: tx(x.desc),
    kind: tx(x.kind), levels: x.levels?.map(l => ({ ...l, label: tx(l.label) })) }]));

function apiConfig() {
    // Sea areas from the nation's point of view: names, map mirrored (Great Britain lies to the west)
    const n = nat();
    const regions = Object.fromEntries(Object.entries(REGIONS).map(([k, r]) =>
        [k, { ...r, name: tx(regionName(k)), x: n.mirror ? 1000 - r.x : r.x }]));
    return {
        hulls: HULLS, hull_order: HULL_ORDER, calibers: CALIBERS, game_speed: GAME_SPEED, techs: techsView(), tech_max: TECH_MAX,
        ranks: RANKS, regions, max_sortie: MAX_SORTIE, control_threshold: CONTROL_THRESHOLD, test: devAllowed, test_save: TEST_SAVE,
        nation: nationView(n), nations: Object.values(NATIONS).map(nationView),
    };
}

// ---------------------------------------------------------------------------
// Design & shipyard
// ---------------------------------------------------------------------------

function apiEvaluate(body) {
    const [design, stats, errors] = evaluateDesign(body.design || {}, getTech());
    return { design, stats, errors };
}

function apiSuggest(body) {
    const hull = HULLS[body.hull] ? body.hull : 'dd';
    const [d] = autoDesign(hull, new Rng(), body.displacement ? Number(body.displacement) : null, getTech());
    const [design, stats, errors] = evaluateDesign(d, getTech());   // reports locked types and calibres
    return { design, stats, errors };
}

function apiDesignSave(body) {
    tick();
    const [d, s, errors] = evaluateDesign(body.design || {}, getTech());
    if (errors.length) throw new GameError(tr('err.design.invalid', { list: errors.join('; ') }));
    const name = String(body.name || '').trim().slice(0, 40) || `${tr(`hull.${s.hull}`)} ${Math.floor(now()) % 10000}`;
    const existing = body.id ? S.designs.find(x => x.id === Number(body.id)) : null;
    if (existing) Object.assign(existing, { name, design: d, stats: s });
    else S.designs.push({ id: nextId('design'), name, design: d, stats: s, created: now() });
    return { ok: true, id: existing ? existing.id : S.seq.design };
}

function apiDesignDelete(body) {
    S.designs = S.designs.filter(d => d.id !== Number(body.id));
    return { ok: true };
}

const busyDocks = () => S.ships.filter(s => ['bau', 'umbau'].includes(s.status)).length;

function apiBuild(body) {
    tick();
    const p = S.player;
    const row = S.designs.find(d => d.id === Number(body.design_id));
    if (!row) throw new GameError(tr('err.design.missing'));
    const [d, s, errors] = evaluateDesign(row.design, getTech());
    if (errors.length) throw new GameError(tr('err.design.invalid', { list: errors.join('; ') }));
    if (s.displacement > SHIPYARD_MAX_T[p.shipyard]) throw new GameError(tr('err.yard.small', { n: SHIPYARD_MAX_T[p.shipyard] }));
    if (busyDocks() >= p.docks) throw new GameError(tr('err.docks'));
    if (p.money < s.cost) throw new GameError(tr('err.money'));
    if (p.steel < s.steel) throw new GameError(tr('err.steel'));
    if (p.sailors < s.crew) throw new GameError(tr('err.sailors', { need: s.crew, have: Math.floor(p.sailors) }));
    const name = String(body.name || '').trim().slice(0, 40) || freeShipName(s.hull);
    const total = s.build_min * 60;
    p.money -= s.cost;
    p.steel -= s.steel;
    p.sailors -= s.crew;
    addShip({ name, design_name: row.name, design: d, stats: s, status: 'bau', hp: s.hp, ready_at: now() + total, build_total: total, crew: s.crew });
    addEvent('ev.keel', { type: { k: `hull.${s.hull}` }, name, design: row.name });
    return { ok: true };
}

function apiUpgrade(body) {
    tick();
    const kind = body.building;
    if (!MAX_LEVEL[kind]) throw new GameError(tr('err.building'));
    const p = S.player;
    if (p[kind] >= MAX_LEVEL[kind]) throw new GameError(tr('err.maxlevel'));
    if (p.construction) throw new GameError(tr('err.upgrading', { building: tr(`bld.${p.construction.kind}`) }));
    const cost = upgradeCost(kind, p[kind]);
    if (p.money < cost.money || p.steel < cost.steel) throw new GameError(tr('err.resources'));
    p.money -= cost.money;
    p.steel -= cost.steel;
    const total = cost.minutes * 60;
    p.construction = { kind, level: p[kind] + 1, until: now() + total, total };
    addEvent('ev.upgrade.start', { building: { k: `bld.${kind}` }, level: p[kind] + 1 });
    return { ok: true };
}

function apiResearch(body) {
    tick();
    const key = body.key;
    if (!TECHS[key]) throw new GameError(tr('err.tech'));
    const p = S.player;
    if (p.research) throw new GameError(tr('err.researching'));
    const tech = getTech();
    if (tech[key] >= TECHS[key].max) throw new GameError(tr('err.maxlevel'));
    const level = tech[key] + 1;
    const cost = researchCost(key, level);
    if (cost.year && gameYear() < cost.year) throw new GameError(tr('err.year', { label: cost.label, year: cost.year, now: gameYear() }));
    if (p.prestige < cost.prestige) throw new GameError(tr('err.prestige', { need: cost.prestige, have: p.prestige }));
    if (p.money < cost.money) throw new GameError(tr('err.money'));
    p.money -= cost.money;
    p.research = { key, level, until: now() + cost.minutes * 60, total: cost.minutes * 60 };
    const u = TECHS[key].levels?.[level - 1];
    addEvent('ev.research.start', { tech: { x: TECHS[key].name }, label: u ? { x: u.label } : { k: 'fo.level', p: { n: level } } });
    return { ok: true };
}

function apiShipRename(body) {
    const name = String(body.name || '').trim().slice(0, 40);
    if (!name) throw new GameError(tr('err.name'));
    const s = shipById(body.id);
    if (s) s.name = name;
    return { ok: true };
}

function refitOptions(ship, tech) {
    const out = [];
    for (const r of S.designs) {
        const [, s, errors] = evaluateDesign(r.design, tech);
        if (errors.length || s.hull !== ship.stats.hull || s.displacement > ship.stats.displacement * 1.1) continue;
        out.push({
            id: r.id, name: r.name, stats: s, cost: Math.round(s.cost * REFIT_COST / 10) * 10,
            steel: Math.round(s.steel * REFIT_COST), minutes: r1(s.build_min * REFIT_COST),
            crew: Math.max(0, s.crew - (ship.crew ?? crewFor(ship.stats.displacement))),   // additional sailors
        });
    }
    return out;
}

function apiShipRefitOptions(body) {
    const ship = shipById(body.id);
    if (!ship) throw new GameError(tr('err.ship'));
    return { options: refitOptions(ship, getTech()) };
}

function apiShipRefit(body) {
    tick();
    const p = S.player;
    const ship = shipById(body.id);
    if (!ship || ship.status !== 'bereit') throw new GameError(tr('err.refit.ready'));
    const opt = refitOptions(ship, getTech()).find(o => o.id === Number(body.design_id));
    if (!opt) throw new GameError(tr('err.refit.fit'));
    if (opt.stats.displacement > SHIPYARD_MAX_T[p.shipyard]) throw new GameError(tr('err.refit.yard'));
    if (busyDocks() >= p.docks) throw new GameError(tr('err.docks'));
    if (p.money < opt.cost || p.steel < opt.steel) throw new GameError(tr('err.resources'));
    if (p.sailors < opt.crew) throw new GameError(tr('err.refit.sailors', { n: opt.crew }));
    const design = S.designs.find(d => d.id === opt.id);
    const [d, s] = evaluateDesign(design.design, getTech());
    const total = opt.minutes * 60;
    p.money -= opt.cost;
    p.steel -= opt.steel;
    p.sailors += (ship.crew ?? crewFor(ship.stats.displacement)) - s.crew;   // a smaller crew frees sailors
    addEvent('ev.refit', { name: ship.name, from: ship.design_name, to: design.name });
    Object.assign(ship, { design_name: design.name, design: d, stats: s, hp: s.hp, crew: s.crew, status: 'umbau', ready_at: now() + total, build_total: total });
    return { ok: true };
}

function apiShipReserve(body) {
    tick();
    const ship = shipById(body.id);
    if (!ship) throw new GameError(tr('err.ship'));
    if (ship.status === 'bereit') {
        ship.status = 'reserve';
        addEvent('ev.reserve', { name: ship.name });
    } else if (ship.status === 'reserve') {
        const total = ACTIVATION_MIN * 60 / GAME_SPEED;
        Object.assign(ship, { status: 'aktivierung', ready_at: now() + total, build_total: total });
        addEvent('ev.reactivate', { name: ship.name });
    } else {
        throw new GameError(tr('err.reserve'));
    }
    return { ok: true };
}

function apiShipScrap(body) {
    tick();
    const ship = shipById(body.id);
    if (!ship) throw new GameError(tr('err.ship'));
    if (ship.status === 'gefecht') throw new GameError(tr('err.inbattle'));
    const steel = Math.round(ship.stats.steel * (ship.status !== 'bau' ? 0.3 : 0.8));
    const crew = ship.crew ?? crewFor(ship.stats.displacement);
    S.player.steel += steel;
    S.player.sailors += crew;   // the crew returns to the pool
    removeShip(ship.id);
    addEvent('ev.scrap', { name: ship.name, steel, crew });
    return { ok: true };
}

function apiMissionsRefresh() {
    tick();
    generateMissions();
    return { ok: true };
}

// Choose a mission level: new reconnaissance reports at this level, counter-offensives remain
function apiMissionsStufe(body) {
    tick();
    const p = S.player;
    const stufe = Math.round(Number(body.stufe));
    if (!(stufe >= 1 && stufe <= (p.stufe_max || 1))) throw new GameError(tr('err.stufe'));
    p.stufe = stufe;
    generateMissions();
    return { ok: true };
}

// ---------------------------------------------------------------------------
// Battles
// ---------------------------------------------------------------------------

function battlePayload(b) {
    const ships = b.ship_ids.map(shipById).filter(Boolean).map(shipView);
    const tech = getTech();
    const a = b.admiral_id ? S.admirals.find(x => x.id === b.admiral_id) : null;
    const admiral = a ? { id: a.id, name: a.name, level: admiralLevel(a.xp), rank: tx(ADMIRAL_RANKS[admiralLevel(a.xp)][1]),
        short: tx(ADMIRAL_RANKS[admiralLevel(a.xp)][2]), skills: admiralSkills(admiralLevel(a.xp)) } : null;
    const n = nat();
    return { battle_id: b.id, mission: missionView(b.mission), ships, admiral, tech: Object.fromEntries(BATTLE_TECHS.map(k => [k, tech[k]])),
        nation: { id: n.id, currency: n.currency, ...combatMods(n), enemy: combatMods(enemyNat()) } };
}

function checkSortie(body) {
    if (S.battles.some(b => !b.finished)) throw new GameError(tr('err.battle.running'));
    const ids = (body.ship_ids || []).map(Number);
    if (!ids.length) throw new GameError(tr('err.noships'));
    if (ids.length > MAX_SORTIE) throw new GameError(tr('ge.pick.max', { n: MAX_SORTIE }));
    for (const id of ids) if (shipById(id)?.status !== 'bereit') throw new GameError(tr('err.notready'));
    return ids;
}

function startBattleRecord(mission, ids, fog = false, admiralId = null) {
    // fog: fought with limited visibility (fog of war chosen or night) – gives a bonus on victory
    const adm = pickAdmiral(admiralId);
    const b = { id: nextId('battle'), mission, ship_ids: ids, started: now(), finished: null, outcome: null, result: null, log: null, snapshot: null,
        fog: !!fog || !!mission.night, admiral_id: adm ? adm.id : null };
    S.battles.push(b);
    ids.forEach(id => { shipById(id).status = 'gefecht'; });
    return battlePayload(b);
}

function apiBattleStart(body) {
    tick();
    const row = S.missions.find(m => m.id === Number(body.mission_id));
    if (!row) throw new GameError(tr('err.mission'));
    const ids = checkSortie(body);
    return startBattleRecord({ ...clone(row.data), id: row.id }, ids, body.fog, body.admiral_id);
}

function apiExercise(body) {
    tick();
    const ids = checkSortie(body);
    const enemyHull = HULLS[body.enemy] ? body.enemy : null;   // null = mirrored
    const rng = new Rng();
    const tech = getTech();
    const usedNames = new Set();
    const enemies = ids.map(id => {
        const own = shipById(id);
        const hull = enemyHull || own.stats.hull;
        const h = HULLS[hull];
        const disp = hull === own.stats.hull ? own.stats.displacement : h.min_t + (h.max_t - h.min_t) * rng.uniform(0.3, 0.6);
        const [d, s] = autoDesign(hull, rng, disp, tech);
        return { name: pickName(enemyNat().names, hull, usedNames, rng), design: d, stats: s, rank: rankOf(own.xp || 0) };
    });
    const weather = rng.choices(WEATHER.slice(0, 3), WEATHER.slice(0, 3).map(w => w[2]));
    const count = ids.length;
    return startBattleRecord({
        v: MISSION_VERSION, exercise: true, key: 'easy', title: tr('m.ex.title', { n: count }),
        region: null, region_name: 'Übungsgebiet', desc_k: 'm.ex',
        defense: false, convoy: null, merchants: [], weather: { name: weather[0], factor: weather[1] },
        tech: Object.fromEntries(BATTLE_TECHS.map(k => [k, tech[k]])), enemies,
        tonnage: sum(enemies, e => e.stats.displacement), reward: 0,
    }, ids, false, body.admiral_id);   // exercise with an admiral, but without experience for him
}

const openBattle = id => S.battles.find(b => b.id === Number(id) && !b.finished);

function cleanLog(log) {
    return (log || []).slice(0, 400).map(e => ({ t: Number(e.t) || 0, text: String(e.text ?? '').slice(0, 240), cls: String(e.cls ?? '').slice(0, 10) }));
}

function pruneBattles() {
    // finished battles: keep only the last 40 reports and of those the last 10 replays
    const done = S.battles.filter(b => b.finished);
    const keep = new Set(done.filter(b => b.result).slice(-40).map(b => b.id));
    S.battles.filter(b => b.finished && !keep.has(b.id) && b.replay).forEach(b => dropReplay(b.id));
    S.battles = S.battles.filter(b => !b.finished || keep.has(b.id));
    const withReplay = S.battles.filter(b => b.finished && b.replay);
    withReplay.slice(0, Math.max(0, withReplay.length - REPLAY_KEEP)).forEach(b => { delete b.replay; dropReplay(b.id); });
}

// Replays are kept apart from the game state in IndexedDB (own key per battle), so the game state
// stays small – it is copied on every action. The game state only holds "replay: true". Not in the backup file.
const REPLAY_KEEP = 10, REPLAY_MAX_CHARS = 3_000_000;
const replayKey = id => `${KEY}-replay-${id}`;

function storeReplay(b, replay) {
    if (!replay || !Array.isArray(replay.frames) || !replay.frames.length || !replay.start?.ships) return;
    if (JSON.stringify(replay).length > REPLAY_MAX_CHARS) return;
    b.replay = true;
    writeChain = writeChain.then(() => idbPut(replayKey(b.id), replay)).catch(() => { /* without IndexedDB no replay */ });
}

function dropReplay(id) {
    writeChain = writeChain.then(() => idbDelete(replayKey(id))).catch(() => {});
}

async function apiBattleReplay(body) {
    const b = S.battles.find(x => x.id === Number(body.id) && x.replay);
    if (!b) throw new GameError(tr('err.replay.none'));
    await writeChain;   // a replay that was just saved must have been written
    const replay = await idbGet(replayKey(b.id)).catch(() => null);
    if (!replay) throw new GameError(tr('err.replay.gone'));
    return { id: b.id, mission: missionView(b.mission), replay, title: tx(b.result?.title || b.mission.title) };
}

// Battle statistics: compact line of numbers for balancing, reported via onBattle (the browser version's account
// module sends it to its server). own: [{ id, stats, rank }] of the own ships before the battle.
const battleListeners = [];
export const onBattle = fn => { battleListeners.push(fn); };
function emitBattle(b, body, outcome, own) {
    if (!battleListeners.length) return;
    const m = b.mission;
    const reps = list => Object.fromEntries((list || []).map(s => [Number(s.id), s]));
    const ownRep = reps(body.ships), foeRep = reps(body.foes);
    const sunk = new Set((body.enemies_sunk || []).map(Number));
    const n = v => Math.round(Number(v) || 0);
    const row = (st, rang, rep, s) => ({ h: st.hull, t: st.displacement, v: st.speed, k: st.main?.cal, g: st.main_guns, gp: st.belt, dp: st.deck,
        tp: st.torps, sk: st.sec_count, rang, hp: n(rep.hp ?? st.hp), max: st.hp, tr: n(rep.hits), sd: n(rep.dealt), ab: n(rep.kills), mk: n(rep.ammo_kg), s: s ? 1 : 0 });
    const adm = b.admiral_id ? S.admirals.find(x => x.id === b.admiral_id) : null;
    const stats = {
        v: 1, nation: S.player.nation, gegner: nat().rival, jahr: gameYear(), schauplatz: nat().theatre,
        art: m.exercise ? 'uebung' : m.defense ? 'abwehr' : m.convoy || 'angriff', stufe: m.key, mstufe: m.exercise ? 0 : stufeOf(m), wetter: m.weather?.name, nacht: !!m.night, nebel: !!b.fog,
        ausgang: outcome, dauer: n(body.duration), feuer: body.fire_mode, tkreuz: n(body.tcross),
        batterien: m.terrain?.batteries?.length || 0, batterien_zerstoert: n(body.batteries_destroyed), admiral: adm ? admiralLevel(adm.xp) : null,
        tech: getTech(), feind_tech: m.tech,
        eigene: own.map(o => { const rep = ownRep[o.id] || {}; return row(o.stats, o.rank, rep, Number(rep.hp ?? 1) <= 0); }),
        feinde: m.enemies.map((e, i) => row(e.stats, e.rank, foeRep[i] || {}, sunk.has(i))),
    };
    battleListeners.forEach(fn => { try { fn(stats); } catch { /* statistics must never disturb the game */ } });
}
const ownBefore = b => b.ship_ids.map(shipById).filter(Boolean).map(r => ({ id: r.id, stats: r.stats, rank: rankOf(r.xp || 0) }));

function finishExercise(b, body, outcome) {
    const own0 = ownBefore(b);
    b.ship_ids.forEach(id => { const s = shipById(id); if (s) s.status = 'bereit'; });
    const reports = Object.fromEntries((body.ships || []).map(s => [Number(s.id), s]));
    const own = b.ship_ids.map(shipById).filter(Boolean).map(s => {
        const rep = reports[s.id] || {};
        const hp = clamp(Number(rep.hp ?? s.stats.hp), 0, s.stats.hp);
        return { name: s.name, hull: s.stats.hull_name, h: s.stats.hull, hp: Math.round(hp), max: s.stats.hp, hits: Number(rep.hits) || 0,
            dealt: Math.round(Number(rep.dealt) || 0), kills: Number(rep.kills) || 0, sunk: hp <= 0, xp: 0 };
    });
    const sunk = new Set((body.enemies_sunk || []).map(Number).filter(i => i >= 0 && i < b.mission.enemies.length));
    const foes = b.mission.enemies.map((e, i) => ({ name: e.name, hull: e.stats.hull_name, h: e.stats.hull, sunk: sunk.has(i) }));
    if (b.snapshot) dropSnapshot(b.id);
    Object.assign(b, {
        finished: now(), outcome, snapshot: null, log: cleanLog(body.log),
        result: { outcome, title: b.mission.title, region: 'Übungsgebiet', weather: b.mission.weather.name, duration: Number(body.duration) || 0,
            exercise: true, own, foes, money: 0, steel: 0, prestige: 0, control_change: 0 },
    });
    storeReplay(b, body.replay);
    addEvent('ev.exercise', { title: b.mission.title, word: { k: `outcome.${outcome}` }, n: sunk.size, of: foes.length });
    emitBattle(b, body, outcome, own0);
    pruneBattles();
    return { ok: true, exercise: true, money: 0, steel: 0, prestige: 0, lost: [], damaged: [], control_change: 0, xp: {} };
}

// Snapshot of a running battle: own IndexedDB key instead of the game state – otherwise the whole game state
// would have to be converted and copied every 10 s (a stutter of ~0.4 s in long battles with recording)
const snapKey = id => `${KEY}-snap-${id}`;
function apiBattleSnapshot(body) {
    const b = openBattle(body.battle_id);
    if (!b || !body.snapshot) return { ok: true, persist: false };
    const first = b.snapshot !== true;
    b.snapshot = true;
    writeChain = writeChain.then(() => idbPut(snapKey(b.id), body.snapshot))
        .catch(() => { b.snapshot = body.snapshot; });   // without IndexedDB: in the game state as before
    return { ok: true, persist: first };   // write the game state only the first time (flag "has snapshot")
}

async function loadSnapshot(b) {
    if (b.snapshot && b.snapshot !== true) return b.snapshot;   // older save games: snapshot in the game state
    if (!b.snapshot) return null;
    await writeChain;
    return idbGet(snapKey(b.id)).catch(() => null);
}

function dropSnapshot(id) {
    writeChain = writeChain.then(() => idbDelete(snapKey(id))).catch(() => {});
}

async function apiBattleResume(body) {
    const b = openBattle(body.battle_id);
    if (!b) throw new GameError(tr('err.battle'));
    const snapshot = await loadSnapshot(b);
    if (!snapshot) throw new GameError(tr('err.snapshot'));
    return { ...battlePayload(b), snapshot };
}

function abortBattle(id) {
    const b = openBattle(id);
    if (!b) return;
    b.ship_ids.forEach(sid => { const s = shipById(sid); if (s?.status === 'gefecht') s.status = 'bereit'; });
    if (b.snapshot) dropSnapshot(b.id);
    Object.assign(b, { finished: now(), outcome: 'abort', snapshot: null });
    addEvent('ev.abort');
    pruneBattles();
}

function apiBattleAbort(body) {
    abortBattle(body.battle_id);
    return { ok: true };
}

function apiBattleFinish(body) {
    tick();
    const b = openBattle(body.battle_id);
    if (!b) throw new GameError(tr('err.battle'));
    const mission = b.mission;
    const outcome = body.outcome;
    if (!['victory', 'defeat', 'retreat'].includes(outcome)) throw new GameError(tr('err.outcome'));
    if (mission.exercise) return finishExercise(b, body, outcome);
    const lohn = STUFEN[stufeOf(mission)].lohn, xpF = 1 + (lohn - 1) / 2;   // Mission level
    const own0 = ownBefore(b);
    const t = now();
    const ids = new Set(b.ship_ids);
    const reports = Object.fromEntries((body.ships || []).filter(s => ids.has(Number(s.id))).map(s => [Number(s.id), s]));
    const enemyHpTotal = sum(mission.enemies, e => e.stats.hp);
    const lost = [], damaged = [], ownRows = [];
    let lostT = 0;
    let rescuedTotal = 0;
    for (const sid of b.ship_ids) {
        const r = shipById(sid);
        if (!r) continue;
        const stats = r.stats;
        const rep = reports[sid] || {};
        const hp = clamp(Number(rep.hp ?? stats.hp), 0, stats.hp);
        const dealt = clamp(Number(rep.dealt) || 0, 0, enemyHpTotal);
        const kills = clamp(Number(rep.kills) || 0, 0, mission.enemies.length);
        const hits = Math.max(0, Number(rep.hits) || 0);
        const xpGain = hp > 0 ? (30 + dealt * 0.1 + kills * 40) * (outcome === 'victory' ? 1.25 : 1) * xpF : 0;
        const oldRank = rankOf(r.xp || 0);
        ownRows.push({ name: r.name, hull: stats.hull_name, h: stats.hull, hp: Math.round(hp), max: stats.hp, hits, dealt: Math.round(dealt), kills, sunk: hp <= 0, xp: Math.round(xpGain) });
        if (hp <= 0) {
            const rescued = Math.round((r.crew ?? crewFor(stats.displacement)) * RESCUED);
            S.player.sailors += rescued;
            rescuedTotal += rescued;
            removeShip(sid);
            lost.push(r.name);
            lostT += stats.displacement;
            continue;
        }
        r.xp = (r.xp || 0) + xpGain;
        r.battles = (r.battles || 0) + 1;
        r.kills = (r.kills || 0) + kills;
        r.sunk_t = (r.sunk_t || 0) + clamp(Math.round(Number(rep.sunk_t) || 0), 0, sum(mission.enemies, e => e.stats.displacement));
        if (rankOf(r.xp) > oldRank) addEvent('ev.crewrank', { name: r.name, rank: { k: `rank.${rankOf(r.xp)}` } });
        if (hp < stats.hp) {
            const repair = (1 - hp / stats.hp) * stats.build_min * 60 * REPAIR_FACTOR;
            Object.assign(r, { status: 'reparatur', hp, ready_at: t + repair, build_total: repair });
            damaged.push(r.name);
        } else {
            // undamaged: rearm (damaged ships refill during repair)
            const rearm = rearmSeconds(stats, Number(rep.ammo_kg) || 0);
            if (rearm * GAME_SPEED >= 60) Object.assign(r, { status: 'munition', ready_at: t + rearm, build_total: rearm });
            else r.status = 'bereit';
        }
    }
    const sunkIdx = new Set((body.enemies_sunk || []).map(Number).filter(i => i >= 0 && i < mission.enemies.length));
    const sunkT = sum([...sunkIdx], i => mission.enemies[i].stats.displacement);
    let money = Math.round(sunkT * PRIZE_PER_T);
    if (outcome === 'victory') money += Math.round(mission.tonnage * VICTORY_PER_T);
    let escaped = 0;
    if (mission.convoy === 'escort') {
        escaped = clamp(Number(body.merchants_escaped) || 0, 0, (mission.merchants || []).length);
        money += escaped * 2500;
    } else if (mission.convoy === 'landing') {
        escaped = clamp(Number(body.merchants_escaped) || 0, 0, (mission.merchants || []).length);   // disembarked
        money += escaped * LANDING_PRIZE;
    }
    const steel = Math.round(sunkT * 0.15 * lohn);
    // Ammunition resupply: weight of shells fired by own ships (sunk ones too) × price
    const ammoKg = sum((body.ships || []).filter(s => ids.has(Number(s.id))), s => clamp(Number(s.ammo_kg) || 0, 0, 5e6));
    const ammoCost = Math.round(ammoKg * AMMO_PRICE_PER_KG / 10) * 10;
    // destroyed coastal batteries: bounty and 1 prestige each
    const batteries = clamp(Math.round(Number(body.batteries_destroyed) || 0), 0, mission.terrain?.batteries?.length || 0);
    money += batteries * BATTERY_PRIZE;
    // bonus for limited visibility (fog of war or night), only on victory
    const fogBonus = outcome === 'victory' && b.fog;
    if (fogBonus) money = Math.round(money * (1 + FOG_BONUS));
    money = Math.round(money * lohn);
    // Admiral: experience, rank, wounds when the flagship sinks (half chance)
    let admiralResult = null;
    const adm = b.admiral_id ? S.admirals.find(x => x.id === b.admiral_id) : null;
    if (adm) {
        const before = admiralLevel(adm.xp);
        const gain = Math.round((outcome === 'victory' ? 60 + 10 * sunkIdx.size : outcome === 'defeat' ? 20 + 5 * sunkIdx.size : 10) * xpF);
        adm.xp += gain;
        adm.battles++;
        adm.sunk_t = (adm.sunk_t || 0) + sunkT;
        if (outcome === 'victory') adm.wins++;
        const after = admiralLevel(adm.xp);
        admiralNote(adm, sunkIdx.size === 1 ? 'log.battle.1' : 'log.battle', { word: { k: `outcome.${outcome}` }, title: { x: mission.title },
            region: { x: mission.region_name || '?' }, n: sunkIdx.size, lost: lost.length ? { k: 'log.battle.lost', p: { n: lost.length } } : '',
            night: mission.night ? { k: 'log.battle.night' } : '' });
        const rank = { x: ADMIRAL_RANKS[after][1] };
        if (after > before) {
            addEvent('ev.promoted', { name: adm.name, rank, skill: admiralSkillRef(after) });
            admiralNote(adm, 'log.promoted', { rank });
        }
        const wounded = !!body.flagship_sunk && Math.random() < 0.5;
        if (wounded) {
            adm.wounded_until = t + WOUND_HOURS * 3600 / GAME_SPEED;
            addEvent('ev.wounded', { rank, name: adm.name, h: WOUND_HOURS });
            admiralNote(adm, 'log.wounded');
        } else if (body.flagship_sunk) {
            admiralNote(adm, 'log.rescued');
        }
        admiralResult = { name: adm.name, rank: tx(ADMIRAL_RANKS[after][1]), xp: gain, promoted: after > before, wounded };
    }
    const prestigeBase = { victory: 5, defeat: -3, retreat: -1 }[outcome] + sunkIdx.size + batteries + (fogBonus ? FOG_PRESTIGE : 0);
    const prestige = prestigeBase > 0 ? Math.round(prestigeBase * lohn) : prestigeBase;
    const p = S.player;
    p.money += money - ammoCost;
    p.steel += steel;
    p.prestige = Math.max(0, p.prestige + prestige);
    if (outcome === 'victory') p.wins++;
    if (outcome === 'defeat') p.losses++;
    // Mission level: victories on the highest unlocked level unlock the next one
    let stufeNeu = null;
    if (outcome === 'victory' && stufeOf(mission) >= (p.stufe_max || 1) && (p.stufe_max || 1) < STUFE_MAX) {
        p.stufe_siege = (p.stufe_siege || 0) + 1;
        if (p.stufe_siege >= STUFE_SIEGE) {
            p.stufe_max = (p.stufe_max || 1) + 1;
            p.stufe_siege = 0;
            stufeNeu = p.stufe_max;
            addEvent('ev.stufe', { n: ['', 'I', 'II', 'III', 'IV', 'V'][stufeNeu] });
        }
    }
    // Tonnage balance: sunk / lost
    const sunkBefore = p.sunk_t || 0;
    p.sunk_t = sunkBefore + sunkT;
    for (const [grenze, name, ansehen] of ORDEN) {
        if (sunkBefore < grenze && p.sunk_t >= grenze) {
            p.prestige += ansehen;
            addEvent('ev.orden', { name: { x: name }, t: grenze, n: ansehen });
        }
    }
    p.lost_t = (p.lost_t || 0) + lostT;
    let delta;
    if (mission.defense) {
        delta = { victory: 10, defeat: -30, retreat: -15 }[outcome];
        S.missions = S.missions.filter(m => m.id !== mission.id);
    } else {
        delta = { victory: mission.convoy === 'landing' ? LANDING_CONTROL : 25, defeat: -20, retreat: -8 }[outcome];
    }
    if (outcome !== 'victory') delta += 3 * sunkIdx.size;
    const controlChange = mission.region ? changeControl(mission.region, delta) : 0;

    const foes = mission.enemies.map((e, i) => ({ name: e.name, hull: e.stats.hull_name, h: e.stats.hull, sunk: sunkIdx.has(i) }));
    for (const f of body.foes || []) {
        const i = Number(f.id);
        if (i >= 0 && i < foes.length) {
            Object.assign(foes[i], { hp: Math.round(Number(f.hp) || 0), max: mission.enemies[i].stats.hp, hits: Number(f.hits) || 0, dealt: Math.round(Number(f.dealt) || 0) });
        }
    }
    const result = {
        outcome, title: mission.title, region: mission.region_name, weather: mission.weather?.name, duration: Number(body.duration) || 0,
        own: ownRows, foes, money, steel, prestige, control_change: r1(controlChange), batteries, fog_bonus: fogBonus, admiral: admiralResult,
        ammo_cost: ammoCost, ammo_t: Math.round(ammoKg / 1000), sunk_t: sunkT, lost_t: lostT,
        stufe: stufeOf(mission), lohn, stufe_neu: stufeNeu,
    };
    if (mission.convoy === 'escort' || mission.convoy === 'landing') result.merchants = { escaped, total: (mission.merchants || []).length, landing: mission.convoy === 'landing' };
    if (b.snapshot) dropSnapshot(b.id);
    Object.assign(b, { finished: t, outcome, result, log: cleanLog(body.log), snapshot: null });
    storeReplay(b, body.replay);
    addEvent('ev.battle', { word: { k: `outcome.${outcome}` }, title: { x: mission.title }, region: { x: mission.region_name || '?' },
        n: sunkIdx.size, t: sunkT, forts: batteries ? { k: batteries > 1 ? 'ev.battle.forts' : 'ev.battle.fort', p: { n: batteries } } : '',
        lost: lost.length ? { k: 'ev.battle.lost', p: { list: lost.join(', '), n: rescuedTotal } } : '',
        money, cur: { x: nat().currencyName }, steel });
    if (mission.convoy === 'landing' && outcome === 'victory') {
        addEvent('ev.landing', { region: { x: mission.region_name || '?' }, n: escaped, of: (mission.merchants || []).length });
    }
    if (ammoCost) addEvent('ev.ammo', { title: { x: mission.title }, n: ammoCost, cur: { x: nat().currencyName }, t: Math.round(ammoKg / 1000) });
    emitBattle(b, body, outcome, own0);
    generateMissions();
    pruneBattles();
    return { ok: true, money, steel, prestige, lost, rescued: rescuedTotal, batteries, fog_bonus: fogBonus, admiral: admiralResult, damaged, control_change: r1(controlChange),
        ammo_cost: ammoCost, ammo_t: Math.round(ammoKg / 1000), stufe: stufeOf(mission), lohn, stufe_neu: stufeNeu,
        xp: Object.fromEntries(ownRows.map(r => [r.name, r.xp])) };
}

function apiBattles() {
    const done = S.battles.filter(b => b.result).reverse().slice(0, 40);
    return {
        battles: done.map(b => ({
            id: b.id, finished: b.finished, outcome: b.outcome, title: tx(b.result.title), region: tx(b.result.region), weather: tx(b.result.weather),
            sunk: b.result.foes.filter(f => f.sunk).length, foes: b.result.foes.length, lost: b.result.own.filter(o => o.sunk).length, money: b.result.money,
            replay: !!b.replay,
        })),
    };
}

function apiBattleReport(body) {
    const b = S.battles.find(x => x.id === Number(body.id) && x.result);
    if (!b) throw new GameError(tr('err.report'));
    // Report in the chosen language; the battle log stays in the language the battle was fought in
    const row = x => ({ ...x, hull: x.h ? tr(`hull.${x.h}`) : tx(x.hull) });
    const r = b.result;
    return { id: b.id, finished: b.finished, log: b.log || [],
        result: { ...r, title: tx(r.title), region: tx(r.region), weather: tx(r.weather), own: r.own.map(row), foes: r.foes.map(row) } };
}

// ---------------------------------------------------------------------------
// Test helpers & new game
// ---------------------------------------------------------------------------

function apiDev(body) {
    if (!devAllowed) throw new GameError(tr('err.dev'));
    tick();
    const t = now();
    switch (body.action) {
        case 'resources':
            S.player.money += 500000;
            S.player.steel += 200000;
            S.player.sailors += 5000;
            addEvent('ev.dev.resources', { cur: nat().currency });
            break;
        case 'finish':
            S.ships.forEach(s => { if (TIMED_STATUS[s.status]) s.ready_at = t - 1; });
            if (S.player.research) S.player.research.until = t - 1;
            if (S.player.construction) S.player.construction.until = t - 1;
            tick();
            addEvent('ev.dev.finish');
            break;
        case 'unlock':
            S.player.tech = Object.fromEntries(Object.keys(TECHS).map(k => [k, TECHS[k].max]));
            S.player.research = null;
            S.player.construction = null;
            for (const k of Object.keys(MAX_LEVEL)) S.player[k] = MAX_LEVEL[k];
            S.player.prestige = Math.max(S.player.prestige, 400);
            addEvent('ev.dev.unlock');
            break;
        case 'stufen':   // unlock all mission levels
            S.player.stufe_max = STUFE_MAX;
            S.player.stufe_siege = 0;
            if (Number.isInteger(body.stufe)) { S.player.stufe = clamp(body.stufe, 1, STUFE_MAX); generateMissions(); }
            addEvent('ev.dev.stufen');
            break;
        case 'fleet': {
            const rng = new Rng();
            const tech = getTech();
            for (const [hull, disp, cls, count] of TEST_FLEET) {
                const [d, s] = autoDesign(hull, rng, disp, tech);
                if (!S.designs.some(x => x.name === cls)) S.designs.push({ id: nextId('design'), name: cls, design: d, stats: s, created: t });
                for (let i = 0; i < count; i++) addShip({ name: freeShipName(hull), design_name: cls, design: clone(d), stats: clone(s), status: 'bereit', hp: s.hp });
            }
            generateMissions();
            addEvent('ev.dev.fleet');
            break;
        }
        case 'convoy': {
            const rng = new Rng();
            const others = Object.keys(REGIONS).filter(k => !REGIONS[k].home);
            const own = others.filter(k => (S.regions[k] ?? 0) >= 50);
            const foe = others.filter(k => (S.regions[k] ?? 0) < 50);
            addMission(makeMission(rng.choice(own.length ? own : others), rng, { convoy: 'escort' }));
            addMission(makeMission(rng.choice(foe.length ? foe : others), rng, { convoy: 'raid' }));
            addEvent('ev.dev.convoy');
            break;
        }
        case 'landing': {
            const rng = new Rng();
            const coast = Object.keys(REGIONS).filter(k => TERRAIN[k]?.coast && REGIONS[k].home !== 'player');
            const foe = coast.filter(canLand);
            addMission(makeMission(rng.choice(foe.length ? foe : coast), rng, { convoy: 'landing' }));
            addEvent('ev.dev.landing');
            break;
        }
        case 'year':
            S.player.started -= yearSeconds();   // fast-forward one game year
            tick();
            break;
        case 'year10':
            S.player.started -= 10 * yearSeconds();
            tick();
            break;
        case 'admiral':
            S.admirals.forEach(a => { a.xp += 500; a.wounded_until = null; });
            addEvent('ev.dev.admiral');
            break;
        case 'night': {
            const m = makeMission(frontierRegions()[0], new Rng());
            m.night = true;
            addMission(m);
            addEvent('ev.dev.night');
            break;
        }
        case 'coast': {
            // English Channel: coast in the north, minefields, coastal batteries (as long as the enemy holds the area)
            addMission(makeMission('kanal', new Rng()));
            addEvent('ev.dev.coast');
            break;
        }
        case 'offensive':
            if (S.missions.some(m => m.data.defense)) throw new GameError(tr('err.dev.offensive'));
            if (!launchOffensive(t)) throw new GameError(tr('err.dev.noregion'));
            break;
        default:
            throw new GameError(tr('err.dev.action'));
    }
    return { ok: true };
}

function apiNewGame(body) {
    S.battles.filter(b => b.replay).forEach(b => dropReplay(b.id));   // remove replays of the old game
    newGame(body.nation);
    return { ok: true, nation: S.player.nation };
}

// ---------------------------------------------------------------------------
// Storage: IndexedDB, fallback localStorage; export/import as a file
// ---------------------------------------------------------------------------

const DB_NAME = 'admiralitaet', STORE = 'spielstand';
// slot 1 keeps the existing keys so existing test saves are kept
const TEST_SUFFIX = TEST_SAVE === null ? '' : TEST_SAVE === '1' ? '-test' : `-test-${TEST_SAVE}`;
const KEY = `stand${TEST_SUFFIX}`;
const LS_KEY = `admiralitaet:spielstand${TEST_SUFFIX}`;

function idb() {
    return new Promise((resolve, reject) => {
        if (!('indexedDB' in window)) return reject(new Error('kein IndexedDB'));
        const req = indexedDB.open(DB_NAME, 1);
        req.onupgradeneeded = () => req.result.createObjectStore(STORE);
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => reject(req.error);
    });
}

// read, write, delete single entries (replays)
async function idbRequest(mode, fn) {
    const db = await idb();
    return new Promise((resolve, reject) => {
        const tx = db.transaction(STORE, mode);
        const r = fn(tx.objectStore(STORE));
        tx.oncomplete = () => resolve(r?.result);
        tx.onerror = () => reject(tx.error);
    });
}
const idbGet = key => idbRequest('readonly', st => st.get(key));
const idbPut = (key, value) => idbRequest('readwrite', st => st.put(value, key));
const idbDelete = key => idbRequest('readwrite', st => st.delete(key));

async function readSave() {
    try {
        const db = await idb();
        const value = await new Promise((resolve, reject) => {
            const r = db.transaction(STORE, 'readonly').objectStore(STORE).get(KEY);
            r.onsuccess = () => resolve(r.result);
            r.onerror = () => reject(r.error);
        });
        if (value) return value;
    } catch { /* continue with localStorage */ }
    try { const raw = localStorage.getItem(LS_KEY); return raw ? JSON.parse(raw) : null; } catch { return null; }
}

let writeChain = Promise.resolve();
function writeSave() {
    const data = clone(S);
    writeChain = writeChain.then(async () => {
        try {
            const db = await idb();
            await new Promise((resolve, reject) => {
                const tx = db.transaction(STORE, 'readwrite');
                tx.objectStore(STORE).put(data, KEY);
                tx.oncomplete = resolve;
                tx.onerror = () => reject(tx.error);
            });
        } catch {
            try { localStorage.setItem(LS_KEY, JSON.stringify(data)); } catch { /* storage full or blocked */ }
        }
    });
    return writeChain;
}

let loaded = null;
function ensureLoaded() {
    loaded ||= (async () => {
        const saved = await readSave();
        if (saved && saved.app === 'admiralitaet' && saved.player && (saved.version || 1) >= SAVE_VERSION) {
            S = saved;
            migrate();
        } else {
            newGame();
            if (saved?.player) addEvent('ev.newrules');
        }
        try { await navigator.storage?.persist?.(); } catch { /* optional */ }
        await writeSave();
    })();
    return loaded;
}

// Game state as a file: for backup or moving to another device
export async function exportSave() {
    await ensureLoaded();
    tick();
    await writeSave();
    const data = { ...clone(S), exported: new Date().toISOString() };
    // running battle: take the snapshot from its own storage slot into the file
    data.battles = await Promise.all(data.battles.map(async b => ({ ...b, snapshot: b.finished ? null : await loadSnapshot(b) })));
    return new Blob([JSON.stringify(data)], { type: 'application/json' });
}

// Cloud save (browser version's account module): notification after every saved action with its name
// ("state" and snapshots during battle are not player actions) and the game state for uploading
const savedListeners = [];
export const onSaved = fn => { savedListeners.push(fn); };
const notifySaved = path => savedListeners.forEach(fn => { try { fn(path); } catch { /* syncing must never disturb the game */ } });
export async function saveForUpload() {
    await ensureLoaded();
    await writeChain;
    return clone(S);
}

// Remove the working copy in the browser (sign out, account deleted): game state, replays and snapshots
export async function clearLocalSave() {
    await writeChain;
    try {
        const db = await idb();
        await new Promise((resolve, reject) => {
            const tx = db.transaction(STORE, 'readwrite');
            const st = tx.objectStore(STORE);
            const r = st.getAllKeys();
            r.onsuccess = () => r.result.filter(k => k === KEY || String(k).startsWith(`${KEY}-replay-`) || String(k).startsWith(`${KEY}-snap-`))
                .forEach(k => st.delete(k));
            tx.oncomplete = resolve;
            tx.onerror = () => reject(tx.error);
        });
    } catch { /* without IndexedDB */ }
    try { localStorage.removeItem(LS_KEY); } catch { /* ignore */ }
}

export async function importSave(text) {
    let data;
    try { data = JSON.parse(text); } catch { throw new GameError(tr('err.import.json')); }
    if (data?.app !== 'admiralitaet' || !data.player || !Array.isArray(data.ships)) {
        throw new GameError(tr('err.import.app'));
    }
    if ((data.version || 1) < SAVE_VERSION) {
        throw new GameError(tr('err.import.old'));
    }
    delete data.exported;
    S = data;
    migrate();
    tick();
    await writeSave();
    notifySaved('import');
    return { ok: true, ships: S.ships.length };
}

// ---------------------------------------------------------------------------
// Interface for the UI (formerly HTTP endpoints of a server)
// ---------------------------------------------------------------------------

const ROUTES = {
    'state': apiState,
    'config': apiConfig,
    'battles': apiBattles,
    'design/evaluate': apiEvaluate,
    'design/suggest': apiSuggest,
    'design/save': apiDesignSave,
    'design/delete': apiDesignDelete,
    'build': apiBuild,
    'upgrade': apiUpgrade,
    'research': apiResearch,
    'ship/rename': apiShipRename,
    'ship/scrap': apiShipScrap,
    'ship/refit_options': apiShipRefitOptions,
    'ship/refit': apiShipRefit,
    'ship/reserve': apiShipReserve,
    'missions/refresh': apiMissionsRefresh,
    'missions/stufe': apiMissionsStufe,
    'battle/start': apiBattleStart,
    'exercise': apiExercise,
    'battle/snapshot': apiBattleSnapshot,
    'battle/resume': apiBattleResume,
    'battle/finish': apiBattleFinish,
    'battle/abort': apiBattleAbort,
    'battle/report': apiBattleReport,
    'battle/replay': apiBattleReplay,
    'dev': apiDev,
    'newgame': apiNewGame,
};
const READ_ONLY = new Set(['config', 'battles', 'design/evaluate', 'design/suggest', 'ship/refit_options', 'battle/report', 'battle/replay']);

export async function handle(path, body = {}) {
    await ensureLoaded();
    const fn = ROUTES[path];
    if (!fn) throw new Error(`Unbekannte Aktion: ${path}`);
    // Snapshot during battle (every 10 s): without backup copy, write the game state only the first time – otherwise stutter
    const light = path === 'battle/snapshot';
    const snapshotBefore = READ_ONLY.has(path) || light ? null : JSON.stringify(S);
    let result;
    try {
        result = await fn(body || {});   // some actions read from IndexedDB (replay, snapshot)
    } catch (e) {
        // a failed action must not leave the game state half changed
        if (snapshotBefore) S = JSON.parse(snapshotBefore);
        throw e instanceof GameError ? e : new Error(tr('err.game', { msg: e.message }));
    }
    if (light) { if (result.persist) await writeSave(); return { ok: true }; }
    if (!READ_ONLY.has(path)) { await writeSave(); notifySaved(path); }
    return clone(result);
}

// for the start page of the browser version (its build script reads ship types and nations from it)
export const SITE = { NATIONS, HULLS, THEATRES, autoDesign, Rng };
