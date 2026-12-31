{
const $ = id => document.getElementById(id);

// 質問ごとの説明と、押せる答え
const KINDS = {
  lang: ["テレビに出る言葉も、この言語になります。", NAMES.map((name, i) => [String(i + 1), name])],
  erase: ["名前と大きさを見て、消してよい microSD なら y で進みます。", [["", "Enter だけ → n やめる"]], ["y", "y 消して書く"]],
  url: ["テレビに出したいページです。自分で作ったページを置くなら、そのまま Enter。", [["https://example.com/", "https://example.com/"]]],
  pages: ["自分のページや動画を置く場所の大きさです。", []],
  rotate: ["テレビを縦に置くなら、90 か 270 です。", [["90", "90 縦"], ["270", "270 縦（上下が逆）"]]],
  ssid: ["見本の名前です。本物では、Mac がつながっている Wi-Fi が出ます。", []],
  password: ["見本なので、そのまま Enter で進めます。", [["sample-pass", "sample-pass"]]],
  country: ["Mac の設定から、自動で入ります。", []],
  ssh: ["あとから Mac で直せるようにするかどうかです。", [["n", "n 入れない"]]],
  mac: ["本物では、ここで Mac のパスワードを打ちます。見本では何も打たずに進めます。", []],
};

// OS を書くあいだの説明と、見本でかける時間 (ミリ秒)
const DOING = {
  download: ["OS を取ってきています。約 560MB です。2 枚目からは、取ってあるものを使います。", 1800],
  expand: ["Mac の中で展開しています。", 1000],
  burn: ["ここから終わるまで、触らなくて大丈夫です。本物は、全部で 5 分くらいが目安です（まだ測っていません）。", 2000],
  check: ["書いたものを読み直して、比べています。急ぐときは、s を押すと飛ばせます。", 1400],
  settings: ["答えた内容を、microSD に書いています。", 900],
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

// go は、緑のボタンで打つ答えとその名前。なければ Enter だけを打つ
let typed = "";
function choices(hint, picks, enter, go) {
  $("hint").textContent = u(hint);
  $("picks").replaceChildren(...picks.map(([value, label]) => Object.assign(document.createElement("button"), {
    type: "button", textContent: u(label), onclick: typeof value === "function" ? value : () => reply(value),
  })));
  $("picks").scrollLeft = 0;
  $("picks").hidden = !picks.length;
  $("form").hidden = enter === undefined;
  typed = go ? go[0] : "";
  $("go").textContent = go ? u(go[1]) : enter ? `Enter → ${u(enter)}` : "Enter";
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
function insert(name) {
  const card = Object.assign(document.createElement("p"), { className: "card", innerHTML: CARD });
  card.append(name);
  $("cards").replaceChildren(card);
}
async function eject() {
  $("cards").firstChild?.classList.add("out");
  await later(350);
  $("cards").replaceChildren();
}

function home(on) {
  $("desk").classList.toggle("home", on);
  $("terminal").classList.toggle("on", !on);
  $("terminal").disabled = !on;
}

// 空の microSD を Mac に挿したところから始める
function ready() {
  run++;
  waiting = null;
  $("out").replaceChildren();
  $("text").value = "";
  $("plug").hidden = true;
  home(true);
  insert("NO NAME");
  choices("空の microSD を、Mac に挿したところです。", []);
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
      const [hint, picks, go] = KINDS[kind];
      choices(hint, picks, question.match(/\[([^\]]*)\]: $/)?.[1] || "", go);
      // Mac のパスワードは、本物を打ってしまわないように、打つ欄を出さない
      $("text").hidden = kind === "mac";
      return new Promise(done => waiting = done);
    },
    doing: async (kind, line) => {
      const [hint, time] = DOING[kind];
      choices(hint, []);
      if (kind === "burn") eject();
      const shown = document.createElement("span"), from = performance.now();
      if (line) $("out").insertBefore(shown, $("out").querySelector(".cur"));
      for (let at = 0; at < 100;) {
        await later(80);
        if (me !== run) await new Promise(() => {}); // 最初からやり直したら、ここで終わり
        at = Math.min(100, Math.floor((performance.now() - from) / time * 100));
        if (line) shown.textContent = line(at);
        $("out").scrollTop = $("out").scrollHeight;
      }
      if (line) paint("\n");
      if (kind === "check") insert("bootfs");
    },
    sofar: now => answers = now,
  }, { lang: mine, country: COUNTRIES.includes(region) ? region : "US" });
  if (!result) {
    paint("$ ");
    choices("Enter だけなら、何も消さずに終わります。", [[ready, "最初からやり直す"]]);
    return;
  }
  answers = result;
  paint("$ ");
  // URL を入れたときは、make-sd.sh が取り出す。自分のページなら bootfs は残り、挿すときに取り出す
  if (result.url) await eject();
  if (me !== run) return;
  choices(result.url ? "microSD ができました。ラズパイに挿して、テレビで起動します。" : "microSD ができました。自分のページは、bootfs の public_html に置きます。いまは置かずに進めます。", [[ready, "最初からやり直す"]]);
  $("plug").onclick = async () => { await eject(); if (me === run) go("#start"); };
  $("plug").hidden = false;
}

$("form").addEventListener("submit", e => { e.preventDefault(); reply($("text").value || typed); });
$("terminal").addEventListener("click", start);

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
