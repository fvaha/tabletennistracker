// Geometrija stola, kamere i leta loptice. Ciste funkcije, bez browser API-ja.
// Svеt: metri. x duz stola (0..LENGTH), y po sirini (0..WIDTH), z nagore od povrsine stola.

export const LENGTH = 2.74;
export const WIDTH = 1.525;
export const NET_HEIGHT = 0.1525;
export const BALL_R = 0.02;
const G = 9.81;
const DRAG = 0.126; // 1/m, za lopticu 40 mm, 2.7 g

export const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
export const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
export const norm = a => Math.hypot(...a);

/** Resi A x = b Gaussovim izbacivanjem sa pivotiranjem. Vraca null ako je matrica singularna. */
export function solve(A, b) {
  const n = b.length, M = A.map((r, i) => [...r, b[i]]);
  for (let c = 0; c < n; c++) {
    let p = c;
    for (let r = c + 1; r < n; r++) if (Math.abs(M[r][c]) > Math.abs(M[p][c])) p = r;
    if (Math.abs(M[p][c]) < 1e-14) return null;
    [M[c], M[p]] = [M[p], M[c]];
    for (let r = c + 1; r < n; r++) {
      const k = M[r][c] / M[c][c];
      for (let j = c; j <= n; j++) M[r][j] -= k * M[c][j];
    }
  }
  const x = new Array(n).fill(0);
  for (let r = n - 1; r >= 0; r--) {
    let s = M[r][n];
    for (let j = r + 1; j < n; j++) s -= M[r][j] * x[j];
    x[r] = s / M[r][r];
  }
  return x;
}

/** Levenberg-Marquardt sa numerickim Jakobijanom. f(par) vraca niz reziduala. */
export function leastSquares(f, start, { iters = 40, steps } = {}) {
  const n = start.length, h = steps || start.map(() => 1e-5);
  let x = [...start], r = f(x), cost = r.reduce((s, v) => s + v * v, 0), lam = 1e-3;
  for (let it = 0; it < iters; it++) {
    const J = h.map((d, j) => { const y = [...x]; y[j] += d; return f(y).map((v, i) => (v - r[i]) / d); });
    const A = J.map((a, i) => J.map((b, j) => (j < i ? 0 : a.reduce((s, v, k) => s + v * b[k], 0))));
    for (let i = 0; i < n; i++) for (let j = 0; j < i; j++) A[i][j] = A[j][i];
    const g = J.map(a => -a.reduce((s, v, k) => s + v * r[k], 0));
    let better = false;
    for (let tries = 0; tries < 8 && !better; tries++) {
      const d = solve(A.map((row, i) => row.map((v, j) => (i === j ? v * (1 + lam) + 1e-12 : v))), g);
      const y = d && x.map((v, i) => v + d[i]);
      const ry = y && f(y);
      const cy = ry ? ry.reduce((s, v) => s + v * v, 0) : Infinity;
      if (cy < cost) {
        const gain = cost - cy;
        x = y; r = ry; cost = cy; lam = Math.max(lam / 5, 1e-9); better = true;
        if (gain < 1e-10 * (1 + cost)) return { x, cost };
      } else lam *= 6;
    }
    if (!better) break;
  }
  return { x, cost };
}

/** Homografija 3x3 (row-major) koja slika from[i] u to[i] (cetiri tacke). */
export function homography(from, to) {
  const A = [], b = [];
  from.forEach(([x, y], i) => {
    const [u, v] = to[i];
    A.push([x, y, 1, 0, 0, 0, -u * x, -u * y]); b.push(u);
    A.push([0, 0, 0, x, y, 1, -v * x, -v * y]); b.push(v);
  });
  const h = solve(A, b);
  return h && [...h, 1];
}

export function applyH(h, [x, y]) {
  const w = h[6] * x + h[7] * y + h[8];
  return [(h[0] * x + h[1] * y + h[2]) / w, (h[3] * x + h[4] * y + h[5]) / w];
}

function rodrigues([a, b, c]) {
  const th = Math.hypot(a, b, c);
  if (th < 1e-12) return [[1, 0, 0], [0, 1, 0], [0, 0, 1]];
  const [x, y, z] = [a / th, b / th, c / th], s = Math.sin(th), k = Math.cos(th), v = 1 - k;
  return [[k + x * x * v, x * y * v - z * s, x * z * v + y * s], [y * x * v + z * s, k + y * y * v, y * z * v - x * s], [z * x * v - y * s, z * y * v + x * s, k + z * z * v]];
}

function toRotvec(R) {
  const th = Math.acos(Math.max(-1, Math.min(1, (R[0][0] + R[1][1] + R[2][2] - 1) / 2)));
  if (th < 1e-9) return [0, 0, 0];
  if (Math.PI - th < 1e-4) {
    const d = [0, 1, 2].map(i => Math.sqrt(Math.max(0, (R[i][i] + 1) / 2)));
    const i = d.indexOf(Math.max(...d));
    const ax = [0, 1, 2].map(j => (j === i ? d[i] : (R[i][j] + R[j][i]) / (4 * d[i])));
    return ax.map(v => v * th);
  }
  const k = th / (2 * Math.sin(th));
  return [(R[2][1] - R[1][2]) * k, (R[0][2] - R[2][0]) * k, (R[1][0] - R[0][1]) * k];
}

const toCam = (c, p) => c.R.map((r, i) => dot(r, p) + c.t[i]);

/** Tacka u svetu -> piksel. */
export function project(cam, p) {
  const q = toCam(cam, p), z = Math.max(q[2], 1e-3);
  return [cam.cx + (cam.f * q[0]) / z, cam.cy + (cam.f * q[1]) / z];
}

export const inFront = (cam, p) => toCam(cam, p)[2] > 0.5;

export function cameraCentre(cam) {
  return [0, 1, 2].map(j => -(cam.R[0][j] * cam.t[0] + cam.R[1][j] * cam.t[1] + cam.R[2][j] * cam.t[2]));
}

/** Gde zrak kroz piksel sece ravan z = height. */
export function onPlane(cam, [u, v], height = 0) {
  const d = [(u - cam.cx) / cam.f, (v - cam.cy) / cam.f, 1];
  const ray = [0, 1, 2].map(j => cam.R[0][j] * d[0] + cam.R[1][j] * d[1] + cam.R[2][j] * d[2]);
  const c = cameraCentre(cam), k = (height - c[2]) / ray[2];
  return k > 0 ? [c[0] + k * ray[0], c[1] + k * ray[1], height] : null;
}

export const NET_ENDS = [[LENGTH / 2, 0, 0], [LENGTH / 2, WIDTH, 0]];
export const TABLE = [[0, 0, 0], [LENGTH, 0, 0], [LENGTH, WIDTH, 0], [0, WIDTH, 0]];

/** Slozi cetiri tacke u redosled oko stola (gledano odozgo). */
export function orderCorners(pts) {
  const cx = pts.reduce((s, p) => s + p[0], 0) / 4, cy = pts.reduce((s, p) => s + p[1], 0) / 4;
  const s = [...pts].sort((a, b) => Math.atan2(b[1] - cy, b[0] - cx) - Math.atan2(a[1] - cy, a[0] - cx));
  const nearest = s.reduce((m, p, i) => (p[1] - p[0] * 1e-3 > s[m][1] - s[m][0] * 1e-3 ? i : m), 0);
  return [0, 1, 2, 3].map(i => s[(nearest + i) % 4]);
}

export function isConvex(p) {
  const s = p.map((a, i) => { const b = p[(i + 1) % 4], c = p[(i + 2) % 4]; return Math.sign((b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0])); });
  return s.every(v => v !== 0 && v === s[0]);
}

function poseGuess(corners, f, cx, cy) {
  const h = homography(TABLE.map(p => [p[0], p[1]]), corners.map(p => [(p[0] - cx) / f, (p[1] - cy) / f]));
  if (!h) return null;
  let c1 = [h[0], h[3], h[6]], c2 = [h[1], h[4], h[7]], t = [h[2], h[5], h[8]];
  const k = (t[2] < 0 ? -2 : 2) / (norm(c1) + norm(c2));
  [c1, c2, t] = [c1, c2, t].map(v => v.map(a => a * k));
  const r1 = c1.map(v => v / norm(c1));
  const d = dot(r1, c2);
  let r2 = c2.map((v, i) => v - d * r1[i]);
  r2 = r2.map(v => v / norm(r2));
  const r3 = cross(r1, r2);
  return { R: [0, 1, 2].map(i => [r1[i], r2[i], r3[i]]), t };
}

const soft = (u, v) => { const d = Math.hypot(u, v), k = d > 2 ? Math.sqrt(4 * d - 4) / d : 1; return [u * k, v * k]; };

function fitCamera(corners, w, h, net) {
  const size = Math.max(w, h), cx = w / 2, cy = h / 2;
  let best = null;
  for (const k of [0.6, 0.9, 1.5, 2.8, 5]) {
    const g = poseGuess(corners, k * size, cx, cy);
    if (!g) continue;
    const make = p => ({ f: size * Math.exp(p[0]), cx, cy, R: rodrigues(p.slice(1, 4)), t: p.slice(4, 7) });
    const px = size / 400;
    const res = p => {
      const cam = make(p);
      const off = (q, at) => { const [u, v] = project(cam, q); return soft((u - at[0]) / px, (v - at[1]) / px); };
      const r = TABLE.flatMap((q, i) => off(q, corners[i]));
      if (net) {
        const [a, b] = NET_ENDS.map(q => project(cam, q)), d = (p, q) => Math.hypot(p[0] - q[0], p[1] - q[1]);
        const n = d(a, net[0]) + d(b, net[1]) <= d(a, net[1]) + d(b, net[0]) ? net : [net[1], net[0]];
        r.push(...NET_ENDS.flatMap((q, i) => off(q, n[i])));
      }
      return [...r, (p[0] - Math.log(0.95)) / 0.3];
    };
    const s = leastSquares(res, [Math.log(k), ...toRotvec(g.R), ...g.t], { iters: 80 });
    const cam = make(s.x);
    if (cameraCentre(cam)[2] <= 0.02) continue;
    if (!best || s.cost < best.cost) best = { ...cam, cost: s.cost };
  }
  return best;
}

/**
 * Kamera iz cetiri tacke stola (bilo koji redosled).
 * Probava obe orijentacije duze strane; flip forsira drugu.
 */
export function solveCamera(taps, w, h, { flip = false, net = null } = {}) {
  const c = orderCorners(taps);
  if (!isConvex(c)) return null;
  const turned = [c[1], c[2], c[3], c[0]];
  const opts = [c, turned].map(k => ({ corners: k, cam: fitCamera(k, w, h, null) })).filter(o => o.cam);
  if (!opts.length) return null;
  if (net) {
    // Dve tacke mreze (levo i desno) odredjuju orijentaciju: probaj oba uparivanja krajeva.
    const dist = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);
    for (const o of opts) {
      const [p, q] = NET_ENDS.map(e => project(o.cam, e));
      o.score = Math.min(dist(p, net[0]) + dist(q, net[1]), dist(p, net[1]) + dist(q, net[0]));
    }
    opts.sort((a, b) => a.score - b.score || a.cam.cost - b.cam.cost);
  } else opts.sort((a, b) => a.cam.cost - b.cam.cost);
  const pick = opts[flip ? 1 : 0] || opts[0];
  if (!pick) return null;
  return { ...pick.cam, corners: pick.corners, width: w, height: h };
}

const STEP = 0.02; // s

/** Pozicije u datim trenucima (sekunde od p, v; sve na istoj strani nule) i krajnja brzina. */
export function flight(p, v, times, spin = 0) {
  let [x, y, z] = p, [u, w, q] = v, t = 0;
  const out = [];
  for (const target of times) {
    const n = Math.ceil(Math.abs(target - t) / STEP - 1e-9), h = n ? (target - t) / n : 0;
    for (let i = 0; i < n; i++) {
      const s1 = Math.hypot(u, w, q), f1 = Math.hypot(u, w) || 1e-9;
      const um = u + (h / 2) * (-DRAG * s1 * u + (spin * q * u) / f1), wm = w + (h / 2) * (-DRAG * s1 * w + (spin * q * w) / f1), qm = q + (h / 2) * (-DRAG * s1 * q - spin * f1 - G);
      const s2 = Math.hypot(um, wm, qm), f2 = Math.hypot(um, wm) || 1e-9;
      x += um * h; y += wm * h; z += qm * h;
      u += h * (-DRAG * s2 * um + (spin * qm * um) / f2); w += h * (-DRAG * s2 * wm + (spin * qm * wm) / f2); q += h * (-DRAG * s2 * qm - spin * f2 - G);
    }
    t = target;
    out.push([x, y, z]);
  }
  return { path: out, v: [u, w, q] };
}

export function fly(p, v, dt, spin = 0) {
  const r = flight(p, v, [dt], spin);
  return { p: r.path[0], v: r.v };
}

const byDistance = (obs, t) => {
  const k = Math.ceil(obs.length / 14);
  return obs.filter((_, i) => i % k === 0 || i === obs.length - 1).sort((a, b) => Math.abs(a.t - t) - Math.abs(b.t - t));
};

/** Fit 3D leta kroz tacke slike, vezan za poznatu tacku (skok) u anchor.t. */
export function fitFlight(cam, obs, anchor, { end = null, sigma = cam.width / 400, prior = null } = {}) {
  if (obs.length < 3) return null;
  const side = Math.sign(obs.reduce((s, o) => s + o.t - anchor.t, 0)) || 1;
  const pts = byDistance(obs, anchor.t), times = pts.map(o => o.t - anchor.t);
  const res = q => {
    const v = q.slice(0, 3), r = [], path = flight(anchor.p, v, times, q[3]).path;
    for (let i = 0; i < pts.length; i++) {
      const o = pts[i], [u, w] = project(cam, path[i]);
      const du = (u - o.x) / sigma, dw = (w - o.y) / sigma, d = Math.hypot(du, dw);
      const k = d > 3 ? Math.sqrt(6 * d - 9) / d : 1;
      r.push(du * k, dw * k);
    }
    if (end) fly(anchor.p, v, end.t - anchor.t, q[3]).p.forEach((c, i) => r.push((c - end.p[i]) / 0.06));
    if (prior) { const sd = 0.4 + 0.22 * norm(prior); prior.forEach((c, i) => r.push((v[i] - c) / sd)); }
    r.push(q[3] / 0.25, v[2] * side < 0 ? v[2] / 0.5 : 0);
    return r;
  };
  let best = null;
  const starts = prior ? [prior] : [[-5, 0, 1.5 * side], [-5, 0, 3 * side], [5, 0, 1.5 * side], [5, 0, 3 * side]];
  for (const v0 of starts) {
    const s = leastSquares(res, [...v0, 0], { iters: 20, steps: [1e-4, 1e-4, 1e-4, 1e-5] });
    if (!best || s.cost < best.cost) best = s;
  }
  const v = best.x.slice(0, 3), spin = best.x[3];
  const at = t => fly(anchor.p, v, t - anchor.t, spin);
  const errs = obs.map(o => { const [u, w] = project(cam, at(o.t).p); return Math.hypot(u - o.x, w - o.y); }).sort((a, b) => a - b);
  return { at, v, spin, err: errs[errs.length >> 1] / sigma };
}

/** Doradi skok: mesto, trenutak i letove sa obe strane zajedno. */
export function refineBounce(cam, obsA, obsB, t0, p0, before, after, sigma) {
  const A = byDistance(obsA, t0), B = byDistance(obsB, t0);
  const unpack = q => ({ t: t0 + q[0] / 10, p: [p0[0] + q[1], p0[1] + q[2], p0[2]], va: q.slice(3, 6), vb: q.slice(6, 9), sa: q[9], sb: q[10] });
  const res = q => {
    const { t, p, va, vb, sa, sb } = unpack(q), r = [];
    const add = (obs, v, s, path = flight(p, v, obs.map(o => o.t - t), s).path) => obs.forEach((o, i) => {
      const [u, w] = project(cam, path[i]), du = (u - o.x) / sigma, dw = (w - o.y) / sigma, d = Math.hypot(du, dw);
      const k = d > 3 ? Math.sqrt(6 * d - 9) / d : 1;
      r.push(du * k, dw * k);
    });
    add(A, va, sa); add(B, vb, sb);
    [0.9, 0.9, -0.88].forEach((k, i) => r.push((vb[i] - va[i] * k) / (0.3 + 0.2 * norm(va))));
    r.push(sa / 0.25, sb / 0.25, q[0] / 0.3);
    return r;
  };
  const s = leastSquares(res, [0, 0, 0, ...before.v, ...after.v, before.spin, after.spin], { iters: 10, steps: [1e-4, 1e-4, 1e-4, 1e-4, 1e-4, 1e-4, 1e-4, 1e-4, 1e-4, 1e-5, 1e-5] });
  const { t, p, va, vb, sa, sb } = unpack(s.x);
  if (Math.abs(t - t0) > 0.06) return null;
  const wrap = (v, spin, err) => ({ v, spin, err, at: u => fly(p, v, u - t, spin) });
  return { t, p, before: wrap(va, sa, before.err), after: wrap(vb, sb, after.err) };
}
