// Ekran rezultata: video, vremenska linija, prikazi stola i brojevi, sve na istom satu.
import { ballPixel, endNames } from './analysis.js';
import { drawPlan, drawReplay, pickLanding, sharp, startingTurn } from './court.js';
import { NET_ENDS, project } from './geom.js';
import { SIDE } from './court.js';

const $ = id => document.getElementById(id);
const SPEEDS = [1, 0.5, 0.25];
const BONES = [[11, 12], [11, 13], [13, 15], [12, 14], [14, 16], [11, 23], [12, 24], [23, 24]];
const el = (tag, props = {}, ...kids) => { const n = Object.assign(document.createElement(tag), props); n.append(...kids); return n; };
const stat = (name, value, unit = '') => el('div', {}, el('dt', { textContent: name }), el('dd', {}, value, ...(unit ? [el('small', { textContent: ` ${unit}` })] : [])));

/** Nacrtaj jedan kadar sa svim slojevima. opts: { layers, cam, result, people, bats, close, video, sw, sh, sx, sy } */
export function drawAnnotated(g, W, H, t, src, opts) {
  const { layers, video, sx, sy, sw, sh, data } = opts, cam = data.cam, res = data.result;
  g.setTransform(1, 0, 0, 1, 0, 0);
  g.fillStyle = '#000'; g.fillRect(0, 0, W, H);
  g.drawImage(video, sx, sy, sw, sh, 0, 0, W, H);
  const X = x => ((x - sx) / sw) * W, Y = y => ((y - sy) / sh) * H;
  const kx = W / sw, ky = H / sh;
  g.lineCap = 'round';

  if (layers.table && cam) {
    g.strokeStyle = 'rgb(242 178 27 / 0.9)'; g.lineWidth = 2.5;
    g.beginPath();
    cam.corners.forEach((p, i) => (i ? g.lineTo(X(p[0]), Y(p[1])) : g.moveTo(X(p[0]), Y(p[1]))));
    g.closePath(); g.stroke();
    g.setLineDash([6, 6]); g.lineWidth = 1.5; g.strokeStyle = 'rgb(243 238 229 / 0.8)';
    let a, b;
    if (data.net && data.net.length === 2) { a = data.net[0]; b = data.net[1]; }
    else { a = project(cam, [1.37, -0.08, 0]); b = project(cam, [1.37, 1.605, 0]); }
    g.beginPath(); g.moveTo(X(a[0]), Y(a[1])); g.lineTo(X(b[0]), Y(b[1])); g.stroke();
    g.setLineDash([]);
  }

  const at = (arr, t, span = 0.45) => {
    let best = null;
    for (const q of arr) { const d = Math.abs(q.t - t); if (d <= span && (!best || d < best.d)) best = { d, q }; }
    return best?.q ?? null;
  };

  if (layers.players && data.people?.length) {
    const q = at(data.people, t);
    if (q?.list) for (const p of q.list) {
      const col = SIDE[p.side] ?? '#f3eee5';
      const L = (i, j, w, a) => { const A = p.pts[i], B = p.pts[j]; if (A.v > 0.5 && B.v > 0.5) { g.strokeStyle = col; g.globalAlpha = a; g.lineWidth = w; g.beginPath(); g.moveTo(X(A.x), Y(A.y)); g.lineTo(X(B.x), Y(B.y)); g.stroke(); g.globalAlpha = 1; } };
      for (const [i, j] of BONES) L(i, j, 5, 0.2);
      for (const [i, j] of BONES) L(i, j, 1.6, 0.85);
    }
  }

  if (layers.bats && data.bats?.length) {
    const q = at(data.bats, t);
    const trail = [];
    for (const s of data.bats) { if (t - s.t >= 0 && t - s.t <= 0.4) for (const b of s.list) trail.push({ x: (b.x0 + b.x1) / 2, y: (b.y0 + b.y1) / 2, t: s.t }); }
    const pq = at(data.people ?? [], t);
    if (q?.list) for (const b of q.list) {
      const cx = (b.x0 + b.x1) / 2, cy = (b.y0 + b.y1) / 2;
      const w = (b.x1 - b.x0) * kx, h = (b.y1 - b.y0) * ky;
      let side = null, hx = null, hy = null, bd = 1e9;
      if (pq?.list) for (const p of pq.list) for (const i of [15, 16]) { const a = p.pts[i]; if (a.v > 0.5) { const d = Math.hypot(X(a.x) - X(cx), Y(a.y) - Y(cy)); if (d < bd) { bd = d; side = p.side; hx = X(a.x); hy = Y(a.y); } } }
      const col = SIDE[side ?? 0] ?? '#f3eee5';
      g.fillStyle = col;
      for (const tr of trail) { if (Math.hypot(tr.x - cx, tr.y - cy) > w * 0.8 + 12) continue; const age = (t - tr.t) / 0.4; g.globalAlpha = 0.25 * (1 - age); g.beginPath(); g.arc(X(tr.x), Y(tr.y), 2.5, 0, 7); g.fill(); }
      g.globalAlpha = 1;
      if (hx != null) { g.strokeStyle = col; g.globalAlpha = 0.55; g.lineWidth = 2; g.beginPath(); g.moveTo(hx, hy); g.lineTo(X(cx), Y(cy)); g.stroke(); g.globalAlpha = 1; }
      const r = Math.min(w, h) * 0.32;
      g.fillStyle = col; g.globalAlpha = 0.18; g.beginPath(); g.roundRect(X(b.x0), Y(b.y0), w, h, r); g.fill();
      g.globalAlpha = 1; g.strokeStyle = col; g.lineWidth = 1.6; g.beginPath(); g.roundRect(X(b.x0), Y(b.y0), w, h, r); g.stroke();
    }
  }

  if (layers.ball) {
    const R = Math.max(6, W / 160);
    const dets = data.raw?.ball ?? [];
    // traka: samo prave detekcije iz pracenja (isto kao sto si video uzivo), bez interpolacije
    for (const q of dets) {
      const age = t - q.t;
      if (age < 0 || age > 0.15) continue;
      g.globalAlpha = 0.15 + 0.55 * (1 - age / 0.15);
      g.fillStyle = '#86c8ff';
      g.beginPath(); g.arc(X(q.x), Y(q.y), Math.max(1.0, R * 0.16 * (1 - age / 0.32)), 0, 7); g.fill();
    }
    g.globalAlpha = 1;
    // prsten tacno na izmerenoj poziciji loptice (najbliza detekcija u okviru 40 ms)
    let best = null, bd = 0.045;
    for (const q of dets) { const d = Math.abs(q.t - t); if (d < bd) { bd = d; best = q; } }
    if (best) {
      const bx = X(best.x), by = Y(best.y);
      g.strokeStyle = '#86c8ff'; g.lineWidth = Math.max(2, R * 0.28);
      g.beginPath(); g.arc(bx, by, R, 0, 7); g.stroke();
      g.strokeStyle = 'rgb(13 13 15 / 0.7)'; g.lineWidth = Math.max(1, R * 0.1);
      g.beginPath(); g.arc(bx, by, R + Math.max(1.5, R * 0.18), 0, 7); g.stroke();
      // brzina aktivnog udarca pored loptice
      if (layers.speeds) {
        let act = null;
        for (const r of res.rallies) for (const sh of r.shots) if (sh.kmh && sh.t <= t + 0.03 && sh.t >= t - 2.5) act = sh;
        if (act) {
          const label = `${Math.round(act.kmh)} km/h`;
          g.font = `700 ${Math.max(12, R * 1.15)}px system-ui, sans-serif`; g.textAlign = 'left';
          const tw = g.measureText(label).width + 10, lx = bx + R * 1.6, ly = by - R * 1.6;
          g.fillStyle = 'rgb(12 11 10 / 0.78)'; g.beginPath(); g.roundRect(lx - 4, ly - R * 1.1, tw, R * 1.5, 6); g.fill();
          g.fillStyle = '#f2b21b'; g.fillText(label, lx + 1, ly);
        }
      }
    }
  }

  if (layers.speeds && cam) {
    for (const e of res.events) {
      const age = t - e.t;
      if (e.kind !== 'bounce' || age < 0 || age > 0.7) continue;
      const [u, v] = project(cam, e.p);
      if (!(u >= sx && u <= sx + sw && v >= sy && v <= sy + sh)) continue;
      g.globalAlpha = Math.max(0, 1 - age / 0.7);
      g.strokeStyle = SIDE[e.dir > 0 ? 0 : 1]; g.lineWidth = 2;
      g.beginPath(); g.arc(X(u), Y(v), 6 + 30 * age, 0, 7); g.stroke();
      g.globalAlpha = 1;
    }
    for (const r of res.rallies) for (const s of r.shots) {
      if (!s.kmh) continue;
      const b = s.bounces?.[0];
      const atHit = s.seenHit && s.hx != null && s.hy != null;
      const tt = atHit ? s.t : (b ? b.t : s.t), ax = atHit ? s.hx : (b ? b.x : null), ay = atHit ? s.hy : (b ? b.y : null);
      if (ax == null) continue;
      const age = t - tt;
      if (age < -0.05 || age > 0.9) continue;
      const a = Math.max(0, 1 - age / 0.9);
      g.globalAlpha = a;
      const label = `${Math.round(s.kmh)} km/h`, px = X(ax), py = Y(ay) - 18;
      g.font = '700 15px system-ui, sans-serif'; g.textAlign = 'center';
      const w = g.measureText(label).width + 14;
      g.fillStyle = 'rgb(12 11 10 / 0.78)'; g.beginPath(); g.roundRect(px - w / 2, py - 16, w, 22, 8); g.fill();
      g.fillStyle = SIDE[s.side]; g.fillText(label, px, py);
      g.globalAlpha = 1;
    }
  }

  // mesta doskoka (svaki skok na stolu) + brojac udaraca, kao Challenge prikaz
  if (cam && layers.speeds && res.events) {
    const bounces = res.events.filter(e => e.kind === 'bounce');
    bounces.forEach((e, i) => {
      if (e.t > t + 0.02) return;
      const [u, v] = project(cam, [e.p[0], e.p[1], 0.02]);
      if (!(u >= sx && u <= sx + sw && v >= sy && v <= sy + sh)) return;
      const px = X(u), py = Y(v), col = SIDE[e.dir > 0 ? 0 : 1], age = t - e.t;
      g.globalAlpha = 0.95;
      g.strokeStyle = col; g.lineWidth = 1.5;
      g.beginPath(); g.moveTo(px - 11, py); g.lineTo(px + 11, py); g.moveTo(px, py - 11); g.lineTo(px, py + 11); g.stroke();
      g.fillStyle = col; g.strokeStyle = '#0c0b0a'; g.lineWidth = 2;
      g.beginPath(); g.arc(px, py, 6, 0, 7); g.fill(); g.stroke();
      g.fillStyle = '#0c0b0a'; g.font = '700 11px system-ui, sans-serif'; g.textAlign = 'center';
      g.fillText(String(i + 1), px, py + 4);
      if (age < 0.6) { g.globalAlpha = 1 - age / 0.6; g.strokeStyle = col; g.lineWidth = 2; g.beginPath(); g.arc(px, py, 7 + 30 * age, 0, 7); g.stroke(); }
      g.globalAlpha = 1;
    });
    const hits = res.events.filter(e => e.kind === 'hit' && e.t <= t + 0.02).length;
    const tot = res.events.filter(e => e.kind === 'hit').length;
    if (tot) {
      const label = `${hits}/${tot} udaraca`;
      g.font = '700 14px system-ui, sans-serif'; g.textAlign = 'left';
      const tw = g.measureText(label).width + 16;
      g.fillStyle = 'rgb(12 11 10 / 0.78)'; g.beginPath(); g.roundRect(12, 12, tw, 28, 8); g.fill();
      g.fillStyle = '#f3eee5'; g.fillText(label, 20, 31);
    }
  }
}

export class Results {
  constructor({ onProblem = () => {} } = {}) {
    this.data = null; this.view = 'replay'; this.turn = 0; this.tilt = 0.42; this.t = 0; this.replayT = 0; this.lastTs = 0; this.onProblem = onProblem;
    this.layers = { ball: true, players: false, bats: false, table: true, speeds: true, close: false };
    this.video = $('video');
    this.picture = $('picture');
    this.g = this.picture.getContext('2d');
    $('play').addEventListener('click', () => this.toggle());
    this.picture.addEventListener('click', () => this.toggle());
    $('speed').addEventListener('click', () => {
      const v = this.video, next = SPEEDS[(SPEEDS.indexOf(v.playbackRate) + 1) % SPEEDS.length];
      v.playbackRate = next;
    });
    this.video.addEventListener('play', () => { this.buttons(); this.loop(); });
    this.video.addEventListener('pause', () => this.buttons());
    this.video.addEventListener('timeupdate', () => this.follow());
    $('layers').addEventListener('click', e => {
      const b = e.target.closest('button');
      if (!b) return;
      const on = b.getAttribute('aria-pressed') !== 'true';
      b.setAttribute('aria-pressed', String(on));
      this.layers[b.dataset.layer] = on;
    });
    $('court-tabs').addEventListener('click', e => { const b = e.target.closest('button'); if (b) this.setView(b.dataset.view); });
    this.wireTimeline();
    this.wireCourt();
    window.addEventListener('resize', () => { if (this.data) this.follow(); });
  }

  async open(data) {
    this.data = data;
    this.picture.width = data.video.width;
    this.picture.height = data.video.height;
    if (data.cam) this.turn = startingTurn(data.cam);
    this.video.src = data.url;
    this.video.load();
    if (this.video.readyState < 2) await new Promise(r => { this.video.addEventListener('loadeddata', r, { once: true }); this.video.addEventListener('error', r, { once: true }); setTimeout(r, 5000); });
    this.video.currentTime = data.from;
    this.fill();
    try { await this.video.play(); } catch { /* korisnik pusta rucno */ }
    this.loop();
    $('numbers').hidden = false;
    const has = { players: Boolean(data.people?.length), bats: Boolean(data.bats?.length), table: Boolean(data.cam) };
    for (const b of $('layers').children) {
      const k = b.dataset.layer;
      if (k !== 'close' && k !== 'ball' && b.dataset.layer !== 'speeds' && has[k] === false) b.hidden = true;
      if (k === 'speeds' && !has.table) b.hidden = true;
    }
  }

  close() { this.video.pause(); this.data = null; }

  fill() {
    const { result, cam } = this.data;
    const empty = { shots: 0, landed: 0, top: null, avg: null, clearance: null };
    const stats = result.stats ?? { shots: 0, longest: 0, rallies: 0, players: [empty, empty] };
    const names = cam ? endNames(cam) : ['Igrac 1', 'Igrac 2'];
    const order = names[0].startsWith('Desni') || names[0].startsWith('Dalji') ? [1, 0] : [0, 1];
    const top = Math.max(0, ...stats.players.map(p => p.top ?? 0));
    $('big').replaceChildren(stat('Udarci', stats.shots ?? 0), stat('Najduzi poen', stats.longest ?? 0, stats.longest === 1 ? 'udarac' : 'udaraca'), ...(top ? [stat('Najbrzi udarac', `${Math.round(top)}`, 'km/h')] : []));
    const speed = v => (v ? `${Math.round(v)} km/h` : 'nije vidjen');
    const rows = [['Udarci', p => String(p.shots)], ['Palo na sto', p => String(p.landed)], ['Najbrzi', p => speed(p.top)], ['Prosecna brzina', p => speed(p.avg)],
      ['Prosecna visina iznad mreze', p => (p.clearance === null ? 'nije vidjeno' : `${Math.max(0, Math.round(p.clearance * 100))} cm`)], ];
    const key = i => { const k = el('span', { className: 'key' }); k.style.setProperty('--c', SIDE[i]); return k; };
    $('players').replaceChildren(
      el('thead', {}, el('tr', {}, el('th', { scope: 'col' }, ''), ...order.map(i => el('th', { scope: 'col' }, key(i), names[i])))),
      el('tbody', {}, ...rows.map(([n, f]) => el('tr', {}, el('th', { scope: 'row', textContent: n }), ...order.map(i => el('td', { textContent: f(stats.players[i] ?? empty) }))))));
    $('rallies').replaceChildren(...(result.rallies ?? []).map((r, i) => {
      const b = el('button', { type: 'button', textContent: `Poen ${i + 1}: ${r.count} ${r.count === 1 ? 'udarac' : 'udarca'}` });
      b.addEventListener('click', () => { this.seek(r.start - 0.4); if (this.video.paused) this.toggle(); });
      return b;
    }));
  }

  follow() {
    if (!this.data) return;
    this.t = this.video.currentTime;
    if (this.video.paused) { this.replayT = this.t; this.lastTs = 0; }
    this.timeline();
    this.court();
    if (!$('numbers').hidden) {
      const now = this.data.result.rallies.findIndex(r => this.t >= r.start - 0.4 && this.t <= r.end + 0.3);
      [...$('rallies').children].forEach((b, i) => b.classList.toggle('is-on', i === now));
    }
  }

  loop() {
    if (!this.data) return;
    const v = this.video;
    { const now = performance.now(); if (!v.paused) { const dt = this.lastTs ? Math.min(0.1, (now - this.lastTs) / 1000) : 0; this.replayT += dt * 0.5; if (this.replayT > this.data.to) this.replayT = this.data.from; } this.lastTs = now; }
    if (v.readyState >= 2) {
      if (this.layers.close) {
        const g = this.data.game ?? { left: 0, top: 0, width: v.videoWidth, height: v.videoHeight };
        drawAnnotated(this.g, this.picture.width, this.picture.height, v.currentTime, v, { layers: this.layers, video: v, sx: g.left, sy: g.top, sw: g.width, sh: g.height, data: this.data });
      } else {
        drawAnnotated(this.g, this.picture.width, this.picture.height, v.currentTime, v, { layers: this.layers, video: v, sx: 0, sy: 0, sw: v.videoWidth, sh: v.videoHeight, data: this.data });
      }
    }
    requestAnimationFrame(() => { if (!v.paused && this.data) this.loop(); });
  }

  toggle() { const v = this.video; if (v.paused) v.play(); else v.pause(); }

  buttons() {
    const v = this.video;
    $('play').classList.toggle('is-on', !v.paused);
    $('play').setAttribute('aria-label', v.paused ? 'Pusti' : 'Pauziraj');
    $('speed').textContent = { 1: '1x', 0.5: '0.5x', 0.25: '0.25x' }[v.playbackRate] ?? `${v.playbackRate}x`;
  }

  seek(t) { this.video.currentTime = Math.max(this.data.from, Math.min(this.data.to, t)); this.t = this.video.currentTime; this.replayT = this.t; this.lastTs = 0; this.follow(); }

  setView(view) {
    this.view = view;
    for (const b of $('court-tabs').children) b.setAttribute('aria-pressed', String(b.dataset.view === view));
    this.court();
  }

  court() {
    const c = $('court');
    if (!this.data) return;
    if (!this.data.cam) {
      const { g, w, h } = sharp(c);
      g.fillStyle = '#9b9aa3'; g.font = '13px system-ui, sans-serif'; g.textAlign = 'center';
      g.fillText('Oznaci uglove stola da bi video 3D prikaz i mesta doskoka.', w / 2, h / 2);
      $('court-note').textContent = '';
      return;
    }
    const plan = this.view === 'plan';
    const rt = this.video.paused ? this.t : Math.min(this.data.to, Math.max(this.data.from, this.replayT || this.t));
    if (plan) drawPlan(c, this.data, this.t); else drawReplay(c, this.data, rt, this.turn, this.tilt);
    const n = this.data.result.landings.length;
    const note = plan ? `${n} ${n === 1 ? 'mesto doskoka' : 'mesta doskoka'}. Klikni tacku da vidis udarac.` : 'Prevuci da okrenes sto.';
    if ($('court-note').textContent !== note) $('court-note').textContent = note;
  }

  timeline() {
    const c = $('timeline'), { g, w, h } = sharp(c), { from, to, result } = this.data, x = t => 8 + ((w - 16) * (t - from)) / Math.max(0.01, to - from), mid = h / 2;
    g.lineCap = 'round';
    const bar = (a, b, colour, size) => { g.strokeStyle = colour; g.lineWidth = size; g.beginPath(); g.moveTo(a, mid); g.lineTo(b, mid); g.stroke(); };
    bar(x(from), x(to), 'rgb(255 255 255 / 0.14)', 5);
    for (const r of result.rallies) bar(x(r.start), x(Math.max(r.end, r.start + 0.05)), 'rgb(255 255 255 / 0.4)', 5);
    for (const r of result.rallies) for (const s of r.shots) { g.fillStyle = SIDE[s.side]; g.fillRect(x(s.t) - 1, mid - 11, 2, 22); }
    g.fillStyle = '#fff';
    g.beginPath(); g.arc(x(Math.min(to, Math.max(from, this.t))), mid, 7, 0, 7); g.fill();
  }

  wireTimeline() {
    const c = $('timeline');
    const go = e => { if (!this.data) return; const b = c.getBoundingClientRect(), { from, to } = this.data; this.video.pause(); this.seek(from + ((e.clientX - b.left - 8) / (b.width - 16)) * (to - from)); };
    c.addEventListener('pointerdown', e => c.setPointerCapture(e.pointerId));
    c.addEventListener('pointermove', e => { if (e.buttons) go(e); });
    c.addEventListener('keydown', e => {
      if (!this.data) return;
      const d = { ArrowLeft: -0.1, ArrowRight: 0.1 }[e.key];
      if (d) { e.preventDefault(); this.video.pause(); this.seek(this.t + d); }
      if (e.key === ' ') { e.preventDefault(); this.toggle(); }
    });
  }

  wireCourt() {
    const c = $('court');
    c.addEventListener('pointerdown', e => {
      if (!this.data) return;
      if (this.view === 'plan') {
        const b = c.getBoundingClientRect(), hit = pickLanding(c, this.data, e.clientX - b.left, e.clientY - b.top);
        if (hit) { this.video.pause(); this.seek(hit.t); }
        return;
      }
      c.setPointerCapture(e.pointerId);
      const x0 = e.clientX, y0 = e.clientY, turn = this.turn, tilt = this.tilt;
      const move = m => { this.turn = turn - (m.clientX - x0) * 0.008; this.tilt = Math.max(0.08, Math.min(1.45, tilt + (m.clientY - y0) * 0.006)); this.court(); };
      const end = () => { c.removeEventListener('pointermove', move); c.removeEventListener('pointerup', end); c.removeEventListener('pointercancel', end); };
      c.addEventListener('pointermove', move); c.addEventListener('pointerup', end); c.addEventListener('pointercancel', end);
    });
  }

  /** Snimi oznacen video (webm) od from do to. */
  async save(onProgress) {
    const data = this.data, v = this.video;
    const wasPlaying = !v.paused;
    v.pause();
    const W = Math.min(1280, v.videoWidth), H = Math.round((W * v.videoHeight) / v.videoWidth);
    const c = document.createElement('canvas'); c.width = W; c.height = H;
    const g = c.getContext('2d');
    const stream = c.captureStream(30);
    const mime = ['video/webm;codecs=vp9', 'video/webm;codecs=vp8', 'video/webm'].find(m => MediaRecorder.isTypeSupported(m)) || '';
    const rec = new MediaRecorder(stream, mime ? { mimeType: mime, videoBitsPerSecond: 6_000_000 } : undefined);
    const chunks = [];
    rec.ondataavailable = e => { if (e.data.size) chunks.push(e.data); };
    const done = new Promise(res => { rec.onstop = () => res(new Blob(chunks, { type: mime || 'video/webm' })); });
    v.currentTime = data.from;
    await new Promise(r => { if (v.readyState >= 2) r(); else v.addEventListener('loadeddata', r, { once: true }); });
    rec.start(250);
    try { await v.play(); } catch { /* nastavi i bez zvuka */ }
    await new Promise(res => {
      const tick = () => {
        if (!this.data) return res();
        const t = v.currentTime;
        const gx = data.game ?? { left: 0, top: 0, width: v.videoWidth, height: v.videoHeight };
        drawAnnotated(g, W, H, t, v, { layers: this.layers, video: v, sx: gx.left, sy: gx.top, sw: gx.width, sh: gx.height, data });
        onProgress?.(Math.min(1, (t - data.from) / Math.max(0.01, data.to - data.from)));
        if (t >= data.to - 0.03 || v.ended) return res();
        requestAnimationFrame(tick);
      };
      tick();
    });
    v.pause();
    rec.stop();
    const blob = await done;
    if (wasPlaying) { v.currentTime = data.to; }
    return blob;
  }
}
