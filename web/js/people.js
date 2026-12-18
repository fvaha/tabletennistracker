// Odlucuje ko igra i ciji su reketi. Ciste funkcije, bez browser API-ja.
import { LENGTH, WIDTH, inFront, onPlane, project } from './geom.js';

const FLOOR = -0.76; // m, pod ispod povrsine stola

/** Gde traziti igrace: kvadrat oko svakog kraja stola, da mali igraci dobiju krupniji kadar. */
export function lookAt(cam, area) {
  if (!cam) return [{ ...area }];
  return [[-1.5, 0.15], [LENGTH - 0.15, LENGTH + 1.5]].flatMap(([x0, x1]) => {
    const pts = [x0, x1].flatMap(x => [-0.45, WIDTH + 0.45].flatMap(y => [FLOOR, 1.2].map(z => [x, y, z]))).filter(p => inFront(cam, p)).map(p => project(cam, p));
    if (pts.length < 4) return [];
    const cut = (v, from, size) => Math.max(from, Math.min(from + size, v));
    const l = cut(Math.min(...pts.map(p => p[0])), area.left, area.width), r = cut(Math.max(...pts.map(p => p[0])), area.left, area.width);
    const t = cut(Math.min(...pts.map(p => p[1])), area.top, area.height), b = cut(Math.max(...pts.map(p => p[1])), area.top, area.height);
    const size = Math.min(Math.max(r - l, b - t), area.width, area.height);
    if (r - l < 24 || b - t < 48) return [];
    return [{ left: cut((l + r) / 2 - size / 2, area.left, area.width - size), top: cut((t + b) / 2 - size / 2, area.top, area.height - size), width: size, height: size }];
  });
}

/** Stopala na podu, u koordinatama stola. */
function standing(cam, person) {
  const feet = [27, 28, 31, 32].map(i => person[i]).filter(p => p.v > 0.3);
  if (!cam || !feet.length) return null;
  const x = feet.reduce((s, p) => s + p.x, 0) / feet.length, y = Math.max(...feet.map(p => p.y));
  return onPlane(cam, [x, y], FLOOR);
}

const SPOTS = [0, 1].map(side => [0.4, 1.1].flatMap(back => [-0.5, 0.3, WIDTH / 2, WIDTH - 0.3, WIDTH + 0.5].map(y => [side ? LENGTH + back : -back, y, 0.15])));

function fromEnd(cam, pts, side) {
  const u = (pts[23].x + pts[24].x) / 2, v = (pts[23].y + pts[24].y) / 2;
  return Math.min(...SPOTS[side].filter(p => inFront(cam, p)).map(p => { const [x, y] = project(cam, p); return Math.hypot(u - x, v - y); }));
}

/** Zadrzi samo igrace: ne sudije, publiku ni odraze. */
export function choosePlayers(people, cam) {
  if (!cam) return people.slice(0, 4).map(p => ({ side: null, pts: p }));
  const items = people.map(pts => {
    const at = standing(cam, pts);
    const hip = [(pts[23].x + pts[24].x) / 2, (pts[23].y + pts[24].y) / 2], g = onPlane(cam, hip, 0.2);
    const q = at || g;
    // Ako se pozicija ne moze izracunati, svejedno zadrzi osobu; ako je jasno daleko, otpisi je.
    if (q && (q[1] < -2.5 || q[1] > WIDTH + 2.5 || q[0] < -6 || q[0] > LENGTH +6)) return null;
    const d = [0, 1].map(k => fromEnd(cam, pts, k)), side = d[0] < d[1] ? 0 : 1;
    return { pts, side, d: d[side] };
  }).filter(Boolean);
  return [0, 1].flatMap(s => items.filter(p => p.side === s).sort((a, b) => a.d - b.d).slice(0, 2)).map(({ pts, side }) => ({ pts, side }));
}

/** Reket pripada ruci: zadrzi okvire blizu zgloba, ali odbaci saku (reket se proteze dalje od zgloba nego saka). */
export function heldBats(bats, players) {
  if (!players.length) return bats.filter(b => b.s > 0.55);
  return bats.flatMap(b => {
    const cx = (b.x0 + b.x1) / 2, cy = (b.y0 + b.y1) / 2, size = Math.max(b.x1 - b.x0, b.y1 - b.y0);
    let best = null;
    for (const p of players) {
      const torso = Math.hypot(p.pts[11].x - p.pts[23].x, p.pts[11].y - p.pts[23].y) || size;
      for (const i of [15, 16, 19, 20]) {
        const a = p.pts[i];
        if (a.v < 0.5) continue;
        const d = Math.hypot(a.x - cx, a.y - cy) / (torso * 0.6 + size);
        if (!best || d < best.d) best = { d, side: p.side, wx: a.x, wy: a.y, torso };
      }
    }
    if (!best || best.d >= 1) return [];
    // Saka grli zglob (dalji ugao je blizu sake); reket se proteze dalje od zgloba.
    const corners = [[b.x0, b.y0], [b.x1, b.y0], [b.x0, b.y1], [b.x1, b.y1]];
    const far = Math.max(...corners.map(c => Math.hypot(c[0] - best.wx, c[1] - best.wy)));
    if (far < best.torso * 0.3) return [];
    return [{ ...b, side: best.side }];
  });
}

/** Koja je strana svakog igraca i ciji su reketi. Ponovo pozovi ako se sto pomerio. */
export function assign(raw, cam) {
  const people = raw.people.map(q => ({ t: q.t, list: choosePlayers(q.list, cam) }));
  let k = -1;
  const bats = raw.bats.map(q => {
    while (k + 1 < people.length && people[k + 1].t <= q.t + 1e-6) k++;
    return { t: q.t, list: heldBats(q.list, people[k]?.list ?? []) };
  });
  return { people, bats };
}
