// テレビの画面の見本。導入中の文字の画面、使い方のページ、設定ページ (本物の HTML)、電源の確認を出す
const { turnOn, tvReady } = (() => {
const $ = id => document.getElementById(id);
const make = (tag, more, ...kids) => { const e = Object.assign(document.createElement(tag), more); e.append(...kids); return e; };
const ORDER = ["ja", "en", "ko", "zh-Hans", "zh-Hant"];
const NAME = "kiosk-1a2b3c", IP = "192.168.1.23";

let S = null, whole = true, mount = 0, turn = 0, now = "", backs = [], menu = null, volTimer, frame = null;

const POWER = {
  title: "電源を切りますか？",
  items: ["やめる（10 秒で閉じます）", "電源を切る（ボタン長押しでも切れます）"],
};
const t = ja => TV.words[S.lang]?.[ja] || ja;

function text(title, ...lines) {
  const ssh = S.ssh === "y" ? `ssh pi@${NAME}.local   (or ${IP})` : "";
  put(make("pre", { id: "console", textContent: ["", "  Kiosk setup", "  -----------", "", `  ${title}`, ...lines.map(l => `  ${l}`), "", `  ${ssh}`].join("\n") }));
}

function put(node) {
  frame = null;
  menu = null;
  $("tv").replaceChildren(node);
}

const hold = "Please do not turn off the power.";
const cut = l => l.slice(0, 76);
// 名前、画面、下の説明、次へ進むまでの長さ (0 ならそこで止まる)
const STAGES = {
  on: ["導入", () => text("Starting..."), "電源を入れた直後です。導入中の画面は、どの言語を選んでも英語です。", 1800],
  split: ["準備", () => text("Preparing the microSD...", "", hold), "PUBLIC_HTML を作っています。0 GB にしたときは出ません。", 1800],
  net: ["接続", () => text("[1/3] Connecting to the network..."), S => S.ssh === "y" ? "下の ssh の行が、Mac から中に入るためのコマンドです。" : "SSH を n にしたので、中に入るためのコマンドは出ません。", 2200],
  install: ["導入", null, "最新の setup.sh を取ってきて入れています。本物は、全部で 10 分ほどです。", 0],
  done: ["完了", () => text("[3/3] Done. Restarting..."), "ひとりでに再起動します。", 1800],
  page: ["できあがり", showPage, S => S.url ? "ここに、決めたページが全画面で出ます。「戻る」を 5 回押すと、設定ページが開きます。" : "public_html が空なので、使い方のページが出ます。「戻る」を 5 回押すと、設定ページが開きます。", 0],
  settings: ["設定ページ", showSettings, "矢印と決定で動かします。テレビの中のボタンを直接押しても動きます。", 0],
  offline: ["つながらないとき", () => text("[1/3] Cannot connect to the internet. Still trying...", "", "- Check the Wi-Fi name and password (write the microSD again to change them)", "- Or plug in a LAN cable", "", S.ssid ? `wlan0:connecting (getting IP configuration):${S.ssid} eth0:unavailable: ` : "wlan0:disconnected: eth0:unavailable: "),
    "Wi-Fi のパスワードが違うときなどです。LAN ケーブルを挿せば、そのまま続きます。", 0],
  failed: ["失敗したとき", () => text("Setup failed. The settings were put back.", "",
    ...[`== Failed: [2/6] ${TV.steps[1][1]}`, `Reason: ${TV.say["パッケージを入れられませんでした。ネットワークと SD カードの空きを確かめてください"][1]}`, TV.say["設定は変えていません。"][1], TV.say["直してから、同じコマンドをもう一度実行してください。繰り返すときは、この表示をそのまま控えてください。"][1], "exit=1"].map(cut),
    "", "Turn the power off and on to try again.", "The full log is kiosk-log.txt on the microSD."), "3 回試してだめだったときです。変えた設定は、自動で元に戻ります。", 0],
};
const ROUTE = ["on", "split", "net", "install", "done", "page"];
const SETUP = ROUTE.slice(0, -1); // 1 つのボタンにまとめ、できあがりまでひとりでに進める

const later = (ms, act) => { const me = turn; setTimeout(() => me === turn && act(), ms); };
const tell = (words, ...values) => $("say").textContent = u(words, ...values);

function go(name) {
  turn++;
  now = name;
  const [, draw, about, stay] = STAGES[name];
  for (const b of $("stages").children) b.toggleAttribute("aria-current", b.dataset.s === (SETUP.includes(name) ? "on" : name));
  $("stages").querySelector("[aria-current]").scrollIntoView({ block: "nearest", inline: "center" });
  $("set").classList.add("live");
  size();
  $("room").scrollTo(0, 0);
  $("say").textContent = u(typeof about === "function" ? about(S) : about) + (shown() !== +S.rotate && name === "on" ? u("向きの設定が効くのは導入の後なので、文字は横向きに出ます。") : "");
  if (name === "install") return step(0);
  draw();
  if (stay) later(stay, () => next(name));
}
const next = name => { let to = ROUTE[ROUTE.indexOf(name) + 1]; go(to === "split" && !S.pages ? "net" : to); };

function step(i) {
  if (i === 6) return next("install");
  text(`[2/3] Installing: step ${i + 1} of 6`, "", TV.steps[i][1], "", hold);
  later(1100, () => step(i + 1));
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

// 設定の値ごとに、テレビのどの辺を上にして取り付けると正しく見えるか (本物の Sway で確かめた)
const SIDE = { 0: u("上側"), 90: u("右側"), 180: u("下側"), 270: u("左側") };
// 導入中の文字の画面は、縦の設定でも回らない
const shown = () => now === "page" || now === "settings" ? +S.rotate : 0;

// テレビの大きさと向き。mount はテレビの取り付け方、中身は設定の分だけ回る
function size() {
  const room = $("room"), [side, top, chin] = [10, 10, 28];
  const tall = mount % 180 !== 0, turned = shown() % 180 !== 0;
  const [w, h] = tall ? [1080, 1920] : [1920, 1080];
  const [edgeW, edgeH] = tall ? [top + chin, side * 2] : [side * 2, top + chin];
  const stand = 22, wide = room.clientWidth - edgeW - 12, high = room.clientHeight - edgeH - stand - 12;
  const fit = Math.min(wide / w, high / h);
  const big = Math.max(fit, tall ? Math.min(wide / w, .5) : 900 / w);
  const unit = whole ? fit : big;
  Object.assign($("mount").style, { width: `${w * unit + edgeW}px`, height: `${h * unit + edgeH + stand}px` });
  Object.assign($("set").style, { width: `${1920 * unit + side * 2}px`, height: `${1080 * unit + top + chin}px`, translate: `-50% calc(-50% - ${stand / 2}px)`, rotate: `${-mount}deg` });
  Object.assign($("tv").style, { width: `${(turned ? 1080 : 1920) * unit}px`, height: `${(turned ? 1920 : 1080) * unit}px`, rotate: `${shown()}deg` });
  $("set").style.setProperty("--u", `${unit}px`);
  $("fit").style.visibility = big - fit < .01 && whole ? "hidden" : "";
  $("fit").textContent = u(whole ? "大きく見る" : "全体を見る");
  $("how").textContent = mount ? u("画面の向き {0}、テレビは{1}が上", S.rotate, SIDE[mount]) : u("画面の向き {0}、テレビはふつうの置き方", S.rotate);
}

function spin() {
  mount = (mount + 90) % 360;
  size();
  const off = (shown() - mount + 360) % 360;
  if (now !== "page" && now !== "settings") return tell(off ? "導入中の文字の画面は、設定に関係なく、いつもテレビの横向きに出ます。" : "導入中の文字の画面は、この置き方で正しく見えます。");
  tell(!off ? "正しく見えます。画面の向き {0} は、テレビの{1}を上にしたときの設定です。"
    : off === 180 ? "上下が逆に見えます。画面の向き {0} は、テレビの{1}を上にしたときの設定です。"
    : "横倒しに見えます。画面の向き {0} は、テレビの{1}を上にしたときの設定です。", S.rotate, SIDE[S.rotate]);
}

function volume(way) {
  if (way === "mute") S.muted = !S.muted;
  else if (way) { S.muted = false; S.level = Math.max(0, Math.min(100, S.level + way)); }
  $("vol")?.remove();
  const bar = make("div", { id: "vol" }, make("i", {}));
  bar.firstChild.style.width = `${S.level}%`;
  if (S.muted) { bar.style.borderColor = "#777"; bar.firstChild.style.background = "#777"; }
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
  if (key === "spin") return spin();
  if (key === "size") { whole = !whole; return size(); }
  if (now === "boot") return;
  if (now === "off") { if (key === "power" || key === "hold") boot(); return; }
  const kiosk = now === "page" || now === "settings";
  if (key === "hold") return off();
  if (!kiosk) return tell("導入中は、リモコンは使いません。");
  if (key === "power") return menu ? closeMenu() : openMenu();
  if (key === "louder") return volume(5);
  if (key === "softer") return volume(-5);
  if (key === "mute") return volume("mute");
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
  if (what === "rotate") { S.rotate = value; size(); if (shown() !== mount) tell("画面の向きを {0} にしました。テレビの{1}が上になるように、「テレビを回す」で回すと正しく見えます。", value, SIDE[value]); }
  if (what === "close") go("page");
  if (what === "reboot") boot();
  if (what === "off") off();
  if (what === "at") { // 選んでいるものが見えるところまで動かす
    if (shown() !== mount) return;
    const room = $("room"), a = room.getBoundingClientRect(), b = $("tv").getBoundingClientRect(), dx = b.left - a.left + room.scrollLeft, dy = b.top - a.top + room.scrollTop;
    const [x, y, right, bottom] = [value[0] + dx, value[1] + dy, value[2] + dx, value[3] + dy];
    const see = (from, to, start, span) => from < start + 8 ? from - 8 : to > start + span - 8 ? Math.min(from - 8, to - span + 8) : start;
    room.scrollTo({ left: see(x, right, room.scrollLeft, room.clientWidth), top: see(y, bottom, room.scrollTop, room.clientHeight) });
  }
});

$("stages").append(...Object.entries(STAGES).filter(([name]) => name === "on" || !SETUP.includes(name)).map(([name, [label]]) => {
  const b = make("button", { type: "button", textContent: u(label), onclick: () => go(name) });
  b.dataset.s = name;
  return b;
}));
// 押しても、テレビの中で選んでいるものが外れないようにする
$("pad").addEventListener("mousedown", e => e.preventDefault());
$("pad").addEventListener("click", e => { const k = e.target.closest("button")?.dataset.k; if (k) press(k); });
addEventListener("keydown", e => {
  if ($("tv-view").hidden || e.target.closest?.("button,a") && e.key === "Enter") return;
  if (["ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Enter", "Escape"].includes(e.key)) { e.preventDefault(); press(e.key); }
});
new ResizeObserver(() => S && size()).observe($("room"));

return {
  tvReady: () => !!S,
  // make-sd.sh の答えを受け取って、電源を入れる
  turnOn(answers) {
    S = { url: "", rotate: "0", ssid: "", ssh: "y", pages: 0, lang: "ja", ...answers, urls: [], api: false, night: null, size: "fhd", zoom: 100, level: 100, muted: false, updated: false };
    mount = +S.rotate;
    if (!location.hash.startsWith("#tv")) location.hash = "tv";
    go("on");
  },
};
})();
