// make-sd.sh の動きを写したもの。文は words.js (make-sd.sh から自動で取り出したもの) から引く。
// io.print(行) / io.ask(質問, 種類) / io.wait(種類) / io.note(説明) を外から渡す
const LANGS = ["ja", "en", "ko", "zh-Hans", "zh-Hant"];
const NAMES = ["日本語", "English", "한국어", "简体中文", "繁體中文"];
class Stop extends Error {}

async function makeSd(io, mac) {
  let L = 1;
  // 日本語の文から、いまの言語の文を引く。into は、文の中の $max などに入れる値
  const m = (ja, into = {}) => {
    const found = WORDS[ja];
    if (!found) throw new Error("文がありません: " + ja);
    return Object.entries(into).reduce((text, [name, value]) => text.replaceAll(name, value), found[L]);
  };
  const print = (text = "") => io.print(text);
  const say = (ja, into) => print(m(ja, into));
  const die = ja => { print(); print(`${m("エラー")}: ${m(ja)}`); throw new Stop(); };
  let s = null, max = 0;
  const ask = async (kind, text, usual, show = usual) => {
    if (s) io.sofar?.({ ...s, lang: LANGS[L], pages: max ? +s.pages || 0 : 0 }); // 途中でテレビの画面に移ったときのため
    return (await io.ask(`${text}${show !== "" ? ` [${show}]` : ""}: `, kind, usual)).trim() || usual;
  };
  const yes = async (kind, text, usual) => {
    for (;;) {
      const typed = await ask(kind, `${text} (y/n)`, usual);
      if (["y", "Y", "yes"].includes(typed)) return true;
      if (["n", "N", "no"].includes(typed)) return false;
      say("y か n を入れてください。");
    }
  };

  // 言語
  L = /^ja/.test(mac.lang) ? 0 : /^ko/.test(mac.lang) ? 2 : /^zh(-Hant|[-_](TW|HK|MO))/.test(mac.lang) ? 4 : /^zh/.test(mac.lang) ? 3 : 1;
  print("Language:" + NAMES.map((name, i) => `  ${i + 1} ${name}`).join(""));
  let typed;
  do typed = await ask("lang", "1-5", String(L + 1), `${L + 1} ${NAMES[L]}`); while (!/^[1-5]$/.test(typed));
  L = typed - 1;
  io.sofar?.({ lang: LANGS[L] });

  // microSD
  if (mac.card === "none") {
    say("Raspberry Pi OS を書いた microSD を挿してください (挿してあるなら、一度抜いて挿し直す)...");
    await io.wait("card");
  }
  if (mac.card === "two") die("microSD が 2 枚見つかりました。1 枚だけ挿してください");
  if (mac.card === "old") die("この microSD は対応していません。Imager で「Raspberry Pi OS Lite (64-bit)」の新しいものを書いてください");
  if (mac.card === "locked") die("microSD に書き込めません。書き込み禁止のつまみを確かめてください");
  const size = mac.size, custom = mac.card === "imager";
  print();
  print(`microSD: ${mac.path} (${size}GB)`);
  if (custom) say("ユーザー、Wi-Fi、SSH は、Raspberry Pi Imager で決めた設定を使います。");

  s = { url: "", rotate: "0", ssid: "", password: "", country: "", ssh: "y", pages: "", ...mac.saved };

  // PUBLIC_HTML の大きさ。max が空なら分けられない
  max = size >= 14 ? size - 8 : 0;
  const pagesFit = () => !max || (s.pages !== "" && s.pages <= max);
  const choosePages = async () => {
    if (!max) return;
    const into = { $max: max };
    if (s.pages === "" || s.pages > max) s.pages = !s.url && size >= 28 ? size - 16 : 0;
    print();
    say("microSD の一部を、パソコンからページや動画を入れられる専用の領域 (PUBLIC_HTML) にできます。残りは Linux が使います。大きさは後から変えられません。");
    say("0 なら、専用の領域は作りません。それでも、microSD の public_html に約 400MB までページを置けます。");
    for (;;) {
      const typed = await ask("pages", m("PUBLIC_HTML の大きさ (0 から $max GB)", into), String(s.pages));
      if (/^[0-9]{1,5}$/.test(typed) && +typed <= max) { s.pages = +typed; break; }
      say("0 から $max までの数字を入れてください。", into);
    }
    if (s.pages) say("PUBLIC_HTML に ${PAGES}GB、Linux に $((size - PAGES))GB を使います。", { "${PAGES}": s.pages, "$((size - PAGES))": size - s.pages });
    else say("分けずに、全部を Linux が使います。");
    print();
  };

  const sameAgain = async () => {
    print();
    say("前回の設定:");
    print(`  URL: ${s.url ? s.url.replace(/^([a-z]+:\/\/[^/?#]*).*/, "$1/...") : m("なし (microSD の public_html の中のページ)")}`);
    if (max && pagesFit()) print(`  PUBLIC_HTML: ${s.pages}GB`);
    print(`  ${m("向き")}: ${s.rotate}`);
    if (!custom) {
      print(`  Wi-Fi: ${s.ssid ? s.ssid + (s.country ? ` (${s.country})` : "") : m("使わない (有線 LAN)")}`);
      print(`  SSH: ${s.ssh}`);
    }
    return yes("same", m("この設定で書きますか?"), "y");
  };

  const passwordProblem = text => {
    const into = { "${#1}": text.length };
    if (/[^ -~]/.test(text)) return m("全角の文字など、使えない文字が入っています。もう一度入れてください。");
    if (text.length > 0 && text.length < 8) return m("短すぎます (${#1} 文字)。8 文字以上のはずです。もう一度入れてください。", into);
    if (text.length > 63 && !/^[0-9A-Fa-f]{64}$/.test(text)) return m("長すぎます (${#1} 文字)。63 文字までのはずです。もう一度入れてください。", into);
  };

  const questions = async () => {
    const last = s.url;
    print();
    s.url = await ask("url", m("表示する URL (- = microSD の public_html か、専用の領域 PUBLIC_HTML に置いたページ)"), s.url || "-");
    if (s.url === "-") s.url = "";
    if (!last !== !s.url) s.pages = "";
    await choosePages();
    for (;;) {
      s.rotate = await ask("rotate", m("画面の向き (0 = 横 / 90 = 縦 / 270 = 縦で上下が逆)"), s.rotate);
      if (["0", "90", "180", "270"].includes(s.rotate)) break;
      s.rotate = "0";
      say("0、90、180、270 のどれかを入れてください。");
    }
    if (custom) return;

    const before = s.ssid;
    s.ssid = await ask("ssid", m("Wi-Fi の名前 (- = 有線 LAN)"), mac.wifi || s.ssid || "-");
    s.country = mac.country || s.country;
    if (s.ssid === "-") s.ssid = s.password = "";
    else {
      if (s.ssid !== before) s.password = "";
      say("Wi-Fi のパスワードは、打ち間違いに気づけるように、そのまま表示します。");
      for (;;) {
        const typed = await ask("password", m("Wi-Fi のパスワード"), s.password, m(s.password ? "前回と同じ" : "なし"));
        const problem = passwordProblem(typed);
        if (!problem) { s.password = typed; break; }
        print(problem);
      }
      for (;;) {
        const typed = (await ask("country", m("Wi-Fi を使う国 (JP、US などの 2 文字)"), s.country)).toUpperCase();
        if (/^[A-Z]{2}$/.test(typed) && COUNTRIES.includes(typed)) { s.country = typed; break; }
        say("国の 2 文字の記号を入れてください。日本は JP、イギリスは GB です。");
      }
    }
    print();
    say("あとから、この Mac の SSH で中に入って、直したり調べたりできるようにしますか? 人に渡しきる端末なら n にします。");
    s.ssh = await yes("ssh", "SSH", s.ssh) ? "y" : "n";
  };

  if (!mac.saved || !await sameAgain()) await questions();
  else if (!pagesFit()) await choosePages();

  const pages = max ? s.pages : 0;

  print();
  say("microSD に書いています...");
  await io.wait("write");
  if (!s.url) {
    io.note("本物の Mac では、ここで Finder に public_html のフォルダーが開きます。ページを置いて、bootfs を取り出します。");
    say("書き終わりました。microSD の public_html に index.html などのページを置いてください。何も置かなければ、使い方のページが出ます。");
    say("置いたら、取り出してから抜いてください。ページは、導入した後でも置き換えられます。");
    if (pages) say("入りきらない大きいファイルは、導入が終わってから、PUBLIC_HTML というドライブに置いてください。");
  } else say("取り出しました。microSD を抜いて大丈夫です。");
  print();
  say("ラズパイに挿して、テレビにつないで、電源を入れてください。");
  say("10 分ほどで、ひとりでにキオスクになります。進み具合はテレビに出ます。");
  if (!custom && s.ssh === "y") say("中に入るためのコマンドは、導入中のテレビに出ます。");
  return { ...s, lang: LANGS[L], pages, custom };
}
