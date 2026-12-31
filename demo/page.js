{
const $ = id => document.getElementById(id);
const MACS = [["ja-JP", "JP"], ["en-GB", "GB"], ["ko-KR", "KR"], ["zh-Hans-CN", "CN"], ["zh-Hant-TW", "TW"], ["fr-FR", "FR"]];
const LAST = { url: "https://example.com/menu", rotate: "90", ssid: "Sample-Cafe", password: "sample-pass", country: "JP", ssh: "y", pages: 0 };

// 質問ごとの説明と、押せる答え。3 つ目が 1 なら、わざと間違える例
const KINDS = {
  lang: ["続きの質問と、テレビの画面の言語です。", NAMES.map((name, i) => [String(i + 1), `${i + 1} ${name}`])],
  same: ["前回の答えのまま書くなら、Enter だけです。", [["y", "y はい"], ["n", "n 変える"], ["たぶん", "たぶん", 1]]],
  url: ["テレビに出すページです。", [["https://example.com/", "https://example.com/"], ["-", "- 自分のページ"]]],
  rotate: ["縦は 2 通りです。90 はテレビの右側、270 は左側を上にしたときです。", [["0", "0 横"], ["90", "90 縦（右が上）"], ["270", "270 縦（左が上）"], ["45", "45", 1]]],
  ssid: ["名前は作りものです。本物は、Mac がつながっている Wi-Fi が出ます。", [["Sample-Home", "Sample-Home"], ["-", "- 有線 LAN"]]],
  password: ["作りもののパスワードで試してください。", [["sample-pass", "sample-pass"], ["short", "short", 1], ["ぱすわーど", "ぱすわーど", 1]]],
  country: ["最初の値は、Mac の地域です。", [["JP", "JP 日本"], ["US", "US アメリカ"], ["TW", "TW 台湾"], ["XX", "XX", 1]]],
  ssh: ["後から直すなら y、人に渡しきるなら n です。", [["y", "y 入れる"], ["n", "n 入れない"]]],
  pages: ["URL を入れたときは、0 が最初の値です。", [["0", "0 作らない"], ["4", "4"], ["16GB", "16GB", 1], ["99", "99", 1]]],
};

let run = 0, waiting = null, saved = null;
let answers = null, used = ""; // いまの答えと、テレビに渡した答え

function paint(text, tag) {
  const cur = $("out").querySelector(".cur") || Object.assign(document.createElement("span"), { className: "cur" });
  const node = tag ? Object.assign(document.createElement(tag), { textContent: text }) : document.createTextNode(text);
  $("out").append(node, cur);
  $("out").scrollTop = $("out").scrollHeight;
}

function choices(hint, picks, enter) {
  $("hint").textContent = u(hint);
  $("picks").replaceChildren(...picks.map(([value, label, bad]) => Object.assign(document.createElement("button"), {
    type: "button", className: bad ? "bad" : "", textContent: bad ? u("間違い: {0}", u(label)) : u(label),
    onclick: typeof value === "function" ? value : () => reply(value),
  })));
  $("picks").scrollLeft = 0;
  $("picks").hidden = !picks.length;
  $("form").hidden = enter === undefined;
  $("go").textContent = enter ? `Enter → ${u(enter)}` : "Enter";
}

function reply(text) {
  if (!waiting) return;
  const done = waiting;
  waiting = null;
  paint(text + "\n", "b");
  $("text").value = "";
  done(text);
}

const later = ms => new Promise(done => setTimeout(done, ms));

// デスクトップに出ている microSD。locked は、書き込み禁止の鍵の印
const CARD = locked => `<svg viewBox="0 0 48 48" aria-hidden="true"><path d="M10 3h20l8 9v30a3 3 0 0 1-3 3H10a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3z" fill="#22242b" stroke="#fff" stroke-width="1.5"/><path d="M13 7v7m5-7v7m5-7v7m5-7v7" stroke="#e8c15a" stroke-width="2.5"/><rect x="11" y="21" width="23" height="17" rx="2" fill="#b5123e"/>${locked ? '<circle cx="36" cy="37" r="10" fill="#fff"/><path d="M31.5 36h9v6h-9zM33.5 36v-2.500a2.5 2.5 0 0 1 5 0V36" fill="none" stroke="#17181c" stroke-width="2"/>' : ""}</svg>`;
function insert(names, locked) {
  $("cards").replaceChildren(...names.map(name => {
    const card = Object.assign(document.createElement("p"), { className: "card", innerHTML: CARD(locked) });
    card.append(name);
    return card;
  }));
}
async function eject() {
  for (const card of $("cards").children) card.classList.add("out");
  await later(350);
  $("cards").replaceChildren();
}

let openTerminal = () => {};
function home(on) {
  $("desk").classList.toggle("home", on);
  $("terminal").classList.toggle("on", !on);
  $("terminal").disabled = $("imager").disabled = !on;
}

async function start(scene = $("scene").value, opened = false) {
  const me = ++run, alive = () => { if (me !== run) throw new Stop(); };
  waiting = null;
  $("scene").value = scene;
  $("out").replaceChildren();
  $("text").value = "";
  const [lang, country] = MACS[$("mac").value];
  const mac = {
    lang, country, wifi: scene === "ethernet" ? "" : "Sample-Home", size: scene === "small" ? 7 : 31, path: "/Volumes/bootfs",
    card: ["none", "imager", "two", "old", "locked"].includes(scene) ? scene : "ok",
    saved: scene === "again" ? { ...(saved || { ...LAST, country }) } : null,
  };
  home(true);
  insert(scene === "none" ? [] : scene === "two" ? ["bootfs", "bootfs 1"] : ["bootfs"], scene === "locked");
  if (opened) await later(900);
  else await new Promise(done => {
    openTerminal = done;
    choices(scene === "none" ? "microSD は、まだ挿さっていません。" : "Imager で OS を書いた microSD は、bootfs という名前で出ます。", []);
  });
  if (me !== run) return;
  home(false);
  let extra = "";
  const io = {
    print: text => { alive(); paint(text + "\n"); },
    ask: (question, kind, usual) => {
      alive();
      paint(question);
      const [hint, picks] = KINDS[kind];
      const shown = question.match(/\[([^\]]*)\]: $/)?.[1];
      choices(hint, picks, shown);
      return new Promise(done => waiting = done).then(text => { alive(); return text; });
    },
    wait: async what => {
      alive();
      if (what === "card") {
        await new Promise(done => choices("本物では、microSD を挿すとひとりでに進みます。", [[done, "microSD を挿す"]]));
        alive();
        insert(["bootfs"]);
        await later(600);
      } else {
        choices("本物では、ここで microSD に書きます。", []);
        await later(1200);
      }
      alive();
    },
    note: text => extra = text,
    sofar: now => { if (me === run) answers = now; },
  };
  const plug = [() => plugIn(result), "ラズパイに挿して電源を入れる"], card = [() => start("again", true), "同じ答えで 2 枚目を作る"], over = [() => start("first"), "1 枚目からやり直す"];
  let result;
  paint("$ ");
  paint("curl -fsSL https://raw.githubusercontent.com/yjmtmtk/raspi-kiosk/main/make-sd.sh | bash\n", "b");
  try {
    result = await makeSd(io, mac);
    saved = result.custom ? saved : result;
    answers = result;
    paint("$ ");
    const end = () => choices("bootfs が消えました。続けて、テレビの画面も見られます。", result.custom ? [plug, over] : [plug, card, over]);
    // URL を入れたときは、make-sd.sh が取り出す。自分のページなら、置いてから自分で取り出す
    if (extra) choices(extra, [[async () => { await eject(); if (me === run) end(); }, "ページを置いて、bootfs を取り出す"]]);
    else { await eject(); alive(); end(); }
  } catch (e) {
    if (!(e instanceof Stop)) throw e;
    if (me !== run) return;
    paint("$ ");
    choices("ここで止まります。microSD には何も書いていません。", [over]);
  }
}

// Mac の言語は、見ている人の言語から始める
{
  const mine = navigator.language, at = MACS.findIndex(([lang]) => lang.slice(0, 2) === mine.slice(0, 2));
  $("mac").value = /^zh/.test(mine) ? /Hant|TW|HK|MO/i.test(mine) ? 4 : 3 : at < 0 ? 1 : at;
}
$("form").addEventListener("submit", e => { e.preventDefault(); reply($("text").value); });
$("terminal").addEventListener("click", () => openTerminal());
$("imager").addEventListener("click", () => $("hint").textContent = u("Raspberry Pi Imager です。先にこれで、Raspberry Pi OS Lite (64-bit) を microSD に書いておきます。"));
$("mac").addEventListener("change", () => start());
$("scene").addEventListener("change", () => start());
$("again").addEventListener("click", () => start());
// テレビの電源を入れる。言語は #tv:ko のように残し、読み込み直しても同じ言語で始める
function plugIn(given) {
  used = JSON.stringify(given);
  turnOn(given);
  history.replaceState(null, "", `#tv:${given.lang}`);
}
// 上の 2 つの見出し。テレビの画面を直接開いたときは、ふつうの答えで始める
function view() {
  const [, tv, lang] = location.hash.match(/^#(tv)(?::(.+))?$/) || [];
  $("tv-view").hidden = !tv;
  $("mac-view").hidden = tv;
  for (const a of document.querySelectorAll("nav a")) a.toggleAttribute("aria-current", (a.hash === "#tv") === !!tv);
  if (!tv) return;
  const given = answers || !tvReady() && { ssid: "Sample-Home", pages: 15, lang: LANGS.includes(lang) ? lang : LANGS[$("mac").value] || "en" };
  // 前に見たときから答えが変わっていなければ、テレビはそのまま
  if (given && JSON.stringify(given) !== used) plugIn(given);
}
addEventListener("hashchange", view);
view();
new ResizeObserver(() => $("out").scrollTop = $("out").scrollHeight).observe($("out"));
start("first");
}
