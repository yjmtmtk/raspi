{
const $ = id => document.getElementById(id);

// 質問ごとの説明と、押せる答え
const KINDS = {
  lang: ["テレビに出る言葉も、この言語になります。", NAMES.map((name, i) => [String(i + 1), name])],
  url: ["テレビに出したいページです。自分で作ったページを置くなら、そのまま Enter。", [["https://example.com/", "https://example.com/"]]],
  pages: ["自分のページや動画を置く場所の大きさです。", []],
  rotate: ["テレビを縦に置くなら、90 か 270 です。", [["90", "90 縦"], ["270", "270 縦（上下が逆）"]]],
  ssid: ["見本の名前です。本物では、Mac がつながっている Wi-Fi が出ます。", []],
  password: ["見本なので、そのまま Enter で進めます。", [["sample-pass", "sample-pass"]]],
  country: ["Mac の設定から、自動で入ります。", []],
  ssh: ["あとから Mac で直せるようにするかどうかです。", [["n", "n 入れない"]]],
};

let run = 0, waiting = null;
let answers = null, used = ""; // いまの答えと、テレビに渡した答え

// 見ている人のパソコンの言語と地域から始める
const seen = navigator.language;
const mine = UI === "ja" ? "ja" : /^ja/.test(seen) ? "en" : seen;
const region = seen.match(/[-_]([A-Z]{2})\b/)?.[1] || { ja: "JP", ko: "KR", zh: "CN" }[seen.slice(0, 2)] || "US";
const usual = { ssid: "Sample-Home", pages: 16, lang: /^ko/.test(mine) ? "ko" : /^zh/.test(mine) ? /Hant|TW|HK|MO/i.test(mine) ? "zh-Hant" : "zh-Hans" : UI };

function paint(text, tag) {
  const cur = $("out").querySelector(".cur") || Object.assign(document.createElement("span"), { className: "cur" });
  const node = tag ? Object.assign(document.createElement(tag), { textContent: text }) : document.createTextNode(text);
  $("out").append(node, cur);
  $("out").scrollTop = $("out").scrollHeight;
}

function choices(hint, picks, enter) {
  $("hint").textContent = u(hint);
  $("picks").replaceChildren(...picks.map(([value, label]) => Object.assign(document.createElement("button"), {
    type: "button", textContent: u(label), onclick: typeof value === "function" ? value : () => reply(value),
  })));
  $("picks").scrollLeft = 0;
  $("picks").hidden = !picks.length;
  $("form").hidden = enter === undefined;
  $("go").textContent = `Enter → ${u(enter || "")}`;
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

// デスクトップに出ている microSD
const CARD = `<svg viewBox="0 0 48 48" aria-hidden="true"><path d="M10 3h20l8 9v30a3 3 0 0 1-3 3H10a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3z" fill="#22242b" stroke="#fff" stroke-width="1.5"/><path d="M13 7v7m5-7v7m5-7v7m5-7v7" stroke="#e8c15a" stroke-width="2.5"/><rect x="11" y="21" width="23" height="17" rx="2" fill="#b5123e"/></svg>`;
function insert() {
  const card = Object.assign(document.createElement("p"), { className: "card", innerHTML: CARD });
  card.append("bootfs");
  $("cards").replaceChildren(card);
}
async function eject() {
  $("cards").firstChild?.classList.add("out");
  await later(350);
  $("cards").replaceChildren();
}

function home(on, imaging = false) {
  $("desk").classList.toggle("home", on);
  $("desk").classList.toggle("imaging", imaging);
  $("terminal").classList.toggle("on", !on);
  $("imager").classList.toggle("on", imaging);
  $("terminal").disabled = $("imager").disabled = !on || imaging;
}

// Raspberry Pi Imager が書き終わった所から始める
function ready() {
  run++;
  waiting = null;
  $("out").replaceChildren();
  $("text").value = "";
  $("plug").hidden = true;
  home(true, true);
  $("cards").replaceChildren();
  choices("Raspberry Pi Imager で、microSD に OS を書き終わったところです。", []);
}

// 書き終わった microSD は、Imager が自動で取り出す。挿し直してから、ターミナルをクリックするのを待つ
async function finish() {
  const me = run;
  home(true);
  choices("microSD は自動で取り出されます。一度抜いて挿し直すと、bootfs という名前で出ます。", []);
  await later(900);
  if (me === run) insert();
}

async function start() {
  const me = ++run;
  home(false);
  paint("$ ");
  paint("curl -fsSL https://raw.githubusercontent.com/yjmtmtk/raspi-kiosk/main/make-sd.sh | bash\n", "b");
  const result = await makeSd({
    print: text => paint(text + "\n"),
    ask: (question, kind) => {
      paint(question);
      choices(...KINDS[kind], question.match(/\[([^\]]*)\]: $/)[1]);
      return new Promise(done => waiting = done);
    },
    write: async () => {
      choices("microSD に書いています。", []);
      await later(1200);
      if (me !== run) await new Promise(() => {}); // 最初からやり直したら、ここで終わり
    },
    sofar: now => answers = now,
  }, { lang: mine, country: COUNTRIES.includes(region) ? region : "US" });
  answers = result;
  paint("$ ");
  // URL を入れたときは、make-sd.sh が取り出す。自分のページなら bootfs は残り、挿すときに取り出す
  if (result.url) await eject();
  if (me !== run) return;
  choices(result.url ? "microSD ができました。ラズパイに挿して、テレビで起動します。" : "microSD ができました。自分のページは、bootfs の public_html に置きます。いまは置かずに進めます。", [[ready, "最初からやり直す"]]);
  $("plug").onclick = async () => { await eject(); if (me === run) go("#start"); };
  $("plug").hidden = false;
}

$("form").addEventListener("submit", e => { e.preventDefault(); reply($("text").value); });
$("finish").addEventListener("click", finish);
$("terminal").addEventListener("click", start);
$("imager").addEventListener("click", () => $("hint").textContent = u("Raspberry Pi Imager は、microSD に OS を書くアプリです。ここでは、もう書いてあります。"));

// 上の 3 つの段階。#start は電源を入れるところから、#tv はできあがったところから。
// アドレスには残さない。残すと、次に開いたときや読み込み直したときに、途中から始まってしまう
let stage = "#mac";
function show(next) {
  stage = next;
  $("tv-view").hidden = stage === "#mac";
  $("mac-view").hidden = stage !== "#mac";
  for (const a of document.querySelectorAll("nav a")) a.toggleAttribute("aria-current", a.hash === stage);
}
function go(next) {
  show(next);
  if (next === "#mac") return ready();
  const given = answers || usual, same = JSON.stringify(given) === used;
  used = JSON.stringify(given);
  // できあがったテレビは、答えが変わっていなければそのまま
  if (next === "#start" || !same || $("remote").hidden) turnOn(given, next === "#tv");
}
// 導入が終わったら、3 つ目の段階に進む
window.onReady = () => { if (stage === "#start") show("#tv"); };
for (const a of document.querySelectorAll("nav a")) a.addEventListener("click", e => { e.preventDefault(); go(a.hash); });
new ResizeObserver(() => $("out").scrollTop = $("out").scrollHeight).observe($("out"));
if (location.hash) history.replaceState(null, "", location.pathname + location.search);
go("#mac");
}
