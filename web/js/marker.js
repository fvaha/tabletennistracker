// Uredjivac uglova stola: cetiri tacke koje se vuku preko slike, sa zumom i pomeranjem.


const _cross = (a, b, c) => (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]);
function insideQuad(p, q) {
  let sign = 0;
  for (let i = 0; i < 4; i++) {
    const s = Math.sign(_cross(q[i], q[(i + 1) % 4], p));
    if (!s) continue;
    if (!sign) sign = s; else if (s !== sign) return false;
  }
  return true;
}
function nearestOnSeg(p, a, b) {
  const dx = b[0] - a[0], dy = b[1] - a[1], l = dx * dx + dy * dy || 1;
  let t = ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / l;
  t = Math.max(0, Math.min(1, t));
  return [a[0] + t * dx, a[1] + t * dy];
}
/** Vrati najblizu tacku na ivicu cetvorougla stola (tacka mreze klizi po linijama stola). */
function clampToQuad(p, q) {
  if (!q || q.length < 4) return p;
  let best = null, bd = Infinity;
  for (let i = 0; i < 4; i++) {
    const c = nearestOnSeg(p, q[i], q[(i + 1) % 4]), d = Math.hypot(c[0] - p[0], c[1] - p[1]);
    if (d < bd) { bd = d; best = c; }
  }
  return best ?? p;
}

const DOT_R = 9;
const HIT = 24;

export class Marker {
  constructor(stage, onChange = () => {}) {
    this.stage = stage;
    this.onChange = onChange;
    this.canvas = document.createElement('canvas');
    this.canvas.style.cssText = 'display:block;width:100%;height:100%;object-fit:contain;touch-action:none;cursor:crosshair';
    stage.replaceChildren(this.canvas);
    this.g = this.canvas.getContext('2d');
    this.corners = null;
    this.net = null;
    this.netPts = null;   // dve tacke mreze koje korisnik moze da prevuce
    this.netTouched = false;
    this.active = null;   // tacka koju pomeraju strelice
    this.image = null;
    this.zoom = 1;
    this.pan = [0, 0];
    this.drag = -1;
    this.wired = false;
    this.wire();
  }

  wire() {
    if (this.wired) return;
    this.wired = true;
    const c = this.canvas;
    c.addEventListener('pointerdown', e => {
      if (!this.image) return;
      const p = this.toImage(e);
      let best = null, bd = HIT * this.fitScale();
      this.corners.forEach((q, i) => { const d = Math.hypot(p[0] - q[0], p[1] - q[1]); if (d < bd) { bd = d; best = { type: 'corner', i }; } });
      (this.netPts ?? []).forEach((q, i) => { const d = Math.hypot(p[0] - q[0], p[1] - q[1]); if (d < bd) { bd = d; best = { type: 'net', i }; } });
      c.setPointerCapture(e.pointerId);
      if (best) { this.drag = best; this.active = best; this.move(e); return; }
      if (this.zoom > 1) {
        this.drag = -2;
        this.panStart = [e.clientX, e.clientY, ...this.pan];
      }
    });
    c.addEventListener('pointermove', e => {
      if (this.drag && this.drag.type) this.move(e);
      else if (this.drag === -2) {
        const r = c.getBoundingClientRect(), k = this.image.width / r.width;
        this.pan = [this.panStart[2] + (e.clientX - this.panStart[0]) * k, this.panStart[3] + (e.clientY - this.panStart[1]) * k];
        this.clampPan(); this.draw();
      }
    });
    const end = () => { if (this.drag && this.drag.type) this.onChange(this.corners, this.valid(), this.netPts); this.drag = -1; };
    c.addEventListener('pointerup', end);
    c.addEventListener('pointercancel', end);
    c.tabIndex = 0;
    c.addEventListener('keydown', e => {
      const k = e.key;
      if (!['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(k)) return;
      e.preventDefault();
      const s = e.shiftKey ? 10 : 1;
      this.nudge(k === 'ArrowLeft' ? -s : k === 'ArrowRight' ? s : 0, k === 'ArrowUp' ? -s : k === 'ArrowDown' ? s : 0);
    });
  }

  fitScale() { const r = this.canvas.getBoundingClientRect(); return this.image ? this.image.width / r.width : 1; }

  /** Sredina dveju kratkih ivica stola: tu stoji mreza. */
  netMidpoints() {
    const c = this.corners;
    if (!c) return null;
    return [[(c[0][0] + c[3][0]) / 2, (c[0][1] + c[3][1]) / 2], [(c[1][0] + c[2][0]) / 2, (c[1][1] + c[2][1]) / 2]];
  }

  /** Pomeri aktivnu tacku za dx,dy piksela slike (strelice na tastaturi). */
  nudge(dx, dy) {
    if (!this.active || !this.image) return;
    const target = this.active.type === 'net' ? this.netPts?.[this.active.i] : this.corners[this.active.i];
    if (!target) return;
    let x = Math.max(0, Math.min(this.image.width, target[0] + dx));
    let y = Math.max(0, Math.min(this.image.height, target[1] + dy));
    if (this.active.type === 'net') { [x, y] = clampToQuad([x, y], this.corners); this.netTouched = true; }
    target[0] = x; target[1] = y;
    this.draw();
    this.onChange(this.corners, this.valid(), this.netPts);
  }

  /** Pozicija u pikselima slike iz dogadjaja. */
  toImage(e) {
    const r = this.canvas.getBoundingClientRect(), cw = r.width, ch = r.height, iw = this.image.width, ih = this.image.height;
    // object-fit: contain unutar elementa
    const s = Math.min(cw / iw, ch / ih), dw = iw * s, dh = ih * s, ox = (cw - dw) / 2, oy = (ch - dh) / 2;
    const x = (e.clientX - r.left - ox) / s, y = (e.clientY - r.top - oy) / s;
    return [(x - this.pan[0]) / this.zoom, (y - this.pan[1]) / this.zoom];
  }

  fromImage(x, y) { return [x * this.zoom + this.pan[0], y * this.zoom + this.pan[1]]; }

  load(image) {
    this.image = image;
    this.net = null;
    this.netPts = null;
    this.netTouched = false;
    this.canvas.width = image.width;
    this.canvas.height = image.height;
    this.zoom = 1; this.pan = [0, 0];
    this.corners = this.defaultCorners();
    this.netPts = this.netMidpoints();
    this.draw();
  }

  defaultCorners() {
    const w = this.image.width, h = this.image.height;
    return [[w * 0.24, h * 0.42], [w * 0.76, h * 0.42], [w * 0.72, h * 0.8], [w * 0.28, h * 0.8]];
  }

  reset() { if (!this.image) return; this.corners = this.defaultCorners(); this.netPts = this.netMidpoints(); this.netTouched = false; this.draw(); this.onChange(this.corners, this.valid(), this.netPts); }

  setZoom(on) {
    if (!this.image) return;
    if (on && this.zoom === 1) {
      const w = this.image.width, h = this.image.height, c = this.corners;
      const cx = c.reduce((s, p) => s + p[0], 0) / 4, cy = c.reduce((s, p) => s + p[1], 0) / 4;
      this.zoom = 2.5;
      const r = this.canvas.getBoundingClientRect(), s = Math.min(r.width / w, r.height / h);
      this.pan = [w / 2 - cx, h / 2 - cy];
      void s;
    } else { this.zoom = 1; this.pan = [0, 0]; }
    this.clampPan(); this.draw();
  }

  clampPan() {
    const w = this.image.width, h = this.image.height;
    const maxX = 0, minX = w - w * this.zoom, maxY = 0, minY = h - h * this.zoom;
    this.pan[0] = Math.min(maxX, Math.max(minX, this.pan[0]));
    this.pan[1] = Math.min(maxY, Math.max(minY, this.pan[1]));
  }

  move(e) {
    const p = this.toImage(e);
    const target = this.drag.type === 'net' ? this.netPts?.[this.drag.i] : this.corners[this.drag.i];
    if (!target) return;
    let x = Math.max(0, Math.min(this.image.width, p[0])), y = Math.max(0, Math.min(this.image.height, p[1]));
    if (this.drag.type === 'net') { [x, y] = clampToQuad([x, y], this.corners); this.netTouched = true; }
    target[0] = x; target[1] = y;
    // dok se vuku uglovi, mreza (sredina kratkih ivica) prati stol dok je ne dirnes rucno
    if (this.drag.type === 'corner' && !this.netTouched) this.netPts = this.netMidpoints();
    this.draw();
  }

  valid() {
    if (!this.corners) return false;
    const c = this.corners.map(([x, y]) => this.fromImage(x, y));
    const cross = c.map((a, i) => { const b = c[(i + 1) % 4], d = c[(i + 2) % 4]; return (b[0] - a[0]) * (d[1] - b[1]) - (b[1] - a[1]) * (d[0] - b[0]); });
    const pos = cross.filter(v => v > 0).length, neg = cross.filter(v => v < 0).length;
    return (pos === 4 || neg === 4);
  }

  /** Linija mreze (dve tacke u pikselima slike) koju racunamo iz kamere, ne stavlja je korisnik. */
  setNet(a, b) { this.net = a && b ? [a, b] : null; this.draw(); }
  setNetPts(pts) { this.netPts = pts ? pts.map(p => [...p]) : null; this.draw(); }

  draw() {
    const g = this.g;
    if (!this.image) return;
    const w = this.canvas.width, h = this.canvas.height;
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.clearRect(0, 0, w, h);
    g.fillStyle = '#000'; g.fillRect(0, 0, w, h);
    g.save();
    g.translate(this.pan[0], this.pan[1]);
    g.scale(this.zoom, this.zoom);
    g.drawImage(this.image, 0, 0, w, h);
    g.lineWidth = 2.5 / this.zoom; g.strokeStyle = 'rgb(13 13 15 / 0.6)';
    g.beginPath();
    this.corners.forEach((p, i) => (i ? g.lineTo(p[0], p[1]) : g.moveTo(p[0], p[1])));
    g.closePath(); g.stroke();
    g.lineWidth = 1.8 / this.zoom; g.strokeStyle = 'rgb(243 238 229 / 0.95)';
    g.beginPath();
    this.corners.forEach((p, i) => (i ? g.lineTo(p[0], p[1]) : g.moveTo(p[0], p[1])));
    g.closePath(); g.stroke();
    if (this.net) {
      const a = this.net[0], b = this.net[1];
      g.lineCap = 'round';
      g.strokeStyle = 'rgb(13 13 15 / 0.6)'; g.lineWidth = 5 / this.zoom;
      g.beginPath(); g.moveTo(a[0], a[1]); g.lineTo(b[0], b[1]); g.stroke();
      g.strokeStyle = '#f3eee5'; g.lineWidth = 2 / this.zoom;
      g.beginPath(); g.moveTo(a[0], a[1]); g.lineTo(b[0], b[1]); g.stroke();
    }
    g.restore();
    // uglovi: zuti prstenovi (kao donja tacka sa tamnim centrom)
    for (const p of this.corners) {
      const q = this.fromImage(p[0], p[1]);
      g.beginPath(); g.arc(q[0], q[1], DOT_R, 0, 7);
      g.fillStyle = 'rgb(13 13 15 / 0.55)'; g.fill();
      g.lineWidth = 3.4; g.strokeStyle = '#ffd23f'; g.stroke();
      g.beginPath(); g.arc(q[0], q[1], 2.2, 0, 7); g.fillStyle = '#ffd23f'; g.fill();
    }
    // krajevi mreze: beli prstenovi sa malim krsticem
    for (const p of (this.netPts ?? [])) {
      const q = this.fromImage(p[0], p[1]);
      g.beginPath(); g.arc(q[0], q[1], DOT_R - 1, 0, 7);
      g.fillStyle = 'rgb(13 13 15 / 0.6)'; g.fill();
      g.lineWidth = 2.6; g.strokeStyle = '#f3eee5'; g.stroke();
      g.beginPath(); g.moveTo(q[0] - 4, q[1]); g.lineTo(q[0] + 4, q[1]); g.moveTo(q[0], q[1] - 4); g.lineTo(q[0], q[1] + 4);
      g.lineWidth = 1.8; g.strokeStyle = '#f3eee5'; g.stroke();
    }
  }
}
