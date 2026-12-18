// Ucitava neuronske mreze: lopticu i reket (ONNX, RacketVision MIT) i telo (MediaPipe, Apache 2.0).
// Modeli se skidaju sa naseg domena i ostaju u browseru; nista se ne salje na server.

const ORT_BASE = 'https://cdn.jsdelivr.net/npm/onnxruntime-web@1.31.1/dist/';
const MP_BASE = 'https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@1.4.0';
const POSE_MODEL = new URL('../models/pose_landmarker_full.task', import.meta.url).href;
const MODEL_DIR = new URL('../models/', import.meta.url);
const VERSION = '1';

export const DOWNLOAD_BYTES = { ball: 11.4e6, bat: 27.9e6, pose: 9.4e6 };

let runtime = null;

/** Sta uredjaj moze: brza grafika (WebGPU) ili sporija rezerva (WASM). */
export async function device() {
  try {
    const a = await navigator.gpu?.requestAdapter();
    if (a) return { gpu: true, half: a.features.has('shader-f16') };
  } catch { /* prelazak na sporiji put */ }
  return { gpu: false, half: false };
}

async function ort() {
  runtime ??= import(ORT_BASE + 'ort.webgpu.min.mjs').then(m => {
    m.env.wasm.wasmPaths = ORT_BASE;
    m.env.logLevel = 'error';
    m.env.wasm.proxy = !navigator.gpu;
    return m;
  });
  return runtime;
}

async function download(name, onBytes) {
  const r = await fetch(new URL(`${name}?v=${VERSION}`, MODEL_DIR));
  if (!r.ok) throw Object.assign(new Error(`Ne mogu da skinem model (${r.status}). Proveri vezu i probaj ponovo.`), { plain: true });
  if (!r.body) { const b = new Uint8Array(await r.arrayBuffer()); onBytes(b.length); return b; }
  const parts = [], reader = r.body.getReader();
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    parts.push(value);
    onBytes(value.length);
  }
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  parts.reduce((at, p) => { out.set(p, at); return at + p.length; }, 0);
  return out;
}

const f32 = new Float32Array(1), u32 = new Uint32Array(f32.buffer);

/** Najblizi half-precision broj, kao njegovih 16 bita. */
export function toHalf(v) {
  f32[0] = v;
  const x = u32[0], sign = (x >>> 16) & 0x8000, e = ((x >>> 23) & 255) - 112, m = x & 0x7fffff;
  if (e >= 31) return sign | 0x7c00;
  if (e <= 0) {
    if (e < -10) return sign;
    const full = m | 0x800000, shift = 14 - e;
    return sign | ((full + (1 << (shift - 1))) >>> shift);
  }
  return (sign | (e << 10) | (m >>> 13)) + ((m >>> 12) & 1);
}

/** Vrati originalni ONNX fajl iz fiksnih delova i 8-bitnih tezina. */
export function rebuild(meta, raw, w8, half) {
  const out = new Uint8Array(meta.size), starts = [];
  meta.weights.reduce((at, w) => { starts.push(at); return at + w.channels * w.each; }, 0);
  const ints = new Int8Array(w8.buffer, w8.byteOffset, w8.length);
  let at = 0, from = 0;
  for (const part of meta.parts) {
    if ('raw' in part) { out.set(raw.subarray(from, from + part.raw), at); from += part.raw; at += part.raw; continue; }
    const w = meta.weights[part.w], n = w.channels * w.each, start = starts[part.w];
    const vals = half ? new Uint16Array(n) : new Float32Array(n);
    for (let c = 0; c < w.channels; c++) {
      const table = new (half ? Uint16Array : Float32Array)(255);
      for (let q = -127; q <= 127; q++) table[q + 127] = half ? toHalf(q * w.scale[c]) : q * w.scale[c];
      for (let i = c * w.each; i < (c + 1) * w.each; i++) vals[i] = table[ints[start + i] + 127];
    }
    out.set(new Uint8Array(vals.buffer), at);
    at += vals.byteLength;
  }
  return out;
}

/** Ucitaj jednu mrezu. Vraca run(data, dims) -> { data, dims }. */
async function open(name, dev, onBytes) {
  const tag = dev.half ? 'f16' : 'f32';
  const [w8, meta, raw, o] = await Promise.all([
    download(`${name}.w8.bin`, onBytes),
    download(`${name}.${tag}.json`, onBytes).then(b => JSON.parse(new TextDecoder().decode(b))),
    download(`${name}.${tag}.bin`, onBytes),
    ort(),
  ]);
  const session = await o.InferenceSession.create(rebuild(meta, raw, w8, dev.half), { executionProviders: [dev.gpu ? 'webgpu' : 'wasm'], graphOptimizationLevel: 'all' });
  return {
    async run(data, dims) {
      const x = new o.Tensor('float32', data, dims), r = await session.run({ x }), y = r.y;
      const out = { data: await y.getData(), dims: y.dims };
      y.dispose?.();
      return out;
    },
    close: () => session.release(),
  };
}

/** Izmisljena bela loptica preko obicne pozadine: provera da mreza radi na ovom grafickom cipu. */
async function seesBall(net) {
  const w = 128, h = 96, size = w * h, x = new Float32Array(16 * size), at = i => [30 + 9 * i, 44 - 3 * i];
  for (let pic = 0; pic < 5; pic++) for (let y = 0; y < h; y++) for (let c = 0; c < w; c++) {
    const [bx, by] = at(pic - 1), lit = pic > 0 && Math.hypot(c - bx, y - by) < 2.6;
    for (let b = 0; b < 3; b++) x[(pic * 3 + b) * size + y * w + c] = lit ? 0.96 : 0.22 + 0.1 * (y / h) + 0.04 * b;
  }
  const { data } = await net.run(x, [1, 16, h, w]);
  let m = 0;
  for (let i = 1; i < size; i++) if (data[i] > data[m]) m = i;
  const [bx, by] = at(3);
  return data[m] > 0.5 && Math.hypot((m % w) - bx, ((m / w) | 0) - by) < 4;
}

/** Ucitaj mrezu za lopticu na najbrzem podesavanju koje uredjaj izdrzi. */
export async function loadBall(dev, onBytes = () => {}) {
  const tries = !dev.gpu ? [dev] : [dev, ...(dev.half ? [{ gpu: true, half: false }] : []), { gpu: false, half: false }];
  let problem = null;
  for (const d of tries) {
    try {
      const net = await open('ball', d, onBytes);
      if (await seesBall(net)) return { net, dev: d };
      net.close();
    } catch (e) { problem = e; }
  }
  throw problem ?? Object.assign(new Error('Trekking ne radi kako treba na ovom uredjaju. Probaj drugi telefon ili Chrome na racunaru.'), { plain: true });
}

export const loadBat = (dev, onBytes = () => {}) => open('bat', dev, onBytes);

/** Pracenje tela preko MediaPipe. */
export async function loadPose() {
  const base = MP_BASE;
  const { FilesetResolver, PoseLandmarker } = await import(`${base}/vision_bundle.mjs`);
  const files = await FilesetResolver.forVisionTasks(`${base}/wasm`);
  const make = delegate => PoseLandmarker.createFromOptions(files, { baseOptions: { modelAssetPath: POSE_MODEL, delegate }, runningMode: 'IMAGE', numPoses: 5, minPoseDetectionConfidence: 0.3, minPosePresenceConfidence: 0.3 });
  try { return await make('GPU'); } catch { return make('CPU'); }
}
