// Shared helper functions

import { handle } from './welt.js';
import { t, LOCALE } from './i18n.js';

// Actions of the game world. Formerly HTTP endpoints of a server, now local in the browser (welt.js).
export function api(path, body) {
    return handle(path, body);
}

export const fmt = (n, digits = 0) =>
    Number(n).toLocaleString(LOCALE, { maximumFractionDigits: digits, minimumFractionDigits: digits });

const pad = n => String(n).padStart(2, '0');

// Remaining time for countdowns: "2 d 4:05:09", "4:05:09" or "5:09"
export function fmtDur(sec) {
    sec = Math.max(0, Math.ceil(sec));
    const d = Math.floor(sec / 86400), h = Math.floor((sec % 86400) / 3600), m = Math.floor((sec % 3600) / 60), s = sec % 60;
    if (d) return `${d} ${t('fmt.day')} ${h}:${pad(m)}:${pad(s)}`;
    return h ? `${h}:${pad(m)}:${pad(s)}` : `${m}:${pad(s)}`;
}

// Duration for planning (minutes): "45 min", "6 h 30 min", "3 d 4 h"
export function fmtSpan(minutes) {
    const m = Math.max(0, Math.round(minutes));
    if (m < 60) return `${m} min`;
    const d = Math.floor(m / 1440), h = Math.floor((m % 1440) / 60), mm = m % 60;
    if (d) return h ? `${d} ${t('fmt.day')} ${h} h` : `${d} ${t('fmt.day')}`;
    return mm ? `${h} h ${mm} min` : `${h} h`;
}

export function fmtClock(ts) {
    const d = new Date(ts * 1000);
    return t('fmt.clock', { d: pad(d.getDate()), m: pad(d.getMonth() + 1), h: pad(d.getHours()), min: pad(d.getMinutes()) });
}

export const esc = s => String(s ?? '').replace(/[&<>"']/g,
    c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

export const calName = c => `${(c / 10).toLocaleString(LOCALE)} cm`;

// Currency of the chosen nation (ℳ mark, £ pound); set after the game world is loaded
let currency = 'ℳ';
export const cur = () => currency;
export function setCurrency(sym) { currency = sym || 'ℳ'; }

// Ship type and crew rank in the chosen language (codes from the game world: dd, cl … / rank 0–4)
export const hullType = key => t(`hull.${key}`);
export const hullName = stats => (stats.hull ? hullType(stats.hull) : esc(stats.hull_name));
export const rankName = rank => t(`rank.${rank || 0}`);

export function armament(s) {
    if (s.merchant) return t('arm.none');
    let txt = `${s.main_turrets}×${s.main_barrels} ${calName(s.main.cal)}`;
    if (s.sec_count) txt += `, ${s.sec_count}× ${calName(s.sec.cal)}`;
    if (s.torps) txt += `, ${s.torps} ${t('arm.tt')}`;
    return txt;
}

export function hpBar(hp, max) {
    const f = Math.max(0, Math.min(1, hp / max));
    const cls = f > 0.6 ? '' : f > 0.3 ? 'mid' : 'low';
    return `<div class="bar hp ${cls}" title="${fmt(hp)} / ${fmt(max)}"><i style="width:${(f * 100).toFixed(1)}%"></i></div>`;
}

export function toast(msg, kind = 'info') {
    const el = document.createElement('div');
    el.className = `toast ${kind}`;
    el.textContent = msg;
    document.getElementById('toasts').appendChild(el);
    setTimeout(() => el.remove(), kind === 'error' ? 6000 : 4000);
}

// Small settings (tab, volume …). With a prefix, because several games on the same site share the storage.
const LS = 'admiralitaet:';
export const store = {
    get(key, fallback) {
        try { const v = localStorage.getItem(LS + key); return v === null ? fallback : JSON.parse(v); } catch { return fallback; }
    },
    set(key, value) {
        try { localStorage.setItem(LS + key, JSON.stringify(value)); } catch { /* ignore */ }
    },
};
