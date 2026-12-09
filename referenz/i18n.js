// Language: German and English. Texts are in lang-de.js / lang-en.js under keys,
// t('key', { name }) fills in the placeholder {name}. If an English text is missing, the German one is used;
// if that is missing too, the key appears (noticed in the language test).
// No dependencies, so welt.js, util.js and all UI parts can import it.

import de from './lang-de.js';
import en from './lang-en.js';

const DICTS = { de, en };
export const LANGS = [['de', 'Deutsch'], ['en', 'English']];
const LS_KEY = 'admiralitaet:lang';
// on the first visit the browser language (German, otherwise English); false = always German, English only via the button
const AUTO_DETECT = true;

function initialLang() {
    // ?lang=de|en (e.g. from the start page) applies and is remembered
    const fromUrl = new URLSearchParams(location.search).get('lang');
    if (DICTS[fromUrl]) {
        try { localStorage.setItem(LS_KEY, JSON.stringify(fromUrl)); } catch { /* ignore */ }
        return fromUrl;
    }
    try {
        const saved = JSON.parse(localStorage.getItem(LS_KEY));
        if (DICTS[saved]) return saved;
    } catch { /* no storage */ }
    if (!AUTO_DETECT) return 'de';
    const nav = (navigator.languages?.[0] || navigator.language || 'de').toLowerCase();
    return nav.startsWith('de') ? 'de' : 'en';
}

export const LANG = initialLang();
export const LOCALE = LANG === 'en' ? 'en-GB' : 'de-DE';

export function t(key, params) {
    let s = DICTS[LANG][key] ?? de[key] ?? key;
    if (params) s = s.replace(/\{(\w+)\}/g, (m, k) => (params[k] ?? m));
    return s;
}

// Fixed data texts of the game world (sea areas, weather, research, ranks …) are German in the code;
// they are translated via the German text itself: lang-en.js contains 'x.<German text>'.
export function tx(text) {
    if (text === null || text === undefined) return '';
    return LANG === 'de' ? String(text) : (DICTS[LANG][`x.${text}`] ?? String(text));
}

// Stored message from key and values. A value can itself be translatable:
// { k, p } = key with values, { x } = data text (see tx); everything else is inserted as it is.
export function render(k, p) {
    if (!p) return t(k);
    const out = {};
    for (const [name, v] of Object.entries(p)) {
        out[name] = v && typeof v === 'object' ? (v.k ? render(v.k, v.p) : tx(v.x)) : v;
    }
    return t(k, out);
}

// Switch language: store and reload (all texts are created when drawing)
export function setLang(lang) {
    if (!DICTS[lang] || lang === LANG) return;
    try { localStorage.setItem(LS_KEY, JSON.stringify(lang)); } catch { /* ignore */ }
    location.reload();
}

// fixed texts in index.html: data-i18n (content) and data-i18n-title (tooltip)
export function applyStatic(root = document) {
    document.documentElement.lang = LANG;
    document.title = t('app.title');
    root.querySelectorAll('[data-i18n]').forEach(el => { el.textContent = t(el.dataset.i18n); });
    root.querySelectorAll('[data-i18n-title]').forEach(el => { el.title = t(el.dataset.i18nTitle); });
}
