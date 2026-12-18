// Povezuje korake: izbor snimka, oznaka stola, pracenje, rezultati, cuvanje. I uzivo rezim.
import { VideoError, layout, openVideo, playArea, smallFrames, stillAt, track } from './tracker.js';
import { loadBall, loadBat, loadPose, device, DOWNLOAD_BYTES } from './models.js';
import { LENGTH, WIDTH, NET_ENDS, project, solveCamera } from './geom.js';
import { analyse, endNames } from './analysis.js';
import { assign } from './people.js';
import { Marker } from './marker.js';
import { Results } from './results.js';
import { SIDE } from './court.js';
import { LiveTracker } from './live.js';

const $ = id => document.getElementById(id);
const BONES = [[11, 12], [11, 13], [13, 15], [12, 14], [14, 16], [11, 23], [12, 24], [23, 24]];
const LENGTHS = [5, 10, 20, 40];

const state = {
  file: null, url: null, video: null, img: null, cam: null, flip: false, length: 10, from: 0,
  raw: null, data: null, abort: null, nets: null, busy: false,
};
let marker = null;
let results = null;
let live = null;

function showStep(step) {
  for (const s of document.querySelectorAll('.tab[data-tab="clip"] .step')) s.hidden = s.dataset.step !== step;
  if (step === 'result') window.scrollTo({ top: 0, behavior: 'smooth' });
}

function fail(e) {
  const msg = e?.name === 'AbortError' ? '' : (e?.message ?? String(e));
  if (e?.name === 'AbortError') return;
  $('error-text').textContent = msg || 'Nesto je poslo naopako.';
  showStep('error');
}

// --- ucitavanje snimka ---
async function loadFile(file) {
  if (!file) return;
  if (state.url) URL.revokeObjectURL(state.url);
  state.file = file; state.url = URL.createObjectURL(file);
  state.raw = null; state.data = null; state.cam = null; state.flip = false;
  try {
    results?.close();
    $('device-note').hidden = true;
    state.video = await openVideo(file);
    const v = state.video;
    const at = v.start + Math.min(0.6, v.duration / 2);
    const img = await stillAt(v, at);
    if (!img) throw new VideoError('Nije mogao da se procita nijedan kadar iz ovog videa.');
    state.img = img;
    marker.load(img);
    // saveti o snimku
    const times = Array.from({ length: 5 }, (_, i) => v.start + (v.duration * (i + 0.5)) / 5);
    const { frames } = await smallFrames(v, times, 160);
    const moving = cameraMovement(frames);
    const advice = clipAdvice({ width: v.width, height: v.height }, moving);
    const note = $('clip-note');
    note.hidden = !advice; note.textContent = advice;
    // opseg
    const maxFrom = Math.max(0, v.duration - 5);
    const fromEl = $('from');
    fromEl.max = maxFrom.toFixed(1); fromEl.value = Math.min(state.from, maxFrom);
    state.from = parseFloat(fromEl.value);
    state.length = Math.min(v.duration, 10);
    buildLengths();
    updateRangeOut();
    showStep('mark');
    window.scrollTo({ top: 0, behavior: 'smooth' });
    recheck();
  } catch (e) { fail(e); }
}

function cameraMovement(frames) {
  if (frames.length < 3) return 0;
  const STEP = 28;
  const luma = (d, i) => 0.299 * d[i] + 0.587 * d[i + 1] + 0.114 * d[i + 2];
  const n = frames[0].data.length / 4, cells = [];
  for (let i = 0; i < n; i += 13) cells.push(i * 4);
  const mids = cells.map(i => { const v = frames.map(f => luma(f.data, i)).sort((a, b) => a - b); return v[v.length >> 1]; });
  const shares = frames.map(f => { let hit = 0; cells.forEach((i, k) => { if (Math.abs(luma(f.data, i) - mids[k]) > STEP) hit++; }); return hit / cells.length; });
  return shares.sort((a, b) => a - b)[shares.length >> 1];
}

function clipAdvice(size, moving) {
  if (moving > 0.2) return 'Kamera se cini da se krece u ovom snimku ili preseca izmedju kadrova. Pracenje trazi mirnu kameru, pa ce rezultati biti slabiji. Snimak sa tronošca ili fiksnog mesta radi mnogo bolje.';
  if (Math.max(size.width, size.height) < 720) return `Ovaj snimak je mali, ${size.width} x ${size.height}. Loptica moze biti premala za pracenje. Snimak od 1280 sirine ili vise, idealno 60 kadrova u sekundi, radi bolje.`;
  return '';
}

function buildLengths() {
  const d = state.video.duration, box = $('lengths');
  const opts = LENGTHS.filter(l => l < d - 1).map(l => ({ label: `${l} s`, value: l }));
  if (!opts.length || d <= 10) opts.unshift({ label: `${Math.round(d)} s (ceo)`, value: d });
  else opts.push({ label: 'Ceo klip', value: d });
  if (!opts.some(o => o.value === state.length)) state.length = opts[0].value;
  box.replaceChildren(...opts.map(o => {
    const b = document.createElement('button');
    b.type = 'button'; b.textContent = o.label;
    b.setAttribute('aria-pressed', String(Math.abs(o.value - state.length) < 0.26));
    b.addEventListener('click', () => {
      state.length = o.value;
      for (const c of box.children) c.setAttribute('aria-pressed', String(c === b));
      updateRangeOut();
    });
    return b;
  }));
}

function updateRangeOut() {
  const { from, length } = state, to = Math.min(state.video.duration, from + length);
  $('from-out').textContent = `${from.toFixed(1)} s`;
  const secs = Math.max(1, to - from);
  $('estimate').textContent = `Otprilike ${Math.round(secs * 1.4)} s obrade na brzom uredjaju, duze na sporijem.`;
  $('go').disabled = !state.busy && false;
}

// --- kamera iz uglova ---
function scaleCam(cam, s) {
  return { ...cam, f: cam.f * s, cx: cam.cx * s, cy: cam.cy * s, width: cam.width * s, height: cam.height * s, corners: cam.corners.map(([x, y]) => [x * s, y * s]) };
}

function recheck() {
  const verdict = $('verdict');
  const c = marker?.corners;
  if (!c) return;
  if (!marker.valid()) {
    state.cam = null;
    marker.setNet(null, null);
    verdict.textContent = 'Tacke se seku ili nisu cetvorougao. Prevuci ih na uglove stola.';
    verdict.classList.add('bad');
    $('go').disabled = true;
    return;
  }
  const netHint = marker.netPts && marker.netPts.length === 2 && Math.hypot(marker.netPts[0][0] - marker.netPts[1][0], marker.netPts[0][1] - marker.netPts[1][1]) > 12 ? marker.netPts : null;
  const cam = solveCamera(c, state.img.width, state.img.height, { flip: state.flip, net: netHint });
  if (!cam) {
    state.cam = null;
    marker.setNet(null, null);
    verdict.textContent = 'Ne mogu da izracunam kameru iz ovih uglova. Probaj ponovo.';
    verdict.classList.add('bad'); $('go').disabled = true; return;
  }
  const s = state.video.width / state.img.width;
  state.cam = scaleCam(cam, s);
  // mreza se izvodi iz uglova stola (sredina duge strane), crta se kao bela isprekidana linija
  // Ako korisnik jos nije dirao mrezu, postavi je na izracunatu sredinu; posle je on vuce gde hoce.
  if (!marker.netPts) marker.setNetPts(NET_ENDS.map(pt => project(cam, pt)));
  const netPts = marker.netPts;
  marker.setNet(netPts[0], netPts[1]);
  state.netVideo = netPts.map(([x, y]) => [x * s, y * s]);
  verdict.textContent = 'Sto izgleda dobro. Plave tacke treba da budu na krajevima mreze; ako nisu, prevuci ih.';
  verdict.classList.remove('bad');
  $('go').disabled = false;
}

// --- pracenje snimka ---
function drawLive(canvas, f, trail, info) {
  const shot = f.canvas, area = f.area, Wc = canvas.width, Hc = canvas.height, g = canvas.getContext('2d');
  const { k } = layout(area), ox = (512 - area.width * k) / 2, oy = (288 - area.height * k) / 2, sc = Wc / 512;
  const at = (x, y) => [((x - area.left) * k + ox) * sc, ((y - area.top) * k + oy) * sc];
  if (!f._held) f._held = { people: [], bats: [] };
  if (f.people) f._held.people = f.people;
  if (f.bats) f._held.bats = f.bats;
  g.drawImage(shot, 0, 0, Wc, Hc);
  g.lineCap = 'round'; g.lineJoin = 'round';
  // igraci
  for (const p of f._held.people) {
    const col = SIDE[p.side] ?? '#8be9fd';
    const L = (i, j, w, a) => { const A = p.pts[i], B = p.pts[j]; if (A.v > 0.5 && B.v > 0.5) { g.strokeStyle = col; g.globalAlpha = a; g.lineWidth = w; g.beginPath(); g.moveTo(...at(A.x, A.y)); g.lineTo(...at(B.x, B.y)); g.stroke(); g.globalAlpha = 1; } };
    g.lineCap = 'round'; g.lineJoin = 'round';
    for (const [i, j] of BONES) L(i, j, 5, 0.2);
    for (const [i, j] of BONES) L(i, j, 1.6, 0.85);
  }
  // reketi: zaobljeno telo + drska do sake + kratak trag
  for (const b of f._held.bats) {
    const [x0, y0] = at(b.x0, b.y0), [x1, y1] = at(b.x1, b.y1);
    const w = x1 - x0, h = y1 - y0, col = SIDE[b.side] ?? '#8be9fd';
    let hx = null, hy = null, bd = 1e9;
    for (const p of f._held.people) for (const i of [15, 16]) { const a = p.pts[i]; if (a.v > 0.5) { const d = Math.hypot(a.x - (b.x0 + b.x1) / 2, a.y - (b.y0 + b.y1) / 2); if (d < bd) { bd = d; hx = a.x; hy = a.y; } } }
    if (hx != null) { g.strokeStyle = col; g.globalAlpha = 0.5; g.lineWidth = 2; g.beginPath(); g.moveTo(...at(hx, hy)); g.lineTo(x0 + w / 2, y0 + h / 2); g.stroke(); g.globalAlpha = 1; }
    const r = Math.min(w, h) * 0.32;
    g.fillStyle = col; g.globalAlpha = 0.18; g.beginPath(); g.roundRect(x0, y0, w, h, r); g.fill();
    g.globalAlpha = 1; g.strokeStyle = col; g.lineWidth = 1.6; g.beginPath(); g.roundRect(x0, y0, w, h, r); g.stroke();
  }
  // trag loptice: zadnje 2 s, glatka kriva + tackice
  const t = f.t, pts = trail.filter(q => q && t - q.t <= 0.35);
  if (pts.length > 1) {
    g.strokeStyle = 'rgb(134 200 255 / 0.45)'; g.lineWidth = 1.2;
    let [px, py] = at(pts[0].x, pts[0].y); g.beginPath(); g.moveTo(px, py);
    for (let i = 1; i < pts.length - 1; i++) {
      const [x1, y1] = at(pts[i].x, pts[i].y), [x2, y2] = at(pts[i + 1].x, pts[i + 1].y);
      g.quadraticCurveTo(x1, y1, (x1 + x2) / 2, (y1 + y2) / 2);
    }
    const [lx, ly] = at(pts[pts.length - 1].x, pts[pts.length - 1].y); g.lineTo(lx, ly); g.stroke();
    g.fillStyle = '#86c8ff';
    for (let i = 0; i < pts.length; i += 3) { const [x, y] = at(pts[i].x, pts[i].y); g.beginPath(); g.arc(x, y, 1.7, 0, 7); g.fill(); }
  }
  // trenutna loptica: prsten kao u rezultatu
  if (f.ball) {
    const [x, y] = at(f.ball.x, f.ball.y);
    g.strokeStyle = '#86c8ff'; g.lineWidth = 3; g.beginPath(); g.arc(x, y, 9, 0, 7); g.stroke();
    g.strokeStyle = 'rgb(13 13 15 / 0.8)'; g.lineWidth = 1.5; g.beginPath(); g.arc(x, y, 11.5, 0, 7); g.stroke();
  }
  // brojac udaraca i brzina u uglu
  if (info) {
    const num = String(info.shots);
    g.textAlign = 'left'; g.textBaseline = 'alphabetic';
    g.lineJoin = 'round'; g.strokeStyle = 'rgb(13 13 15 / 0.75)'; g.lineWidth = 5;
    g.font = '800 38px system-ui, sans-serif';
    g.strokeText(num, 24, 62); g.fillStyle = '#f2b21b'; g.fillText(num, 24, 62);
    const wn = g.measureText(num).width;
    g.font = '600 18px system-ui, sans-serif';
    const word = info.shots === 1 ? 'udarac' : 'udarca';
    g.strokeText(word, 24 + wn + 12, 59); g.fillStyle = '#f3eee5'; g.fillText(word, 24 + wn + 12, 59);
    if (info.kmh) {
      g.font = '700 20px system-ui, sans-serif';
      g.strokeText(`${Math.round(info.kmh)} km/h`, 24, 96); g.fillStyle = '#f2b21b'; g.fillText(`${Math.round(info.kmh)} km/h`, 24, 96);
    }
  }
}

async function runTrack(cam) {
  if (state.busy) return;
  state.busy = true; $('go').disabled = true;
  try {
    showStep('track');
    const v = state.video;
    const from = state.from, to = Math.min(v.duration, from + state.length);
    const withPlayers = $('with-players').checked, withBats = $('with-bats').checked;
    const note = $('track-note'), bar = $('bar').firstElementChild;
    $('track-title').textContent = 'Spremam';
    note.textContent = 'Proveravam uredjaj...';
    bar.style.width = '0%';
    const dev = await device();
    let got = 0;
    const total = DOWNLOAD_BYTES.ball + (withBats ? DOWNLOAD_BYTES.bat : 0);
    const progress = () => { const p = Math.min(0.99, got / total); bar.style.width = `${Math.round(p * 12)}%`; note.textContent = `Skidam modele: ${(got / 1e6).toFixed(1)} / ${(total / 1e6).toFixed(0)} MB`; };
    // mreze se ucitavaju jednom i ostaju za sledeci snimak
    if (!state.nets?.ball) {
      const r = await loadBall(dev, n => { got += n; progress(); });
      state.nets = { ...(state.nets ?? {}), ball: r.net, dev: r.dev };
    }
    if (withBats && !state.nets?.bat) state.nets.bat = await loadBat(state.nets.dev, n => { got += n; progress(); });
    if (withPlayers && !state.nets?.pose) { note.textContent = 'Ucitavam pracenje tela...'; state.nets.pose = await loadPose(); }
    const nets = { ball: state.nets.ball, bat: withBats ? state.nets.bat : null, pose: withPlayers ? state.nets.pose : null };
    $('track-title').textContent = 'Pratim';
    const liveCanvas = $('live'), trail = [], info = { shots: 0, kmh: null };
    let frameNo = 0;
    state.abort = new AbortController();
    const raw = await track(v, nets, {
      cam, from, to, signal: state.abort.signal,
      onFrame: f => {
        if (f.ball) { trail.push(f.ball); if (trail.length > 240) trail.shift(); }
        frameNo++;
        // svakih pola sekunde brza procena broja udaraca i brzine za brojac u uglu
        if (cam && trail.length > 6 && frameNo % 15 === 0) {
          try {
            const unit = 1 / layout(f.area).k;
            const quick = analyse(trail.slice(-120), cam, unit, 30);
            if (quick.stats) info.shots = quick.stats.shots;
            const ss = quick.rallies.flatMap(r => r.shots).filter(q => q.kmh);
            if (ss.length) info.kmh = ss[ss.length - 1].kmh;
          } catch { /* samo prikaz */ }
        }
        drawLive(liveCanvas, f, trail, info);
        bar.style.width = `${Math.round(12 + f.progress * 88)}%`;
        note.textContent = `Pratim... ${Math.round(f.progress * 100)}%`;
      },
    });
    note.textContent = 'Racunam poene i brzine...';
    bar.style.width = '100%';
    const assigned = assign(raw, cam);
    const result = analyse(raw.ball, cam, raw.unit, raw.fps);
    const data = {
      url: state.url, video: v, cam, result, raw,
      people: assigned.people, bats: assigned.bats,
      area: raw.area, game: raw.game, from, to, width: v.width, height: v.height,
      net: state.netVideo ?? null,
    };
    state.data = data; state.raw = raw;
    showStep('result');
    await results.open(data);
  } catch (e) {
    if (e?.name !== 'AbortError') fail(e); else showStep('mark');
  } finally {
    state.busy = false; $('go').disabled = false; state.abort = null;
  }
}

// --- inicijalizacija ---
function init() {
  marker = new Marker($('mark-stage'), () => recheck());
  results = new Results({ onProblem: msg => { $('result-note').hidden = !msg; $('result-note').textContent = msg; } });
  live = new LiveTracker();

  // tabovi
  for (const b of document.querySelectorAll('.tabs button')) {
    b.addEventListener('click', () => {
      for (const o of document.querySelectorAll('.tabs button')) o.setAttribute('aria-pressed', String(o === b));
      for (const s of document.querySelectorAll('section.tab')) s.hidden = s.dataset.tab !== b.dataset.tab;
    });
  }

  // izbor fajla
  const fileEl = $('file'), drop = $('drop');
  fileEl.addEventListener('change', () => { if (fileEl.files[0]) loadFile(fileEl.files[0]); });
  $('try-demo').addEventListener('click', async () => {
    try {
      const r = await fetch('/sample/tabletennis-side.mp4');
      if (!r.ok) throw new Error('Demo klip nije dostupan.');
      const f = new File([await r.blob()], 'demo.mp4', { type: 'video/mp4' });
      await loadFile(f);
    } catch (e) { fail(e); }
  });
  for (const ev of ['dragenter', 'dragover']) drop.addEventListener(ev, e => { e.preventDefault(); drop.classList.add('over'); });
  for (const ev of ['dragleave', 'drop']) drop.addEventListener(ev, e => { e.preventDefault(); drop.classList.remove('over'); });
  drop.addEventListener('drop', e => { const f = e.dataTransfer?.files?.[0]; if (f) loadFile(f); });
  document.addEventListener('dragover', e => e.preventDefault());
  document.addEventListener('drop', e => e.preventDefault());

  // oznaka stola
  $('zoom').addEventListener('click', () => { const b = $('zoom'), on = b.getAttribute('aria-pressed') !== 'true'; b.setAttribute('aria-pressed', String(on)); marker.setZoom(on); });
  $('turn').addEventListener('click', () => { state.flip = !state.flip; recheck(); });
  $('reset').addEventListener('click', () => marker.reset());
  $('from').addEventListener('input', e => { state.from = parseFloat(e.target.value); updateRangeOut(); });
  $('skip-table').addEventListener('click', () => runTrack(null));
  $('go').addEventListener('click', () => runTrack(state.cam));
  $('stop').addEventListener('click', () => state.abort?.abort());
  for (const b of document.querySelectorAll('[data-again]')) b.addEventListener('click', () => {
    results.close(); state.busy = false; state.raw = null; state.data = null;
    $('file').value = ''; showStep('start');
  });
  $('edit-table').addEventListener('click', () => { results.close(); showStep('mark'); recheck(); });

  // cuvanje videa
  const dlg = $('saving');
  $('save').addEventListener('click', async () => {
    if (!state.data) return;
    $('save-link').hidden = true; $('save-bar').firstElementChild.style.width = '0%'; $('save-note').textContent = 'Ne zatvaraj stranicu.';
    dlg.showModal();
    try {
      const blob = await results.save(p => { $('save-bar').firstElementChild.style.width = `${Math.round(p * 100)}%`; });
      const a = $('save-link'), href = URL.createObjectURL(blob);
      a.href = href; a.hidden = false;
      $('save-note').textContent = 'Video je gotov. Klikni da ga preuzmes.';
    } catch (e) { $('save-note').textContent = `Cuvanje nije uspelo: ${e?.message ?? e}`; }
  });
  $('save-close').addEventListener('click', () => {
    const a = $('save-link'); if (!a.hidden && a.href) setTimeout(() => URL.revokeObjectURL(a.href), 1000);
    dlg.close();
  });

  showStep('start');
  window.__ttDebug = { state, marker, recheck, runTrack, loadFile };
}

if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
