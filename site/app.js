// The notch: its outline and springs are ports of NotchShape.swift and Motion.swift from the app.
document.documentElement.classList.add("js");
const $ = (s, el = document) => el.querySelector(s), $$ = (s, el = document) => [...el.querySelectorAll(s)];
const notch = $(".notch"), path = $(".shape path"), inside = $(".inside"), reopen = $(".reopen");
const still = matchMedia("(prefers-reduced-motion: reduce)"), narrow = matchMedia("(max-width: 899px)");

function outline(side, progress, spread) {
  const [length, depth] = side === "left" ? [284, 320] : [320, 284];
  if (progress <= 0.001) return "";
  const d = depth * progress, l = Math.max(8, length * (0.3 + 0.7 * Math.max(0, spread)) / 2);
  const e = Math.min(16, d / 2), k = Math.min(38, d / 2, l), c = k * 0.3;
  // u runs along the edge from its middle, w runs inward from the edge.
  const p = (u, w) => (side === "left" ? [w, 142 + u] : [160 + u, 284 - w]).map((n) => n.toFixed(2)).join(" ");
  return `M${p(-l - e, 0)}Q${p(-l, 0)} ${p(-l, e)}L${p(-l, d - k)}C${p(-l, d - c)} ${p(-l + c, d)} ${p(-l + k, d)}` +
    `L${p(l - k, d)}C${p(l - c, d)} ${p(l, d - c)} ${p(l, d - k)}L${p(l, e)}Q${p(l, 0)} ${p(l + e, 0)}Z`;
}

const spring = () => ({ value: 0, velocity: 0, target: 0, stiffness: 260, damping: 24 });
const open = spring(), wide = spring();
let frame = 0, last = 0, dragging = false;

function step(s, dt) {
  for (let left = Math.min(dt, 0.05); left > 0;) {
    const h = Math.min(left, 1 / 240);
    s.velocity += ((s.target - s.value) * s.stiffness - s.velocity * s.damping) * h;
    s.value += s.velocity * h;
    left -= h;
  }
  const rest = Math.abs(s.target - s.value) < 0.0005 && Math.abs(s.velocity) < 0.005;
  if (rest) { s.value = s.target; s.velocity = 0; }
  return rest;
}

function draw() {
  const d = outline(narrow.matches ? "bottom" : "left", Math.max(0, open.value), wide.value);
  path.setAttribute("d", d);
  inside.style.clipPath = d ? `path("${d}")` : "inset(50%)";
  inside.style.opacity = Math.min(1, Math.max(0, (open.value - 0.35) / 0.55));
  notch.classList.toggle("open", open.target === 1);
  notch.classList.toggle("shut", open.value <= 0.001 && open.target === 0);
}

function tick(now) {
  const dt = (now - last) / 1000;
  last = now;
  const rest = [step(open, dt), step(wide, dt)].every(Boolean);
  draw();
  frame = rest || dragging ? 0 : requestAnimationFrame(tick);
}

function settle(to) {
  const ratio = to ? [0.74, 0.8] : [1, 1];
  [open, wide].forEach((s, i) => {
    s.target = to;
    s.stiffness = [260, 182][i];
    s.damping = 2 * ratio[i] * Math.sqrt(s.stiffness);
    if (still.matches) { s.value = to; s.velocity = 0; }
  });
  if (still.matches) return draw();
  if (!frame) { last = performance.now(); frame = requestAnimationFrame(tick); }
}

function fit() {
  const w = innerWidth, h = innerHeight;
  const s = narrow.matches ? Math.min((w - 40) / 320, h * 0.42 / 284, 1.5) : Math.max(0.9, Math.min(w * 0.42 / 320, h * 0.62 / 316, 1.75));
  document.documentElement.style.setProperty("--scale", s.toFixed(3));
  draw();
}

// Which panel shows, and whether the notch is out at all.
let stage = null, dismissed = false;
const bars = { ask: "claude", prs: "github" };

function show(name) {
  $$(".panel").forEach((p) => { p.hidden = p.id !== `p-${name}`; });
  $$(".bar button").forEach((b) => b.toggleAttribute("aria-current", b.dataset.tab === (bars[name] ?? name)));
  $$(".bar [aria-current]").forEach((b) => b.setAttribute("aria-current", "true"));
  $$(".picks button").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.pick === name)));
  if (name === "github") push();
  name === "find" ? demo() : clearTimeout(typing);
}

function update() {
  const out = !!stage && !dismissed;
  reopen.hidden = !stage || !dismissed;
  settle(out ? 1 : 0);
}

function dismiss() { dismissed = true; update(); if (notch.contains(document.activeElement)) reopen.focus(); }
reopen.addEventListener("click", () => { dismissed = false; update(); notch.classList.remove("shut"); $(".bar [aria-current]").focus({ preventScroll: true }); });

const watcher = new IntersectionObserver((entries) => {
  for (const { target, isIntersecting } of entries) {
    if (isIntersecting && target !== stage) {
      stage = target; dismissed = false; show(target.dataset.show); update();
    } else if (!isIntersecting && target === stage) { stage = null; update(); }
  }
}, { rootMargin: "-50% 0px -50% 0px" });
$$(".stage").forEach((s) => watcher.observe(s));

$$(".bar button").forEach((b) => b.addEventListener("click", () => show(b.dataset.tab)));
$$("[data-go]").forEach((b) => b.addEventListener("click", () => { show(b.dataset.go); $(`#p-${b.dataset.go} button`)?.focus({ preventScroll: true }); }));
$$(".picks button").forEach((b) => ["click", "pointerenter"].forEach((e) => b.addEventListener(e, () => show(b.dataset.pick))));
addEventListener("keydown", (e) => {
  if (e.key === "Escape" && stage && !dismissed) return dismiss();
  if (notch.contains(e.target) && !e.target.matches("input, textarea") && /^[1-8]$/.test(e.key)) $$(".bar button")[e.key - 1].click();
});

// Swipe it: two fingers on a trackpad, or drag it with a pointer.
let start = null, swiped = 0;
notch.addEventListener("wheel", (e) => {
  if (Math.abs(e.deltaX) <= Math.abs(e.deltaY)) return;
  e.preventDefault();
  swiped = Math.max(0, swiped + e.deltaX);
  if (swiped > 90 && !narrow.matches) { swiped = 0; dismiss(); }
}, { passive: false });
notch.addEventListener("pointerdown", (e) => {
  if (e.target.closest("button, input, textarea, code")) return;
  start = { at: narrow.matches ? -e.clientY : e.clientX, t: e.timeStamp, id: e.pointerId, value: open.value };
});
addEventListener("pointermove", (e) => {
  if (!start || e.pointerId !== start.id) return;
  const at = narrow.matches ? -e.clientY : e.clientX, size = notch.getBoundingClientRect()[narrow.matches ? "height" : "width"];
  const moved = (at - start.at) / size;
  if (!dragging && Math.abs(moved) < 0.02) return;
  dragging = true;
  getSelection()?.removeAllRanges();
  const next = start.value + moved;
  open.velocity = (next - open.value) / Math.max(0.008, (e.timeStamp - (start.last ?? start.t)) / 1000);
  start.last = e.timeStamp;
  open.value = Math.max(0, next > 1 ? 1 + (next - 1) * 0.2 : next);
  wide.value = Math.min(1, open.value);
  draw();
});
const lift = () => {
  if (dragging) { dragging = false; open.value + open.velocity * 0.12 > 0.5 ? update() : dismiss(); }
  start = null;
};
["pointerup", "pointercancel"].forEach((e) => addEventListener(e, lift));

// Small working parts.
const setBar = (el, share) => el.style.setProperty("--v", `${(share * 100).toFixed(1)}%`);
$$("[data-answer]").forEach((b) => b.addEventListener("click", () => {
  $("#waiting").hidden = true; $("#allowed").hidden = false; show("claude"); $(".bar [aria-current]").focus({ preventScroll: true });
}));

let pushTimer = 0, left = 70;
const steps = ["Integration tests", "Build the app", "Upload the build"];
function push() {
  if (pushTimer || left <= 0) return;
  pushTimer = setInterval(() => {
    if ($("#p-github").hidden || document.hidden) return;
    left = Math.max(0, left - 1.4);
    const done = left <= 0, s = Math.ceil(left);
    setBar($("#push-bar"), 1 - left / 184);
    $("#push-mark").textContent = done ? "✓" : "○";
    $("#push-left").textContent = done ? "now" : s >= 60 ? `1m ${s - 60}s left` : `${s}s left`;
    $("#push-step").textContent = done ? "All checks passed" : steps[Math.min(2, Math.floor((70 - left) / 24))];
    $("#push-jobs").textContent = done ? "8 jobs" : `${5 + Math.min(2, Math.floor((70 - left) / 24))} of 8 jobs done`;
    if (done) clearInterval(pushTimer);
  }, 200);
}

let focusLeft = 18 * 60 + 24, song = 108;
const clock = (s) => `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
const pause = $("#pause"), play = $("#play");
pause.addEventListener("click", () => { pause.textContent = pause.textContent === "Pause" ? "Resume" : "Pause"; });
play.addEventListener("click", () => play.setAttribute("aria-label", play.getAttribute("aria-label") === "Pause" ? "Play" : "Pause"));
setInterval(() => {
  if (pause.textContent === "Pause" && focusLeft > 0) { $("#clock").textContent = clock(--focusLeft); setBar($("#clock-bar"), 1 - focusLeft / 1500); }
  if (play.getAttribute("aria-label") === "Pause") { song = (song + 1) % 232; $("#song-at").textContent = clock(song); setBar($("#song-bar"), song / 232); }
}, 1000);
$("#clear").addEventListener("click", (e) => { $(".files").hidden = e.target.hidden = true; $("#shelf-count").textContent = "No files"; $("#shelf-empty").hidden = false; });
$$("[data-stop]").forEach((b) => b.addEventListener("click", () => { b.closest(".row").remove(); }));

const cmd = $("#cmd"), copy = $("#copy");
copy.addEventListener("click", async () => {
  try { await navigator.clipboard.writeText(cmd.textContent); copy.textContent = "Copied"; } catch { getSelection().selectAllChildren(cmd); copy.textContent = "Press ⌘C"; }
  setTimeout(() => { copy.textContent = "Copy"; }, 2000);
});

// Find: a small list to search, plus one-step sums.
const q = $("#q"), hits = $("#hits");
const things = [["Figma", "App"], ["Safari", "App"], ["Terminal", "App"], ["#128 Add retry to uploads", "Your review"], ["#97 Move cart to the new store", "Conflicts"], ["retry.swift", "uploads"],
  ["invoice.pdf", "Downloads"], ["Fix the login test", "Agent"], ["Left half", "Window"], ["Right half", "Window"], ["Top left quarter", "Window"], ["Bottom left quarter", "Window"], ["Move window left", "Window"],
  ["Clipboard history", "List"], ["Emoji and symbols", "List"], ["Copy text from the screen", "Command"], ["Pick a color", "Command"], ["Wi-Fi", "Settings"]];

function sum(text) {
  const m = text.match(/^\s*(-?[\d.]+)\s*(%\s*of|[-+*x×/÷])\s*(-?[\d.]+)\s*$/i);
  if (!m) return null;
  const a = Number(m[1]), b = Number(m[3]);
  const r = { "+": a + b, "-": a - b, "*": a * b, x: a * b, "×": a * b, "/": a / b, "÷": a / b }[m[2].toLowerCase()] ?? a * b / 100;
  return Number.isFinite(r) ? String(Number(r.toPrecision(12))) : null;
}

function search() {
  const text = q.value.trim(), answer = sum(text);
  const found = !text ? [] : answer !== null ? [[answer, "Copy"]] : things.filter(([t, d]) => `${t} ${d}`.toLowerCase().includes(text.toLowerCase())).slice(0, 3);
  hits.replaceChildren(...(text ? [...found, [`Google: ${text}`, "Web"]] : []).map((row) => {
    const li = document.createElement("li");
    li.append(...row.map((t) => Object.assign(document.createElement("span"), { textContent: t })));
    return li;
  }));
}
q.addEventListener("input", search);

let typing = 0, touched = false;
q.addEventListener("focus", () => { if (!touched) { touched = true; clearTimeout(typing); q.value = ""; search(); } });
function demo() {
  clearTimeout(typing);
  if (touched) return;
  const words = ["retry", "left", "15% of 80"];
  if (still.matches) { q.value = words[2]; return search(); }
  let w = 0, n = 0;
  (function next() {
    q.value = words[w].slice(0, n); search();
    const whole = n === words[w].length;
    if (whole) { w = (w + 1) % words.length; n = 0; } else n++;
    typing = setTimeout(next, whole ? 2200 : 95);
  })();
}

console.assert(sum("15% of 80") === "12" && sum("12*7") === "84" && sum("0.1+0.2") === "0.3" && sum("1/0") === null && sum("left") === null, "sums");
narrow.addEventListener("change", fit);
addEventListener("resize", fit);
fit();
