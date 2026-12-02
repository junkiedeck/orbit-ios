// ORBIT DESK web UI. Plain ES modules + vendored Three.js, no build step, no CDN. Everything it shows comes from
// Rose's portal on this PC (same origin). ?demo=1 fills the views with labeled sample data for screenshots only.
import * as THREE from 'three';
import { OrbitControls } from './vendor/OrbitControls.js';

// ============================================================ boot state
const DEMO = new URLSearchParams(location.search).get('demo') === '1';
const frag = new URLSearchParams(location.hash.replace(/^#/, ''));
let KEY = null;
try {
  if (frag.get('k')) sessionStorage.setItem('orbit.key', frag.get('k'));
  KEY = sessionStorage.getItem('orbit.key');
} catch { KEY = frag.get('k'); }
const START_VIEW = frag.get('v');
if (location.hash) history.replaceState(null, '', location.pathname + location.search);   // the key leaves the URL
const BOOT_T = Date.now() / 1000;
const motionQ = matchMedia('(prefers-reduced-motion: reduce)');
let REDUCED = motionQ.matches;
motionQ.addEventListener('change', (e) => { REDUCED = e.matches; });

// ============================================================ helpers
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const DASH = '–';
const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const isNum = (v) => typeof v === 'number' && Number.isFinite(v);
const fmtNum = (v) => (isNum(v) ? v.toLocaleString('en-US', { maximumFractionDigits: 1 }) : DASH);
const fmtMoney = (v) => (isNum(v) ? (v < 0 ? '−$' : '$') + Math.abs(Math.round(v)).toLocaleString('en-US') : DASH);
const str = (v) => (v === null || v === undefined || v === '' ? DASH : String(v));
const cap = (s) => String(s || '').charAt(0).toUpperCase() + String(s || '').slice(1);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const clamp01 = (v) => Math.min(1, Math.max(0, v));
const store = {
  get(k, d) { try { const v = localStorage.getItem(k); return v === null ? d : JSON.parse(v); } catch { return d; } },
  set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch { /* private window */ } },
};
const sstore = {
  get(k, d) { try { const v = sessionStorage.getItem(k); return v === null ? d : JSON.parse(v); } catch { return d; } },
  set(k, v) { try { sessionStorage.setItem(k, JSON.stringify(v)); } catch { /* full or blocked */ } },
};
function timeOf(t) {
  if (isNum(t)) return new Date(t > 1e12 ? t : t * 1000);
  if (typeof t === 'string' && t) { const d = new Date(t.length <= 10 ? t + 'T00:00:00' : t); return isNaN(d) ? null : d; }
  return null;
}
const hhmm = (d) => (d ? d.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }) : DASH);
const shortDate = (d) => (d ? d.toLocaleDateString('en-US', { month: 'short', day: 'numeric' }) : DASH);
function ago(d) {
  if (!d) return DASH;
  const s = (Date.now() - d.getTime()) / 1000;
  if (s < 45) return 'just now';
  if (s < 3600) return Math.round(s / 60) + ' min ago';
  if (s < 86400) return Math.round(s / 3600) + ' h ago';
  return Math.round(s / 86400) + ' d ago';
}
function isoDay(d) { const z = new Date(d.getTime() - d.getTimezoneOffset() * 60000); return z.toISOString().slice(0, 10); }
function setHTML(el, html) { if (!el || el.__h === html) return false; el.__h = html; el.innerHTML = html; return true; }
function hash(s) { let h = 2166136261; for (const c of String(s)) { h ^= c.charCodeAt(0); h = Math.imul(h, 16777619); } return h >>> 0; }
function rng(seed) { let a = seed >>> 0; return () => { a |= 0; a = (a + 0x6d2b79f5) | 0; let t = Math.imul(a ^ (a >>> 15), 1 | a); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; }

// ============================================================ sound: tiny WebAudio cues, mutable
const sound = {
  ctx: null, out: null, muted: store.get('orbit.mute', false),
  ready() {
    if (this.muted) return null;
    try {
      if (!this.ctx) {
        const AC = window.AudioContext || window.webkitAudioContext;
        if (!AC) return null;
        this.ctx = new AC();
        const lp = this.ctx.createBiquadFilter();
        lp.type = 'lowpass'; lp.frequency.value = 5200;
        const g = this.ctx.createGain(); g.gain.value = 0.9;
        lp.connect(g); g.connect(this.ctx.destination);
        this.out = lp;
      }
      if (this.ctx.state === 'suspended') this.ctx.resume();
      return this.ctx;
    } catch { return null; }
  },
  tone(f, at, dur, { type = 'sine', gain = 0.05, attack = 0.006 } = {}) {
    const c = this.ctx, o = c.createOscillator(), g = c.createGain();
    o.type = type; o.frequency.setValueAtTime(f, at);
    g.gain.setValueAtTime(0.0001, at);
    g.gain.exponentialRampToValueAtTime(gain, at + attack);
    g.gain.exponentialRampToValueAtTime(0.0001, at + dur);
    o.connect(g); g.connect(this.out); o.start(at); o.stop(at + dur + 0.05);
  },
  open() { const c = this.ready(); if (!c) return; const t = c.currentTime + 0.01; this.tone(1567.98, t, 0.12, { gain: 0.026 }); this.tone(2349.32, t + 0.045, 0.16, { gain: 0.016 }); },
  done() {   // G5 then C6
    const c = this.ready(); if (!c) return; const t = c.currentTime + 0.01;
    this.tone(783.99, t, 0.34, { type: 'triangle', gain: 0.05 });
    this.tone(1046.5, t + 0.12, 0.55, { type: 'triangle', gain: 0.05 });
    this.tone(2093.0, t + 0.12, 0.4, { gain: 0.006 });
  },
  error() {  // a low minor second
    const c = this.ready(); if (!c) return; const t = c.currentTime + 0.01;
    this.tone(146.83, t, 0.6, { type: 'triangle', gain: 0.07, attack: 0.012 });
    this.tone(155.56, t, 0.6, { type: 'triangle', gain: 0.07, attack: 0.012 });
    this.tone(73.42, t, 0.7, { gain: 0.05, attack: 0.02 });
  },
};
function renderMute() {
  const b = $('#mute');
  b.setAttribute('aria-pressed', sound.muted ? 'true' : 'false');
  b.title = sound.muted ? 'Sound off (click to unmute)' : 'Sound on (click to mute)';
}

// ============================================================ connection state, status dot, banner
const STATUS_TEXT = { connecting: 'Connecting', online: 'Online', degraded: 'Partial', offline: 'Offline', rejected: 'Key rejected', nokey: 'No key', demo: 'Demo' };
const net = {
  s: '', hard: null, routes: new Map(),
  route(path, state) { this.routes.set(path, state); this.hard = null; this.update(); },
  fail(kind) { this.hard = kind; this.update(); },
  update() {
    let s;
    if (DEMO) s = 'demo';
    else if (this.hard) s = this.hard;
    else if (!this.routes.size) s = 'connecting';
    else s = [...this.routes.values()].every((v) => v === 'ok') ? 'online' : 'degraded';
    if (s !== this.s) { this.s = s; renderStatus(); }
    else if (s === 'degraded') renderStatus();
  },
};
function renderStatus() {
  const el = $('#status');
  el.dataset.s = net.s;
  $('#sval').textContent = STATUS_TEXT[net.s] || net.s;
  const bad = [...net.routes].filter(([, v]) => v !== 'ok').map(([p, v]) => `${p} (${v === 'missing' ? 'not wired' : 'error'})`);
  el.title = {
    connecting: "Reaching Rose's portal on 127.0.0.1:8098",
    online: "Rose's portal is answering",
    degraded: 'Some routes are not answering: ' + bad.join(', '),
    offline: "Rose's portal on 127.0.0.1:8098 isn't answering",
    rejected: "The portal rejected this desk's device key",
    nokey: 'No device key',
    demo: 'Demo mode: sample data, no portal calls',
  }[net.s] || '';
  core.offline = net.s === 'offline' || net.s === 'rejected';
  if (net.s === 'offline') banner("Rose's portal on this PC (127.0.0.1:8098) isn't answering. ORBIT keeps trying in the background.", 'red', true);
  else if (net.s === 'rejected') banner("The portal rejected this desk's device key. Close ORBIT Desk (Ctrl+W) and open it again; it makes a fresh key.", 'red', false);
  else if (net.s === 'nokey') banner('No device key. Open ORBIT Desk from its shortcut or ORBIT Desk.cmd; it signs in for you.', 'amber', false);
  else $('#banner').hidden = true;
}
function banner(textv, tone, retry) {
  const b = $('#banner');
  b.className = 'banner' + (tone === 'amber' ? ' amber' : '');
  $('#banner-text').textContent = textv;
  $('#banner-retry').hidden = !retry;
  b.hidden = false;
}

// ============================================================ API: every call has a timeout and an honest error
class ApiError extends Error {
  constructor(kind, message, status = 0) { super(message); this.kind = kind; this.status = status; }
}
async function api(path, { method = 'GET', body, timeout = 12000, as = 'json' } = {}) {
  if (DEMO) return demo.route(method, path, body, as);
  const route = path.split('?')[0];
  if (!KEY) { net.fail('nokey'); throw new ApiError('nokey', 'No device key: open ORBIT Desk from its shortcut.'); }
  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(), timeout);
  const late = () => new ApiError('timeout', `No answer from ${route} after ${Math.round(timeout / 1000)} s.`);
  try {
    let res;
    try {
      res = await fetch(path, {
        method, cache: 'no-store', signal: ctl.signal,
        headers: { 'X-Device': KEY, 'X-From': 'desktop', ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}) },
        body: body !== undefined ? JSON.stringify(body) : undefined,
      });
    } catch {
      if (ctl.signal.aborted) { net.route(route, 'error'); throw late(); }
      net.fail('offline');
      throw new ApiError('offline', "Rose's portal isn't answering.");
    }
    if (res.status === 403) { net.fail('rejected'); throw new ApiError('forbidden', "The portal rejected this desk's key.", 403); }
    let data = null;
    try { data = as === 'blob' && res.ok ? await res.blob() : await res.json(); } catch { if (ctl.signal.aborted) { net.route(route, 'error'); throw late(); } }
    if (!res.ok) {
      const said = data && typeof data.error === 'string' && data.error && data.error !== 'not found' ? data.error : '';
      net.route(route, res.status === 404 ? 'missing' : 'error');
      if (res.status === 404) throw new ApiError('missing', said || `Not wired yet: ${method} ${route} answered 404.`, 404);
      throw new ApiError('http', said || `The portal answered ${res.status} on ${route}.`, res.status);
    }
    if (data === null) { net.route(route, 'error'); throw new ApiError('bad', `${route} sent something that isn't JSON.`); }
    net.route(route, 'ok');
    if (as === 'json' && data.ok === false) throw new ApiError('http', data.error || `${route} said no.`, 200);
    return data;
  } finally { clearTimeout(timer); }
}
function errText(e, what) {
  if (!e) return '';
  if (e.kind === 'offline') return `Can't reach Rose's portal, so ${what} can't load.`;
  if (e.kind === 'nokey') return e.message;
  if (e.kind === 'forbidden') return "The portal rejected this desk's key.";
  return e.message;
}

// ============================================================ small UI pieces: toast, confirm, copy, view messages
function toast(msg, kind = '', ms = 3800) {
  const el = document.createElement('div');
  el.className = 'toast ' + kind;
  el.textContent = msg;
  $('#toasts').append(el);
  setTimeout(() => { el.classList.add('out'); setTimeout(() => el.remove(), 350); }, ms);
}
let confirmDone = null;
function confirmBox(title, textv, { yes = 'Confirm', kicker = 'Please confirm', danger = true } = {}) {
  $('#confirm-title').textContent = title;
  $('#confirm-text').textContent = textv || '';
  $('#confirm-kicker').textContent = kicker;
  const y = $('#confirm-yes');
  y.textContent = yes;
  y.className = 'btn ' + (danger ? 'danger' : 'primary');
  $('#confirm').hidden = false;
  y.focus();
  return new Promise((res) => { confirmDone = res; });
}
function closeConfirm(v) {
  $('#confirm').hidden = true;
  if (confirmDone) { const r = confirmDone; confirmDone = null; r(v); }
}
async function copyText(v) {
  try { await navigator.clipboard.writeText(v); toast('Copied', 'ok', 1600); return; } catch { /* fall back */ }
  const ta = document.createElement('textarea');
  ta.value = v; ta.style.cssText = 'position:fixed;opacity:0;left:-9999px';
  document.body.append(ta); ta.select();
  let ok = false;
  try { ok = document.execCommand('copy'); } catch { ok = false; }
  ta.remove();
  toast(ok ? 'Copied' : `Couldn't reach the clipboard. Here it is: ${v}`, ok ? 'ok' : 'err', ok ? 1600 : 7000);
}
function setMsg(sel, textv, kind = '', retry = null) {
  const el = $(sel);
  if (!textv) { el.hidden = true; el.__h = ''; return; }
  el.hidden = false;
  el.className = 'vmsg' + (kind ? ' ' + kind : '');
  setHTML(el, `<span>${esc(textv)}</span>${retry ? '<button class="btn small" type="button" data-retry>Retry</button>' : ''}`);
  const b = el.querySelector('[data-retry]');
  if (b) b.onclick = retry;
}

// ============================================================ truth protocol
const TRUTH = {
  verified: ['Verified', 'Seen directly or backed by a reliable source.'],
  corroborated: ['Corroborated', 'Several independent sources agree.'],
  estimate: ['Estimate', 'Calculated from incomplete information.'],
  inference: ['Inference', 'A reasonable reading, not an established fact.'],
  unknown: ['Unknown', 'Not enough information to say.'],
};
function badge(t) {
  const k = TRUTH[t] ? t : 'unknown';
  return `<span class="badge ${k}" title="${esc(TRUTH[k][0] + ': ' + TRUTH[k][1])}">${TRUTH[k][0]}</span>`;
}
function claimsHTML(cl, max = 99) {
  if (!Array.isArray(cl) || !cl.length) return '';
  return `<ul class="claims">${cl.slice(0, max).map((c) => `<li class="claim">${badge(c && c.truth)}<span>${esc(c && c.text)}</span>${c && c.source ? `<span class="src">${esc(c.source)}</span>` : ''}</li>`).join('')}</ul>`;
}
function trailHTML(a) {
  if (!Array.isArray(a) || !a.length) return '';
  return `<div class="trail">${a.map((s) => `<div>${esc(s)}</div>`).join('')}</div>`;
}

// ============================================================ the window (frameless): drag, resize, buttons
const desk = { obj: null, lastDown: 0, lx: 0, ly: 0 };
function bindDesk() {
  const d = window.orbitDesk;
  if (!d || desk.obj) return;
  desk.obj = d;
  $('#winctl').hidden = false;
  $('#edges').hidden = false;
  const setState = (s) => {
    document.body.dataset.win = s || 'normal';
    $('[data-win="max"]').title = s === 'max' ? 'Restore' : 'Maximize';
  };
  try { d.state(setState); d.stateChanged.connect(setState); } catch { /* older bridge */ }
}
window.addEventListener('orbitdesk', bindDesk);

// ============================================================ router
const VIEWS = ['core', 'missions', 'map', 'vision', 'earth', 'briefing', 'decisions', 'memory'];
const TITLES = { core: 'Core', missions: 'Missions', map: 'Knowledge map', vision: 'Vision', earth: 'Earth', briefing: 'Briefing', decisions: 'Decisions', memory: 'Memory' };
const hooks = {};
let current = null;
function go(name) {
  if (!VIEWS.includes(name) || name === current) return;
  const prev = current;
  current = name;
  for (const v of VIEWS) $('#v-' + v).classList.toggle('on', v === name);
  for (const b of $$('#rail button[data-view]')) {
    if (b.dataset.view === name) b.setAttribute('aria-current', 'page'); else b.removeAttribute('aria-current');
  }
  $('#crumb').textContent = TITLES[name] + (DEMO ? ' · sample data' : '');
  if (prev && hooks[prev]) hooks[prev].hide();
  if (hooks[name]) hooks[name].show();
  store.set('orbit.view', name);
}
function railBadge(view, on) {
  const b = $(`#rail button[data-view="${view}"]`);
  let dot = b.querySelector('.dot-badge');
  if (on && !dot) { dot = document.createElement('i'); dot.className = 'dot-badge'; b.append(dot); }
  if (!on && dot) dot.remove();
}

// ============================================================ WebGL plumbing
function makeRenderer(canvas, msgEl) {
  try {
    const r = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: true, powerPreference: 'high-performance' });
    r.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
    r.setClearColor(0x000000, 0);
    canvas.addEventListener('webglcontextlost', (e) => { e.preventDefault(); msgEl.hidden = false; msgEl.textContent = 'The 3D view lost its graphics context. It returns when the GPU does.'; });
    canvas.addEventListener('webglcontextrestored', () => { msgEl.hidden = true; });
    return r;
  } catch (e) {
    msgEl.hidden = false;
    msgEl.textContent = `3D needs WebGL, which isn't available here (${e.message || e}).`;
    return null;
  }
}
class Loop {   // one requestAnimationFrame loop per 3D view: it only runs while that view is on screen
  constructor(frame) { this.frame = frame; this.on = false; this.raf = 0; this.last = 0; }
  start() {
    if (this.on) return;
    this.on = true; this.last = performance.now();
    const step = (t) => {
      if (!this.on) return;
      this.raf = requestAnimationFrame(step);
      const dt = Math.min(0.05, Math.max(0, (t - this.last) / 1000));
      this.last = t;
      this.frame(dt, t / 1000);
    };
    this.raf = requestAnimationFrame(step);
  }
  stop() { this.on = false; cancelAnimationFrame(this.raf); }
}
function fit(r, cam) {
  const c = r.domElement, w = c.clientWidth, h = c.clientHeight;
  if (!w || !h) return false;
  const pr = r.getPixelRatio();
  if (c.width !== Math.round(w * pr) || c.height !== Math.round(h * pr)) {
    r.setSize(w, h, false);
    cam.aspect = w / h;
    cam.updateProjectionMatrix();
  }
  return true;
}
function glowTexture() {
  const c = document.createElement('canvas'); c.width = c.height = 64;
  const g = c.getContext('2d'), grd = g.createRadialGradient(32, 32, 0, 32, 32, 32);
  grd.addColorStop(0, 'rgba(255,255,255,1)'); grd.addColorStop(0.25, 'rgba(255,255,255,.55)'); grd.addColorStop(1, 'rgba(255,255,255,0)');
  g.fillStyle = grd; g.fillRect(0, 0, 64, 64);
  return new THREE.CanvasTexture(c);
}

const NOISE = /* glsl */`
vec3 mod289(vec3 x){return x-floor(x*(1.0/289.0))*289.0;}
vec4 mod289(vec4 x){return x-floor(x*(1.0/289.0))*289.0;}
vec4 permute(vec4 x){return mod289(((x*34.0)+10.0)*x);}
vec4 taylorInvSqrt(vec4 r){return 1.79284291400159-0.85373472095314*r;}
float snoise(vec3 v){
  const vec2 C=vec2(1.0/6.0,1.0/3.0); const vec4 D=vec4(0.0,0.5,1.0,2.0);
  vec3 i=floor(v+dot(v,C.yyy)); vec3 x0=v-i+dot(i,C.xxx);
  vec3 g=step(x0.yzx,x0.xyz); vec3 l=1.0-g; vec3 i1=min(g.xyz,l.zxy); vec3 i2=max(g.xyz,l.zxy);
  vec3 x1=x0-i1+C.xxx; vec3 x2=x0-i2+C.yyy; vec3 x3=x0-D.yyy;
  i=mod289(i);
  vec4 p=permute(permute(permute(i.z+vec4(0.0,i1.z,i2.z,1.0))+i.y+vec4(0.0,i1.y,i2.y,1.0))+i.x+vec4(0.0,i1.x,i2.x,1.0));
  float n_=0.142857142857; vec3 ns=n_*D.wyz-D.xzx;
  vec4 j=p-49.0*floor(p*ns.z*ns.z); vec4 x_=floor(j*ns.z); vec4 y_=floor(j-7.0*x_);
  vec4 x=x_*ns.x+ns.yyyy; vec4 y=y_*ns.x+ns.yyyy; vec4 h=1.0-abs(x)-abs(y);
  vec4 b0=vec4(x.xy,y.xy); vec4 b1=vec4(x.zw,y.zw);
  vec4 s0=floor(b0)*2.0+1.0; vec4 s1=floor(b1)*2.0+1.0; vec4 sh=-step(h,vec4(0.0));
  vec4 a0=b0.xzyw+s0.xzyw*sh.xxyy; vec4 a1=b1.xzyw+s1.xzyw*sh.zzww;
  vec3 p0=vec3(a0.xy,h.x); vec3 p1=vec3(a0.zw,h.y); vec3 p2=vec3(a1.xy,h.z); vec3 p3=vec3(a1.zw,h.w);
  vec4 norm=taylorInvSqrt(vec4(dot(p0,p0),dot(p1,p1),dot(p2,p2),dot(p3,p3)));
  p0*=norm.x; p1*=norm.y; p2*=norm.z; p3*=norm.w;
  vec4 m=max(0.5-vec4(dot(x0,x0),dot(x1,x1),dot(x2,x2),dot(x3,x3)),0.0); m=m*m;
  return 105.0*dot(m*m,vec4(dot(p0,x0),dot(p1,x1),dot(p2,x2),dot(p3,x3)));
}`;

// ============================================================ CORE: the intelligence core
// States follow what the app is really doing: idle breathing, thinking (a /think request in flight) = fast rings,
// answer = pulse, error = red tint, a running mission = orbiting particles.
const core = {
  thinking: false, thinkSince: 0, pulseAt: -99, answerUntil: 0, errAt: -99, errUntil: 0, offline: false, mission: false,
  setThinking(v) { if (v && !this.thinking) this.thinkSince = performance.now(); this.thinking = v; },
  answer() { this.pulseAt = performance.now() / 1000; this.answerUntil = performance.now() + 2600; },
  error() { this.errAt = performance.now() / 1000; this.errUntil = performance.now() + 3200; },
};
function renderCoreState() {
  const el = $('#core-state');
  const now = performance.now();
  let s = 'idle', t = 'Idle';
  if (core.thinking) { s = 'thinking'; t = `Thinking · ${Math.floor((now - core.thinkSince) / 1000)} s`; }
  else if (now < core.answerUntil) { s = 'answer'; t = 'Answer ready'; }
  else if (now < core.errUntil) { s = 'error'; t = 'Error'; }
  else if (core.offline) { s = 'offline'; t = 'Portal offline'; }
  else if (core.mission) { s = 'mission'; t = 'Mission running'; }
  if (el.dataset.s !== s) el.dataset.s = s;
  if (el.textContent !== t) el.textContent = t;
}

const CORE_VS = /* glsl */`
uniform float uTime; uniform float uAmp; uniform float uFreq; uniform float uPulse;
varying vec3 vViewPos; varying float vDisp;
void main(){
  vec3 n = normalize(position);
  float t = uTime;
  float d = snoise(n * uFreq + vec3(t * .30, t * .22, -t * .26)) * .68 + snoise(n * uFreq * 2.3 - vec3(t * .45)) * .32;
  d *= uAmp;
  vDisp = d;
  vec3 p = n * (1.0 + d + uPulse * .065);
  vec4 mv = modelViewMatrix * vec4(p, 1.0);
  vViewPos = mv.xyz;
  gl_Position = projectionMatrix * mv;
}`;
const CORE_FS = /* glsl */`
uniform vec3 uRim; uniform float uErr; uniform float uPulse; uniform float uTime; uniform float uGlow;
varying vec3 vViewPos; varying float vDisp;
void main(){
  vec3 fn = normalize(cross(dFdx(vViewPos), dFdy(vViewPos)));
  vec3 V = normalize(-vViewPos);
  if (dot(fn, V) < 0.0) fn = -fn;
  float ndv = clamp(dot(fn, V), 0.0, 1.0);
  float fres = pow(1.0 - ndv, 2.6);
  vec3 rim = mix(uRim, vec3(1.0, .26, .34), uErr);
  vec3 deep = mix(vec3(.008, .016, .028), vec3(.03, .01, .014), uErr);
  float lift = smoothstep(-.05, .11, vDisp);
  vec3 col = deep + rim * (.035 + .085 * lift);
  float bands = abs(fract(vDisp * 24.0 + uTime * .04) - .5);
  col += rim * smoothstep(.07, .0, bands) * .085 * (.35 + lift);
  float key = clamp(dot(fn, normalize(vec3(-.5, .62, .6))), 0.0, 1.0);
  col += vec3(.6, .8, .95) * pow(key, 7.0) * .1;
  col += rim * fres * (1.15 + uPulse * 1.7) * uGlow;
  gl_FragColor = vec4(col, 1.0);
}`;
const UV_VS = /* glsl */`varying vec2 vUv; void main(){ vUv = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }`;
const HALO_FS = /* glsl */`
uniform vec3 uColor; uniform float uI; varying vec2 vUv;
void main(){ float d = length(vUv - .5) * 2.0; float g = exp(-d * d * 6.0) * .42 + exp(-d * 7.0) * .2; gl_FragColor = vec4(uColor * g * uI, 1.0); }`;
const RING_VS = /* glsl */`varying vec3 vPos; void main(){ vPos = position; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }`;
const RING_FS = /* glsl */`
uniform vec3 uColor; uniform float uSpin; uniform float uKind; uniform float uAlpha; uniform float uBoost; uniform float uErr;
varying vec3 vPos;
void main(){
  float a = atan(vPos.y, vPos.x) / 6.28318530718 + .5;
  float v = 0.0;
  if (uKind < .5) {
    float d = fract(uSpin - a);
    v = .12 + exp(-d * 9.0) * .85 + smoothstep(.006, .0, d) * 1.4;
  } else if (uKind < 1.5) {
    v = step(.5, fract(a * 160.0)) * .2;
    float d = fract(uSpin * .6 - a);
    v += exp(-d * 16.0) * .45;
  } else {
    v = step(.8, fract(a * 180.0)) * .15;
    float q = fract(a * 8.0);
    v += (step(.994, q) + step(q, .006)) * .5;
  }
  vec3 c = mix(uColor, vec3(1.0, .3, .36), uErr);
  float al = v * uAlpha * (1.0 + uBoost);
  gl_FragColor = vec4(c * al, al);
}`;
const PART_VS = /* glsl */`
attribute vec4 aOrbit; uniform float uTime; uniform float uShow; uniform float uPR;
varying float vA;
void main(){
  float ang = aOrbit.z + uTime * aOrbit.w;
  vec3 p = vec3(cos(ang), 0.0, sin(ang)) * aOrbit.x;
  float ci = cos(aOrbit.y), si = sin(aOrbit.y);
  p = vec3(p.x, p.y * ci - p.z * si, p.y * si + p.z * ci);
  float cy = cos(aOrbit.y * 2.7), sy = sin(aOrbit.y * 2.7);
  p = vec3(p.x * cy + p.z * sy, p.y, -p.x * sy + p.z * cy);
  vec4 mv = modelViewMatrix * vec4(p, 1.0);
  gl_PointSize = (1.5 + fract(aOrbit.z * 7.31) * 2.4) * uPR * (7.5 / -mv.z);
  vA = uShow * (.35 + .65 * fract(aOrbit.z * 3.17));
  gl_Position = projectionMatrix * mv;
}`;
const PART_FS = /* glsl */`
varying float vA;
void main(){ float d = length(gl_PointCoord - .5); float a = smoothstep(.5, .0, d) * vA; gl_FragColor = vec4(vec3(.55, .9, 1.0) * a, a); }`;

const coreGL = {
  built: false, ok: false, loop: null, px: 0, py: 0,
  s: { think: 0, mission: 0, err: 0, time: 0 },
  build() {
    this.built = true;
    const canvas = $('#core-gl');
    const r = makeRenderer(canvas, $('#core-glmsg'));
    if (!r) return;
    this.r = r; this.ok = true;
    const scene = new THREE.Scene();
    const cam = new THREE.PerspectiveCamera(32, 1, 0.1, 100);
    cam.position.set(0, 0, 8);
    const root = new THREE.Group();
    root.position.y = 0.3;
    scene.add(root);
    this.u = { uTime: { value: 0 }, uAmp: { value: 0.06 }, uFreq: { value: 1.55 }, uPulse: { value: 0 }, uErr: { value: 0 }, uGlow: { value: 1 }, uRim: { value: new THREE.Color(0x8f6bff) } };
    this.orb = new THREE.Mesh(new THREE.IcosahedronGeometry(1, 20), new THREE.ShaderMaterial({ uniforms: this.u, vertexShader: NOISE + CORE_VS, fragmentShader: CORE_FS }));
    root.add(this.orb);
    this.cage = new THREE.LineSegments(new THREE.WireframeGeometry(new THREE.IcosahedronGeometry(1.2, 1)),
      new THREE.LineBasicMaterial({ color: 0x8f6bff, transparent: true, opacity: 0.05, blending: THREE.AdditiveBlending, depthWrite: false }));
    root.add(this.cage);
    this.hu = { uColor: { value: new THREE.Color(0x8f6bff) }, uI: { value: 1 } };
    const halo = new THREE.Mesh(new THREE.PlaneGeometry(8, 8), new THREE.ShaderMaterial({ uniforms: this.hu, vertexShader: UV_VS, fragmentShader: HALO_FS, transparent: true, blending: THREE.AdditiveBlending, depthWrite: false }));
    halo.position.z = -1.5;
    root.add(halo);
    const mkRing = (radius, width, kind, rot, speed) => {
      const u = { uColor: { value: new THREE.Color(0x8f6bff) }, uSpin: { value: Math.random() }, uKind: { value: kind }, uAlpha: { value: 1 }, uBoost: { value: 0 }, uErr: { value: 0 } };
      const mesh = new THREE.Mesh(new THREE.RingGeometry(radius - width / 2, radius + width / 2, 360, 1),
        new THREE.ShaderMaterial({ uniforms: u, vertexShader: RING_VS, fragmentShader: RING_FS, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending, side: THREE.DoubleSide }));
      const pivot = new THREE.Group();
      pivot.rotation.set(rot[0], rot[1], rot[2]);
      pivot.add(mesh);
      root.add(pivot);
      return { mesh, u, speed };
    };
    this.rings = [
      mkRing(1.42, 0.007, 0, [1.3, 0.1, 0.16], 0.05),
      mkRing(1.7, 0.005, 1, [1.82, 0.55, 0], -0.035),
      mkRing(2.0, 0.018, 2, [1.16, -0.2, -0.32], 0.02),
    ];
    this.shock = new THREE.Mesh(new THREE.RingGeometry(1, 1.012, 160), new THREE.MeshBasicMaterial({ color: 0xc4adff, transparent: true, opacity: 0, blending: THREE.AdditiveBlending, depthWrite: false }));
    root.add(this.shock);
    const N = 360, R = rng(7), orbit = new Float32Array(N * 4);
    for (let i = 0; i < N; i++) {
      orbit[i * 4] = 1.32 + R() * 1.05;
      orbit[i * 4 + 1] = (R() - 0.5) * 2.6;
      orbit[i * 4 + 2] = R() * Math.PI * 2;
      orbit[i * 4 + 3] = (0.22 + R() * 0.5) * (R() < 0.5 ? -1 : 1);
    }
    const pg = new THREE.BufferGeometry();
    pg.setAttribute('position', new THREE.BufferAttribute(new Float32Array(N * 3), 3));
    pg.setAttribute('aOrbit', new THREE.BufferAttribute(orbit, 4));
    this.pu = { uTime: { value: 0 }, uShow: { value: 0 }, uPR: { value: r.getPixelRatio() } };
    this.parts = new THREE.Points(pg, new THREE.ShaderMaterial({ uniforms: this.pu, vertexShader: PART_VS, fragmentShader: PART_FS, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending }));
    this.parts.frustumCulled = false;
    root.add(this.parts);
    this.scene = scene; this.cam = cam; this.root = root;
    $('#v-core').addEventListener('pointermove', (e) => {
      const b = canvas.getBoundingClientRect();
      this.px = ((e.clientX - b.left) / b.width) * 2 - 1;
      this.py = ((e.clientY - b.top) / b.height) * 2 - 1;
    });
    this.loop = new Loop((dt, t) => this.frame(dt, t));
  },
  frame(dt, t) {
    if (!fit(this.r, this.cam)) return;
    const s = this.s, u = this.u, motion = REDUCED ? 0 : 1;
    const k = 1 - Math.exp(-dt * 3.2);
    s.think += ((core.thinking ? 1 : 0) - s.think) * k;
    s.mission += ((core.mission ? 1 : 0) - s.mission) * (1 - Math.exp(-dt * 1.4));
    const now = performance.now() / 1000;
    const pulse = Math.exp(-Math.max(0, now - core.pulseAt) * 2.4);
    const errT = Math.exp(-Math.max(0, now - core.errAt) * 0.75);
    s.err += (Math.max(core.offline ? 0.55 : 0, errT > 0.03 ? errT : 0) - s.err) * k;
    s.time += dt * (0.55 + s.think * 2.4) * motion;
    const breathe = motion ? Math.sin(t * 1.15) : 0;
    u.uTime.value = s.time;
    u.uAmp.value = 0.055 + s.think * 0.075 + breathe * 0.008;
    u.uPulse.value = pulse;
    u.uErr.value = s.err;
    u.uGlow.value = 1 + s.think * 0.4 + breathe * 0.06;
    this.orb.scale.setScalar((1 + breathe * 0.012) * (1 + pulse * 0.045));
    this.orb.rotation.y += dt * 0.06 * motion;
    this.cage.rotation.y -= dt * 0.03 * motion;
    this.cage.rotation.x += dt * 0.012 * motion;
    const spin = (1 + s.think * 7) * motion;
    for (const ring of this.rings) {
      ring.mesh.rotation.z += ring.speed * spin * dt;
      ring.u.uSpin.value += dt * 0.08 * spin;
      ring.u.uBoost.value = s.think * 0.9 + pulse * 1.2;
      ring.u.uErr.value = s.err;
    }
    this.hu.uI.value = 0.85 + s.think * 0.55 + pulse * 0.9 + breathe * 0.07;
    this.hu.uColor.value.setRGB(0.35 + s.err * 0.65, 0.85 - s.err * 0.6, 1 - s.err * 0.62);
    this.shock.visible = pulse > 0.02;
    if (this.shock.visible) {
      this.shock.scale.setScalar(1.05 + (1 - pulse) * 1.9);
      this.shock.material.opacity = pulse * 0.7;
    }
    this.pu.uTime.value += dt * motion;
    this.pu.uShow.value = s.mission;
    this.parts.visible = s.mission > 0.01;
    const c = this.cam;
    c.position.x += (this.px * 0.32 * motion - c.position.x) * (1 - Math.exp(-dt * 2));
    c.position.y += (-this.py * 0.22 * motion - c.position.y) * (1 - Math.exp(-dt * 2));
    c.lookAt(0, 0, 0);
    this.r.render(this.scene, c);
  },
};

// ============================================================ shared data
const data = { briefing: null, briefingErr: null, briefingAt: 0, briefingLoading: false, briefingFresh: false, missions: null, missionsErr: null };

async function loadBriefing(fresh = false) {
  if (data.briefingLoading) return;
  data.briefingLoading = true;
  data.briefingFresh = fresh;
  const t0 = Date.now();
  let tick = 0;
  if (fresh) {
    core.setThinking(true);
    const say = () => setMsg('#b-msg', `Rose is writing a fresh briefing… ${Math.round((Date.now() - t0) / 1000)} s`);
    say(); tick = setInterval(say, 1000);
  }
  renderBriefingView();
  try {
    data.briefing = await api('/api/orbit/briefing' + (fresh ? '?fresh=1' : ''), { timeout: fresh ? 180000 : 25000 });
    data.briefingErr = null;
    data.briefingAt = Date.now();
    if (fresh) { sound.done(); core.answer(); }
  } catch (e) {
    data.briefingErr = e;
    if (fresh) { sound.error(); core.error(); }
  } finally {
    clearInterval(tick);
    data.briefingLoading = false;
    if (fresh) core.setThinking(pal.busy > 0);
    renderCoreBriefing();
    renderBriefingView();
  }
}

function renderCoreDate() {
  const d = new Date();
  $('#core-day').textContent = d.toLocaleDateString('en-US', { weekday: 'long' }) + ' · ' + isoDay(d);
  $('#core-date').textContent = d.toLocaleDateString('en-US', { month: 'long', day: 'numeric' });
}
function renderCoreBriefing() {
  const b = data.briefing;
  const err = $('#core-brief-err');
  if (!b) {
    if (data.briefingErr) { err.hidden = false; err.textContent = errText(data.briefingErr, 'the briefing'); }
    return;
  }
  err.hidden = true;
  $('#core-objective').textContent = str(b.objective);
  const pr = Array.isArray(b.priorities) ? b.priorities : [];
  setHTML($('#core-prio'), [0, 1, 2].map((i) => `<li><span class="n mono">0${i + 1}</span><span class="t">${esc(str(pr[i]))}</span></li>`).join(''));
  const gen = timeOf(b.generated_at);
  $('#core-brief-src').textContent = gen ? (isoDay(gen) === isoDay(new Date()) ? '· ' + hhmm(gen) : '· from ' + shortDate(gen)) : '';
  const r = b.reality || {};
  const target = r.target, actual = r.actual;
  $('#gap-actual').textContent = fmtMoney(actual);
  $('#gap-target').textContent = fmtMoney(target);
  $('#gap-gap').textContent = fmtMoney(isNum(r.gap) ? r.gap : (isNum(target) && isNum(actual) ? target - actual : undefined));
  $('#gap-days').textContent = isNum(r.days_left) ? `${r.days_left} day${r.days_left === 1 ? '' : 's'} left` : DASH;
  const fill = $('#gap-fill');
  if (isNum(target) && target > 0 && isNum(actual)) {
    const p = clamp01(actual / target);
    fill.style.width = (p * 100).toFixed(1) + '%';
    fill.classList.toggle('zero', p === 0);
  }
}
function renderCoreMission() {
  const el = $('#core-mission');
  const d = data.missions;
  const title = $('#core-m-title'), phase = $('#core-m-phase');
  if (!d) {
    if (data.missionsErr) { el.dataset.s = 'none'; title.textContent = DASH; phase.textContent = errText(data.missionsErr, 'missions'); }
    return;
  }
  const active = Array.isArray(d.active) ? d.active : [];
  core.mission = active.some((m) => m.status === 'running' || m.status === 'planned');
  railBadge('missions', Array.isArray(d.approvals) && d.approvals.length > 0);
  const m = active[0];
  const fillEl = $('#core-pr-fill');
  if (!m) {
    el.dataset.s = 'none';
    $('#core-pr-num').textContent = DASH;
    fillEl.setAttribute('stroke-dasharray', '0 214');
    title.textContent = 'No mission running';
    phase.textContent = 'Ctrl+K, then “mission: …”';
    return;
  }
  const steps = Array.isArray(m.steps) ? m.steps : [];
  const done = steps.filter((s) => s.status === 'done').length;
  const ph = phaseOf(m);
  el.dataset.s = ph.fail ? 'fail' : ph.hold ? 'hold' : 'run';
  $('#core-pr-num').textContent = steps.length ? `${done}/${steps.length}` : DASH;
  fillEl.setAttribute('stroke-dasharray', `${(steps.length ? done / steps.length : 0) * 213.6} 214`);
  title.textContent = m.title || m.goal || DASH;
  phase.textContent = PHASES[ph.i] + (ph.hold ? ' · ' + ph.hold : '') + (ph.fail ? ' · ' + ph.fail : '') + (active.length > 1 ? ` · +${active.length - 1} more` : '');
}

hooks.core = {
  timer: 0,
  show() {
    if (!coreGL.built) coreGL.build();
    if (coreGL.loop) coreGL.loop.start();
    renderCoreDate();
    if (!data.briefingLoading && Date.now() - data.briefingAt > 5 * 60000) loadBriefing();
    missions.load();
    this.timer = setInterval(() => missions.load(), 6000);
  },
  hide() { if (coreGL.loop) coreGL.loop.stop(); clearInterval(this.timer); },
};

// ============================================================ continuity feed (phone ⇄ desk long-poll)
const KINDS = {
  scan: ['Scan', '#59D9FF', 'vision'], capture: ['Capture', '#BD9EFF', ''], think: ['Answer', '#59D9FF', ''],
  mission: ['Mission', '#FF8A7A', 'missions'], decision: ['Decision', '#FFC75C', 'decisions'], briefing: ['Briefing', '#D9B87A', 'briefing'],
  hands: ['Hands', '#8FB7FF', ''], coach: ['Coach', '#5CED99', ''], show: ['On the big screen', '#E9EEF3', 'vision'],
};
const fromLabel = (f) => (f === 'iphone' ? 'From iPhone' : f === 'desktop' ? 'This desk' : f ? 'From ' + f : 'From Rose');
const feed = {
  since: BOOT_T - 6 * 3600, seen: new Set(), on: false, backoff: 1000, wakeFn: null, shown: 0,
  start() { if (this.on) return; this.on = true; this.run(); },
  wake() { this.backoff = 1000; if (this.wakeFn) this.wakeFn(); },
  nap(ms) { return new Promise((r) => { const t = setTimeout(r, ms); this.wakeFn = () => { clearTimeout(t); r(); }; }); },
  status(textv) { $('#feed-st').textContent = textv; },
  async run() {
    while (this.on) {
      const t0 = Date.now();
      try {
        const d = await api('/api/orbit/feed?since=' + this.since.toFixed(3), { timeout: 40000 });
        this.backoff = 1000;
        this.status('Live');
        const items = (Array.isArray(d.items) ? d.items : []).filter((it) => it && !this.seen.has(it.id)).sort((a, b) => (a.t || 0) - (b.t || 0));
        items.forEach((it, i) => { this.seen.add(it.id); if (isNum(it.t)) this.since = Math.max(this.since, it.t); onFeed(it, i); });
        if (!items.length && Date.now() - t0 < 1500) await this.nap(1500);   // a server that answers at once with nothing
      } catch (e) {
        this.status(e.kind === 'missing' ? 'Not wired yet' : `Retry in ${Math.round(this.backoff / 1000)} s`);
        await this.nap(this.backoff);
        this.backoff = Math.min(this.backoff * 2, 30000);
      }
    }
  },
};
function onFeed(it, i = 0) {
  const [label, color, view] = KINDS[it.kind] || [cap(it.kind || 'update'), '#9AA4AE', ''];
  const el = document.createElement('div');
  el.className = 'fcard';
  el.style.setProperty('--k', color);
  el.style.animationDelay = `${Math.min(i, 6) * 90}ms`;
  if (view) el.dataset.go = view;
  el.innerHTML = `<div class="fmeta"><span>${esc(fromLabel(it.from))} · <b>${esc(label)}</b></span><span>${esc(hhmm(timeOf(it.t)))}</span></div><div class="ftitle">${esc(it.title || DASH)}</div>`;
  el.addEventListener('click', () => { if (it.kind === 'show') showBig(it); else if (view) go(view); });
  const list = $('#feed-list');
  list.prepend(el);
  while (list.children.length > 7) list.lastElementChild.remove();
  const fresh = (it.t || 0) > BOOT_T - 30;
  if (it.kind === 'scan') vision.addFromFeed(it);
  if (it.kind === 'show' && fresh) showBig(it);
  if (it.kind === 'mission' && fresh) missions.load();
  if (it.kind === 'briefing' && fresh) { data.briefingAt = 0; if (current === 'core' || current === 'briefing') loadBriefing(); }
  if (it.kind === 'decision' && fresh) { decisions.at = 0; if (current === 'decisions') decisions.load(); }
}

// ============================================================ COMMAND PALETTE
const MODES = ['auto', 'executive', 'engineer', 'learn', 'mission'];
const CTX = ['chat', 'project', 'memory', 'full'];
const SCREEN_TO_VIEW = { core: 'core', vision: 'vision', missions: 'missions', memory: 'memory', map: 'map', earth: 'earth', briefing: 'briefing', decisions: 'decisions' };
const pal = {
  open: false, busy: 0, timer: 0,
  mode: MODES.includes(store.get('orbit.mode', 'auto')) ? store.get('orbit.mode', 'auto') : 'auto',
  ctx: Math.min(3, Math.max(0, Number(store.get('orbit.ctx', 1)) || 0)),
  hist: sstore.get('orbit.hist', []).map((h) => (h.state === 'thinking' ? { ...h, state: 'error', err: 'Interrupted by a reload before Rose answered.' } : h)),
};
function saveHist() { sstore.set('orbit.hist', pal.hist.slice(0, 30)); }
function openPalette(prefill) {
  if (!pal.open) {
    $('#palette').hidden = false;
    pal.open = true;
    sound.open();
    renderPal();
  }
  const q = $('#pal-q');
  if (typeof prefill === 'string') { q.value = prefill; q.focus(); q.setSelectionRange(q.value.length, q.value.length); }
  else { q.focus(); q.select(); }
}
function closePalette() { $('#palette').hidden = true; pal.open = false; }
function renderPalControls() {
  for (const b of $$('#pal-modes button')) b.classList.toggle('on', b.dataset.mode === pal.mode);
  const r = $('#pal-ctx');
  r.value = String(pal.ctx);
  r.style.setProperty('--p', (pal.ctx / 3) * 100 + '%');
  $$('.ctx-labels span').forEach((s, i) => s.classList.toggle('on', i === pal.ctx));
}
function actionHTML(a, ref) {
  const kind = String((a && a.kind) || '');
  const p = (a && a.payload) || {};
  const label = (a && a.label) || cap(kind);
  if (kind === 'mission' || kind === 'ask' || kind === 'open') {
    return `<button class="act${a.level === 2 ? ' lv2' : ''}" type="button" data-act="${esc(ref)}"><span class="k">${esc(kind)}</span>${esc(label)}</button>`;
  }
  // the desk never dials, texts or scans: those come as information to copy
  const val = kind === 'call' || kind === 'text' ? p.phone : kind === 'xray' ? p.url : kind === 'scout' ? p.town : (p.text || p.goal || p.url || p.phone || '');
  const name = { call: 'Call', text: 'Text', xray: 'X-ray', scout: 'Scout' }[kind] || cap(kind);
  const why = { call: "The desk doesn't dial. Copy the number to your phone.", text: "The desk doesn't text. Copy the number to your phone.", xray: 'Website X-ray runs on the iPhone.', scout: 'Scout runs on the iPhone.' }[kind] || 'This action runs on the iPhone.';
  return `<span class="info" title="${esc(why)}"><span class="k">${esc(name)}</span>${p.name ? `<b>${esc(p.name)}</b>` : ''}<span>${esc(val || label)}</span>${val ? `<button class="btn small" type="button" data-copy="${esc(val)}">Copy</button>` : ''}</span>`;
}
function answerHTML(e, i) {
  const meta = `${e.mode} · ${e.ctx} · ${hhmm(new Date(e.t))}`;
  let body;
  if (e.state === 'thinking') {
    body = `<div class="thinking micro"><span class="dots"><i></i><i></i><i></i></span><span>${e.isMission ? 'Launching the mission' : 'Rose is thinking'}</span><span class="el" data-since="${e.t}">0 s</span></div>`;
  } else if (e.state === 'error') {
    body = `<p class="err">${esc(e.err)}</p><div class="acts"><button class="act" type="button" data-retry="${esc(e.id)}"><span class="k">Retry</span>Ask again</button></div>`;
  } else if (e.state === 'mission') {
    body = `<p class="a">Mission launched${e.mission ? ` <span class="mono" style="font-size:13px;color:var(--text-3)">${esc(e.mission)}</span>` : ''}.</p><p class="detail">${esc(e.goal)}</p><div class="acts"><button class="act" type="button" data-open="missions"><span class="k">Open</span>Mission control</button></div>`;
  } else {
    const r = e.r || {};
    const acts = Array.isArray(r.actions) && r.actions.length ? `<div class="acts">${r.actions.map((a, j) => actionHTML(a, `${e.id}:${j}`)).join('')}</div>` : '';
    body = `<p class="a">${esc(str(r.answer))}</p>${r.detail ? `<p class="detail">${esc(r.detail)}</p>` : ''}${claimsHTML(r.claims)}${trailHTML(r.activity)}${acts}`
      + `<div class="meta micro">${esc(String(r.mode || e.mode))} · ${isNum(r.seconds) ? r.seconds.toFixed(1) + ' s' : DASH}</div>`;
  }
  return `<article class="ans${i > 0 ? ' old' : ''}"><div class="q"><span class="micro">You</span><span class="qt">${esc(e.q)}</span><span class="qm micro">${esc(meta)}</span></div>${body}</article>`;
}
function renderPal() {
  if (!pal.open) return;
  renderPalControls();
  const body = $('#pal-body');
  if (!pal.hist.length) {
    setHTML(body, `<div class="pal-empty"><span>Answers come back with a truth badge on every claim and the steps Rose really took.</span>
      <div class="sugg"><button type="button" data-sugg="What should I do first today?">What should I do first today?</button><button type="button" data-sugg="How far am I from this month's target, and what closes the gap?">How far am I from this month's target?</button><button type="button" data-sugg="mission: ">mission: …</button></div></div>`);
  } else {
    setHTML(body, pal.hist.slice(0, 20).map(answerHTML).join(''));
  }
  $('#pal-hist-n').textContent = pal.hist.length ? `${pal.hist.length} this session` : '';
}
function tickElapsed() {
  for (const el of $$('#pal-body .el')) el.textContent = Math.floor((Date.now() - Number(el.dataset.since)) / 1000) + ' s';
}
async function ask(raw) {
  const textv = String(raw || '').trim();
  if (!textv) return;
  const m = /^mission\s*:\s*([\s\S]+)$/i.exec(textv);
  const e = { id: Math.random().toString(36).slice(2, 9), q: textv, t: Date.now(), mode: pal.mode, ctx: CTX[pal.ctx], state: 'thinking', isMission: !!m };
  pal.hist.unshift(e);
  pal.hist = pal.hist.slice(0, 30);
  saveHist();
  pal.busy++;
  core.setThinking(true);
  if (!pal.timer) pal.timer = setInterval(tickElapsed, 500);
  renderPal();
  try {
    if (m) {
      const goal = m[1].trim();
      const r = await api('/api/orbit/mission', { method: 'POST', body: { goal }, timeout: 30000 });
      e.state = 'mission'; e.goal = goal; e.mission = r.id || '';
      missions.sel = r.id || missions.sel;
      missions.load();
    } else {
      const history = pal.hist.filter((h) => h !== e && h.state === 'answer').slice(0, 6).reverse().map((h) => ({ q: h.q, a: (h.r && h.r.answer) || '' }));
      e.r = await api('/api/orbit/think', { method: 'POST', body: { text: textv, mode: e.mode, context: e.ctx, history, where: 'desktop' }, timeout: 150000 });
      e.state = 'answer';
    }
    sound.done();
    core.answer();
    if (!pal.open) toast(m ? 'Mission launched' : 'Rose answered · Ctrl+K to read it', 'ok', 5000);
  } catch (err) {
    e.state = 'error';
    e.err = err.message;
    sound.error();
    core.error();
    if (!pal.open) toast(err.message, 'err', 6000);
  } finally {
    pal.busy--;
    core.setThinking(pal.busy > 0 || data.briefingLoading && data.briefingFresh);
    if (!pal.busy) { clearInterval(pal.timer); pal.timer = 0; }
    saveHist();
    renderPal();
  }
}
async function runAction(ref) {
  const [id, j] = ref.split(':');
  const e = pal.hist.find((h) => h.id === id);
  const a = e && e.r && Array.isArray(e.r.actions) ? e.r.actions[Number(j)] : null;
  if (!a) return;
  const p = a.payload || {};
  if (a.level === 2 && !(await confirmBox(a.label || 'Run this action?', a.kind === 'mission' ? p.goal || '' : JSON.stringify(p), { yes: 'Do it' }))) return;
  if (a.kind === 'ask') { ask(p.text || a.label); return; }
  if (a.kind === 'open') {
    const v = SCREEN_TO_VIEW[p.screen];
    if (v) { closePalette(); go(v); } else toast(`“${p.screen || a.label}” is a screen on the iPhone.`);
    return;
  }
  if (a.kind === 'mission') {
    const r = await launchMission(p.goal || a.label);
    if (r) { e.r.actions = e.r.actions.filter((x) => x !== a); saveHist(); renderPal(); }
  }
}

// ============================================================ MISSIONS
const PHASES = ['Mission received', 'Planning', 'Executing', 'Verifying', 'Delivered'];
function phaseOf(m) {
  const steps = Array.isArray(m.steps) ? m.steps : null;
  const total = steps ? steps.length : m.steps_total || 0;
  const done = steps ? steps.filter((s) => s.status === 'done').length : m.steps_done || 0;
  const work = !total ? 1 : done < total ? 2 : 3;
  switch (m.status) {
    case 'planned': return { i: 0 };
    case 'running': return { i: work };
    case 'waiting_approval': return { i: Math.max(work, 2), hold: 'Awaiting approval' };
    case 'paused': return { i: work, hold: 'Paused' };
    case 'done': return { i: 4, complete: true };
    case 'failed': return { i: work, fail: 'Failed' };
    case 'cancelled': return { i: work, fail: 'Cancelled' };
    default: return { i: 0 };
  }
}
const STATUS_CHIP = { planned: 'cyan', running: 'cyan', waiting_approval: 'warn', paused: 'warn', done: 'ok', failed: 'danger', cancelled: '' };
const statusChip = (s) => `<span class="chip ${STATUS_CHIP[s] ?? ''}">${esc(String(s || 'unknown').replace('_', ' '))}</span>`;
async function launchMission(goal) {
  goal = String(goal || '').trim();
  if (!goal) return null;
  try {
    const r = await api('/api/orbit/mission', { method: 'POST', body: { goal }, timeout: 30000 });
    toast(`Mission launched${r.id ? ' · ' + r.id : ''}`, 'ok');
    sound.done();
    core.answer();
    missions.sel = r.id || missions.sel;
    missions.load();
    return r;
  } catch (e) {
    toast(e.message, 'err', 6000);
    sound.error();
    core.error();
    return null;
  }
}
const missions = {
  timer: 0, inflight: false, sel: null, details: new Map(), detailLoading: null, lastOk: 0,
  show() { this.load(); this.timer = setInterval(() => this.load(), 3000); },
  hide() { clearInterval(this.timer); this.timer = 0; },
  async load() {
    if (this.inflight) return;
    this.inflight = true;
    try {
      data.missions = await api('/api/missions', { timeout: 10000 });
      data.missionsErr = null;
      this.lastOk = Date.now();
    } catch (e) {
      data.missionsErr = e;
    } finally { this.inflight = false; }
    renderCoreMission();
    if (current === 'missions') this.render();
  },
  async detail(id, force = false) {
    if (!id || this.detailLoading === id || (!force && this.details.has(id))) return;
    this.detailLoading = id;
    try { this.details.set(id, await api('/api/orbit/mission?id=' + encodeURIComponent(id), { timeout: 12000 })); }
    catch (e) { this.details.set(id, { __err: e }); }
    finally { this.detailLoading = null; }
    if (current === 'missions' && this.sel === id) this.render();
  },
  render() {
    const d = data.missions;
    const live = $('#m-live');
    if (data.missionsErr) { live.dataset.s = 'err'; $('#m-live-t').textContent = errText(data.missionsErr, 'missions'); }
    else if (d) { live.dataset.s = 'on'; $('#m-live-t').textContent = `Live · every 3 s · ${new Date(this.lastOk).toLocaleTimeString()}`; }
    if (!d) {
      if (data.missionsErr) setHTML($('#m-detail'), `<div class="empty big">${esc(errText(data.missionsErr, 'missions'))}</div>`);
      return;
    }
    const active = Array.isArray(d.active) ? d.active : [];
    const recent = (Array.isArray(d.recent) ? d.recent : []).filter((r) => !active.some((a) => a.id === r.id));
    const approvals = Array.isArray(d.approvals) ? d.approvals : [];
    setHTML($('#m-approvals'), approvals.map((a) => `<div class="appr">
      <span class="chip warn">Needs your OK${a.risk ? ' · ' + esc(a.risk) : ''}</span>
      <div><div class="what">${esc(a.summary || DASH)}</div><div class="meta micro">${esc(a.title || a.mission_id || '')}${a.expires ? ' · expires ' + esc(hhmm(timeOf(a.expires))) : ''}</div></div>
      <div class="acts"><button class="btn small" type="button" data-decide="${esc(a.id)}" data-ok="0">Deny</button><button class="btn small ok" type="button" data-decide="${esc(a.id)}" data-ok="1">Approve</button></div></div>`).join(''));
    const item = (m) => {
      const steps = Array.isArray(m.steps) ? m.steps : null;
      const total = steps ? steps.length : m.steps_total || 0;
      const done = steps ? steps.filter((s) => s.status === 'done').length : m.steps_done || 0;
      return `<button class="mitem${m.id === this.sel ? ' sel' : ''}" type="button" data-mid="${esc(m.id)}"><div class="mt1">${esc(m.title || m.goal || m.id)}</div>
        <div class="mt2">${statusChip(m.status)}<span class="micro">${total ? `${done}/${total} steps · ` : ''}${esc(ago(timeOf(m.created)))}</span></div></button>`;
    };
    setHTML($('#m-active'), active.length ? active.map(item).join('') : '<div class="empty">No mission running.</div>');
    setHTML($('#m-recent'), recent.length ? recent.map(item).join('') : '<div class="empty">No missions yet.</div>');
    if (!this.sel || ![...active, ...recent].some((m) => m.id === this.sel)) this.sel = (active[0] || recent[0] || {}).id || null;
    for (const b of $$('#m-active .mitem, #m-recent .mitem')) b.classList.toggle('sel', b.dataset.mid === this.sel);
    if (!this.sel) { setHTML($('#m-detail'), '<div class="empty big">No missions yet. Launch one above, or press Ctrl+K and type “mission: …”.</div>'); return; }
    const act = active.find((m) => m.id === this.sel);
    let m = act;
    if (!act) {
      const full = this.details.get(this.sel);
      if (!full) { this.detail(this.sel); m = recent.find((r) => r.id === this.sel); }
      else if (full.__err) m = { ...recent.find((r) => r.id === this.sel), __err: full.__err };
      else m = full;
    }
    this.renderDetail(m || {}, !!act);
  },
  renderDetail(m, isActive) {
    const ph = phaseOf(m);
    const steps = Array.isArray(m.steps) ? m.steps : [];
    const done = steps.filter((s) => s.status === 'done').length;
    const canCancel = ['planned', 'running', 'waiting_approval', 'paused'].includes(m.status);
    const canResume = ['failed', 'paused'].includes(m.status);
    const phases = PHASES.map((p, i) => {
      let cls = i < ph.i || (ph.complete && i <= ph.i) ? 'done' : i === ph.i ? 'cur' : '';
      if (i === ph.i) cls += ph.hold ? ' hold' : ph.fail ? ' fail' : ph.complete ? ' complete' : '';
      const flag = i === ph.i && (ph.hold || ph.fail) ? `<span class="chip ${ph.fail ? 'danger' : 'warn'} flag">${esc(ph.hold || ph.fail)}</span>` : '';
      return `<div class="phase ${cls}">${flag}<span class="pn"></span><span class="pl">${esc(p)}</span></div>`;
    }).join('');
    const stepsHTML = steps.length ? `<ol class="steps">${steps.map((s) => {
      const res = s.result || s.output || '';
      return `<li class="step" data-s="${esc(s.status)}"><span class="sn">${esc(String(s.n ?? ''))}</span><span class="stt">${esc(s.title || DASH)}</span><span class="chip sst">${esc(s.status || DASH)}${s.attempts > 1 ? ' · ' + s.attempts + ' tries' : ''}</span>${res ? `<div class="sres">${esc(String(res).slice(0, 1800))}</div>` : ''}</li>`;
    }).join('')}</ol>` : `<div class="empty">${m.__err ? esc(errText(m.__err, 'this mission')) : isActive ? 'Rose is still planning the steps.' : this.detailLoading === m.id ? 'Loading the steps…' : 'No steps recorded.'}</div>`;
    const events = Array.isArray(m.events) ? m.events : [];
    const evHTML = events.length ? `<div class="events" id="m-events">${events.map((ev) => `<div class="ev"><span class="et">${esc(hhmm(timeOf(ev.ts)))}</span><span class="ek">${esc(ev.kind || '')}</span><span>${esc(ev.text || '')}</span></div>`).join('')}</div>` : '<div class="empty">No events yet.</div>';
    const html = `<div class="md-head"><div><div class="micro label">Mission <span class="mono">${esc(m.id || '')}</span> · ${esc(ago(timeOf(m.created)))} ${statusChip(m.status)}</div>
      <h3>${esc(m.title || m.goal || DASH)}</h3>${m.goal && m.goal !== m.title ? `<p class="md-goal">${esc(m.goal)}</p>` : ''}</div>
      <div class="md-ctl">${canResume ? `<button class="btn small" type="button" data-mact="resume" data-id="${esc(m.id)}">Resume</button>` : ''}${canCancel ? `<button class="btn small danger" type="button" data-mact="cancel" data-id="${esc(m.id)}">Cancel</button>` : ''}</div></div>
      <div class="phases">${phases}</div>
      ${m.error ? `<div class="md-err">${esc(m.error)}</div>` : ''}
      <div class="sect"><div class="micro label">Steps${steps.length ? ` · ${done} of ${steps.length} done` : ''}</div>${stepsHTML}</div>
      <div class="sect"><div class="micro label">Events</div>${evHTML}</div>
      ${m.result_path ? `<div class="micro">Result · <span class="mono" style="text-transform:none;letter-spacing:0">${esc(m.result_path)}</span></div>` : ''}`;
    if (setHTML($('#m-detail'), html)) { const ev = $('#m-events'); if (ev) ev.scrollTop = ev.scrollHeight; }
  },
};
hooks.missions = missions;

// ============================================================ MAP: knowledge graph, 3D force layout
const NODE_COLORS = { project: '#59D9FF', business: '#8FB7FF', person: '#E6EBF0', idea: '#BD9EFF', decision: '#FFC75C', lead: '#D9B87A', mission: '#FF8A7A', fact: '#8E99A4' };
const nodeColor = (k) => NODE_COLORS[k] || '#9AA4AE';
const NODE_VS = /* glsl */`
attribute vec3 aColor; attribute float aSize; attribute float aHi;
uniform float uScale;
varying vec3 vColor; varying float vHi;
void main(){
  vColor = aColor; vHi = aHi;
  vec4 mv = modelViewMatrix * vec4(position, 1.0);
  gl_PointSize = aSize * (1.0 + aHi * .5) * uScale / -mv.z;
  gl_Position = projectionMatrix * mv;
}`;
const NODE_FS = /* glsl */`
uniform float uFocus;
varying vec3 vColor; varying float vHi;
void main(){
  float d = length(gl_PointCoord - .5) * 2.0;
  float core = smoothstep(.3, .14, d);
  float glow = exp(-d * d * 5.5) * .55;
  float dim = mix(1.0, .18 + vHi * .82, uFocus);
  float a = clamp(core + glow, 0.0, 1.0) * dim;
  if (a < .01) discard;
  vec3 col = (vColor * glow + mix(vColor, vec3(1.0), .5) * core) * dim;
  gl_FragColor = vec4(col, a);
}`;
function makeLayout(nodes, edges) {
  const n = nodes.length;
  const pos = new Float32Array(n * 3), vel = new Float32Array(n * 3);
  const idx = new Map(nodes.map((nd, i) => [nd.id, i]));
  const E = [];
  for (const e of edges) { const a = idx.get(e.a), b = idx.get(e.b); if (a !== undefined && b !== undefined && a !== b) E.push([a, b]); }
  for (let i = 0; i < n; i++) {   // deterministic start: a Fibonacci sphere, so the map looks the same each time
    const phi = Math.acos(1 - (2 * (i + 0.5)) / n), th = Math.PI * (1 + Math.sqrt(5)) * i, r = 9 + (hash(nodes[i].id) % 100) / 20;
    pos[i * 3] = r * Math.sin(phi) * Math.cos(th); pos[i * 3 + 1] = r * Math.cos(phi); pos[i * 3 + 2] = r * Math.sin(phi) * Math.sin(th);
  }
  return { n, pos, vel, E, idx, alpha: 1 };
}
function layoutTick(L) {   // repulsion between every pair, springs on edges, a pull to the center; it cools down
  const { n, pos, vel, E } = L, a = L.alpha;
  const REP = 5, SPRING = 0.05, REST = 4, CENTER = 0.022, DAMP = 0.84;
  for (let i = 0; i < n; i++) {
    const ix = i * 3;
    for (let j = i + 1; j < n; j++) {
      const jx = j * 3;
      const dx = pos[ix] - pos[jx], dy = pos[ix + 1] - pos[jx + 1], dz = pos[ix + 2] - pos[jx + 2];
      const d2 = dx * dx + dy * dy + dz * dz + 0.01;
      if (d2 > 1600) continue;
      const f = (REP * a) / (d2 * Math.sqrt(d2));
      vel[ix] += dx * f; vel[ix + 1] += dy * f; vel[ix + 2] += dz * f;
      vel[jx] -= dx * f; vel[jx + 1] -= dy * f; vel[jx + 2] -= dz * f;
    }
  }
  for (const [p, q] of E) {
    const px = p * 3, qx = q * 3;
    const dx = pos[qx] - pos[px], dy = pos[qx + 1] - pos[px + 1], dz = pos[qx + 2] - pos[px + 2];
    const d = Math.sqrt(dx * dx + dy * dy + dz * dz) + 1e-6;
    const f = (SPRING * (d - REST) * a) / d;
    vel[px] += dx * f; vel[px + 1] += dy * f; vel[px + 2] += dz * f;
    vel[qx] -= dx * f; vel[qx + 1] -= dy * f; vel[qx + 2] -= dz * f;
  }
  for (let i = 0; i < n * 3; i++) {
    vel[i] = (vel[i] - pos[i] * CENTER * a) * DAMP;
    if (vel[i] > 2) vel[i] = 2; else if (vel[i] < -2) vel[i] = -2;
    pos[i] += vel[i];
  }
  L.alpha *= 0.991;
  return L.alpha > 0.004;
}
const mapView = {
  built: false, ok: false, loop: null, L: null, nodes: [], nb: [], sel: -1, hover: -1, at: 0, loading: false, userMoved: false,
  build() {
    this.built = true;
    const canvas = $('#map-gl');
    const r = makeRenderer(canvas, $('#map-glmsg'));
    if (!r) return;
    this.r = r; this.ok = true;
    this.scene = new THREE.Scene();
    this.cam = new THREE.PerspectiveCamera(50, 1, 0.1, 3000);
    this.cam.position.set(0, 8, 70);
    this.controls = new OrbitControls(this.cam, canvas);
    this.controls.enableDamping = true;
    this.controls.dampingFactor = 0.08;
    this.controls.minDistance = 6;
    this.controls.maxDistance = 400;
    this.controls.autoRotate = !REDUCED;
    this.controls.autoRotateSpeed = 0.35;
    this.controls.addEventListener('start', () => { this.controls.autoRotate = false; this.userMoved = true; });
    this.nu = { uScale: { value: 400 }, uFocus: { value: 0 } };
    this.loop = new Loop((dt) => this.frame(dt));
    let down = null;
    canvas.addEventListener('pointerdown', (e) => { down = [e.clientX, e.clientY]; });
    canvas.addEventListener('pointerup', (e) => {
      if (down && Math.hypot(e.clientX - down[0], e.clientY - down[1]) < 5) this.select(this.pick(e.clientX, e.clientY));
      down = null;
    });
    canvas.addEventListener('pointermove', (e) => { this.mouse = [e.clientX, e.clientY]; });
    canvas.addEventListener('pointerleave', () => { this.mouse = null; this.setHover(-1); });
  },
  show() {
    if (!this.built) this.build();
    if (this.loop) this.loop.start();
    if (!this.loading && Date.now() - this.at > 120000) this.load();
  },
  hide() { if (this.loop) this.loop.stop(); $('#map-hover').hidden = true; },
  async load() {
    this.loading = true;
    if (!this.nodes.length) setMsg('#map-msg', 'Loading the map…');
    try {
      const g = await api('/api/orbit/graph', { timeout: 20000 });
      this.at = Date.now();
      setMsg('#map-msg', '');
      this.setGraph(g);
    } catch (e) {
      setMsg('#map-msg', errText(e, 'the knowledge map'), e.kind === 'missing' ? 'warn' : 'err', () => this.load());
    } finally { this.loading = false; }
  },
  setGraph(g) {
    const nodes = (Array.isArray(g.nodes) ? g.nodes : []).filter((n) => n && n.id !== undefined).slice().sort((a, b) => (b.weight || 0) - (a.weight || 0)).slice(0, 160);
    const ids = new Set(nodes.map((n) => n.id));
    const edges = (Array.isArray(g.edges) ? g.edges : []).filter((e) => e && ids.has(e.a) && ids.has(e.b) && e.a !== e.b);
    this.nodes = nodes; this.edges = edges; this.sel = -1; this.hover = -1;
    $('#map-side').hidden = true;
    const kinds = {};
    nodes.forEach((n) => { kinds[n.kind] = (kinds[n.kind] || 0) + 1; });
    $('#map-stats').textContent = `${nodes.length} node${nodes.length === 1 ? '' : 's'} · ${edges.length} link${edges.length === 1 ? '' : 's'}`;
    setHTML($('#map-legend'), Object.entries(kinds).sort((a, b) => b[1] - a[1]).map(([k, c]) => `<span style="--c:${nodeColor(k)}"><i></i>${esc(k)} · ${c}</span>`).join(''));
    if (!nodes.length) setMsg('#map-msg', 'The map is empty: Rose has nothing stored to connect yet.');
    if (!this.ok) return;
    for (const o of [this.points, this.lines, this.hiLines]) if (o) { this.scene.remove(o); o.geometry.dispose(); }
    const L = (this.L = makeLayout(nodes, edges));
    this.nb = nodes.map(() => []);
    edges.forEach((e) => { const a = L.idx.get(e.a), b = L.idx.get(e.b); this.nb[a].push([b, e.why]); this.nb[b].push([a, e.why]); });
    const col = new Float32Array(L.n * 3), size = new Float32Array(L.n), hi = new Float32Array(L.n);
    nodes.forEach((n, i) => {
      const c = new THREE.Color(nodeColor(n.kind));
      col.set([c.r, c.g, c.b], i * 3);
      size[i] = (1.1 + clamp01(isNum(n.weight) ? n.weight : 0.3) * 1.9) * 1.8;
    });
    const pg = new THREE.BufferGeometry();
    pg.setAttribute('position', new THREE.BufferAttribute(L.pos, 3));
    pg.setAttribute('aColor', new THREE.BufferAttribute(col, 3));
    pg.setAttribute('aSize', new THREE.BufferAttribute(size, 1));
    pg.setAttribute('aHi', new THREE.BufferAttribute(hi, 1));
    this.points = new THREE.Points(pg, new THREE.ShaderMaterial({ uniforms: this.nu, vertexShader: NODE_VS, fragmentShader: NODE_FS, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending }));
    this.points.frustumCulled = false;
    const lg = new THREE.BufferGeometry();
    lg.setAttribute('position', new THREE.BufferAttribute(new Float32Array(Math.max(1, L.E.length) * 6), 3));
    this.lines = new THREE.LineSegments(lg, new THREE.LineBasicMaterial({ color: 0x8c8fd0, transparent: true, opacity: 0.17, blending: THREE.AdditiveBlending, depthWrite: false }));
    this.lines.frustumCulled = false;
    const hg = new THREE.BufferGeometry();
    hg.setAttribute('position', new THREE.BufferAttribute(new Float32Array(Math.max(1, L.E.length) * 6), 3));
    hg.setDrawRange(0, 0);
    this.hiLines = new THREE.LineSegments(hg, new THREE.LineBasicMaterial({ color: 0x8f6bff, transparent: true, opacity: 0.75, blending: THREE.AdditiveBlending, depthWrite: false }));
    this.hiLines.frustumCulled = false;
    this.scene.add(this.lines, this.hiLines, this.points);
    if (REDUCED) { let guard = 0; while (layoutTick(L) && guard++ < 1200); }
    this.syncLines();
    this.userMoved = false;
  },
  syncLines() {
    const L = this.L; if (!L) return;
    const p = this.lines.geometry.attributes.position.array;
    L.E.forEach(([a, b], k) => {
      p[k * 6] = L.pos[a * 3]; p[k * 6 + 1] = L.pos[a * 3 + 1]; p[k * 6 + 2] = L.pos[a * 3 + 2];
      p[k * 6 + 3] = L.pos[b * 3]; p[k * 6 + 4] = L.pos[b * 3 + 1]; p[k * 6 + 5] = L.pos[b * 3 + 2];
    });
    this.lines.geometry.attributes.position.needsUpdate = true;
    this.lines.geometry.setDrawRange(0, L.E.length * 2);
    this.points.geometry.attributes.position.needsUpdate = true;
    const focus = this.sel >= 0 ? this.sel : this.hover;
    const h = this.hiLines.geometry.attributes.position.array;
    let m = 0;
    if (focus >= 0) {
      L.E.forEach(([a, b]) => {
        if (a !== focus && b !== focus) return;
        h.set([L.pos[a * 3], L.pos[a * 3 + 1], L.pos[a * 3 + 2], L.pos[b * 3], L.pos[b * 3 + 1], L.pos[b * 3 + 2]], m * 6);
        m++;
      });
    }
    this.hiLines.geometry.attributes.position.needsUpdate = true;
    this.hiLines.geometry.setDrawRange(0, m * 2);
  },
  setHi() {
    const hi = this.points.geometry.attributes.aHi.array;
    hi.fill(0);
    const focus = this.sel >= 0 ? this.sel : this.hover;
    if (focus >= 0) { hi[focus] = 1; for (const [j] of this.nb[focus]) hi[j] = 0.5; }
    this.points.geometry.attributes.aHi.needsUpdate = true;
    this.nu.uFocus.value = this.sel >= 0 ? 1 : 0;
  },
  pick(x, y) {
    if (!this.L) return -1;
    const rect = this.r.domElement.getBoundingClientRect(), v = new THREE.Vector3(), L = this.L;
    let best = -1, bd = 16;
    for (let i = 0; i < L.n; i++) {
      v.set(L.pos[i * 3], L.pos[i * 3 + 1], L.pos[i * 3 + 2]).project(this.cam);
      if (v.z > 1) continue;
      const d = Math.hypot(((v.x + 1) / 2) * rect.width + rect.left - x, ((1 - v.y) / 2) * rect.height + rect.top - y);
      if (d < bd) { bd = d; best = i; }
    }
    return best;
  },
  screenOf(i) {
    const rect = this.r.domElement.getBoundingClientRect(), L = this.L;
    const v = new THREE.Vector3(L.pos[i * 3], L.pos[i * 3 + 1], L.pos[i * 3 + 2]).project(this.cam);
    return [((v.x + 1) / 2) * rect.width, ((1 - v.y) / 2) * rect.height, v.z];
  },
  setHover(i) {
    if (i === this.hover) return;
    this.hover = i;
    this.r.domElement.style.cursor = i >= 0 ? 'pointer' : '';
    if (this.points) { this.setHi(); this.syncLines(); }
    const tag = $('#map-hover');
    if (i < 0) { tag.hidden = true; return; }
    const n = this.nodes[i];
    tag.innerHTML = `<span class="micro" style="color:${nodeColor(n.kind)}">${esc(n.kind || 'node')}</span>${esc(n.label || n.id)}`;
    tag.hidden = false;
  },
  select(i) {
    this.sel = i;
    if (this.points) { this.setHi(); this.syncLines(); }
    const side = $('#map-side');
    if (i < 0) { side.hidden = true; return; }
    const n = this.nodes[i], c = nodeColor(n.kind);
    const links = this.nb[i].map(([j, why]) => `<li><button type="button" data-node="${j}" style="--c:${nodeColor(this.nodes[j].kind)}"><i></i><span class="ln">${esc(this.nodes[j].label || this.nodes[j].id)}</span>${why ? `<span class="lw">${esc(why)}</span>` : ''}</button></li>`).join('');
    side.innerHTML = `<button class="btn small x" type="button" data-close>Close</button>
      <div class="micro label" style="color:${c}">${esc(n.kind || 'node')}</div>
      <h3>${esc(n.label || n.id)}</h3>
      <div><div class="micro label">Weight · ${isNum(n.weight) ? n.weight.toFixed(2) : DASH}</div><div class="wbar" style="--c:${c}"><i style="width:${(clamp01(n.weight || 0) * 100).toFixed(0)}%"></i></div></div>
      <div><div class="micro label">Connected · ${this.nb[i].length}</div>${links ? `<ul class="links">${links}</ul>` : '<div class="empty">No links to other nodes.</div>'}</div>
      <div class="micro" style="text-transform:none;letter-spacing:.04em">id ${esc(n.id)}</div>
      <button class="btn primary" type="button" data-askabout>Ask Rose about this</button>`;
    side.hidden = false;
  },
  frame(dt) {
    if (!fit(this.r, this.cam)) return;
    this.nu.uScale.value = this.r.domElement.height / (2 * Math.tan((this.cam.fov * Math.PI) / 360));
    const L = this.L;
    if (L && L.alpha > 0.004) {
      layoutTick(L); layoutTick(L);
      this.syncLines();
      if (!this.userMoved) {   // keep the whole graph in frame while it settles
        let R = 1;
        for (let i = 0; i < L.n; i++) R = Math.max(R, Math.hypot(L.pos[i * 3], L.pos[i * 3 + 1], L.pos[i * 3 + 2]));
        const want = Math.min(this.controls.maxDistance, (R / Math.sin((this.cam.fov * Math.PI) / 360)) * 1.08);
        const cur = this.cam.position.length();
        this.cam.position.setLength(cur + (want - cur) * (1 - Math.exp(-dt * 2)));
      }
    }
    this.controls.autoRotate = !REDUCED && !this.userMoved && this.sel < 0;
    this.controls.update(dt);
    if (this.mouse && L) this.setHover(this.pick(this.mouse[0], this.mouse[1]));
    if (this.hover >= 0 && L) {
      const [x, y, z] = this.screenOf(this.hover);
      const tag = $('#map-hover');
      tag.style.left = x + 'px'; tag.style.top = y + 'px';
      tag.hidden = z > 1;
    }
    this.r.render(this.scene, this.cam);
  },
};
hooks.map = mapView;

// ============================================================ VISION: the iPhone's scans
const vision = {
  items: [], imgs: new Map(), at: 0, loading: false, queue: [], pumping: 0,
  show() { if (!this.loading && Date.now() - this.at > 60000) this.load(); else this.render(); },
  hide() {},
  async load() {
    this.loading = true;
    if (!this.items.length) setMsg('#vis-msg', 'Loading scans…');
    try {
      const d = await api('/api/orbit/scans?limit=24', { timeout: 15000 });
      const fresh = Array.isArray(d.items) ? d.items : [];
      const extra = this.items.filter((x) => x.__feed && !fresh.some((f) => f.scan_id === x.scan_id));
      this.items = [...extra, ...fresh];
      this.at = Date.now();
      setMsg('#vis-msg', this.items.length ? '' : 'No scans yet. Point ORBIT Vision on the iPhone at something and it shows up here.');
    } catch (e) {
      setMsg('#vis-msg', errText(e, 'the scans'), e.kind === 'missing' ? 'warn' : 'err', () => this.load());
    } finally { this.loading = false; }
    this.render();
  },
  addFromFeed(it) {
    const d = it.data || {};
    const id = d.scan_id || d.id;
    if (!id || this.items.some((x) => x.scan_id === id)) return;
    this.items.unshift({ scan_id: id, t: it.t, title: it.title || d.title, category: d.category, answer: d.answer, mode: d.mode, claims: d.claims, biz: d.biz, __feed: true });
    if (current === 'vision') { this.render(); setTimeout(() => this.load(), 1500); }
  },
  card(s) {
    const id = s.scan_id;
    const b = s.biz;
    const bizHTML = b && typeof b === 'object' ? `<div class="biz">${b.lead ? '<span class="chip gold">Lead</span>' : ''}${isNum(b.score) ? `<span class="chip cyan">Score ${b.score}</span>` : ''}<span>${esc(b.name || '')}</span>${b.website ? `<span class="micro">${esc(b.website)}</span>` : b.name ? '<span class="micro">no website found</span>' : ''}</div>` : '';
    return `<article class="glass scan" data-scan="${esc(id)}">
      <div class="img" data-img="${esc(id)}"><span class="micro">${id ? 'Loading image…' : 'No image'}</span>
        <div class="tagrow">${s.mode ? `<span class="chip cyan">${esc(s.mode)}</span>` : ''}${s.category ? `<span class="chip">${esc(s.category)}</span>` : ''}</div></div>
      <div class="body"><div class="micro">${esc(hhmm(timeOf(s.t)))} · ${esc(ago(timeOf(s.t)))}</div>
        <h3>${esc(s.title || 'Untitled scan')}</h3>${s.answer ? `<p class="ans">${esc(s.answer)}</p>` : ''}${claimsHTML(s.claims, 4)}${bizHTML}</div></article>`;
  },
  render() {
    $('#vis-count').textContent = this.items.length ? `${this.items.length} scan${this.items.length === 1 ? '' : 's'}` : (this.at ? '0 scans' : '– scans');
    if (!setHTML($('#vis-grid'), this.items.map((s) => this.card(s)).join(''))) return;
    for (const el of $$('#vis-grid [data-img]')) {
      const id = el.dataset.img;
      if (!id) continue;
      if (this.imgs.has(id)) this.put(el, this.imgs.get(id)); else this.queue.push(id);
    }
    this.pump();
  },
  put(el, url) {
    if (!url) { el.querySelector('.micro').textContent = 'Image unavailable'; return; }
    const img = new Image();
    img.alt = '';
    img.src = url;
    el.prepend(img);
    const m = el.querySelector(':scope > .micro');
    if (m) m.remove();
  },
  async pump() {
    while (this.queue.length && this.pumping < 3) {
      const id = this.queue.shift();
      if (this.imgs.has(id)) continue;
      this.pumping++;
      this.imgs.set(id, null);
      api('/api/orbit/scan.jpg?id=' + encodeURIComponent(id), { as: 'blob', timeout: 20000 })
        .then((blob) => { const url = URL.createObjectURL(blob); this.imgs.set(id, url); })
        .catch(() => { this.imgs.delete(id); })
        .finally(() => {
          this.pumping--;
          for (const el of $$(`#vis-grid [data-img="${CSS.escape(id)}"]`)) if (!el.querySelector('img')) this.put(el, this.imgs.get(id));
          if (!$('#show').hidden) { const big = $(`#show-card [data-bigimg="${CSS.escape(id)}"]`); if (big && this.imgs.get(id)) big.innerHTML = `<img alt="" src="${this.imgs.get(id)}">`; }
          this.pump();
        });
    }
  },
};
hooks.vision = vision;

function showBig(it) {   // "put it on the big screen": a feed item of kind show, or a clicked scan card
  const d = it.data || {};
  const id = d.scan_id || it.scan_id || null;
  const scan = id ? vision.items.find((x) => x.scan_id === id) || it : it;
  const title = it.title || d.title || scan.title || 'From the iPhone';
  const answer = d.answer || d.text || d.summary || scan.answer || '';
  const claims = d.claims || scan.claims || [];
  const observed = Array.isArray(d.observed) ? d.observed : [];
  const found = Array.isArray(d.text_found) ? d.text_found : [];
  const card = $('#show-card');
  card.className = 'show glass' + (id ? '' : ' noimg');
  card.innerHTML = `${id ? `<div class="simg" data-bigimg="${esc(id)}">${vision.imgs.get(id) ? `<img alt="" src="${vision.imgs.get(id)}">` : '<span class="micro">Loading image…</span>'}</div>` : ''}
    <div class="sbody"><button class="btn small x" type="button" data-close>Close</button>
      <div class="micro label">${esc(it.from ? fromLabel(it.from) : 'Vision')} · ${esc(KINDS[it.kind] ? KINDS[it.kind][0] : 'Scan')}${it.t ? ' · ' + esc(hhmm(timeOf(it.t))) : ''}</div>
      <h2>${esc(title)}</h2>${answer ? `<p class="ans">${esc(answer)}</p>` : ''}${claimsHTML(claims)}
      ${observed.length ? `<div class="micro label mt">Observed</div><ul class="basis">${observed.map((o) => `<li>${esc(o)}</li>`).join('')}</ul>` : ''}
      ${found.length ? `<div class="micro label mt">Text in the image</div><ul class="basis">${found.map((o) => `<li>${esc(o)}</li>`).join('')}</ul>` : ''}</div>`;
  $('#show').hidden = false;
  if (id && !vision.imgs.get(id)) { vision.queue.unshift(id); vision.imgs.delete(id); vision.pump(); }
}
function closeShow() { $('#show').hidden = true; }

// ============================================================ EARTH
const HOME = { lat: 43.2165, lon: -123.3417 };
function ll2v(lat, lon, r = 1) {
  const phi = ((90 - lat) * Math.PI) / 180, th = ((lon + 180) * Math.PI) / 180;
  return new THREE.Vector3(-r * Math.sin(phi) * Math.cos(th), r * Math.cos(phi), r * Math.sin(phi) * Math.sin(th));
}
const EARTH_VS = /* glsl */`varying vec2 vUv; varying vec3 vN; varying vec3 vP;
void main(){ vUv = uv; vN = normalize(normalMatrix * normal); vec4 mv = modelViewMatrix * vec4(position, 1.0); vP = mv.xyz; gl_Position = projectionMatrix * mv; }`;
const EARTH_FS = /* glsl */`
uniform sampler2D uMap; uniform float uHas;
varying vec2 vUv; varying vec3 vN; varying vec3 vP;
void main(){
  vec3 V = normalize(-vP);
  float ndv = clamp(dot(normalize(vN), V), 0.0, 1.0);
  vec3 lights = pow(texture2D(uMap, vUv).rgb, vec3(1.2)) * 1.55 * uHas;
  float gx = smoothstep(.02, .0, abs(fract(vUv.x * 24.0) - .5) - .48);
  float gy = smoothstep(.02, .0, abs(fract(vUv.y * 12.0) - .5) - .48);
  vec3 base = vec3(.01, .018, .03) + vec3(.35, .85, 1.0) * max(gx, gy) * mix(.07, .014, uHas);
  float rim = pow(1.0 - ndv, 3.0);
  gl_FragColor = vec4(base + lights + vec3(.35, .82, 1.0) * rim * .5, 1.0);
}`;
const ATMO_VS = /* glsl */`varying vec3 vN; varying vec3 vP;
void main(){ vN = normalize(normalMatrix * normal); vec4 mv = modelViewMatrix * vec4(position, 1.0); vP = mv.xyz; gl_Position = projectionMatrix * mv; }`;
const ATMO_FS = /* glsl */`
uniform vec3 uColor; varying vec3 vN; varying vec3 vP;
void main(){ float k = pow(smoothstep(0.0, .5, -dot(normalize(vN), normalize(-vP))), 3.0) * .5; gl_FragColor = vec4(uColor * k, k); }`;
const BEAM_FS = /* glsl */`uniform vec3 uColor; varying vec2 vUv; void main(){ float a = pow(1.0 - vUv.y, 1.6) * .9; gl_FragColor = vec4(uColor * a, a); }`;
const earth = {
  built: false, ok: false, loop: null, at: 0, loading: false,
  build() {
    this.built = true;
    const canvas = $('#earth-gl');
    const r = makeRenderer(canvas, $('#earth-glmsg'));
    if (!r) return;
    this.r = r; this.ok = true;
    const scene = (this.scene = new THREE.Scene());
    const cam = (this.cam = new THREE.PerspectiveCamera(35, 1, 0.05, 200));
    cam.position.set(0, 0, 4.3);
    this.controls = new OrbitControls(cam, canvas);
    Object.assign(this.controls, { enableDamping: true, dampingFactor: 0.07, enablePan: false, minDistance: 1.6, maxDistance: 9, rotateSpeed: 0.5, zoomSpeed: 0.6 });
    const tilt = new THREE.Group(), spin = (this.spin = new THREE.Group());
    scene.add(tilt);
    tilt.add(spin);
    const home = ll2v(HOME.lat, HOME.lon, 1);
    this.base = Math.atan2(-home.x, home.z);   // Roseburg faces the camera at the start
    tilt.rotation.x = 0.5;
    spin.rotation.y = this.base;
    this.eu = { uMap: { value: null }, uHas: { value: 0 } };
    const globe = new THREE.Mesh(new THREE.SphereGeometry(1, 128, 96), new THREE.ShaderMaterial({ uniforms: this.eu, vertexShader: EARTH_VS, fragmentShader: EARTH_FS }));
    spin.add(globe);
    new THREE.TextureLoader().load('res/earth-night.jpg', (tex) => {
      tex.anisotropy = r.capabilities.getMaxAnisotropy();
      this.eu.uMap.value = tex;
      this.eu.uHas.value = 1;
    }, undefined, () => { $('#earth-glmsg').hidden = false; $('#earth-glmsg').textContent = 'Earth texture missing (/orbit/res/earth-night.jpg). The globe shows its grid until the portal serves it.'; $('#earth-glmsg').style.top = '86%'; });
    const atmo = new THREE.Mesh(new THREE.SphereGeometry(1.14, 96, 64), new THREE.ShaderMaterial({ uniforms: { uColor: { value: new THREE.Color(0x8f6bff) } }, vertexShader: ATMO_VS, fragmentShader: ATMO_FS, side: THREE.BackSide, transparent: true, blending: THREE.AdditiveBlending, depthWrite: false }));
    scene.add(atmo);
    const gold = new THREE.Color(0xd9b87a), n = home.clone().normalize();
    const dot = new THREE.Mesh(new THREE.SphereGeometry(0.011, 16, 12), new THREE.MeshBasicMaterial({ color: 0xffe9c2 }));
    dot.position.copy(home).multiplyScalar(1.002);
    spin.add(dot);
    this.beaconDot = dot;
    const beamGeo = new THREE.CylinderGeometry(0.0022, 0.0022, 0.3, 8, 1, true);
    beamGeo.translate(0, 0.15, 0);
    const beam = new THREE.Mesh(beamGeo, new THREE.ShaderMaterial({ uniforms: { uColor: { value: gold } }, vertexShader: UV_VS, fragmentShader: BEAM_FS, transparent: true, blending: THREE.AdditiveBlending, depthWrite: false }));
    beam.position.copy(home);
    beam.quaternion.setFromUnitVectors(new THREE.Vector3(0, 1, 0), n);
    spin.add(beam);
    this.pulse = new THREE.Mesh(new THREE.RingGeometry(0.02, 0.025, 64), new THREE.MeshBasicMaterial({ color: gold, transparent: true, opacity: 0.8, side: THREE.DoubleSide, blending: THREE.AdditiveBlending, depthWrite: false }));
    this.pulse.position.copy(home).multiplyScalar(1.003);
    this.pulse.quaternion.setFromUnitVectors(new THREE.Vector3(0, 0, 1), n);
    spin.add(this.pulse);
    const glow = new THREE.Sprite(new THREE.SpriteMaterial({ map: glowTexture(), color: gold, transparent: true, blending: THREE.AdditiveBlending, depthWrite: false }));
    glow.position.copy(home).multiplyScalar(1.004);
    glow.scale.setScalar(0.09);
    spin.add(glow);
    const R = rng(11), N = 1400, sp = new Float32Array(N * 3);
    for (let i = 0; i < N; i++) {
      const u = R() * 2 - 1, a = R() * Math.PI * 2, rr = 40 + R() * 30, s = Math.sqrt(1 - u * u);
      sp.set([rr * s * Math.cos(a), rr * u, rr * s * Math.sin(a)], i * 3);
    }
    const sg = new THREE.BufferGeometry();
    sg.setAttribute('position', new THREE.BufferAttribute(sp, 3));
    scene.add(new THREE.Points(sg, new THREE.PointsMaterial({ color: 0xb4b6e6, size: 1.1, sizeAttenuation: false, transparent: true, opacity: 0.55, depthWrite: false })));
    this.loop = new Loop((dt, t) => this.frame(dt, t));
  },
  show() {
    if (!this.built) this.build();
    if (this.loop) this.loop.start();
    if (!this.loading && Date.now() - this.at > 120000) this.load();
  },
  hide() { if (this.loop) this.loop.stop(); $('#beacon-tag').hidden = true; },
  async load() {
    this.loading = true;
    try {
      const d = await api('/api/pipeline?all=1', { timeout: 15000 });
      this.at = Date.now();
      this.renderSide(d);
    } catch (e) {
      $('#earth-note').textContent = errText(e, 'the pipeline');
    } finally { this.loading = false; }
  },
  renderSide(d) {
    const counts = d && typeof d.counts === 'object' && d.counts ? d.counts : {};
    const cols = Array.isArray(d.columns) ? d.columns : [];
    const labelOf = (s) => (cols.find((c) => c.stage === s && c.label && c.label !== 'Top new') || {}).label || cap(String(s).replace(/_/g, ' '));
    const entries = Object.entries(counts).filter(([, v]) => isNum(v));
    const total = entries.reduce((a, [, v]) => a + v, 0);
    $('#earth-total').textContent = entries.length ? fmtNum(total) : DASH;
    setHTML($('#earth-stages'), entries.filter(([, v]) => v > 0).map(([s, v]) => `<div class="srow"><span>${esc(labelOf(s))}</span><b>${fmtNum(v)}</b></div>`).join(''));
    const leads = cols.flatMap((c) => (Array.isArray(c.leads) ? c.leads : []));
    const geo = leads.filter((l) => isNum(l.lat) && isNum(l.lon ?? l.lng));
    if (this.markers) { this.spin.remove(this.markers); this.markers.geometry.dispose(); this.markers = null; }
    if (geo.length && this.ok) {
      const p = new Float32Array(geo.length * 3);
      geo.forEach((l, i) => { const v = ll2v(l.lat, l.lon ?? l.lng, 1.004); p.set([v.x, v.y, v.z], i * 3); });
      const g = new THREE.BufferGeometry();
      g.setAttribute('position', new THREE.BufferAttribute(p, 3));
      this.markers = new THREE.Points(g, new THREE.PointsMaterial({ color: 0x8f6bff, size: 5, sizeAttenuation: false, transparent: true, opacity: 0.95, blending: THREE.AdditiveBlending, depthWrite: false }));
      this.spin.add(this.markers);
    }
    $('#earth-note').textContent = geo.length
      ? `${geo.length} lead${geo.length === 1 ? ' has' : 's have'} coordinates and ${geo.length === 1 ? 'is' : 'are'} marked on the globe.`
      : 'The pipeline has no coordinates yet, so the globe shows only the home beacon. No markers are guessed.';
  },
  frame(dt, t) {
    if (!fit(this.r, this.cam)) return;
    if (!REDUCED) this.spin.rotation.y += dt * 0.035;
    const ph = REDUCED ? 0.5 : (t * 0.45) % 1;
    this.pulse.scale.setScalar(1 + ph * 3.4);
    this.pulse.material.opacity = (1 - ph) * 0.85;
    this.controls.update(dt);
    this.r.render(this.scene, this.cam);
    const w = new THREE.Vector3();
    this.beaconDot.getWorldPosition(w);
    const facing = w.clone().normalize().dot(this.cam.position.clone().sub(w).normalize());
    const tag = $('#beacon-tag');
    if (facing > 0.12) {
      const v = w.project(this.cam), c = this.r.domElement;
      tag.style.left = ((v.x + 1) / 2) * c.clientWidth + 'px';
      tag.style.top = ((1 - v.y) / 2) * c.clientHeight + 'px';
      tag.hidden = false;
    } else tag.hidden = true;
  },
};
hooks.earth = earth;

// ============================================================ BRIEFING
const REALITY = [
  ['target', 'Target this month', 'money'], ['actual', 'Actual', 'money'], ['gap', 'Gap to target', 'money', 'hero'],
  ['days_left', 'Days left', 'n'], ['avg_deal', 'Average deal', 'money'], ['deals_needed', 'Deals needed', 'n'],
  ['calls_per_day_needed', 'Calls a day needed', 'n'], ['leads', 'Leads', 'n'], ['hot', 'Hot leads', 'n'],
  ['calls_7d', 'Calls · 7 days', 'n'], ['talks_7d', 'Talks · 7 days', 'n'], ['won_month', 'Won this month', 'n'],
];
function renderBriefingView() {
  const b = data.briefing;
  const btn = $('#b-refresh');
  btn.disabled = data.briefingLoading;
  btn.textContent = data.briefingLoading && data.briefingFresh ? 'Writing…' : 'Refresh';
  if (!data.briefingLoading) {
    if (data.briefingErr) setMsg('#b-msg', (b ? 'Showing the last briefing. ' : '') + errText(data.briefingErr, 'the briefing'), data.briefingErr.kind === 'missing' ? 'warn' : 'err', () => loadBriefing(data.briefingFresh));
    else setMsg('#b-msg', '');
  }
  if (!b) return;
  $('#b-date').textContent = str(b.date);
  const gen = timeOf(b.generated_at);
  $('#b-gen').textContent = gen ? `Generated ${gen.toLocaleString('en-US', { weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' })}` : 'Generated –';
  const chip = $('#b-cache');
  chip.hidden = typeof b.cached !== 'boolean';
  chip.textContent = b.cached ? 'Cached' : 'Fresh';
  chip.className = 'chip ' + (b.cached ? '' : 'cyan');
  $('#b-objective').textContent = str(b.objective);
  $('#b-critical').textContent = str(b.critical);
  $('#b-opportunity').textContent = str(b.opportunity);
  $('#b-warning').textContent = str(b.warning);
  const pr = Array.isArray(b.priorities) && b.priorities.length ? b.priorities : [DASH];
  setHTML($('#b-prio'), pr.map((p) => `<li>${esc(str(p))}</li>`).join(''));
  const r = b.reality && typeof b.reality === 'object' ? b.reality : {};
  const basis = Array.isArray(r.basis) ? r.basis.map(String) : [];
  const known = new Set(REALITY.map(([k]) => k).concat('basis'));
  const rows = REALITY.concat(Object.keys(r).filter((k) => !known.has(k) && isNum(r[k])).map((k) => [k, cap(k.replace(/_/g, ' ')), 'n']));
  const cells = rows.map(([k, label, kind, hero]) => {
    const lines = basis.filter((l) => new RegExp(`\\b${k}\\b`).test(l));
    const v = kind === 'money' ? fmtMoney(r[k]) : fmtNum(r[k]);
    return `<div class="rcell${kind === 'money' ? ' money' : ''}${hero ? ' hero' : ''}"><div class="micro">${esc(label)}</div><div class="rv">${esc(v)}</div>${lines.map((l) => `<div class="rb">${esc(l)}</div>`).join('')}</div>`;
  });
  if ((cells.length - 1) % 2 === 1) cells[cells.length - 1] = cells[cells.length - 1].replace('class="rcell', 'class="rcell hero');
  setHTML($('#b-reality'), cells.join(''));
  setHTML($('#b-basis'), basis.length ? basis.map((l) => `<li>${esc(l)}</li>`).join('') : `<li>${DASH}</li>`);
}
hooks.briefing = {
  show() { if (!data.briefing && !data.briefingLoading) loadBriefing(); else renderBriefingView(); },
  hide() {},
};

// ============================================================ DECISIONS (black box)
const decisions = {
  items: [], due: new Set(), at: 0, loading: false, open: new Set(), conf: 'medium',
  show() { if (!this.loading && Date.now() - this.at > 60000) this.load(); else this.render(); },
  hide() {},
  async load() {
    this.loading = true;
    if (!this.items.length) setMsg('#d-msg', 'Loading decisions…');
    try {
      const d = await api('/api/orbit/decisions', { timeout: 12000 });
      this.items = Array.isArray(d.items) ? d.items : [];
      this.due = new Set(Array.isArray(d.due) ? d.due.map(String) : []);
      this.at = Date.now();
      for (const id of this.due) this.open.add(id);
      setMsg('#d-msg', this.items.length ? '' : 'No decisions recorded yet. Write one down on the right; Rose checks it against what really happened on its review date.');
    } catch (e) {
      setMsg('#d-msg', errText(e, 'decisions'), e.kind === 'missing' ? 'warn' : 'err', () => this.load());
    } finally { this.loading = false; }
    this.render();
  },
  render() {
    railBadge('decisions', this.due.size > 0);
    const due = (x) => this.due.has(String(x.id));
    const key = (x) => (due(x) ? 0 : x.status === 'reviewed' ? 2 : 1);
    const sorted = this.items.slice().sort((a, b) => key(a) - key(b) || (key(a) === 2 ? String(b.t).localeCompare(String(a.t)) : String(a.review_on || '').localeCompare(String(b.review_on || ''))));
    $('#d-count').textContent = this.at ? `${this.items.length} recorded · ${this.due.size} due for review` : DASH;
    const list = (a) => (Array.isArray(a) && a.length ? `<ul>${a.map((x) => `<li>${esc(x)}</li>`).join('')}</ul>` : `<div>${DASH}</div>`);
    setHTML($('#d-list'), sorted.map((x) => {
      const id = String(x.id), isDue = due(x), open = this.open.has(id);
      return `<article class="glass ditem${isDue ? ' due' : ''}" data-did="${esc(id)}">
        <div class="dtop">${isDue ? '<span class="chip warn">Review due</span>' : ''}<span class="chip ${x.status === 'reviewed' ? 'ok' : 'cyan'}">${esc(x.status || 'open')}</span>
          <span class="chip">Confidence · ${esc(x.confidence || DASH)}</span><span class="micro">Review ${esc(x.review_on ? shortDate(timeOf(x.review_on)) : DASH)} · decided ${esc(shortDate(timeOf(x.t)))}</span></div>
        <h3 data-toggle="${esc(id)}">${esc(x.decision || DASH)}</h3>${x.reasoning ? `<p class="dr">${esc(x.reasoning)}</p>` : ''}
        ${open ? `<div class="dmore">
          <div><div class="micro k">Assumptions</div>${list(x.assumptions)}</div>
          <div><div class="micro k">Expected</div><div>${esc(str(x.expected))}</div></div>
          <div><div class="micro k">Alternatives</div>${list(x.alternatives)}</div>
          ${x.outcome ? `<div><div class="micro k">Outcome</div><div>${esc(x.outcome)}</div></div>` : ''}
          ${x.lesson ? `<div class="lesson"><div class="micro k">Lesson</div>${esc(x.lesson)}</div>` : ''}
          ${x.status !== 'reviewed' ? `<div class="review"><textarea rows="2" placeholder="What actually happened?" data-outcome="${esc(id)}"></textarea><div class="formrow"><span class="micro ferr" data-oerr="${esc(id)}"></span><button class="btn small primary" type="button" data-review="${esc(id)}">Record outcome</button></div></div>` : ''}
        </div>` : ''}</article>`;
    }).join(''));
  },
  async review(id) {
    const ta = $(`[data-outcome="${CSS.escape(id)}"]`);
    const outcome = ta ? ta.value.trim() : '';
    const err = $(`[data-oerr="${CSS.escape(id)}"]`);
    if (!outcome) { if (err) err.textContent = 'Write what happened first.'; return; }
    try {
      const r = await api('/api/orbit/decisions', { method: 'POST', body: { op: 'review', id, outcome }, timeout: 90000 });
      const i = this.items.findIndex((x) => String(x.id) === id);
      if (r.item && i >= 0) this.items[i] = r.item;
      this.due.delete(id);
      toast('Outcome recorded', 'ok');
      this.render();
    } catch (e) { if (err) err.textContent = e.message; }
  },
  async add(form) {
    const f = new FormData(form);
    const lines = (k) => String(f.get(k) || '').split('\n').map((s) => s.trim()).filter(Boolean);
    const body = { op: 'add', decision: String(f.get('decision') || '').trim(), reasoning: String(f.get('reasoning') || '').trim(), assumptions: lines('assumptions'),
      expected: String(f.get('expected') || '').trim(), confidence: this.conf, alternatives: lines('alternatives'), review_on: String(f.get('review_on') || '') };
    const err = $('#d-ferr');
    if (!body.decision) { err.textContent = 'Write the decision first.'; return; }
    err.textContent = '';
    try {
      const r = await api('/api/orbit/decisions', { method: 'POST', body, timeout: 20000 });
      if (r.item) this.items.unshift(r.item);
      form.reset();
      setDefaultReview();
      toast('Decision recorded', 'ok');
      setMsg('#d-msg', '');
      this.render();
    } catch (e) { err.textContent = e.message; }
  },
};
function setDefaultReview() { const d = new Date(Date.now() + 30 * 86400000); $('#d-form [name="review_on"]').value = isoDay(d); }
hooks.decisions = decisions;

// ============================================================ MEMORY
const memory = {
  q: '', kind: '', items: [], stats: null, at: 0, seq: 0, editing: null, debounce: 0,
  show() { if (Date.now() - this.at > 60000) this.load(); else this.render(); },
  hide() {},
  async load() {
    const my = ++this.seq;
    if (!this.items.length) setMsg('#mem-msg', 'Searching memory…');
    try {
      const d = await api(`/api/orbit/memory?q=${encodeURIComponent(this.q)}&kind=${encodeURIComponent(this.kind)}&limit=50`, { timeout: 12000 });
      if (my !== this.seq) return;
      this.items = Array.isArray(d.items) ? d.items : [];
      if (d.stats) this.stats = d.stats;
      this.at = Date.now();
      setMsg('#mem-msg', this.items.length ? '' : this.q || this.kind ? 'Nothing matches that search.' : 'Memory is empty.');
    } catch (e) {
      if (my !== this.seq) return;
      setMsg('#mem-msg', errText(e, 'memory'), e.kind === 'missing' ? 'warn' : 'err', () => this.load());
    }
    this.render();
  },
  render() {
    const st = this.stats || {};
    $('#mem-total').textContent = isNum(st.total) ? `${fmtNum(st.total)} memories` : '– memories';
    const kinds = Object.entries(st.by_kind || {}).filter(([, v]) => isNum(v)).sort((a, b) => b[1] - a[1]);
    setHTML($('#mem-kinds'), `<button type="button" data-kind="" class="${this.kind ? '' : 'on'}">All</button>` + kinds.map(([k, v]) => `<button type="button" data-kind="${esc(k)}" class="${this.kind === k ? 'on' : ''}">${esc(k)}<span class="cnt">${v}</span></button>`).join(''));
    setHTML($('#mem-kind-list'), kinds.map(([k]) => `<option value="${esc(k)}"></option>`).join(''));
    setHTML($('#mem-list'), this.items.map((m) => {
      const id = String(m.id);
      const imp = isNum(m.importance) ? (m.importance <= 1 ? m.importance * 5 : m.importance / 2) : null;
      const editing = this.editing === id;
      return `<div class="mem" data-mem="${esc(id)}">
        ${editing ? `<div class="edit"><textarea rows="3" data-edit="${esc(id)}">${esc(m.text)}</textarea><div class="formrow"><span class="micro ferr" data-merr="${esc(id)}"></span><button class="btn small" type="button" data-cancel>Cancel</button><button class="btn small primary" type="button" data-save="${esc(id)}">Save correction</button></div></div>` : `<div class="mtx">${esc(m.text)}</div>`}
        <div class="mm"><span class="chip cyan">${esc(m.kind || 'memory')}</span>
          ${imp !== null ? `<span class="imp" title="Importance ${esc(String(m.importance))}">${[0, 1, 2, 3, 4].map((i) => `<i class="${i < Math.round(imp) ? 'on' : ''}"></i>`).join('')}</span>` : ''}
          <span class="micro">${esc(m.source || '')}</span><span class="micro">${esc(shortDate(timeOf(m.updated || m.created)))}</span>${isNum(m.uses) ? `<span class="micro">used ${m.uses}×</span>` : ''}
          ${editing ? '' : `<span class="ma"><button class="btn small" type="button" data-correct="${esc(id)}">Correct</button><button class="btn small danger" type="button" data-forget="${esc(id)}">Forget</button></span>`}</div></div>`;
    }).join(''));
    const ta = this.editing && $(`[data-edit="${CSS.escape(this.editing)}"]`);
    if (ta && document.activeElement !== ta) { ta.focus(); ta.setSelectionRange(ta.value.length, ta.value.length); }
  },
  async save(id) {
    const ta = $(`[data-edit="${CSS.escape(id)}"]`);
    const textv = ta ? ta.value.trim() : '';
    if (!textv) return;
    try {
      await api('/api/orbit/memory', { method: 'POST', body: { op: 'correct', id: isNaN(Number(id)) ? id : Number(id), text: textv }, timeout: 15000 });
      const m = this.items.find((x) => String(x.id) === id);
      if (m) m.text = textv;
      this.editing = null;
      toast('Memory corrected', 'ok');
      this.render();
    } catch (e) { const err = $(`[data-merr="${CSS.escape(id)}"]`); if (err) err.textContent = e.message; }
  },
  async forget(id) {
    const m = this.items.find((x) => String(x.id) === id);
    if (!(await confirmBox('Forget this memory?', m ? m.text : '', { yes: 'Forget it' }))) return;
    try {
      await api('/api/orbit/memory', { method: 'POST', body: { op: 'forget', id: isNaN(Number(id)) ? id : Number(id) }, timeout: 15000 });
      this.items = this.items.filter((x) => String(x.id) !== id);
      if (this.stats && isNum(this.stats.total)) this.stats.total -= 1;
      toast('Forgotten', 'ok');
      this.render();
    } catch (e) { toast(e.message, 'err', 6000); }
  },
  async add() {
    const textv = $('#mem-text').value.trim(), kind = $('#mem-kind').value.trim() || 'fact';
    const err = $('#mem-ferr');
    if (!textv) { err.textContent = 'Write something to remember.'; return; }
    err.textContent = '';
    try {
      await api('/api/orbit/memory', { method: 'POST', body: { op: 'add', text: textv, kind }, timeout: 15000 });
      $('#mem-text').value = '';
      toast('Remembered', 'ok');
      this.load();
    } catch (e) { err.textContent = e.message; }
  },
};
hooks.memory = memory;

// ============================================================ wiring
function wire() {
  $('#rail').addEventListener('click', (e) => { const b = e.target.closest('button[data-view]'); if (b) go(b.dataset.view); });
  $('#askbtn').addEventListener('click', () => openPalette());
  $('#mute').addEventListener('click', () => { sound.muted = !sound.muted; store.set('orbit.mute', sound.muted); renderMute(); if (!sound.muted) sound.open(); });
  $('#banner-retry').addEventListener('click', async () => {
    net.hard = null; net.update(); renderStatus();
    feed.wake();
    try { await api('/api/missions', { timeout: 8000 }); } catch { /* the banner says it */ }
    if (current && hooks[current]) { hooks[current].hide(); if (hooks[current].at !== undefined) hooks[current].at = 0; hooks[current].show(); }
  });
  // frameless window: the top bar moves it, a quick second click maximizes, the edges resize it
  $('#topbar').addEventListener('mousedown', (e) => {
    if (e.button !== 0 || !desk.obj || e.target.closest('button, a, input, kbd, .status, .clock')) return;
    const now = performance.now();
    if (now - desk.lastDown < 380 && Math.abs(e.clientX - desk.lx) < 6 && Math.abs(e.clientY - desk.ly) < 6) { desk.lastDown = 0; desk.obj.toggleMaximize(); return; }
    desk.lastDown = now; desk.lx = e.clientX; desk.ly = e.clientY;
    e.preventDefault();
    desk.obj.drag();
  });
  $('#winctl').addEventListener('click', (e) => {
    const b = e.target.closest('[data-win]');
    if (!b || !desk.obj) return;
    if (b.dataset.win === 'min') desk.obj.minimize(); else if (b.dataset.win === 'max') desk.obj.toggleMaximize(); else desk.obj.close();
  });
  $('#edges').addEventListener('mousedown', (e) => { const ed = e.target.dataset.e; if (ed && e.button === 0 && desk.obj) { e.preventDefault(); desk.obj.resize(ed); } });
  // palette
  $('#pal-form').addEventListener('submit', (e) => { e.preventDefault(); const q = $('#pal-q'); const v = q.value; q.value = ''; ask(v); });
  $('#pal-modes').addEventListener('click', (e) => { const b = e.target.closest('[data-mode]'); if (!b) return; pal.mode = b.dataset.mode; store.set('orbit.mode', pal.mode); renderPalControls(); $('#pal-q').focus(); });
  $('#pal-ctx').addEventListener('input', (e) => { pal.ctx = Number(e.target.value); store.set('orbit.ctx', pal.ctx); renderPalControls(); });
  $('#palette').addEventListener('mousedown', (e) => { if (e.target.id === 'palette') closePalette(); });
  $('#pal-body').addEventListener('click', (e) => {
    const t = e.target.closest('[data-act], [data-copy], [data-retry], [data-open], [data-sugg]');
    if (!t) return;
    if (t.dataset.copy !== undefined) copyText(t.dataset.copy);
    else if (t.dataset.act) runAction(t.dataset.act);
    else if (t.dataset.open) { closePalette(); go(t.dataset.open); }
    else if (t.dataset.sugg !== undefined) openPalette(t.dataset.sugg);
    else if (t.dataset.retry) { const h = pal.hist.find((x) => x.id === t.dataset.retry); if (h) { pal.hist = pal.hist.filter((x) => x !== h); ask(h.q); } }
  });
  // missions
  $('#m-form').addEventListener('submit', async (e) => { e.preventDefault(); const i = $('#m-goal'); const v = i.value; if (!v.trim()) return; i.value = ''; if (!(await launchMission(v))) i.value = v; });
  $('#v-missions').addEventListener('click', async (e) => {
    const t = e.target.closest('[data-mid], [data-decide], [data-mact]');
    if (!t) return;
    if (t.dataset.mid) { missions.sel = t.dataset.mid; missions.detail(t.dataset.mid, true); missions.render(); return; }
    if (t.dataset.decide) {
      t.disabled = true;
      try { await api('/api/missions/decide', { method: 'POST', body: { id: t.dataset.decide, approved: t.dataset.ok === '1' }, timeout: 15000 }); toast(t.dataset.ok === '1' ? 'Approved' : 'Denied', 'ok'); }
      catch (err) { toast(err.message, 'err', 6000); }
      missions.load();
      return;
    }
    if (t.dataset.mact) {
      const act = t.dataset.mact;
      if (act === 'cancel' && !(await confirmBox('Cancel this mission?', 'Rose stops it now. A cancelled mission cannot be resumed.', { yes: 'Cancel mission' }))) return;
      try { await api('/api/missions/action', { method: 'POST', body: { action: act, id: t.dataset.id }, timeout: 15000 }); toast(act === 'cancel' ? 'Mission cancelled' : 'Mission resumed', 'ok'); }
      catch (err) { toast(err.message, 'err', 6000); }
      missions.details.delete(t.dataset.id);
      missions.load();
    }
  });
  $('#core-mission').addEventListener('click', () => go('missions'));
  // map side panel
  $('#map-side').addEventListener('click', (e) => {
    const t = e.target.closest('[data-node], [data-close], [data-askabout]');
    if (!t) return;
    if (t.dataset.node !== undefined) mapView.select(Number(t.dataset.node));
    else if (t.dataset.close !== undefined) mapView.select(-1);
    else { const n = mapView.nodes[mapView.sel]; if (n) openPalette(`What's connected to ${n.label || n.id}?`); }
  });
  // vision
  $('#vis-refresh').addEventListener('click', () => vision.load());
  $('#vis-grid').addEventListener('click', (e) => {
    const c = e.target.closest('[data-scan]');
    if (!c) return;
    const s = vision.items.find((x) => String(x.scan_id) === c.dataset.scan);
    if (s) showBig({ ...s, kind: 'scan', data: { scan_id: s.scan_id } });
  });
  $('#show').addEventListener('mousedown', (e) => { if (e.target.id === 'show' || e.target.closest('[data-close]')) closeShow(); });
  // briefing
  $('#b-refresh').addEventListener('click', () => loadBriefing(true));
  // decisions
  $('#d-conf').addEventListener('click', (e) => { const b = e.target.closest('[data-v]'); if (!b) return; decisions.conf = b.dataset.v; for (const x of $$('#d-conf button')) x.classList.toggle('on', x === b); });
  $('#d-form').addEventListener('submit', (e) => { e.preventDefault(); decisions.add(e.target); });
  $('#d-list').addEventListener('click', (e) => {
    const t = e.target.closest('[data-toggle], [data-review]');
    if (!t) return;
    if (t.dataset.review) { decisions.review(t.dataset.review); return; }
    const id = t.dataset.toggle;
    if (decisions.open.has(id)) decisions.open.delete(id); else decisions.open.add(id);
    decisions.render();
  });
  // memory
  $('#mem-q').addEventListener('input', (e) => { memory.q = e.target.value.trim(); clearTimeout(memory.debounce); memory.debounce = setTimeout(() => memory.load(), 300); });
  $('#mem-kinds').addEventListener('click', (e) => { const b = e.target.closest('[data-kind]'); if (!b) return; memory.kind = b.dataset.kind; memory.load(); });
  $('#mem-list').addEventListener('click', (e) => {
    const t = e.target.closest('[data-correct], [data-forget], [data-save], [data-cancel]');
    if (!t) return;
    if (t.dataset.correct) { memory.editing = t.dataset.correct; memory.render(); }
    else if (t.dataset.forget) memory.forget(t.dataset.forget);
    else if (t.dataset.save) memory.save(t.dataset.save);
    else { memory.editing = null; memory.render(); }
  });
  $('#mem-add').addEventListener('submit', (e) => { e.preventDefault(); memory.add(); });
  // confirm
  $('#confirm-yes').addEventListener('click', () => closeConfirm(true));
  $('#confirm-no').addEventListener('click', () => closeConfirm(false));
  $('#confirm').addEventListener('mousedown', (e) => { if (e.target.id === 'confirm') closeConfirm(false); });
  // keys: Ctrl+K / Ctrl+Space anywhere, Esc closes the top layer
  document.addEventListener('keydown', (e) => {
    if ((e.ctrlKey || e.metaKey) && !e.altKey && (e.key === 'k' || e.key === 'K' || e.code === 'Space')) {
      e.preventDefault();
      if (pal.open) closePalette(); else openPalette();
      return;
    }
    if (e.key !== 'Escape') return;
    if (!$('#confirm').hidden) closeConfirm(false);
    else if (!$('#show').hidden) closeShow();
    else if (pal.open) closePalette();
    else if (memory.editing) { memory.editing = null; memory.render(); }
    else if (current === 'map' && mapView.sel >= 0) mapView.select(-1);
  });
  document.addEventListener('visibilitychange', () => {
    if (!current || !hooks[current]) return;
    if (document.hidden) hooks[current].hide(); else hooks[current].show();
  });
}

function tickClock() {
  const d = new Date();
  $('#clock-t').textContent = d.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit', second: '2-digit' });
  $('#clock-d').textContent = d.toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric' });
  if (d.getSeconds() === 0 && current === 'core') renderCoreDate();
}

// ============================================================ DEMO DATA (?demo=1 only, for screenshots; never the default)
const demo = {
  feedCalls: 0, feedId: 10, missionStarted: Date.now(),
  async route(method, path, body, as) {
    const [p, q] = path.split('?');
    const params = new URLSearchParams(q || '');
    if (p === '/api/orbit/feed') return this.feed();
    await sleep(p === '/api/orbit/think' ? 1900 : p === '/api/orbit/briefing' && params.get('fresh') ? 2400 : 150 + Math.random() * 220);
    switch (p) {
      case '/api/orbit/briefing': return this.briefing();
      case '/api/missions': return this.missions();
      case '/api/orbit/mission': return method === 'POST' ? { ok: true, id: 'demo' + Math.random().toString(16).slice(2, 6) } : this.missionDetail(params.get('id'));
      case '/api/missions/decide': case '/api/missions/action': return { ok: true };
      case '/api/orbit/graph': return this.graph();
      case '/api/orbit/scans': return { items: this.scans() };
      case '/api/orbit/scan.jpg': return this.image(params.get('id'));
      case '/api/pipeline': return this.pipeline();
      case '/api/orbit/think': return this.think(body);
      case '/api/orbit/decisions':
        if (method === 'POST' && body.op === 'review') return { ok: true, item: { ...this.decisionsList().find((x) => x.id === body.id), outcome: body.outcome, lesson: 'Sample lesson: the outcome is compared with the assumptions here.', status: 'reviewed' } };
        if (method === 'POST') return { ok: true, item: { ...body, id: 'dn' + Date.now(), t: new Date().toISOString(), status: 'open', outcome: '', lesson: '' } };
        return { items: this.decisionsList(), due: ['dc1'] };
      case '/api/orbit/memory':
        if (method === 'POST') return { ok: true, id: 99 };
        return this.memory(params.get('q') || '', params.get('kind') || '');
      default: throw new ApiError('missing', `Demo has no sample for ${p}.`, 404);
    }
  },
  iso(minAgo) { return new Date(Date.now() - minAgo * 60000).toISOString().slice(0, 19); },
  async feed() {
    const now = Date.now() / 1000;
    if (this.feedCalls++ === 0) {
      return { now, items: [
        { id: 1, t: now - 840, kind: 'scan', title: 'Example Tire & Lube storefront', from: 'iphone', data: { scan_id: 's_demo_1' } },
        { id: 2, t: now - 520, kind: 'capture', title: 'Idea: a $49/mo care plan for trades', from: 'iphone', data: {} },
        { id: 3, t: now - 180, kind: 'mission', title: 'Mission running: Find 10 Roseburg trades without a website', from: 'desktop', data: {} },
      ] };
    }
    await sleep(22000);
    const pool = [
      { kind: 'think', title: 'Asked: who should I call first today?', from: 'iphone' },
      { kind: 'scan', title: 'Menu board, Cedar Hollow Bakery', from: 'iphone', data: { scan_id: 's_demo_3' } },
      { kind: 'decision', title: 'Recorded: try calls before noon for a week', from: 'iphone' },
    ];
    const it = pool[this.feedCalls % pool.length];
    return { now: Date.now() / 1000, items: [{ id: ++this.feedId, t: Date.now() / 1000, data: {}, ...it }] };
  },
  briefing() {
    const d = new Date();
    return {
      date: d.toLocaleDateString('en-US', { weekday: 'long', month: 'long', day: 'numeric' }),
      objective: 'Book two website discovery calls with Roseburg trades before Monday.',
      critical: 'Seven follow-ups are overdue. The oldest lead has been cold for nine days.',
      opportunity: 'Three auto shops in Sutherlin have strong reviews and no website. Each one scores above 80.',
      warning: 'No calls are logged in the last 7 days. At this pace the month ends $2,100 short.',
      priorities: ['Call the three hottest leads before noon', 'Send the Example Tire & Lube mockup', 'Log every call in the tracker the same hour'],
      reality: { target: 3000, actual: 900, gap: 2100, days_left: 4, leads: 41, hot: 6, calls_7d: 0, talks_7d: 1, won_month: 1, avg_deal: 900, deals_needed: 3, calls_per_day_needed: 9,
        basis: ['target from the monthly goal (sample)', 'actual from payments received this month (sample)', 'gap = target − actual', 'avg_deal from won deals or the $900 starter price',
          'deals_needed = gap ÷ avg_deal, rounded up', 'calls_per_day_needed assumes 1 deal per 12 calls over days_left (sample rate)', 'leads and hot from the pipeline tracker', 'calls_7d and talks_7d from the call log', 'won_month from deals marked won this month'] },
      generated_at: new Date(d.getFullYear(), d.getMonth(), d.getDate(), 7, 0).toISOString().slice(0, 19), cached: true,
    };
  },
  activeMission() {
    const mins = (Date.now() - this.missionStarted) / 60000;
    const st = (i) => (i < 2 ? 'done' : i === 2 ? 'running' : 'pending');
    return { id: 'd3m0a1f2', title: 'Find 10 Roseburg trades without a website', goal: 'Find 10 trades businesses in Roseburg with no website, rank them by opportunity and draft a first-touch text for the top three.',
      status: 'running', error: null, created: this.iso(38 + mins), usage: {},
      steps: ['Pull Roseburg trades from the lead tracker and OpenStreetMap', 'Check each one for a website or a Facebook page', 'Score the ones without a site (reviews, age, category)', 'Draft a first-touch text for the top three', 'Verify the list and write the summary']
        .map((title, i) => ({ n: i + 1, title, status: st(i), attempts: 1 })),
      events: [[36, 'mission_started', 'Mission received from the desk'], [35, 'plan_ready', 'Plan: 5 steps'], [31, 'step_done', 'Step 1 done: 27 trades found'], [22, 'step_done', 'Step 2 done: 11 have no website'],
        [21, 'step_started', 'Step 3: scoring 11 businesses'], [4, 'approval_requested', 'Needs your OK: add 3 leads to the pipeline']].map(([m, kind, text]) => ({ ts: this.iso(m), kind, text })) };
  },
  missions() {
    const a = this.activeMission();
    return {
      active: [a],
      approvals: [{ id: 'ap7', mission_id: a.id, title: a.title, summary: 'Add 3 sample leads to the pipeline tracker', risk: 'low', created: this.iso(4), expires: this.iso(-26) }],
      recent: [
        { id: a.id, title: a.title, goal: a.goal, status: 'running', created: a.created, steps_total: 5, steps_done: 2, approvals_pending: 1 },
        { id: 'b81c44e0', title: 'Audit the agency site for slow pages', goal: 'Find the three slowest pages on the agency site and say why.', status: 'done', created: this.iso(1500), steps_total: 4, steps_done: 4, result_path: 'data\\missions\\b81c44e0\\result.md' },
        { id: '6f0e9a13', title: 'Price check: five local web designers', goal: 'Compare what five local designers charge for a small business site.', status: 'failed', error: 'Two of the five sites blocked automated visits (sample).', created: this.iso(2900), steps_total: 4, steps_done: 2 },
        { id: '19aa07c3', title: 'Draft the December promo post', goal: 'Draft a short post for the December website promo.', status: 'cancelled', created: this.iso(4300), steps_total: 3, steps_done: 1 },
      ],
      say: 'One mission running (sample).',
    };
  },
  missionDetail(id) {
    const m = this.missions().recent.find((x) => x.id === id) || this.missions().recent[1];
    const n = m.steps_total || 3;
    return { ...m, steps: Array.from({ length: n }, (_, i) => ({ n: i + 1, title: ['Open the pages and time them', 'Read what slows each one down', 'Rank the fixes by effort', 'Write the summary'][i % 4], status: i < (m.steps_done || 0) ? 'done' : m.status === 'failed' && i === (m.steps_done || 0) ? 'failed' : 'pending', attempts: 1,
      result: i < (m.steps_done || 0) ? 'Sample result: the step finished and wrote its notes here.' : '' })),
      events: [{ ts: m.created, kind: 'mission_started', text: 'Mission received' }, { ts: m.created, kind: 'plan_ready', text: `Plan: ${n} steps` }, { ts: m.created, kind: m.status, text: `Mission ${m.status} (sample)` }] };
  },
  graph() {
    const R = rng(42);
    const names = {
      project: ['Agency website', 'Mobile app', 'Voice assistant', 'Site builder', 'Clip channel', 'Call sprint', 'Lead scoring', 'Money tracker'],
      business: ['Example Tire & Lube', 'Cedar Hollow Bakery', 'Riverbend Plumbing', 'North Bank Roofing', 'Oak Street Barbers', 'Valley Auto Glass', 'Hilltop Dental', 'Green Acre Lawn', 'Bright Smile Cleaning', 'Summit Electric', 'Mill Pond Cafe', 'Pine Ridge Vet', 'Iron Horse Gym', 'Coastal Paws Grooming', 'Twin Oaks Florist', 'Blue Heron Books'],
      person: ['Sample owner A', 'Sample owner B', 'Partner (designer)', 'Partner (calls)', 'Accountant', 'Sample client C', 'Sample client D', 'Mentor', 'Printer contact', 'Chamber contact', 'Sample client E', 'Sample client F'],
      idea: ['$49/mo care plan', 'Before/after mockups', 'Google review kit', 'Walk-in pitch card', 'Menu QR pages', 'Seasonal promo pages', 'Referral bonus', 'Same-day landing page', 'Call before noon', 'Trades bundle', 'Photo day offer', 'SEO check-up', 'Map pin cleanup', 'Booking button'],
      decision: ['$900 starter price', 'Stripe only', 'No paid ads yet', 'Trades first', 'Weekly review Sundays', 'Calls over texts'],
      lead: Array.from({ length: 22 }, (_, i) => `Sample lead ${String(i + 1).padStart(2, '0')}`),
      mission: ['Find 10 trades without a site', 'Audit agency site speed', 'Price check designers', 'Draft December promo', 'Score Sutherlin shops', 'Clean the pipeline'],
      fact: ['Roseburg has ~24k people', 'Trades answer before 9 am', 'Most leads found via maps', 'Avg deal $900 (sample)', 'Stripe fee 2.9%', 'Hosting $0 on the PC', 'Partners split 50/50', 'Calls convert 2× texts (sample)'],
    };
    const nodes = [];
    for (const [kind, list] of Object.entries(names)) list.forEach((label, i) => nodes.push({ id: `${kind[0]}${i}`, label, kind, weight: Math.round((0.2 + R() * 0.8) * 100) / 100 }));
    const edges = [], seen = new Set();
    const link = (a, b, why) => { const k = a < b ? a + b : b + a; if (a === b || seen.has(k)) return; seen.add(k); edges.push({ a, b, why }); };
    const of = (k) => nodes.filter((n) => n.kind === k);
    of('lead').forEach((n, i) => { link(n.id, of('business')[i % 16].id, 'same business'); if (R() < 0.6) link(n.id, of('mission')[i % 6].id, 'found by this mission'); if (R() < 0.4) link(n.id, of('idea')[Math.floor(R() * 14)].id, 'shared: website, roseburg'); });
    of('business').forEach((n, i) => { link(n.id, of('person')[i % 12].id, 'owner'); if (R() < 0.5) link(n.id, of('project')[i % 8].id, 'shared: website'); });
    of('idea').forEach((n, i) => { link(n.id, of('project')[Math.floor(R() * 8)].id, 'shared: pricing, plan'); if (R() < 0.5) link(n.id, of('decision')[i % 6].id, 'decided from this'); });
    of('decision').forEach((n, i) => { link(n.id, of('fact')[i % 8].id, 'assumption'); link(n.id, of('project')[i % 8].id, 'applies to'); });
    of('fact').forEach((n, i) => { if (R() < 0.6) link(n.id, of('idea')[Math.floor(R() * 14)].id, 'shared: calls, trades'); });
    of('mission').forEach((n, i) => link(n.id, of('project')[i % 8].id, 'part of'));
    return { nodes, edges };
  },
  scans() {
    return [
      { scan_id: 's_demo_1', t: Date.now() / 1000 - 840, title: 'Example Tire & Lube storefront', category: 'business', mode: 'biz', answer: 'An auto shop with a hand-painted sign. No website on the door or the window.',
        claims: [{ text: 'No website is printed on the sign or the door.', truth: 'verified' }, { text: 'Open since about 1998, per the sign.', truth: 'corroborated', source: 'sign + county record (sample)' }, { text: 'Probably family-owned.', truth: 'inference' }],
        biz: { name: 'Example Tire & Lube', category: 'auto repair', score: 84, website: '', phone: '(541) 555-0142', lead: true } },
      { scan_id: 's_demo_2', t: Date.now() / 1000 - 3700, title: 'Dell OptiPlex 7040 (likely)', category: 'computer', mode: 'identify', answer: 'A small-form-factor office PC. The service tag sticker is readable.',
        claims: [{ text: 'Model printed on the front panel: OptiPlex.', truth: 'verified' }, { text: 'Generation from the port layout.', truth: 'estimate' }] },
      { scan_id: 's_demo_3', t: Date.now() / 1000 - 7400, title: 'Menu board, Cedar Hollow Bakery', category: 'menu', mode: 'read', answer: 'Twelve items, from $2.50 to $9.00. A website would let them post this board.',
        claims: [{ text: 'Twelve items are listed.', truth: 'verified' }, { text: 'Prices change seasonally.', truth: 'unknown' }] },
      { scan_id: 's_demo_4', t: Date.now() / 1000 - 26000, title: 'Router setup steps', category: 'guide', mode: 'guide', answer: 'Four steps to reset the router and set a new admin password.',
        claims: [{ text: 'The reset button is on the back.', truth: 'verified' }, { text: 'Default password on the label.', truth: 'corroborated', source: 'label + manual (sample)' }] },
    ];
  },
  image(id) {
    const hues = { s_demo_1: 28, s_demo_2: 205, s_demo_3: 340, s_demo_4: 160 };
    const h = hues[id] ?? 200, c = document.createElement('canvas');
    c.width = 960; c.height = 600;
    const g = c.getContext('2d');
    const grd = g.createLinearGradient(0, 0, 960, 600);
    grd.addColorStop(0, `hsl(${h} 35% 16%)`); grd.addColorStop(1, `hsl(${h + 30} 40% 6%)`);
    g.fillStyle = grd; g.fillRect(0, 0, 960, 600);
    g.strokeStyle = `hsla(${h} 70% 70% / .12)`; g.lineWidth = 1;
    for (let x = 0; x < 960; x += 48) { g.beginPath(); g.moveTo(x, 0); g.lineTo(x, 600); g.stroke(); }
    for (let y = 0; y < 600; y += 48) { g.beginPath(); g.moveTo(0, y); g.lineTo(960, y); g.stroke(); }
    g.fillStyle = `hsla(${h} 60% 60% / .22)`; g.fillRect(250, 170, 460, 260);
    g.strokeStyle = 'rgba(143,107,255,.85)'; g.lineWidth = 3; g.strokeRect(250, 170, 460, 260);
    g.fillStyle = 'rgba(255,255,255,.9)'; g.font = '600 26px Consolas, monospace'; g.textAlign = 'center';
    g.fillText('SAMPLE SCAN', 480, 290); g.font = '400 18px Consolas, monospace'; g.fillStyle = 'rgba(255,255,255,.6)'; g.fillText('demo image, not a photo', 480, 325);
    return new Promise((res) => c.toBlob((b) => res(b), 'image/jpeg', 0.86));
  },
  pipeline() {
    const towns = [['Sample lead 01', 43.3826, -123.3159], ['Sample lead 02', 43.0076, -123.2925], ['Sample lead 03', 42.9351, -123.2862], ['Sample lead 04', 43.2443, -123.4185], ['Sample lead 05', 43.6687, -123.3054]];
    return { columns: [{ stage: 'new', label: 'Top new', leads: towns.map(([name, lat, lon]) => ({ name, lat, lon, stage: 'new' })) }, { stage: 'contacted', label: 'Contacted', leads: [] }, { stage: 'talking', label: 'Talking', leads: [] }, { stage: 'proposal', label: 'Proposal sent', leads: [] }, { stage: 'won', label: 'Won', leads: [] }],
      counts: { new: 24, researched: 6, contacted: 5, talking: 3, proposal: 2, won: 1, lost: 0 }, hot: [] };
  },
  think(body) {
    return { ok: true, mode: body && body.mode !== 'auto' ? body.mode : 'executive', seconds: 3.8,
      answer: 'Call Example Tire & Lube first. It scores 84, has no website, and the owner picked up last time.',
      detail: 'Two of your three hot leads went quiet after a text. In this sample week, calls before noon worked better for trades.',
      claims: [{ text: 'Example Tire & Lube has no website.', truth: 'verified', source: 'Vision scan, 14 min ago (sample)' }, { text: 'Its opportunity score is 84.', truth: 'corroborated', source: 'Scout + pipeline (sample)' },
        { text: 'A call converts about twice as well as a text here.', truth: 'estimate' }, { text: 'The owner is likely the one answering the phone.', truth: 'inference' }, { text: 'Whether they already have a designer lined up.', truth: 'unknown' }],
      actions: [{ kind: 'call', label: 'Call Example Tire & Lube', payload: { phone: '+15415550142', name: 'Example Tire & Lube' }, level: 2 },
        { kind: 'mission', label: 'Draft the pitch as a mission', payload: { goal: 'Draft a three-line pitch for Example Tire & Lube' }, level: 1 },
        { kind: 'open', label: 'Open Vision', payload: { screen: 'vision' }, level: 0 }, { kind: 'xray', label: 'X-ray', payload: { url: 'https://example.com', name: 'Example Tire & Lube' }, level: 0 }],
      activity: ['Searched memory: 6 matches', 'Read the pipeline: 41 leads', 'Read 1 Vision scan', 'Claude (sonnet) answered in 3.8 s'] };
  },
  decisionsList() {
    const day = (n) => isoDay(new Date(Date.now() + n * 86400000));
    return [
      { id: 'dc1', t: this.iso(60 * 24 * 31), decision: 'Charge $900 setup for the starter website', reasoning: 'Local trades compare against $500 to $2,400 quotes. $900 is easy to say yes to.', assumptions: ['Most trades want a site live within a week', 'A $900 price closes faster than $1,500'], expected: 'Two deals in the first month', confidence: 'medium', alternatives: ['$1,500 with a year of hosting', '$500 template site'], review_on: day(-1), outcome: '', lesson: '', status: 'open' },
      { id: 'dc2', t: this.iso(60 * 24 * 6), decision: 'Make calls before noon for one week', reasoning: 'Trades are on job sites in the afternoon.', assumptions: ['Owners answer early'], expected: 'Twice the pickup rate', confidence: 'high', alternatives: ['Texts first'], review_on: day(8), outcome: '', lesson: '', status: 'open' },
      { id: 'dc3', t: this.iso(60 * 24 * 50), decision: 'Take payments through Stripe only', reasoning: 'One place to reconcile.', assumptions: ['Clients are fine paying by card'], expected: 'No payment friction', confidence: 'high', alternatives: ['Venmo', 'Cash App'], review_on: day(-20), outcome: 'Both clients paid by card the same day.', lesson: 'The assumption held: card payment caused no friction (sample).', status: 'reviewed' },
    ];
  },
  memory(q, kind) {
    const items = [
      ['Prefers short answers with one clear next step.', 'preference', 'chat', 0.8, 14], ['Starter website price is $900 setup (sample).', 'fact', 'decision', 0.9, 22],
      ['Trades pick up the phone more before 9 am.', 'lesson', 'call log', 0.7, 6], ['Partner handles cold calls on weekdays.', 'person', 'chat', 0.6, 4],
      ['Example Tire & Lube: owner answers the shop phone.', 'business', 'Vision scan', 0.5, 2], ['Never send outreach without approval.', 'preference', 'rules', 1, 31],
      ['Hosting runs on the home PC; the cost is $0 a month.', 'fact', 'notes', 0.4, 3], ['A before/after mockup closes better than a price sheet.', 'lesson', 'deal notes', 0.75, 5],
      ['Weekly review happens on Sundays.', 'preference', 'calendar', 0.5, 7], ['Roseburg Chamber has a new-member list (sample).', 'fact', 'web', 0.3, 1],
    ].map(([text, k, source, importance, uses], i) => ({ id: i + 1, text, kind: k, source, importance, uses, created: this.iso(60 * 24 * (i * 3 + 1)), updated: this.iso(60 * 24 * i) }));
    const hit = items.filter((m) => (!kind || m.kind === kind) && (!q || m.text.toLowerCase().includes(q.toLowerCase())));
    const by = {};
    items.forEach((m) => { by[m.kind] = (by[m.kind] || 0) + 1; });
    return { items: hit, stats: { total: items.length, by_kind: by } };
  },
};

// ============================================================ boot
function boot() {
  wire();
  renderMute();
  renderStatus();
  tickClock();
  setInterval(tickClock, 1000);
  setInterval(renderCoreState, 250);
  renderCoreDate();
  setDefaultReview();
  if (DEMO) { $('#demo-mark').hidden = false; net.update(); }
  else if (!KEY) net.fail('nokey');
  bindDesk();
  const saved = store.get('orbit.view', 'core');
  go(VIEWS.includes(START_VIEW) ? START_VIEW : VIEWS.includes(saved) ? saved : 'core');
  if (current !== 'core') { loadBriefing(); missions.load(); }
  feed.start();
  window.ORBIT_READY = true;
  if (DEMO) window.__orbit = { go, openPalette, ask, showBig, mapView, vision };   // screenshot automation only
}
boot();
