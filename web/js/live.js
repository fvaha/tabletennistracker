// Uzivo pracenje loptice sa kamere uredjaja. Model loptice radi u browseru (WebGPU, ili WASM rezerva).
import { BallFinder, H, W, layout } from './tracker.js';
import { device, loadBall } from './models.js';
import { onPlane, solveCamera } from './geom.js';
import { Marker } from './marker.js';

const $ = id => document.getElementById(id);

export class LiveTracker {
  constructor() {
    this.video = $('live-video');
    this.canvas = $('live-canvas');
    this.g = this.canvas.getContext('2d');
    this.status = $('live-status');
    this.meta = $('live-meta');
    this.stream = null;
    this.net = null; this.dev = null;
    this.finder = null; this.back = null; this.warm = [];
    this.running = false; this.cam = null; this.lastCam = null;
    this.trail = []; this.prev = null; this.ms = 0; this.fps = 0; this.fpsAt = 0; this.fpsCount = 0;
    this.work = document.createElement('canvas'); this.work.width = W; this.work.height = H;
    this.wg = this.work.getContext('2d', { willReadFrequently: true });
    this.readCanvas = document.createElement('canvas');
    this.marker = new Marker($('live-mark-stage'));
    this.wire();
  }

  wire() {
    $('live-start').addEventListener('click', () => this.start());
    $('live-stop').addEventListener('click', () => this.stop());
    $('live-mark').addEventListener('click', () => this.openMark());
    $('live-mark-ok').addEventListener('click', () => this.confirmMark());
    $('live-mark-cancel').addEventListener('click', () => { $('live-mark-dialog').hidden = true; });
  }

  async start() {
    try {
      this.status.textContent = 'Ukljucujem kameru...';
      this.stream = await navigator.mediaDevices.getUserMedia({
        audio: false,
        video: { facingMode: { ideal: 'environment' }, width: { ideal: 1920 }, height: { ideal: 1080 }, frameRate: { ideal: 60 } },
      });
      this.video.srcObject = this.stream;
      await this.video.play();
      this.canvas.width = this.video.videoWidth || 1280;
      this.canvas.height = this.video.videoHeight || 720;
      $('live-start').hidden = true; $('live-stop').hidden = false; $('live-mark').hidden = false;
      this.md = null;
      this.status.textContent = 'Skidam modele (prvi put oko 15 MB)...';
      if (!this.net) {
        this.dev = await device();
        const r = await loadBall(this.dev, n => { this.status.textContent = `Skidam model loptice: ${Math.round(n / 1e6)} MB`; });
        this.net = r.net; this.dev = r.dev;
        $('device-note')?.setAttribute('hidden', '');
      }
      this.back = null; this.warm = []; this.finder = null;
      this.status.textContent = this.dev?.gpu ? 'Trazim lopticu (WebGPU)...' : 'Trazim lopticu (bez WebGPU, bice sporije)...';
      this.running = true;
      this.startAt = performance.now();
      this.loop();
    } catch (e) {
      this.status.textContent = `Kamera nije dostupna: ${e?.message ?? e}`;
    }
  }

  stop() {
    this.running = false;
    this.stream?.getTracks().forEach(t => t.stop());
    this.stream = null;
    $('live-start').hidden = false; $('live-stop').hidden = true; $('live-mark').hidden = true;
    this.status.textContent = 'Kamera je iskljucena.';
    this.meta.textContent = '';
  }

  openMark() {
    if (!this.video.videoWidth) return;
    const snap = document.createElement('canvas');
    const k = Math.min(1, 1280 / this.video.videoWidth);
    snap.width = Math.round(this.video.videoWidth * k); snap.height = Math.round(this.video.videoHeight * k);
    snap.getContext('2d').drawImage(this.video, 0, 0, snap.width, snap.height);
    this.markScale = k;
    $('live-mark-dialog').hidden = false;
    this.marker.load(snap);
    if (this.cam) {
      this.marker.corners = this.cam.corners.map(([x, y]) => [x * k, y * k]);
      this.marker.draw();
    }
  }

  confirmMark() {
    const c = this.marker.corners;
    if (!c) return;
    const s = this.markScale ?? 1;
    const corners = c.map(([x, y]) => [x / s, y / s]);
    const cam = solveCamera(corners, this.video.videoWidth, this.video.videoHeight);
    if (!cam) { this.status.textContent = 'Uglovi ne izgledaju dobro, probaj ponovo.'; return; }
    this.cam = cam;
    $('live-mark-dialog').hidden = true;
    this.status.textContent = 'Sto oznacen, racunam brzinu.';
  }

  ingest() {
    const v = this.video, g = this.wg;
    g.drawImage(v, 0, 0, W, H);
    const d = g.getImageData(0, 0, W, H).data, n = W * H, out = new Uint8Array(n * 3);
    for (let i = 0, j = 0; i < n; i++, j += 3) { const k = i * 4; out[j] = d[k + 2]; out[j + 1] = d[k + 1]; out[j + 2] = d[k]; }
    return out;
  }

  async loop() {
    if (!this.running) return;
    const v = this.video;
    if (v.readyState >= 2) {
      const t0 = performance.now();
      const pic = this.ingest();
      if (!this.back) {
        // pozadina: sredina prvih desetak kadrova
        this.warm.push(pic);
        if (this.warm.length >= 8) {
          const n = pic.length, mid = new Uint8Array(n), s = new Uint8Array(this.warm.length), m = this.warm.length >> 1;
          for (let i = 0; i < n; i++) { for (let k = 0; k < s.length; k++) s[k] = this.warm[k][i]; mid[i] = s.sort()[m]; }
          this.back = mid;
          this.finder = new BallFinder(this.net, this.back);
        }
        this.status.textContent = 'Pripremam pozadinu...';
      } else {
        const hits = await this.finder.next(pic);
        this.ms = this.ms ? this.ms * 0.8 + (performance.now() - t0) * 0.2 : performance.now() - t0;
        this.fpsCount++;
        const now = performance.now();
        if (now - this.fpsAt > 500) { this.fps = (this.fpsCount * 1000) / (now - this.fpsAt); this.fpsCount = 0; this.fpsAt = now; }
        const { k, toVideo } = layout({ left: 0, top: 0, width: v.videoWidth, height: v.videoHeight });
        for (const h of hits) {
          const [x, y] = toVideo(h.x, h.y);
          const t = v.currentTime;
          this.trail.push({ x, y, t });
          const prev = this.prev;
          if (this.cam && prev && t > prev.t && t - prev.t < 0.4) {
            const a = onPlane(this.cam, [prev.x, prev.y], 0.15), b = onPlane(this.cam, [x, y], 0.15);
            if (a && b) { const sp = Math.hypot(b[0] - a[0], b[1] - a[1]) / (t - prev.t) * 3.6 * 0.5; this.speed = this.speed ? this.speed * 0.6 + sp * 0.4 : sp; }
          }
          this.prev = { x, y, t };
        }
        if (hits.length) this.status.textContent = 'Loptica nadjena';
        else if (this.finder.lost > 10) this.status.textContent = 'Trazim lopticu...';
      }
    }
    this.draw();
    // sledeci kadar: sacekaj novi video frame ili nastavi odmah
    requestAnimationFrame(() => { if (v.requestVideoFrameCallback) v.requestVideoFrameCallback(() => this.loop()); else this.loop(); });
  }

  draw() {
    const g = this.g, c = this.canvas, v = this.video;
    const W2 = c.width, H2 = c.height;
    g.setTransform(1, 0, 0, 1, 0, 0);
    if (v.readyState >= 2) g.drawImage(v, 0, 0, W2, H2);
    const now = v.currentTime;
    this.trail = this.trail.filter(p => now - p.t < 0.5);
    const kx = W2 / (v.videoWidth || W2), ky = H2 / (v.videoHeight || H2);
    if (this.cam) {
      g.strokeStyle = 'rgb(242 178 27 / 0.75)'; g.lineWidth = 2;
      g.beginPath();
      this.cam.corners.forEach(([x, y], i) => (i ? g.lineTo(x * kx, y * ky) : g.moveTo(x * kx, y * ky)));
      g.closePath(); g.stroke();
    }
    for (let i = 0; i < this.trail.length; i++) {
      const p = this.trail[i], a = (i + 1) / this.trail.length;
      g.globalAlpha = a * 0.8; g.fillStyle = '#f2b21b';
      g.beginPath(); g.arc(p.x * kx, p.y * ky, 2 + 3 * a, 0, 7); g.fill();
    }
    g.globalAlpha = 1;
    const last = this.trail[this.trail.length - 1];
    if (last) {
      g.fillStyle = '#ffe9a8'; g.strokeStyle = '#17130a'; g.lineWidth = 2;
      g.beginPath(); g.arc(last.x * kx, last.y * ky, 7, 0, 7); g.fill(); g.stroke();
    }
    const bits = [];
    if (this.fps) bits.push(`${this.fps.toFixed(0)} kad/s`);
    if (this.ms) bits.push(`${this.ms.toFixed(0)} ms`);
    if (this.speed && this.cam) bits.push(`~${Math.round(this.speed)} km/h`);
    this.meta.textContent = bits.join(' | ');
  }
}
