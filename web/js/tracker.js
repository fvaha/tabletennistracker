// Cita video na uredjaju i nalazi lopticu, rekete i igrace u njemu.
import { ALL_FORMATS, BlobSource, CanvasSink, Input } from '../vendor/mediabunny.min.mjs';
import { ElementSink, openElement } from './frames.js';
import { LENGTH, WIDTH, inFront, project } from './geom.js';
import { choosePlayers, heldBats, lookAt } from './people.js';

export const W = 512, H = 288;
const BIG = 3;
const WIN_W = 128, WIN_H = 96;
const KEEP = 9;
const IDLE_SCAN = 2;
const SURE = 0.42;
const BAT_SURE = 0.45;
const CLOSE_UP = 256;
const BODY = 512;
const REFRESH = 45;

export class VideoError extends Error {}

const PLAIN = typeof location !== 'undefined' && new URLSearchParams(location.search).has('plainvideo');

/** Otvori klip brzim dekoderom, ili rezervnim plejerom kad to ne moze. */
export async function openVideo(file) {
  let first = null;
  if (!PLAIN) {
    try {
      const v = await openDecoded(file);
      await new CanvasSink(v.track, { width: 64, height: 36, fit: 'fill' }).getCanvas(v.start);
      return v;
    } catch (e) { first = e; }
  }
  try { return await openElement(file); } catch (e) {
    if (first instanceof VideoError) throw first;
    throw new VideoError(`Ovaj video ne moze da se otvori na uredjaju. Probaj drugi klip ili Chrome na racunaru. (${(first ?? e)?.message ?? 'nepoznat problem'})`);
  }
}

async function openDecoded(file) {
  const input = new Input({ source: new BlobSource(file), formats: ALL_FORMATS });
  let track;
  try { track = await input.getPrimaryVideoTrack(); } catch { throw new VideoError('Ovaj fajl nije video koji moze da se procita. MP4 ili MOV sa telefona radi najbolje.'); }
  if (!track) throw new VideoError('U ovom fajlu nema videa.');
  if (!(await track.canDecode())) throw new VideoError('Ovaj browser ne moze da otvori ovakav video. Na iPhone-u koristi Safari. Na racunaru probaj Chrome ili sacuvaj video kao H.264 MP4.');
  const stats = await track.computePacketStats(120), first = await track.getFirstTimestamp(), end = await track.computeDuration();
  return { input, track, width: track.displayWidth, height: track.displayHeight, fps: stats.averagePacketRate || 30, start: first, duration: end - first };
}

const ROOM = { x: 1.5, y: 0.5, low: -0.5, high: 1.1 };
const AIR = { x: 1.3, y: 0.3, low: -0.1, high: 0.75 };

function around(cam, full, m) {
  const pts = [];
  for (const x of [-m.x, LENGTH + m.x]) for (const y of [-m.y, WIDTH + m.y]) for (const z of [m.low, m.high]) if (inFront(cam, [x, y, z])) pts.push(project(cam, [x, y, z]));
  if (pts.length < 4) return full;
  const right = full.left + full.width, bottom = full.top + full.height, xs = pts.map(p => p[0]), ys = pts.map(p => p[1]);
  let l = Math.max(full.left, Math.min(...xs)), r = Math.min(right, Math.max(...xs)), t = Math.max(full.top, Math.min(...ys)), b = Math.min(bottom, Math.max(...ys));
  if (r - l < 64 || b - t < 36) return full;
  const grow = (from, to, want, min, max) => { const d = Math.max(0, want - (to - from)) / 2, a = Math.max(min, Math.min(from - d, max - Math.max(want, to - from))); return [a, Math.min(max, a + Math.max(want, to - from))]; };
  [l, r] = grow(l, r, ((b - t) * 16) / 9, full.left, right);
  [t, b] = grow(t, b, ((r - l) * 9) / 16, full.top, bottom);
  return { left: Math.round(l), top: Math.round(t), width: Math.round(r - l), height: Math.round(b - t) };
}

/** Deo slike koji se pretrazuje, i uzi (igra) za krupni kadar. */
export function playArea(video, cam) {
  const full = video.content ?? { left: 0, top: 0, width: video.width, height: video.height };
  if (!cam) return { area: full, game: full };
  const area = around(cam, full, ROOM);
  return { area, game: around(cam, area, AIR) };
}

/** Kako se isecak uklapa u W x H sliku mreze. */
export function layout(area) {
  const k = Math.min(W / area.width, H / area.height);
  const ox = (W - area.width * k) / 2, oy = (H - area.height * k) / 2;
  return { k, toVideo: (x, y) => [area.left + (x - ox) / k, area.top + (y - oy) / k] };
}

function canvas(w, h) {
  const c = document.createElement('canvas');
  c.width = w; c.height = h;
  return c;
}

/** Bajtovi B, G, R slike: redosled kanala kako su mreze ucene. */
function reader() {
  const c = canvas(W, H), g = c.getContext('2d', { willReadFrequently: true });
  g.imageSmoothingQuality = 'medium';
  return src => {
    g.drawImage(src, 0, 0, W, H);
    const d = g.getImageData(0, 0, W, H).data, out = new Uint8Array(W * H * 3);
    for (let i = 0, j = 0; j < out.length; i += 4, j += 3) { out[j] = d[i + 2]; out[j + 1] = d[i + 1]; out[j + 2] = d[i]; }
    return out;
  };
}

const sinkOf = (video, o) => (video.element ? new ElementSink(video.element, o) : new CanvasSink(video.track, o));
const sinkFor = (video, area, pool) => sinkOf(video, { width: W * BIG, height: H * BIG, fit: 'contain', crop: area, poolSize: pool });

/** Mirna pozadina: srednja vrednost svakog piksela kroz ceo klip. */
async function background(video, area, from, to, read) {
  const n = 21, times = Array.from({ length: n }, (_, i) => from + ((to - from) * (i + 0.5)) / n), shots = [];
  for await (const c of sinkFor(video, area, 2).canvasesAtTimestamps(times)) if (c) shots.push(read(c.canvas));
  if (!shots.length) throw new VideoError('Nijedan frame nije mogao da se procita iz ovog videa.');
  const out = new Uint8Array(W * H * 3), v = new Uint8Array(shots.length), mid = shots.length >> 1;
  for (let i = 0; i < out.length; i++) {
    for (let k = 0; k < shots.length; k++) v[k] = shots[k][i];
    out[i] = v.sort()[mid];
  }
  return out;
}

/** Prati lopticu malim prozorom, a celu sliku pretrazuje samo kad mora. */
export class BallFinder {
  constructor(net, back) { this.net = net; this.back = back; this.frames = new Map(); this.seen = []; this.lost = 99; this.n = 0; this.scanned = 0; }

  frame(n) { return this.frames.get(n) ?? this.frames.get(Math.min(...this.frames.keys())); }

  async look(n, x0, y0, w, h) {
    const pics = [this.back, ...[3, 2, 1, 0].map(k => this.frame(n - k))], size = w * h;
    const x = new Float32Array(16 * size);
    pics.forEach((f, i) => {
      for (let y = 0; y < h; y++) for (let c = 0, o = ((y0 + y) * W + x0) * 3; c < w; c++, o += 3) {
        const at = y * w + c;
        for (let b = 0; b < 3; b++) x[(i * 3 + b) * size + at] = f[o + b] / 255;
      }
    });
    const { data } = await this.net.run(x, [1, 16, h, w]);
    let m = 0;
    for (let i = 1; i < size; i++) if (data[i] > data[m]) m = i;
    if (data[m] < SURE) return null;
    const mx = m % w, my = (m / w) | 0;
    let sx = 0, sy = 0, s = 0;
    for (let y = Math.max(0, my - 3); y <= Math.min(h - 1, my + 3); y++) for (let c = Math.max(0, mx - 3); c <= Math.min(w - 1, mx + 3); c++) { const q = data[y * w + c] ** 2; sx += q * c; sy += q * y; s += q; }
    return { n, x: x0 + sx / s + 0.5, y: y0 + sy / s + 0.5, s: data[m] };
  }

  near(n, a, b) {
    const g = a && Math.abs(b.n - a.n) <= 3 ? (n - b.n) / (b.n - a.n) : 0;
    const at = (v, size, max) => Math.max(0, Math.min(max - size, Math.round((v - size / 2) / 8) * 8));
    return this.look(n, at(b.x + (a ? (b.x - a.x) * g : 0), WIN_W, W), at(b.y + (a ? (b.y - a.y) * g : 0), WIN_H, H), WIN_W, WIN_H);
  }

  async next(pic) {
    const n = ++this.n;
    this.frames.set(n, pic);
    this.frames.delete(n - KEEP);
    const [a, b] = this.seen;
    let hit = null;
    if (b && this.lost <= 1 && n - this.scanned < REFRESH) hit = await this.near(n, a, b);
    if (!hit && (this.lost <= 1 || n - this.scanned >= IDLE_SCAN)) { hit = await this.look(n, 0, 0, W, H); this.scanned = n; }
    if (!hit) { this.lost++; return []; }
    const found = [hit];
    if (this.lost > 1) for (let m = n - 1; m > Math.max(b ? b.n : 0, n - KEEP + 3); m--) {
      const p = await this.near(m, found[1], found[0]);
      if (!p) break;
      found.unshift(p);
    }
    this.lost = 0;
    this.seen = [...this.seen, ...found].slice(-2);
    return found;
  }
}

const overlap = (a, b) => {
  const w = Math.max(0, Math.min(a.x1, b.x1) - Math.max(a.x0, b.x0)), h = Math.max(0, Math.min(a.y1, b.y1) - Math.max(a.y0, b.y0));
  return (w * h) / ((a.x1 - a.x0) * (a.y1 - a.y0) + (b.x1 - b.x0) * (b.y1 - b.y0) - w * h + 1e-9);
};

const distinct = (list, same, max) => list.reduce((keep, b) => (keep.length < max && keep.every(k => !same(k, b)) ? [...keep, b] : keep), []);

function closeUps(views, area, size) {
  const { k } = layout(area), ox = (W - area.width * k) / 2, oy = (H - area.height * k) / 2;
  return views.map(v => {
    const square = v.width === v.height, w = square ? size : W, h = square ? size : H, c = canvas(w, h), g = c.getContext('2d');
    const s = Math.min(w / v.width, h / v.height), dx = (w - v.width * s) / 2, dy = (h - v.height * s) / 2;
    return {
      w, h, toVideo: (x, y) => [v.left + (x - dx) / s, v.top + (y - dy) / s],
      draw: src => {
        g.clearRect(0, 0, w, h);
        g.drawImage(src, ((v.left - area.left) * k + ox) * BIG, ((v.top - area.top) * k + oy) * BIG, v.width * k * BIG, v.height * k * BIG, dx, dy, v.width * s, v.height * s);
        return c;
      },
    };
  });
}

/** Mreza za rekete prima jednu siroku sliku, pa krupni kadrovi idu jedan pored drugog. */
function batFinder(net, views) {
  const sheet = canvas(W, H), g = sheet.getContext('2d', { willReadFrequently: true });
  const place = views.map((v, i) => (views.length === 1 ? { x: (W - v.w) / 2, y: (H - v.h) / 2 } : { x: i * CLOSE_UP, y: (H - v.h) / 2 }));
  return async src => {
    g.clearRect(0, 0, W, H);
    views.forEach((v, i) => g.drawImage(v.draw(src), place[i].x, place[i].y));
    const d = g.getImageData(0, 0, W, H).data, n = W * H, x = new Float32Array(3 * n);
    for (let i = 0; i < n; i++) for (let c = 0; c < 3; c++) x[c * n + i] = d[i * 4 + 2 - c];
    const { data } = await net.run(x, [1, 3, H, W]), found = [];
    for (let i = 0; i < data.length; i += 5) {
      const [l, t, r, u, sure] = data.subarray(i, i + 5), which = views.length > 1 && (l + r) / 2 >= CLOSE_UP ? 1 : 0, v = views[which], o = place[which];
      if (sure < BAT_SURE || !v) continue;
      const [x0, y0] = v.toVideo(l - o.x, t - o.y), [x1, y1] = v.toVideo(r - o.x, u - o.y);
      found.push({ x0, y0, x1, y1, s: sure });
    }
    return distinct(found.sort((p, q) => q.s - p.s), (p, q) => overlap(p, q) > 0.5, 6);
  };
}

/** Tela se traze u krupnim kadrovima oko svakog kraja stola (igraci su veci i lakse ih je naci). */
function findPeople(net, views, src) {
  const found = views.flatMap(v => (net.detect(v.draw(src)).landmarks ?? []).map(m => m.map(p => { const [x, y] = v.toVideo(p.x * v.w, p.y * v.h); return { x, y, v: p.visibility ?? 1 }; })));
  return distinct(found, (a, b) => { const size = Math.hypot(a[11].x - a[23].x, a[11].y - a[23].y); return Math.hypot(a[23].x - b[23].x, a[23].y - b[23].y) < size * 0.5; }, 6);
}

function changed(frame, back) {
  let n = 0, hit = 0;
  for (let i = 1; i < frame.length; i += 93) { n++; if (Math.abs(frame[i] - back[i]) > 28) hit++; }
  return hit / n;
}

/**
 * Prati klip.
 * nets: { ball, bat, pose } (bat i pose smeju biti null). onFrame dobija rezultate uzivo i napredak 0..1.
 */
export async function track(video, nets, { cam = null, from, to, every = null, batEvery = null, poseEvery = null, signal, onFrame = () => {} }) {
  const { area, game } = playArea(video, cam), { k, toVideo } = layout(area), read = reader();
  // Model je ucen na ~30 fps, pa uzorkuj na 30 fps (na 60 fps -> svaki drugi kadar).
  const step = every || Math.max(1, Math.round(video.fps / 30));
  const rate = video.fps / step;
  batEvery = batEvery ?? Math.max(3, Math.round(rate / 10));
  poseEvery = poseEvery ?? Math.max(2, Math.round(rate / 15));
  const back = await background(video, area, from, to, read);
  const finder = new BallFinder(nets.ball, back);
  const out = { area, game, unit: 1 / k, fps: video.fps / step, from, to, ball: [], bats: [], people: [], frames: 0, moving: 0 };
  const motion = [], views = lookAt(cam, area), bodyViews = closeUps(views, area, BODY), findBats = nets.bat && batFinder(nets.bat, closeUps(views, area, CLOSE_UP));
  const times = [];
  let i = -1, n = 0;
  for await (const shot of sinkFor(video, area, 4).canvases(from, to)) {
    i++;
    if (i % step) continue;
    if (signal?.aborted) throw new DOMException('Stopped', 'AbortError');
    const t = shot.timestamp, frame = read(shot.canvas), live = { t, ball: null, bats: null, people: null };
    times.push(t);
    motion.push(changed(frame, back));
    for (const b of await finder.next(frame)) {
      const [x, y] = toVideo(b.x, b.y);
      live.ball = { t: times[b.n - 1], x, y, s: b.s };
      out.ball.push(live.ball);
    }
    if (nets.pose && n % poseEvery === 0) {
      const list = findPeople(nets.pose, bodyViews, shot.canvas);
      live.people = choosePlayers(list, cam);
      out.people.push({ t, list });
    }
    if (nets.bat && n % batEvery === (nets.pose ? 0 : 1)) {
      const raw = await findBats(shot.canvas);
      live.bats = heldBats(raw, choosePlayers(out.people.at(-1)?.list ?? [], cam));
      out.bats.push({ t, list: raw });
    }
    n++;
    onFrame({ ...live, canvas: shot.canvas, area, progress: Math.min(1, (t - from) / Math.max(0.01, to - from)) });
  }
  out.frames = n;
  out.moving = motion.sort((a, b) => a - b)[motion.length >> 1] ?? 0;
  return out;
}

/** Jedna slika pune velicine iz klipa (ili samo isecak), ili null posle kraja. */
export async function stillAt(video, t, crop = null) {
  const part = crop ?? { left: 0, top: 0, width: video.width, height: video.height }, k = Math.min(1, 1600 / Math.max(part.width, part.height));
  const r = await sinkOf(video, { width: Math.round(part.width * k), height: Math.round(part.height * k), fit: 'fill', crop: part }).getCanvas(t);
  return r?.canvas ?? null;
}

/** Mali snimci klipa u datim trenucima, za brze provere. */
export async function smallFrames(video, times, width = 192) {
  const w = width, h = Math.max(16, Math.round((width * video.height) / video.width)), sink = sinkOf(video, { width: w, height: h, fit: 'fill' }), frames = [];
  for (const t of times) {
    const r = await sink.getCanvas(t);
    if (r) frames.push(r.canvas.getContext('2d', { willReadFrequently: true }).getImageData(0, 0, w, h));
  }
  return { frames, width: w, height: h };
}
