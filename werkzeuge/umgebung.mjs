// Browser stand-ins so that referenz/welt.js (and battle.js) run under Node.
// Clock and randomness can be controlled so Godot can replay the same runs.
const speicher = new Map();
globalThis.window = globalThis;
globalThis.location = { search: '', hostname: 'localhost' };   // localhost = test helpers allowed, not a test server
globalThis.localStorage = {
    getItem: k => (speicher.has(k) ? speicher.get(k) : null),
    setItem: (k, v) => speicher.set(k, String(v)),
    removeItem: k => speicher.delete(k),
};
Object.defineProperty(globalThis, 'navigator', { value: { language: 'de', languages: ['de'] }, configurable: true });

export const uhr = { t: 1_800_000_000 };
Date.now = () => uhr.t * 1000;

// mulberry32 – welt.gd produces the same sequence in test mode
let saat = 1;
export function zufallStart(s) { saat = s >>> 0; }
export const zufallStand = () => saat;
Math.random = () => {
    saat = (saat + 0x6D2B79F5) >>> 0;
    let t = saat;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};
