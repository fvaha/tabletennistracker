// Provera geometrije i analize na sintetickoj partiji: kamera iz uglova, let, skokovi, doskoci.
import { LENGTH, WIDTH, BALL_R, solveCamera, project, flight, cameraCentre, TABLE } from '../web/js/geom.js';
import { analyse, endNames } from '../web/js/analysis.js';

function makeCam(pos, target) {
  const sub = (a, b) => a.map((v, i) => v - b[i]);
  const norm = a => { const n = Math.hypot(...a); return a.map(v => v / n); };
  const cross = (a, b) => [a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]];
  const dot = (a, b) => a[0]*b[0]+a[1]*b[1]+a[2]*b[2];
  const z = norm(sub(target, pos)), x = norm(cross(z, [0, 0, 1])), y = cross(z, x);
  const R = [x, y, z];
  return { f: 1250, cx: 960, cy: 540, R, t: R.map(r => -dot(r, pos)), width: 1920, height: 1080 };
}

const cam = makeCam([1.37, -3.6, 2.0], [1.37, 0.76, 0.1]);

// 1) kamera iz uglova stola
const taps = TABLE.map(p => project(cam, p));
const solved = solveCamera(taps, 1920, 1080);
console.log('camera centre true  :', cameraCentre(cam).map(v => v.toFixed(2)).join(', '));
console.log('camera centre solved:', cameraCentre(solved).map(v => v.toFixed(2)).join(', '));
console.log('f true/solved       :', cam.f, Math.round(solved.f), 'cost', solved.cost.toFixed(2));

// 2) simuliran let sa skokovima
const g = 9.81;
const times = [];
function simulate(p0, v0, dur, startT) {
  let p = [...p0], v = [...v0], t = startT;
  const dt = 1 / 240;
  while (t < startT + dur) {
    const { p: p1, v: v1 } = flight(p, v, [dt], 0);
    // skok: loptica pada kroz povrsinu stola
    if (p1[2] <= BALL_R && v1[2] < 0) {
      times.push({ bounce: { t: t + dt, p: [p1[0], p1[1], BALL_R], vIn: v1 } });
      v = [v1[0] * 0.9, v1[1] * 0.9, -v1[2] * 0.88];
      p = [p1[0], p1[1], BALL_R];
      continue;
    }
    p = p1; v = v1; t += dt;
    if (Math.round(t * 30) !== Math.round((t - dt) * 30)) {
      // uzorkuj na 30 fps
    }
  }
}
// Jednostavnije: korak po 1/30 s, fizika sa malim koracima
function sampleArc(p0, v0, n, startT) {
  let p = [...p0], v = [...v0], t = startT;
  const step = 1 / 30, sub = 8, h = step / sub;
  for (let i = 0; i < n; i++) {
    const out = [];
    for (let k = 0; k < sub; k++) {
      const r = flight(p, v, [h], 0); p = r.path[0]; v = r.v;
      if (p[2] <= BALL_R && v[2] < 0) {
        // odskok (posle prvog skoka vracamo lopticu ka drugoj strani, kao da je protivnik udario)
        times.push({ bounce: { t: t + (k + 1) * h, p: [...p], vIn: [...v] } });
        if (times.length === 1) v = [-4.4, 0.1, 1.1];
        else v = [v[0] * 0.9, v[1] * 0.9, -v[2] * 0.88];
        p = [p[0], p[1], BALL_R];
      }
    }
    t += step;
    out.push([p[0], p[1], p[2]]);
    samples.push({ t, p: out[0] });
  }
  return { p, v, t };
}

const samples = [];
// servis sa leve strane ka desnoj (x raste)
const a = sampleArc([0.25, 0.6, 0.28], [6.0, 0.25, 1.6], 26, 0.0); // prvi let
const b = sampleArc(a.p, a.v, 22, a.t); // posle skoka
const c = sampleArc(b.p, b.v, 12, b.t);
console.log('bounces simulated:', times.map(x => x.bounce.p.map(v => v.toFixed(2)).join(',')).join(' | '));
const track = samples.map(s => ({ t: s.t, x: 0, y: 0, s: 0.9 }));
// projekcija
samples.forEach((s, i) => { const [x, y] = project(cam, s.p); track[i].x = x; track[i].y = y; });

const res = analyse(track, cam, 1, 30);
console.log('projected points:', track.length, 'clean:', res.track.length);
console.log('events:', res.events.map(e => `${e.kind}@${e.t.toFixed(2)} ${e.p ? e.p.map(v => v.toFixed(2)).join(',') : ''}`).join(' | '));
console.log('rallies:', res.rallies.length, 'landings:', res.landings.map(l => `${l.x.toFixed(2)},${l.y.toFixed(2)} ${l.kmh ? Math.round(l.kmh) + ' km/h' : ''}`).join(' | '));
console.log('stats:', JSON.stringify(res.stats));
console.log('names:', endNames(cam).join(' / '));
