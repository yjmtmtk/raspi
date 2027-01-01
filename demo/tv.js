// テレビの画面の見本。導入中の文字の画面、使い方のページ、設定ページ (本物の HTML)、電源の確認を出す
const { turnOn } = (() => {
const $ = id => document.getElementById(id);
const make = (tag, more, ...kids) => { const e = Object.assign(document.createElement(tag), more); e.append(...kids); return e; };
const ORDER = ["ja", "en", "ko", "zh-Hans", "zh-Hant"];
const NAME = "kiosk-1a2b3c", IP = "192.168.1.23";

let S = null, whole = true, turn = 0, now = "", backs = [], menu = null, volTimer, frame = null;

const POWER = {
  title: "電源を切りますか？",
  items: ["やめる（10 秒で閉じます）", "電源を切る（ボタン長押しでも切れます）"],
};
const t = ja => TV.words[S.lang]?.[ja] || ja;

function text(title, ...lines) {
  const ssh = S.ssh === "y" ? `ssh pi@${NAME}.local   (or ${IP})` : "";
  const width = (S.rotate % 180 ? 67 : 120) - 4; // 本物の fold -s と同じ所で折り返す
  const fold = line => { const at = line.length > width ? line.lastIndexOf(" ", width - 1) + 1 || width : 0; return at ? [line.slice(0, at), ...fold(line.slice(at))] : [line]; };
  put(make("pre", { id: "console", textContent: ["", "Kiosk setup", "-----------", "", title, ...lines, "", ssh].flatMap(fold).map(l => `  ${l}`).join("\n") }));
}

function put(node) {
  frame = null;
  menu = null;
  $("tv").replaceChildren(node);
}

const hold = "Please do not turn off the power.";
// 画面と、次へ進むまでの長さ (0 ならそこで止まる)
const STAGES = {
  on: [() => text("Starting..."), 1400],
  split: [() => text("Preparing the microSD...", "", hold), 1400],
  net: [() => text("[1/3] Connecting to the network..."), 1400],
  install: [() => step(0), 0],
  done: [() => text("[3/3] Done. Restarting..."), 1600],
  page: [showPage, 0],
  settings: [showSettings, 0],
};
const ROUTE = ["on", "split", "net", "install", "done", "page"];

const later = (ms, act) => { const me = turn; setTimeout(() => me === turn && act(), ms); };
const tell = (words, ...values) => $("say").textContent = u(words, ...values);

function go(name) {
  turn++;
  now = name;
  const [draw, stay] = STAGES[name], ready = name === "page" || name === "settings";
  $("remote").hidden = !ready;
  $("open").disabled = name === "settings";
  $("set").classList.add("live");
  size();
  $("room").scrollTo(0, 0);
  tell(!ready ? "電源を入れたら、待つだけです。初回は 10 分ほど、2 回目からは 20〜30 秒です。ここでは早送りします。"
    : name === "settings" ? "矢印と決定で選びます。Wi-Fi、出すページ、画面の向きなどを、テレビの前で変えられます。"
    : S.url ? "できあがりです。電源を入れるだけで、このページが出ます。次は、設定を開いてみてください。"
    : "できあがりです。まだページを置いていないので、使い方が出ています。次は、設定を開いてみてください。");
  if (ready) window.onReady();
  draw();
  if (stay) later(stay, () => next(name));
}
const next = name => { const to = ROUTE[ROUTE.indexOf(name) + 1]; go(to === "split" && !S.pages ? "net" : to); };

function step(i) {
  if (i === 6) return next("install");
  text(`[2/3] Installing: step ${i + 1} of 6`, "", TV.steps[i][1], "", hold);
  later(700, () => step(i + 1));
}

function showPage() {
  if (S.url) return put(make("div", { id: "site" }, make("strong", { textContent: S.url }), make("span", { textContent: u("（見本なので、ページの中身は出しません）") })));
  put(make("iframe", { title: u("使い方のページ"), src: `welcome.html#${S.lang}${S.pages ? "-drive" : ""}` }));
}

function showSettings() {
  const f = make("iframe", { title: u("設定ページ"), src: "settings.html" });
  put(f);
  frame = f;
}

function off() {
  turn++;
  put(make("div", {}));
  $("set").classList.remove("live");
  tell("電源が切れました。「電源」で入れ直せます。");
  now = "off";
}
function boot() {
  turn++;
  put(make("div", {}));
  tell("起動しています。本物も、しばらく黒い画面です。");
  now = "boot";
  later(2000, () => go("page"));
}

// テレビの大きさと向き。縦の設定なら、テレビも縦に置く
function size() {
  const mount = +S.rotate;
  const room = $("room"), [side, top, chin] = [10, 10, 28];
  const tall = mount % 180 !== 0;
  const [w, h] = tall ? [1080, 1920] : [1920, 1080];
  const [edgeW, edgeH] = tall ? [top + chin, side * 2] : [side * 2, top + chin];
  const stand = 22, wide = room.clientWidth - edgeW - 12, high = room.clientHeight - edgeH - stand - 12;
  const fit = Math.min(wide / w, high / h);
  const big = Math.max(fit, tall ? Math.min(wide / w, .5) : 900 / w);
  const unit = whole ? fit : big;
  Object.assign($("mount").style, { width: `${w * unit + edgeW}px`, height: `${h * unit + edgeH + stand}px` });
  Object.assign($("set").style, { width: `${1920 * unit + side * 2}px`, height: `${1080 * unit + top + chin}px`, translate: `-50% calc(-50% - ${stand / 2}px)`, rotate: `${-mount}deg` });
  Object.assign($("tv").style, { width: `${(tall ? 1080 : 1920) * unit}px`, height: `${(tall ? 1920 : 1080) * unit}px`, rotate: `${mount}deg` });
  $("set").style.setProperty("--u", `${unit}px`);
  $("fit").style.visibility = big - fit < .01 && whole ? "hidden" : "";
  $("fit").textContent = u(whole ? "大きく見る" : "全体を見る");
}

function volume(way) {
  if (way) { S.muted = false; S.level = Math.max(0, Math.min(100, S.level + way)); }
  $("vol")?.remove();
  const bar = make("div", { id: "vol" }, make("i", {}));
  bar.firstChild.style.width = `${S.level}%`;
  $("tv").append(bar);
  clearTimeout(volTimer);
  volTimer = setTimeout(() => bar.remove(), 1500);
}

function closeMenu() { clearTimeout(menu?.timer); menu?.node.remove(); menu = null; }
function openMenu(at = 0) {
  closeMenu();
  const act = [closeMenu, off];
  const node = make("div", { id: "menu" }, make("div", {}, make("p", { textContent: t(POWER.title) }),
    ...POWER.items.map((item, i) => make("p", { textContent: t(item), className: i === at ? "on" : "", onclick: act[i] }))));
  node.onclick = e => e.target === node && closeMenu(); // 本物も、枠の外をクリックすると閉じる
  $("tv").append(node);
  $("room").scrollTo(($("mount").offsetWidth - $("room").clientWidth) / 2, ($("mount").offsetHeight - $("room").clientHeight) / 2);
  menu = { node, at, act, timer: setTimeout(closeMenu, 10000) };
}

function press(key) {
  if (key === "size") { whole = !whole; return size(); }
  if (now === "boot") return;
  if (now === "off") { if (key === "power") boot(); return; }
  if (now !== "page" && now !== "settings") return; // 導入中は、リモコンは使わない
  if (key === "power") return menu ? closeMenu() : openMenu();
  if (key === "louder") return volume(5);
  if (key === "softer") return volume(-5);
  if (menu) {
    if (key === "Escape") closeMenu();
    else if (key === "Enter") menu.act[menu.at]();
    else if (key.startsWith("Arrow")) openMenu(1 - menu.at);
    return;
  }
  if (key === "five") { if (now === "page") go("settings"); return; }
  if (now === "settings") return frame.contentWindow.postMessage({ key }, "*");
  if (key === "Escape") {
    const time = performance.now();
    backs = [...backs, time].filter(old => time - old < 2000);
    if (backs.length >= 5) { backs = []; go("settings"); } else tell("「戻る」を、2 秒以内にあと {0} 回で設定ページが開きます。", 5 - backs.length);
  }
}

addEventListener("message", e => {
  if (e.data?.from !== "settings" || !frame || e.source !== frame.contentWindow) return;
  const { what, value } = e.data;
  if (what === "ready") frame.contentWindow.postMessage({ start: JSON.parse(JSON.stringify(S)) }, "*");
  if (what === "state") Object.assign(S, value);
  if (what === "volume") { S.level = value.level; S.muted = value.muted; volume(); }
  if (what === "rotate") { S.rotate = value; size(); tell("画面の向きに合わせて、テレビも回しました。"); }
  if (what === "close") go("page");
  if (what === "reboot") boot();
  if (what === "off") off();
  if (what === "at") { // 選んでいるものが見えるところまで動かす
    const room = $("room"), a = room.getBoundingClientRect(), b = $("tv").getBoundingClientRect(), dx = b.left - a.left + room.scrollLeft, dy = b.top - a.top + room.scrollTop;
    const [x, y, right, bottom] = [value[0] + dx, value[1] + dy, value[2] + dx, value[3] + dy];
    const see = (from, to, start, span) => from < start + 8 ? from - 8 : to > start + span - 8 ? Math.min(from - 8, to - span + 8) : start;
    room.scrollTo({ left: see(x, right, room.scrollLeft, room.clientWidth), top: see(y, bottom, room.scrollTop, room.clientHeight) });
  }
});

// 押しても、テレビの中で選んでいるものが外れないようにする
$("pad").addEventListener("mousedown", e => e.preventDefault());
$("pad").addEventListener("click", e => { const k = e.target.closest("button")?.dataset.k; if (k) press(k); });
addEventListener("keydown", e => {
  if ($("tv-view").hidden || e.target.closest?.("button,a") && e.key === "Enter") return;
  if (["ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Enter", "Escape"].includes(e.key)) { e.preventDefault(); press(e.key); }
});
new ResizeObserver(() => S && size()).observe($("room"));

return {
  // make-sd.sh の答えを受け取って、電源を入れる。done なら、できあがったところから
  turnOn(answers, done) {
    S = { url: "", rotate: "0", ssid: "", ssh: "y", pages: 0, lang: "ja", ...answers, urls: [], api: false, night: null, size: "fhd", level: 100, muted: false, sound: null, updated: false };
    go(done ? "page" : "on");
  },
};
})();
