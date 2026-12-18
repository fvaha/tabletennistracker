// Rezervni citac frameova preko obicnog <video> elementa, za browsere ciji WebCodecs
// ne moze da procita klip (stariji iPhone, neki HEVC fajlovi). Sporiji je, ali pusta sve
// sto i sam browser moze. Ima iste metode kao Mediabunny CanvasSink koje tracker koristi.

const STEP = 1 / 30;
const SEEK_WAIT = 4000;

export async function openElement(file) {
  const el = document.createElement('video');
  el.muted = true; el.playsInline = true; el.preload = 'auto';
  el.src = URL.createObjectURL(file);
  await new Promise((ok, bad) => {
    const stop = setTimeout(() => bad(new Error('otvaranje videa je isteklo')), 20000);
    el.addEventListener('loadedmetadata', () => { clearTimeout(stop); ok(); }, { once: true });
    el.addEventListener('error', () => { clearTimeout(stop); bad(new Error(el.error?.message || 'video plejer ne moze da ga otvori')); }, { once: true });
    el.load();
  });
  if (!el.videoWidth || !Number.isFinite(el.duration)) throw new Error('video nema sliku');
  await seek(el, 0);
  return { element: el, width: el.videoWidth, height: el.videoHeight, fps: 30, start: 0, duration: el.duration };
}

function seek(el, t) {
  const shown = el.requestVideoFrameCallback
    ? new Promise(ok => { el.requestVideoFrameCallback(() => ok()); setTimeout(ok, 250); })
    : null;
  return new Promise((ok, bad) => {
    const stop = setTimeout(() => bad(new Error('video ne reaguje')), SEEK_WAIT);
    el.addEventListener('seeked', () => { clearTimeout(stop); (shown ?? Promise.resolve()).then(ok); }, { once: true });
    el.currentTime = Math.max(0, Math.min(el.duration - 0.001, t));
  });
}

function contain(src, w, h, fit) {
  if (fit === 'fill') return [0, 0, w, h];
  const k = Math.min(w / src.width, h / src.height), dw = src.width * k, dh = src.height * k;
  return [(w - dw) / 2, (h - dh) / 2, dw, dh];
}

export class ElementSink {
  constructor(el, { width, height, fit = 'fill', crop = null, poolSize = 2 }) {
    this.el = el; this.width = width; this.height = height; this.fit = fit;
    this.crop = crop ?? { left: 0, top: 0, width: el.videoWidth, height: el.videoHeight };
    this.pool = Array.from({ length: Math.max(1, poolSize) }, () => Object.assign(document.createElement('canvas'), { width, height }));
    this.next = 0;
  }

  async draw(t) {
    await seek(this.el, t);
    const c = this.pool[this.next++ % this.pool.length], g = c.getContext('2d'), s = this.crop;
    g.fillStyle = '#000'; g.fillRect(0, 0, c.width, c.height);
    g.drawImage(this.el, s.left, s.top, s.width, s.height, ...contain(s, c.width, c.height, this.fit));
    return { canvas: c, timestamp: t };
  }

  async getCanvas(t) { return t > this.el.duration ? null : this.draw(t); }

  async *canvases(from, to) {
    const end = Math.min(to, this.el.duration);
    for (let k = 0, t = from + STEP / 2; t < end; k++, t = from + (k + 0.5) * STEP) yield await this.draw(t);
  }

  async *canvasesAtTimestamps(times) { for (const t of times) yield await this.getCanvas(t); }
}
