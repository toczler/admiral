// Drawing routines for ships: side view (design) and top view (battle)

import { LOCALE, t } from './i18n.js';

export function setupCanvas(canvas) {
    const dpr = window.devicePixelRatio || 1;
    const w = canvas.clientWidth, h = canvas.clientHeight;
    if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
        canvas.width = Math.round(w * dpr);
        canvas.height = Math.round(h * dpr);
    }
    const ctx = canvas.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    return { ctx, w, h };
}

// superstructure area between forward and aft turrets (share from the bow)
function superstructureSpan(s) {
    const fore = s.turrets.filter(t => t.arc === 'fore').map(t => t.pos);
    const aft = s.turrets.filter(t => t.arc === 'aft').map(t => t.pos);
    const a = (fore.length ? Math.max(...fore) : 0.15) + 0.07;
    const b = (aft.length ? Math.min(...aft) : 0.85) - 0.07;
    return [a, Math.max(a + 0.1, b)];
}

function funnelCount(s) {
    if (s.hull === 'dd') return s.shp > 40000 ? 2 : 1;
    return s.shp > 120000 ? 2 : s.shp > 30000 ? 2 : 1;
}

export function drawSideView(canvas, s, { showArmor = false, showName = true } = {}) {
    const { ctx, w: W, h: H } = setupCanvas(canvas);
    const wl = H * 0.66;

    const sky = ctx.createLinearGradient(0, 0, 0, wl);
    sky.addColorStop(0, '#1b3049');
    sky.addColorStop(1, '#3a6386');
    ctx.fillStyle = sky;
    ctx.fillRect(0, 0, W, wl);
    const sea = ctx.createLinearGradient(0, wl, 0, H);
    sea.addColorStop(0, '#1d5076');
    sea.addColorStop(1, '#0b2236');
    ctx.fillStyle = sea;
    ctx.fillRect(0, wl, W, H - wl);
    if (!s) return;

    const margin = 26;
    const Lpx = W - margin * 2;
    const m = Lpx / s.length;            // pixels per metre
    const bowX = W - margin;
    const X = pos => bowX - pos * Lpx;
    const fb = (3 + s.length * 0.04) * m; // freeboard
    const dr = (2 + s.length * 0.035) * m; // draught
    const sheer = fb * 0.4;
    const deckAt = pos => wl - fb - sheer * Math.pow(1 - pos, 4) - fb * 0.08 * Math.pow(pos, 6);

    // Hull
    ctx.beginPath();
    ctx.moveTo(X(1), deckAt(1));
    for (let p = 1; p >= 0; p -= 0.02) ctx.lineTo(X(p), deckAt(p));
    ctx.lineTo(X(0) + 3, deckAt(0) - 1);
    ctx.quadraticCurveTo(X(0.01), wl + dr * 0.3, X(0.06), wl + dr);
    ctx.lineTo(X(0.9), wl + dr);
    ctx.quadraticCurveTo(X(0.99), wl + dr * 0.6, X(1), wl - fb * 0.15);
    ctx.closePath();
    ctx.save();
    ctx.clip();
    ctx.fillStyle = '#4b5865';
    ctx.fillRect(0, 0, W, wl);
    ctx.fillStyle = '#6e2b25';                 // anti-fouling paint
    ctx.fillRect(0, wl, W, H);
    ctx.fillStyle = 'rgba(0,0,0,.25)';
    ctx.fillRect(0, wl - 1, W, 2);
    // belt armour
    if (showArmor && s.belt > 0) {
        const bh = (2 + s.length / 45) * m;
        ctx.fillStyle = `rgba(150,170,190,${0.25 + Math.min(1, s.belt / 400) * 0.6})`;
        ctx.fillRect(X(0.8), wl - bh * 0.6, X(0.2) - X(0.8), bh);
    }
    // portholes
    ctx.fillStyle = 'rgba(220,230,240,.35)';
    for (let p = 0.08; p < 0.95; p += 0.035) ctx.fillRect(X(p), deckAt(p) + fb * 0.3, 1.2, 1.2);
    ctx.restore();
    ctx.strokeStyle = '#1e252c';
    ctx.lineWidth = 1;
    ctx.stroke();

    // Superstructure
    const [a, b] = superstructureSpan(s);
    const hasMid = s.turrets.some(t => t.arc === 'mid');
    const blocks = hasMid ? [[a, 0.46], [0.58, b]] : [[a, b]];
    const houseH = Math.max(3, s.length * 0.018) * m;
    ctx.fillStyle = '#7d8995';
    for (const [p1, p2] of blocks) {
        if (p2 <= p1) continue;
        ctx.fillRect(X(p2), deckAt(p1) - houseH, X(p1) - X(p2), houseH + 1);
    }
    // Bridge tower
    const towerH = Math.max(6, s.length * 0.06) * m;
    const towerW = Math.max(4, s.length * 0.03) * m;
    const tx = X(a + 0.02);
    ctx.fillStyle = '#8b97a3';
    ctx.fillRect(tx - towerW, deckAt(a) - houseH - towerH, towerW, towerH);
    ctx.fillStyle = '#9fabb6';
    ctx.fillRect(tx - towerW * 1.3, deckAt(a) - houseH - towerH - 2 * m, towerW * 1.6, 2.5 * m);
    // Mast
    ctx.strokeStyle = '#a8b3bd';
    ctx.lineWidth = Math.max(1, 0.6 * m);
    ctx.beginPath();
    ctx.moveTo(tx - towerW / 2, deckAt(a) - houseH - towerH);
    ctx.lineTo(tx - towerW / 2, deckAt(a) - houseH - towerH - s.length * 0.05 * m);
    ctx.stroke();
    // Funnels
    const nf = funnelCount(s);
    const fw = Math.max(3, s.length * 0.022) * m;
    const fh = Math.max(5, s.length * 0.05) * m;
    const fStart = hasMid ? 0.38 : a + (b - a) * 0.35;
    const fEnd = hasMid ? 0.43 : a + (b - a) * 0.7;
    for (let i = 0; i < nf; i++) {
        const p = nf === 1 ? (fStart + fEnd) / 2 : fStart + (fEnd - fStart) * i / (nf - 1);
        const y0 = deckAt(p) - houseH;
        ctx.fillStyle = '#5d6872';
        ctx.beginPath();
        ctx.moveTo(X(p) - fw / 2, y0);
        ctx.lineTo(X(p) - fw / 2 + fw * 0.15, y0 - fh);
        ctx.lineTo(X(p) + fw / 2 + fw * 0.15, y0 - fh);
        ctx.lineTo(X(p) + fw / 2, y0);
        ctx.fill();
        ctx.fillStyle = '#22282e';
        ctx.fillRect(X(p) - fw / 2 + fw * 0.15, y0 - fh, fw, fh * 0.12);
    }

    // Secondary armament
    const secPerSide = Math.ceil((s.sec_count || 0) / 2);
    if (secPerSide && s.sec) {
        const sw = Math.max(2.5, s.sec.cal * 0.028) * m;
        for (let i = 0; i < secPerSide; i++) {
            const p = a + 0.02 + (b - a - 0.04) * (secPerSide === 1 ? 0.5 : i / (secPerSide - 1));
            const y = deckAt(p) - houseH * (i % 2 ? 1 : 0.15);
            drawGun(ctx, X(p), y, sw, sw * 0.5, s.sec.cal * 0.04 * m, 1, p < 0.5, '#8c97a1');
        }
    }
    // Torpedo tubes
    if (s.torps) {
        const mounts = Math.ceil(s.torps / 4);
        ctx.fillStyle = '#39424a';
        for (let i = 0; i < mounts; i++) {
            const p = b - 0.02 - i * 0.05;
            ctx.fillRect(X(p) - 3 * m, deckAt(p) - 1.6 * m, 7 * m, 1.6 * m);
        }
    }
    // Main armament
    for (const t of s.turrets) {
        const tw = Math.max(4, s.main.cal * 0.03) * m;
        const th = tw * 0.42;
        const base = deckAt(t.pos) - (t.superfiring ? houseH * 1.1 : 0);
        if (t.superfiring) {
            ctx.fillStyle = '#5a6672';
            ctx.fillRect(X(t.pos) - tw * 0.35, base, tw * 0.7, deckAt(t.pos) - base);
        }
        drawGun(ctx, X(t.pos), base, tw, th, s.main.cal * 0.045 * m, s.main_barrels, t.arc !== 'aft', '#a5b0ba');
    }

    // Scale
    const scaleM = s.length > 150 ? 50 : 20;
    ctx.strokeStyle = 'rgba(255,255,255,.6)';
    ctx.fillStyle = 'rgba(255,255,255,.7)';
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(margin, H - 14);
    ctx.lineTo(margin + scaleM * m, H - 14);
    ctx.moveTo(margin, H - 18); ctx.lineTo(margin, H - 10);
    ctx.moveTo(margin + scaleM * m, H - 18); ctx.lineTo(margin + scaleM * m, H - 10);
    ctx.stroke();
    ctx.font = '11px Segoe UI, sans-serif';
    ctx.fillText(`${scaleM} m`, margin + scaleM * m + 6, H - 10);
    ctx.textAlign = 'right';
    const dims = `${s.length.toLocaleString(LOCALE)} m × ${s.beam.toLocaleString(LOCALE)} m`;
    ctx.fillText(showName ? `${t(`hull.${s.hull}`)} · ${dims}` : dims, W - margin, 18);
    ctx.textAlign = 'left';
}

function drawGun(ctx, x, yBase, w, h, barrelLen, barrels, forward, color) {
    const dir = forward ? 1 : -1;
    ctx.strokeStyle = '#5c666f';
    ctx.lineWidth = Math.max(1, h * 0.18);
    for (let i = 0; i < barrels; i++) {
        const y = yBase - h * 0.55 + (i - (barrels - 1) / 2) * Math.max(0.6, h * 0.08);
        ctx.beginPath();
        ctx.moveTo(x + dir * w * 0.3, y);
        ctx.lineTo(x + dir * (w * 0.3 + barrelLen), y - barrelLen * 0.04);
        ctx.stroke();
    }
    ctx.fillStyle = color;
    ctx.beginPath();
    const x0 = x - w / 2, y0 = yBase - h;
    ctx.moveTo(x0, yBase);
    ctx.lineTo(x0 + (forward ? 0 : w * 0.15), y0);
    ctx.lineTo(x0 + w - (forward ? w * 0.15 : 0), y0);
    ctx.lineTo(x0 + w, yBase);
    ctx.closePath();
    ctx.fill();
}

// Top view: ctx already sits at the ship's centre and is rotated to the course (bow = +x)
export function drawTopShip(ctx, sh, px, colors) {
    const L = sh.L * px, B = sh.B * px;
    ctx.beginPath();
    ctx.moveTo(L / 2, 0);
    ctx.quadraticCurveTo(L * 0.32, B / 2, L * 0.15, B / 2);
    ctx.lineTo(-L * 0.38, B / 2);
    ctx.quadraticCurveTo(-L / 2, B * 0.45, -L / 2, 0);
    ctx.quadraticCurveTo(-L / 2, -B * 0.45, -L * 0.38, -B / 2);
    ctx.lineTo(L * 0.15, -B / 2);
    ctx.quadraticCurveTo(L * 0.32, -B / 2, L / 2, 0);
    ctx.closePath();
    ctx.fillStyle = colors.hull;
    ctx.fill();
    ctx.lineWidth = 1;
    ctx.strokeStyle = colors.edge;
    ctx.stroke();

    const s = sh.stats;
    const [a, b] = superstructureSpan(s);
    // Superstructure (pos from the bow -> x = (0.5 - pos) * L)
    ctx.fillStyle = colors.deck;
    ctx.fillRect((0.5 - b) * L, -B * 0.25, (b - a) * L, B * 0.5);
    ctx.fillStyle = 'rgba(30,35,40,.85)';
    const nf = funnelCount(s);
    for (let i = 0; i < nf; i++) {
        const p = a + (b - a) * (nf === 1 ? 0.5 : 0.35 + 0.35 * i / (nf - 1));
        ctx.beginPath();
        ctx.ellipse((0.5 - p) * L, 0, Math.max(1, B * 0.16), Math.max(0.8, B * 0.12), 0, 0, Math.PI * 2);
        ctx.fill();
    }
    // Turrets
    const r = Math.min(B * 0.42, Math.max(B * 0.2, s.main.cal * 0.016 * px));
    const barrelLen = s.main.cal * 0.045 * px;
    sh.turrets.forEach(t => {
        const x = (0.5 - t.pos) * L;
        ctx.save();
        ctx.translate(x, 0);
        ctx.rotate(t.angle);
        ctx.strokeStyle = t.disabled ? '#5a2a26' : '#2c3238';
        ctx.lineWidth = Math.max(0.8, r * 0.22);
        const n = s.main_barrels;
        for (let i = 0; i < n; i++) {
            const off = (i - (n - 1) / 2) * r * 0.42;
            ctx.beginPath();
            ctx.moveTo(r * 0.5, off);
            ctx.lineTo(r * 0.5 + barrelLen, off);
            ctx.stroke();
        }
        ctx.fillStyle = t.disabled ? '#7a332c' : colors.turret;
        ctx.beginPath();
        ctx.arc(0, 0, r, 0, Math.PI * 2);
        ctx.fill();
        ctx.restore();
    });
}
