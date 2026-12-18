// Sto nacrtan na dva nacina: odozgo sa mestima doskoka, i u 3D sa ponovljenim letom loptice.
import { LENGTH, NET_HEIGHT, TABLE, WIDTH, cameraCentre, cross, dot, norm, onPlane, project } from './geom.js';
import { ballAt, ballPixel } from './analysis.js';

export const SIDE = ['#ffd23f', '#86c8ff'];
const INK = '#f3eee5', TOP = '#15354a', LINE = 'rgb(243 238 229 / 0.8)';
const TAIL = 0.8;

export function sharp(canvas) {
  const r = Math.min(2, window.devicePixelRatio || 1), w = canvas.clientWidth, h = canvas.clientHeight;
  if (canvas.width !== Math.round(w * r) || canvas.height !== Math.round(h * r)) { canvas.width = Math.round(w * r); canvas.height = Math.round(h * r); }
  const g = canvas.getContext('2d');
  g.setTransform(r, 0, 0, r, 0, 0);
  g.clearRect(0, 0, w, h);
  return { g, w, h };
}

const isTurned = cam => cameraCentre(cam)[1] > WIDTH / 2;

function planScale(w, h) {
  const k = Math.min((w - 48) / LENGTH, (h - 48) / WIDTH);
  return { k, x0: (w - LENGTH * k) / 2, y0: (h - WIDTH * k) / 2 };
}

function planner(cam, w, h) {
  const { k, x0, y0 } = planScale(w, h), turned = isTurned(cam);
  return { k, at: (x, y) => [x0 + (turned ? LENGTH - x : x) * k, y0 + (turned ? y : WIDTH - y) * k] };
}

/** Mesta doskoka odozgo. Tacke se pojavljuju kako video ide; kasnije ostaju blede. */
export function drawPlan(canvas, data, t) {
  const { g, w, h } = sharp(canvas), { k, at } = planner(data.cam, w, h);
  const line = (a, b) => { g.beginPath(); g.moveTo(...at(...a)); g.lineTo(...at(...b)); g.stroke(); };
  const [x, y] = [Math.min(at(0, 0)[0], at(LENGTH, 0)[0]), Math.min(at(0, 0)[1], at(0, WIDTH)[1])];
  g.fillStyle = TOP;
  g.fillRect(x, y, LENGTH * k, WIDTH * k);
  g.strokeStyle = LINE; g.lineWidth = 2;
  g.strokeRect(x, y, LENGTH * k, WIDTH * k);
  g.lineWidth = 1; g.globalAlpha = 0.5;
  line([0, WIDTH / 2], [LENGTH, WIDTH / 2]);
  g.globalAlpha = 1; g.lineWidth = 2.5; g.strokeStyle = INK;
  line([LENGTH / 2, -0.08], [LENGTH / 2, WIDTH + 0.08]);
  const bounces = data.result.events.filter(e => e.kind === 'bounce');
  bounces.forEach((e, i) => {
    const past = e.t <= t + 0.02, age = t - e.t, [u, v] = at(e.p[0], e.p[1]);
    g.globalAlpha = past ? 1 : 0.3;
    g.fillStyle = SIDE[e.dir > 0 ? 0 : 1];
    g.strokeStyle = '#0c0b0a'; g.lineWidth = 2;
    g.beginPath(); g.arc(u, v, 6.5, 0, 7); g.fill(); g.stroke();
    if (past) {
      g.fillStyle = '#0c0b0a'; g.font = '700 11px system-ui, sans-serif'; g.textAlign = 'center';
      g.fillText(String(i + 1), u, v + 4);
      if (age < 0.6) { g.globalAlpha = 1 - age / 0.6; g.strokeStyle = SIDE[e.dir > 0 ? 0 : 1]; g.beginPath(); g.arc(u, v, 6.5 + 26 * age, 0, 7); g.stroke(); }
    }
  });
  g.globalAlpha = 1;
}

/** Najblize mesto doskoka za klik na prikaz odozgo, ili null. */
export function pickLanding(canvas, data, px, py) {
  const { at } = planner(data.cam, canvas.clientWidth, canvas.clientHeight);
  const near = data.result.landings.map(p => { const [u, v] = at(p.x, p.y); return { p, d: Math.hypot(u - px, v - py) }; }).sort((a, b) => a.d - b.d)[0];
  return near && near.d < 22 ? near.p : null;
}

/** Virtualna kamera koja kruzi oko stola. */
export function orbitCamera(turn, tilt, w, h) {
  const unit = a => a.map(v => v / norm(a)), target = [LENGTH / 2, WIDTH / 2, 0.12], d = 5.2;
  const pos = [target[0] + d * Math.cos(tilt) * Math.sin(turn), target[1] - d * Math.cos(tilt) * Math.cos(turn), target[2] + d * Math.sin(tilt)];
  const z = unit(target.map((v, i) => v - pos[i])), x = unit(cross(z, [0, 0, 1])), R = [x, cross(z, x), z];
  return { f: Math.min(w * 1.35, h * 2.5), cx: w / 2, cy: h * 0.52, R, t: R.map(r => -dot(r, pos)), width: w, height: h };
}

/** Pocni krug otprilike gde je prava kamera stajala, malo vislje. */
export function startingTurn(cam) {
  const c = cameraCentre(cam);
  return Math.atan2(c[0] - LENGTH / 2, WIDTH / 2 - c[1]);
}

const shape = (g, cam, pts) => { g.beginPath(); pts.forEach((p, i) => { const [x, y] = project(cam, p); if (i) g.lineTo(x, y); else g.moveTo(x, y); }); };

function drawStage(g, cam) {
  const FLOOR = -0.76;
  g.fillStyle = 'rgb(0 0 0 / 0.35)';
  shape(g, cam, TABLE.map(p => [p[0], p[1], FLOOR])); g.closePath(); g.fill();
  g.strokeStyle = 'rgb(243 238 229 / 0.25)'; g.lineWidth = 2;
  for (const x of [0.35, LENGTH - 0.35]) for (const y of [0.2, WIDTH - 0.2]) { shape(g, cam, [[x, y, 0], [x, y, FLOOR]]); g.stroke(); }
  g.fillStyle = TOP;
  shape(g, cam, TABLE); g.closePath(); g.fill();
  g.strokeStyle = LINE; g.lineWidth = 2; g.stroke();
  g.lineWidth = 1; g.globalAlpha = 0.5;
  shape(g, cam, [[0, WIDTH / 2, 0], [LENGTH, WIDTH / 2, 0]]); g.stroke();
  g.globalAlpha = 1;
}

function drawNet(g, cam) {
  const m = LENGTH / 2, o = 0.1525, corners = [[m, -o, 0], [m, -o, NET_HEIGHT], [m, WIDTH + o, NET_HEIGHT], [m, WIDTH + o, 0]];
  g.fillStyle = 'rgb(243 238 229 / 0.16)';
  shape(g, cam, corners); g.closePath(); g.fill();
  g.strokeStyle = INK; g.lineWidth = 1.5;
  shape(g, cam, corners); g.stroke();
}

/** Poen ponovljen u 3D u trenutku t. */
export function drawReplay(canvas, data, t, turn, tilt) {
  const { g, w, h } = sharp(canvas), cam = orbitCamera(turn, tilt, w, h), { events } = data.result;
  drawStage(g, cam);
  for (const e of events) {
    const age = t - e.t;
    if (e.kind !== 'bounce' || age < 0 || age > 1.2) continue;
    const r = 0.04 + 0.1 * age;
    g.globalAlpha = 1 - age / 1.2; g.strokeStyle = SIDE[e.dir > 0 ? 0 : 1]; g.lineWidth = 2;
    shape(g, cam, Array.from({ length: 25 }, (_, i) => [e.p[0] + r * Math.cos((i / 24) * 2 * Math.PI), e.p[1] + r * Math.sin((i / 24) * 2 * Math.PI), 0])); g.stroke();
  }
  g.globalAlpha = 1;
  drawNet(g, cam);
  // Mesta doskoka kao trajne tacke sa brojem (svaki skok na stolu).
  const bounces = events.filter(e => e.kind === 'bounce');
  bounces.forEach((e, i) => {
    const [x, y] = project(cam, [e.p[0], e.p[1], 0.02]);
    g.fillStyle = SIDE[e.dir > 0 ? 0 : 1]; g.strokeStyle = '#0c0b0a'; g.lineWidth = 1.5;
    g.beginPath(); g.arc(x, y, 5, 0, 7); g.fill(); g.stroke();
    g.fillStyle = INK; g.font = '600 11px system-ui, sans-serif'; g.textAlign = 'center';
    g.fillText(String(i + 1), x, y - 7);
  });
  // Visina izmedju skokova; cela putanja od pocetka do sada.
  const bounceTs = events.filter(e => e.kind === 'bounce').map(e => e.t).sort((a, b) => a - b);
  const heightAt = u => {
    if (!bounceTs.length) return 0.25;
    let lo = -Infinity, hi = Infinity;
    for (const bt of bounceTs) { if (bt <= u) lo = bt; else if (bt < hi) hi = bt; }
    if (isFinite(lo) && isFinite(hi) && hi > lo) { const x = (u - lo) / (hi - lo); return 0.02 + 0.38 * 4 * x * (1 - x); }
    const near = isFinite(lo) ? lo : hi;
    return 0.02 + Math.min(0.35, 0.12 + Math.abs(u - near) * 1.2);
  };
  const at3 = u => { const px = ballPixel(data.result.track, u); if (!px) return null; return onPlane(data.cam, [px.x, px.y], heightAt(u)); };
  const path = [];
  for (let u = data.from; u <= t + 1e-6; u += 1 / 90) { const p = at3(u); if (p) path.push({ p, u }); }
  g.lineCap = 'round';
  for (let i = 1; i < path.length; i++) {
    const a = path[i - 1], b = path[i];
    if (norm(a.p.map((v, j) => v - b.p[j])) > 0.6) continue;
    const age = t - b.u;
    g.globalAlpha = age <= TAIL ? 0.9 : Math.max(0.16, 0.9 - (age - TAIL) * 0.5);
    g.lineWidth = age <= TAIL ? 2.2 : 1.1;
    g.strokeStyle = 'rgb(243 238 229 / 0.78)';
    shape(g, cam, [a.p, b.p]); g.stroke();
  }
  // udarci: kratka vertikalna crta tamo gde je reket pogodio lopticu
  for (const e of events) {
    if (e.kind !== 'hit') continue;
    const px = ballPixel(data.result.track, e.t);
    if (!px) continue;
    const top = onPlane(data.cam, [px.x, px.y], heightAt(e.t) + 0.06);
    const base = onPlane(data.cam, [px.x, px.y], 0.01);
    g.globalAlpha = e.t <= t ? 0.85 : 0.25;
    g.strokeStyle = 'rgb(243 238 229 / 0.85)'; g.lineWidth = 2;
    shape(g, cam, [base, top]); g.stroke();
  }
  g.globalAlpha = 1;
  const now = at3(t);
  if (!now) return false;
  if (now[0] > 0 && now[0] < LENGTH && now[1] > 0 && now[1] < WIDTH) { const [x, y] = project(cam, [now[0], now[1], 0]); g.fillStyle = 'rgb(0 0 0 / 0.5)'; g.beginPath(); g.ellipse(x, y, 6, 3, 0, 0, 7); g.fill(); }
  const [x, y] = project(cam, now);
  g.fillStyle = '#fff'; g.beginPath(); g.arc(x, y, 5.5, 0, 7); g.fill();
  return true;
}
