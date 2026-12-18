// Iz putanje loptice izvodi skokove, udarce i poene. Ciste funkcije, bez browser API-ja.
import { BALL_R, LENGTH, NET_HEIGHT, WIDTH, cameraCentre, fitFlight, flight, fly, norm, onPlane, project, refineBounce, solve } from './geom.js';

const CHUNK_GAP = 0.3;   // s bez loptice: prekid putanje
const RALLY_GAP = 1.6;   // s bez skoka: poen je gotov
const EDGE = 0.07;       // m, koliko van ivice stola skok sme da se pojavi
const BREAK_COST = 14;   // koliko fit mora da bude bolji da bi dobio novi zavoj
const MAX_SPEED = 35;    // m/s, najbrzi udarac ikad izmeren
const FIT_LIMIT = 2.6;   // let ciji su poeni dalje od ovoga se ne veruje
const LOOSE = { sigmaMul: 2.4, breakCost: 40, fitLimit: 3.4 }; // za sumnjivu detekciju (mala loptica, nizak fps)

/** Zadrzi najduzi verodostojan niz pokreta u svakom delu. Ostalo su druge bele stvari, ne loptica. */
export function clean(track, unit, fps) {
  const limit = 70 * Math.max(1, 30 / fps) * unit;
  const linked = (a, b) => b.t - a.t < 0.2 && Math.hypot(a.x - b.x, a.y - b.y) / Math.max(1, (b.t - a.t) * fps) < limit;
  const steps = [];
  track.forEach((p, i) => {
    const prev = [1, 2, 3].map(k => i - k).filter(j => j >= 0 && linked(track[j], p));
    const from = prev.reduce((m, j) => (m < 0 || steps[j].length > steps[m].length ? j : m), -1);
    steps.push({ from, length: from < 0 ? 1 : steps[from].length + 1, run: from < 0 ? i : steps[from].run });
  });
  const ends = new Map();
  steps.forEach((q, i) => { if (q.length > (steps[ends.get(q.run)]?.length ?? 1)) ends.set(q.run, i); });
  const keep = new Set();
  for (const end of ends.values()) for (let i = end; i >= 0; i = steps[i].from) keep.add(i);
  return track.filter((_, i) => keep.has(i));
}

/** Popuni kratke praznine u putanji (do ~4 kadra) linearnom interpolacijom. */
export function fillGaps(track, fps) {
  if (track.length < 2) return track;
  const dt = 1 / Math.max(1, fps || 30), out = [];
  for (let i = 0; i < track.length; i++) {
    const a = track[i]; out.push(a);
    const b = track[i + 1];
    if (!b) break;
    const gap = b.t - a.t;
    if (gap > dt * 1.6 && gap <= Math.max(0.2, dt * 5.5)) {
      const n = Math.min(6, Math.round(gap / dt));
      for (let k = 1; k < n; k++) {
        const f = k / n;
        out.push({ t: a.t + gap * f, x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f, s: 0 });
      }
    }
  }
  return out;
}

export function chunks(track, gap = CHUNK_GAP) {
  const out = [];
  for (const p of track) {
    const c = out[out.length - 1];
    if (c && p.t - c[c.length - 1].t <= gap) c.push(p); else out.push([p]);
  }
  return out.filter(c => c.length >= 4);
}

function quadratic(pts, t0) {
  const s = [0, 0, 0, 0, 0], bx = [0, 0, 0], by = [0, 0, 0];
  for (const p of pts) {
    const t = p.t - t0;
    let k = 1;
    for (let i = 0; i < 5; i++) { s[i] += k; if (i < 3) { bx[i] += k * p.x; by[i] += k * p.y; } k *= t; }
  }
  const A = [[s[0], s[1], s[2]], [s[1], s[2], s[3]], [s[2], s[3], s[4]]];
  const a = solve(A, bx), b = solve(A, by);
  return a && b && { t0, a, b };
}

const evalQ = (q, t) => { const d = t - q.t0; return [q.a[0] + d * (q.a[1] + d * q.a[2]), q.b[0] + d * (q.b[1] + d * q.b[2])]; };

/** Razbij putanju na glatke lukove. Svaki spoj je skok ili udarac. */
export function arcs(pts, unit, sigmaMul = 1.3, breakCost = BREAK_COST) {
  const n = pts.length, sigma = sigmaMul * unit, best = new Array(n + 1).fill(Infinity), from = new Array(n + 1).fill(0), fits = {};
  best[0] = 0;
  for (let j = 3; j <= n; j++) {
    for (let i = Math.max(0, j - 40); i <= j - 3; i++) {
      if (best[i] === Infinity) continue;
      const seg = pts.slice(i, j), q = quadratic(seg, seg[0].t);
      if (!q) continue;
      const sse = seg.reduce((s, p) => { const [x, y] = evalQ(q, p.t); return s + Math.min(25, ((x - p.x) ** 2 + (y - p.y) ** 2) / sigma ** 2); }, 0);
      const c = best[i] + sse + breakCost;
      if (c < best[j]) { best[j] = c; from[j] = i; fits[j] = q; }
    }
  }
  const out = [];
  for (let j = n; j > 0 && best[j] < Infinity; j = from[j]) out.unshift({ pts: pts.slice(from[j], j), q: fits[j] });
  return out;
}

function join(a, b) {
  const t0 = a.pts[a.pts.length - 1].t, t1 = b.pts[0].t;
  let best = { d: Infinity };
  for (let i = 0; i <= 24; i++) {
    const t = t0 + ((t1 - t0) * i) / 24, p = evalQ(a.q, t), q = evalQ(b.q, t), d = Math.hypot(p[0] - q[0], p[1] - q[1]);
    if (d < best.d) best = { d, t, x: (p[0] + q[0]) / 2, y: (p[1] + q[1]) / 2 };
  }
  return best;
}

/** Priblizna pozicija duz stola za lopticu u vazduhu. */
export function alongTable(cam, p) {
  const c = cameraCentre(cam), sideOn = Math.abs(c[1] - WIDTH / 2) > Math.abs(c[0] - LENGTH / 2) * 0.6;
  if (!sideOn) return onPlane(cam, p, 0.2)?.[0] ?? null;
  const a = onPlane(cam, p, 0), k = a && (WIDTH / 2 - c[1]) / (a[1] - c[1]);
  if (a) return c[0] + k * (a[0] - c[0]);
  const b = onPlane(cam, p, c[2] + 1);
  return b && c[0] + ((WIDTH / 2 - c[1]) / (b[1] - c[1])) * (b[0] - c[0]);
}

const onTable = p => p && p[0] > -EDGE && p[0] < LENGTH + EDGE && p[1] > -EDGE && p[1] < WIDTH + EDGE;

function unbroken(pts, t) {
  const cut = pts.findIndex((p, i) => Math.abs(p.t - t) > 0.45 || Math.abs(p.t - (i ? pts[i - 1].t : t)) > 0.2);
  return cut < 0 ? pts : pts.slice(0, cut);
}

function testBounce(cam, a, b, j, sigma, fitLimit = FIT_LIMIT) {
  const p = onPlane(cam, [j.x, j.y], BALL_R);
  if (!onTable(p)) return null;
  const anchor = { t: j.t, p };
  const pa = unbroken([...a.pts].reverse(), j.t).reverse(), pb = unbroken(b.pts, j.t);
  const through = (v, k) => [v[0] * k, v[1] * k, -v[2] * k];
  // Probaj oba redosleda fitovanja: duzi luk prvo, pa kradji; prihvati onaj koji daje fizicki ispravan skok.
  const attempt = beforeFirst => {
    let before, after;
    if (beforeFirst) {
      before = fitFlight(cam, pa, anchor, { sigma });
      after = before && fitFlight(cam, pb, anchor, { sigma, prior: through(before.v, 0.9) });
    } else {
      after = fitFlight(cam, pb, anchor, { sigma });
      before = after && fitFlight(cam, pa, anchor, { sigma, prior: through(after.v, 1.1) });
    }
    if (!before || !after || before.err > fitLimit || after.err > fitLimit) return null;
    if (before.v[2] > -0.3 || after.v[2] < 0.3) return null;
    if (before.v[0] * after.v[0] < 0 || Math.abs(before.v[0]) < 0.4) return null;
    if (norm(before.v) > MAX_SPEED || after.v[2] > -before.v[2] * 1.6 + 0.8) return null;
    return { before, after };
  };
  const first = pa.length >= pb.length;
  const a1 = attempt(first), a2 = attempt(!first);
  const got = a1 && a2 ? (a1.before.err + a1.after.err <= a2.before.err + a2.after.err ? a1 : a2) : (a1 ?? a2);
  if (!got) return null;
  const { before, after } = got;
  const r = refineBounce(cam, pa, pb, j.t, p, before, after, sigma);
  const best = r && onTable(r.p) && r.before.v[0] * before.v[0] > 0 ? r : { t: j.t, p, before, after };
  return { kind: 'bounce', ...best, x: j.x, y: j.y, dir: Math.sign(before.v[0]), from: a.pts[0].t, to: b.pts[b.pts.length - 1].t };
}


/** Horizontalna brzina iz projekcije na ravan stola (linearni fit). */
function groundVel(pts, cam) {
  const arr = pts.map(o => ({ t: o.t, w: onPlane(cam, [o.x, o.y], BALL_R) })).filter(o => o.w);
  if (arr.length < 2) return null;
  const n = arr.length, t0 = arr[0].t;
  let st = 0, sx = 0, sy = 0, stt = 0, stx = 0, sty = 0;
  for (const o of arr) { const t = o.t - t0; st += t; sx += o.w[0]; sy += o.w[1]; stt += t * t; stx += t * o.w[0]; sty += t * o.w[1]; }
  const den = n * stt - st * st;
  if (Math.abs(den) < 1e-9) return null;
  return [(n * stx - st * sx) / den, (n * sty - st * sy) / den];
}

/** Nadji vertikalnu brzinu (vz) koja najbolje pogadja piksele, uz fiksnu horizontalnu brzinu. */
function fitVz(cam, p, vxy, tb, pts, sign) {
  let best = null;
  const times = pts.map(o => o.t - tb);
  for (let z = 0.15; z <= 3.5; z += 0.05) {
    const v = [vxy[0], vxy[1], sign * z], path = flight(p, v, times, 0).path;
    let err = 0, n = 0;
    for (let i = 0; i < pts.length; i++) {
      const [u, w] = project(cam, path[i]);
      if (!Number.isFinite(u) || !Number.isFinite(w)) continue;
      err += Math.min(120, Math.hypot(u - pts[i].x, w - pts[i].y)); n++;
    }
    const mean = n ? err / n : Infinity;
    if (!best || mean < best.err) best = { err: mean, vz: sign * z };
  }
  return best;
}

/**
 * Geometrijski skokovi kao rezerva kad 3D fit odbaci sumnjiv luk: tacka gde je loptica najniza u slici,
 * projekcija padne na sto, pre toga pada a posle se dize, i horizontalni smer se nastavlja.
 */
export function geometricBounces(track, cam, unit = 1) {
  const events = [];
  for (const c of chunks(track)) {
    const n = c.length;
    for (let i = 3; i < n - 3; i++) {
      const q = c[i];
      let isMax = true;
      for (let k = -3; k <= 3; k++) if (k && c[i + k].y > q.y + 0.01) { isMax = false; break; }
      if (!isMax) continue;
      // dozvoli ravan vrh (interpolisani kadar): susedi nisu iznad, a bar jedan je spustio bar 0.5 px
      if (q.y < c[i - 1].y || q.y < c[i + 1].y) continue;
      if (q.y - Math.min(c[i - 1].y, c[i + 1].y) < 0.5) continue;
      if (events.length && q.t - events[events.length - 1].t < 0.15) continue;
      const p = onPlane(cam, [q.x, q.y], BALL_R);
      if (!onTable(p)) continue;
      const beforePts = c.slice(Math.max(0, i - 5), i).filter(o => q.t - o.t <= 0.25);
      const afterPts = c.slice(i + 1, i + 6).filter(o => o.t - q.t <= 0.25);
      if (beforePts.length < 2 || afterPts.length < 2) continue;
      const vb = groundVel(beforePts, cam), va = groundVel(afterPts, cam);
      if (!vb || !va) continue;
      const sy1 = (q.y - beforePts[0].y) / Math.max(0.01, q.t - beforePts[0].t);
      const sy2 = (afterPts[afterPts.length - 1].y - q.y) / Math.max(0.01, afterPts[afterPts.length - 1].t - q.t);
      if (sy1 < 5 || sy2 > -5) continue;
      if (vb[0] * va[0] < -3) continue;
      const hb = Math.hypot(vb[0], vb[1]), ha = Math.hypot(va[0], va[1]);
      if (hb > 35 || ha > 35 || Math.max(hb, ha) < 0.25) continue;
      const vzB = fitVz(cam, p, vb, q.t, beforePts, -1), vzA = fitVz(cam, p, va, q.t, afterPts, 1);
      if (!vzB || !vzA || vzB.err > 200 || vzA.err > 200) continue;
      const vb3 = [vb[0], vb[1], vzB.vz], va3 = [va[0], va[1], vzA.vz];
      const dir = Math.sign(vb[0]) || Math.sign(va[0]) || 1;
      const wrap = (v, err, spin = 0) => ({ v, spin, err, at: u => fly(p, v, u - q.t, spin) });
      let before = wrap(vb3, vzB.err), after = wrap(va3, vzA.err);
      // Bolji 3D fit kroz piksele kad uspe (tacniji prikaz putanje i brzina od grube procene)
      const anchor = { t: q.t, p }, sigma = 2.4 * unit;
      const tryFit = (paFirst) => {
        let bf, af;
        if (paFirst) {
          bf = fitFlight(cam, beforePts, anchor, { sigma });
          af = bf && fitFlight(cam, afterPts, anchor, { sigma, prior: [bf.v[0] * 0.9, bf.v[1] * 0.9, -bf.v[2] * 0.9] });
        } else {
          af = fitFlight(cam, afterPts, anchor, { sigma });
          bf = af && fitFlight(cam, beforePts, anchor, { sigma, prior: [af.v[0] * 1.1, af.v[1] * 1.1, -af.v[2] * 1.1] });
        }
        if (!bf || !af || bf.err > 4.5 || af.err > 4.5) return null;
        if (bf.v[2] > -0.1 || af.v[2] < 0.1) return null;
        if (bf.v[0] * af.v[0] < 0) return null;
        const nb = norm(bf.v), na = norm(af.v);
        if (nb > 30 || na > 30 || nb < 0.5 || na < 0.5) return null;
        return { bf, af };
      };
      const fitted = tryFit(beforePts.length >= afterPts.length) ?? tryFit(beforePts.length < afterPts.length);
      if (fitted) {
        before = { v: fitted.bf.v, spin: fitted.bf.spin, err: fitted.bf.err, at: fitted.bf.at };
        after = { v: fitted.af.v, spin: fitted.af.spin, err: fitted.af.err, at: fitted.af.at };
      }
      events.push({ kind: 'bounce', t: q.t, p, before, after, x: q.x, y: q.y, dir, from: c[0].t, to: c[n - 1].t, geo: true });
    }
  }
  return events;
}

/** Svi skokovi i udarci u putanji. */
export function findEvents(track, cam, unit, opts = {}) {
  const events = [];
  const sigma = (opts.sigmaMul ?? 1.3) * unit, fitLimit = opts.fitLimit ?? FIT_LIMIT;
  for (const c of chunks(track)) {
    const s = arcs(c, unit, opts.sigmaMul ?? 1.3, opts.breakCost ?? BREAK_COST);
    for (let i = 0; i + 1 < s.length; i++) {
      const j = join(s[i], s[i + 1]);
      const low = [s[i].pts[s[i].pts.length - 1], s[i + 1].pts[0]].reduce((p, q) => (q.y > p.y ? q : p));
      const b = testBounce(cam, s[i], s[i + 1], j, sigma, fitLimit) ?? (low.y > j.y ? testBounce(cam, s[i], s[i + 1], low, sigma, fitLimit) : null);
      if (b) { events.push(b); continue; }
      const xs = [s[i], s[i + 1]].map(k => k.pts.map(p => alongTable(cam, [p.x, p.y])).filter(v => v !== null));
      if (xs.some(v => v.length < 2)) continue;
      const [da, db] = xs.map(v => v[v.length - 1] - v[0]);
      if (da * db < 0 && Math.abs(da) > 0.15 && Math.abs(db) > 0.15) events.push({ kind: 'hit', t: j.t, x: j.x, y: j.y, dir: Math.sign(db), reach: Math.abs(db), along: xs[1][0] });
    }
  }
  return applyRules(events.sort((a, b) => a.t - b.t));
}

const farSide = e => (e.dir > 0 ? e.p[0] > LENGTH / 2 : e.p[0] < LENGTH / 2);

/** Samo servis sme da skoci na svojoj strani. Inace je taj zavoj bio udarac. */
function applyRules(events) {
  let prev = null;
  return events.map(e => {
    if (e.kind !== 'bounce') return e;
    const midRally = prev && e.t - prev.t < 0.9 && prev.dir !== e.dir;
    if (midRally && !farSide(e)) return { kind: 'hit', t: e.t, x: e.x, y: e.y, dir: e.dir, reach: LENGTH / 2, along: e.p[0] };
    prev = e;
    return e;
  });
}

function shotFrom(first, rally, hits) {
  const prev = rally[rally.length - 1];
  const hit = [...hits].reverse().find(h => h.t < first.t + 0.06 && h.dir === first.dir && first.t - h.t < 1.2 && (!prev || h.t > prev.lastT));
  const t = hit ? hit.t : Math.max(first.from, prev ? prev.lastT : -Infinity);
  const at = first.before.at(Math.max(t, first.t - 0.6));
  let speed = norm(at.v);
  // ako fit eksplodira unazad, uzmi brzinu u samom skoku (blizu prave brzine udarca)
  if (!Number.isFinite(speed) || speed > MAX_SPEED || speed < 0.8) speed = norm(first.before.v);
  return { t, seenHit: Boolean(hit), hx: hit?.x, hy: hit?.y, side: first.dir > 0 ? 0 : 1, dir: first.dir, bounces: [first], lastT: first.t,
    kmh: speed < MAX_SPEED && speed > 1 && first.t - first.from > 0.06 ? speed * 3.6 : null, unseen: 0 };
}

function netClearance(shot) {
  const b = shot.bounces.find(farSide);
  if (!b) return null;
  for (let t = b.t; t > Math.max(shot.t, b.t - 0.6); t -= 0.005) {
    const p = b.before.at(t).p;
    if ((p[0] - LENGTH / 2) * b.dir <= 0) return p[2] - BALL_R - NET_HEIGHT;
  }
  return null;
}

/** Grupisi dogadjaje u poene sastavljene od udaraca. */
export function findRallies(events) {
  const bounces = events.filter(e => e.kind === 'bounce'), hits = events.filter(e => e.kind === 'hit');
  const rallies = [];
  let shots = [];
  const close = () => {
    if (!shots.length) return;
    const last = shots[shots.length - 1];
    const miss = hits.find(h => h.t > last.lastT && h.t - last.lastT < 1 && h.dir === -last.dir && h.reach > 0.3);
    if (miss) shots.push({ t: miss.t, seenHit: true, hx: miss.x, hy: miss.y, side: miss.dir > 0 ? 0 : 1, dir: miss.dir, bounces: [], lastT: miss.t, kmh: null, unseen: 0, missed: true });
    rallies.push(shots);
    shots = [];
  };
  for (const b of bounces) {
    const cur = shots[shots.length - 1];
    if (cur && b.t - cur.lastT > RALLY_GAP) close();
    const s = shots[shots.length - 1];
    if (!s) { shots.push(shotFrom(b, shots, hits)); continue; }
    if (b.dir === s.dir) {
      const landed = s.bounces.some(farSide);
      if (!landed || b.t - s.lastT < 0.45) { s.bounces.push(b); s.lastT = b.t; continue; }
      shots.push({ ...shotFrom(b, shots, hits), unseen: 1 });
    } else shots.push(shotFrom(b, shots, hits));
  }
  close();
  return rallies.map(r => {
    const done = r.map((s, i) => ({ ...s, clearance: netClearance(s), serve: i === 0 && s.bounces.length > 1 && !farSide(s.bounces[0]) }));
    return { shots: done, count: done.reduce((n, s) => n + 1 + s.unseen, 0), start: done[0].t, end: done[done.length - 1].lastT };
  }).filter(r => r.count > 1 || r.shots[0].serve || r.shots[0].seenHit || (r.shots[0].bounces[0] && farSide(r.shots[0].bounces[0])));
}

/** Gde je svaki dobar udarac pao, gledano odozgo. */
export function landings(rallies) {
  return rallies.flatMap((r, ri) => r.shots.flatMap((s, si) => {
    const b = s.bounces.find(farSide);
    return b ? [{ rally: ri, shot: si, side: s.side, t: b.t, x: Math.min(LENGTH, Math.max(0, b.p[0])), y: Math.min(WIDTH, Math.max(0, b.p[1])), kmh: s.kmh }] : [];
  }));
}

/** 3D pozicija loptice u trenutku t, kad je pokriva fitovan let. */
export function ballAt(events, t) {
  let best = null;
  for (const e of events) {
    if (e.kind !== 'bounce' || t < e.from || t > e.to) continue;
    const d = Math.abs(t - e.t);
    if (!best || d < best.d) best = { d, p: (t <= e.t ? e.before : e.after).at(t).p };
  }
  return best && best.p[2] > -0.3 && best.p[2] < 3 ? best.p : null;
}

/** Pozicija loptice na slici u trenutku t: izmerena ili iz fitovanog luka preko kratke praznine. */
export function ballPixel(track, t, gap = 0.25) {
  let lo = 0, hi = track.length - 1;
  if (hi < 0 || t < track[0].t - 0.02 || t > track[hi].t + 0.02) return null;
  while (lo < hi) { const m = (lo + hi + 1) >> 1; if (track[m].t <= t) lo = m; else hi = m - 1; }
  const a = track[lo], b = track[Math.min(lo + 1, track.length - 1)], span = b.t - a.t;
  if (span <= 0 || Math.abs(t - a.t) < 1e-3) return { x: a.x, y: a.y, seen: true };
  if (span > gap) return null;
  const k = Math.min(1, Math.max(0, (t - a.t) / span));
  return { x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k, seen: span < 0.06 };
}

export function analyse(raw, cam, unit, fps) {
  let track = clean(raw, unit, fps);
  track = fillGaps(track, fps);
  if (!cam) return { track, events: [], rallies: [], landings: [], stats: null };
  let events = findEvents(track, cam, unit);
  if (!events.some(e => e.kind === 'bounce')) events = findEvents(track, cam, unit, LOOSE);
  const geo = geometricBounces(track, cam, unit).filter(g => !events.some(e => e.kind === 'bounce' && Math.abs(e.t - g.t) < 0.18));
  if (geo.length) events = applyRules([...events, ...geo].sort((a, b) => a.t - b.t));
  const rallies = findRallies(events), land = landings(rallies);
  const shots = rallies.flatMap(r => r.shots), speeds = k => shots.filter(s => s.side === k && s.kmh).map(s => s.kmh);
  const player = k => {
    const v = speeds(k), l = land.filter(q => q.side === k), c = shots.filter(s => s.side === k && s.clearance !== null).map(s => s.clearance);
    const hidden = shots.filter(s => s.side !== k).reduce((n, s) => n + s.unseen, 0);
    return { shots: shots.filter(s => s.side === k).length + hidden, landed: l.length, top: v.length ? Math.max(...v) : null,
      avg: v.length ? v.reduce((a, b) => a + b, 0) / v.length : null, clearance: c.length ? c.reduce((a, b) => a + b, 0) / c.length : null };
  };
  return { track, events, rallies, landings: land, stats: { rallies: rallies.length, shots: rallies.reduce((n, r) => n + r.count, 0),
    longest: Math.max(0, ...rallies.map(r => r.count)), players: [player(0), player(1)] } };
}

/** Kako se zovu dve strane terena iz ovog ugla. Strane su 0 (x = 0) i 1 (x = LENGTH). */
export function endNames(cam) {
  const c = cameraCentre(cam), sideOn = Math.abs(c[1] - WIDTH / 2) > Math.abs(c[0] - LENGTH / 2) * 0.6;
  if (!sideOn) return c[0] < LENGTH / 2 ? ['Blizi igrac', 'Dalji igrac'] : ['Dalji igrac', 'Blizi igrac'];
  const [a, b] = [0, LENGTH].map(x => project(cam, [x, WIDTH / 2, 0])[0]);
  return a < b ? ['Levi igrac', 'Desni igrac'] : ['Desni igrac', 'Levi igrac'];
}
