// make-sd.sh で 1 枚目を作るときの流れを写したもの。文は words.js (make-sd.sh から自動で取り出したもの) から引く。
// io.print(行) / io.ask(質問, 種類) / io.doing(作業, 進み具合の文) / io.sofar(ここまでの答え) を外から渡す
const LANGS = ["ja", "en", "ko", "zh-Hans", "zh-Hant"];
const NAMES = ["日本語", "English", "한국어", "简体中文", "繁體中文"];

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
  const size = 32, max = size - 8; // microSD の大きさ (GB)
  const s = { url: "", rotate: "0", ssid: "", password: "", country: mac.country, ssh: "y", pages: 0 };
  const ask = async (kind, text, usual, show = usual) => {
    io.sofar({ ...s, lang: LANGS[L] }); // 途中でテレビの画面に移ったときのため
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

  // OS の入っていない microSD を見つけたところ
  const name = "Raspberry Pi OS Lite (64-bit)", os = { $OS_NAME: name, "${OS_NAME}": name };
  say("この microSD には Raspberry Pi OS が入っていません。");
  print();
  print(`  disk4: Built In SDXC Reader, ${size}GB, /Volumes/NO NAME`);
  say("USB メモリも候補に出ます。名前と大きさが、使う microSD のものか確かめてください。");
  if (!await yes("erase", m("中身を全部消して、$OS_NAME を書きますか?", os), "n")) {
    print();
    print(`${m("エラー")}: ${m("やめました。何も消していません")}`);
    return null;
  }

  print();
  print(`microSD: disk4 (${size}GB)`);

  print();
  s.url = await ask("url", m("表示する URL (- = microSD の public_html か、専用の領域 PUBLIC_HTML に置いたページ)"), "-");
  if (s.url === "-") s.url = "";

  const into = { $max: max };
  s.pages = s.url ? 0 : size - 16;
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

  const passwordProblem = text => {
    const into = { "${#1}": text.length };
    if (/[^ -~]/.test(text)) return m("全角の文字など、使えない文字が入っています。もう一度入れてください。");
    if (text.length > 0 && text.length < 8) return m("短すぎます (${#1} 文字)。8 文字以上のはずです。もう一度入れてください。", into);
    if (text.length > 63 && !/^[0-9A-Fa-f]{64}$/.test(text)) return m("長すぎます (${#1} 文字)。63 文字までのはずです。もう一度入れてください。", into);
  };

  for (;;) {
    s.rotate = await ask("rotate", m("画面の向き (0 = 横 / 90 = 縦 / 270 = 縦で上下が逆)"), s.rotate);
    if (["0", "90", "180", "270"].includes(s.rotate)) break;
    s.rotate = "0";
    say("0、90、180、270 のどれかを入れてください。");
  }

  s.ssid = await ask("ssid", m("Wi-Fi の名前 (- = 有線 LAN)"), "Sample-Home");
  if (s.ssid === "-") s.ssid = "";
  else {
    say("Wi-Fi のパスワードは、打ち間違いに気づけるように、そのまま表示します。");
    for (;;) {
      const typed = await ask("password", m("Wi-Fi のパスワード"), "", m("なし"));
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

  print();
  say("OS を書くために、この Mac のパスワードを入れてください。打った文字は表示されません。");
  await io.ask("Password:", "mac");
  say("OS を取ってきています...");
  await io.doing("download", at => "#".repeat(Math.round(at * .3)).padEnd(30) + ` ${at.toFixed(1)}%`);
  say("取ってきた OS (${mb}MB) は、2 枚目で使えるように ~/Library/Caches/raspi-kiosk に残します。消してもかまいません。", { "${mb}": 555 });
  say("OS を展開しています...");
  await io.doing("expand");
  await io.doing("burn", at => `${m("OS を書いています")}... ${at}%`);
  const skipped = await io.doing("check", at => `${m("正しく書けたか確かめています (s で飛ばす)")}... ${at}%`);
  if (skipped) say("残りの確認を飛ばしました。");

  print();
  say("microSD に書いています...");
  await io.doing("settings");
  if (!s.url) {
    const place = s.pages ? "PUBLIC_HTML" : m("bootfs の public_html");
    say("書き終わりました。${place} に、ページや動画などのファイルを入れてください。", { "${place}": place });
    say("最初に開くのは index.html です。なければ、使い方のページが出ます。");
    await ask("files", m("終わったら Enter を押してください。microSD を取り出します"), "");
  }
  await io.doing("eject");
  say("取り出しました。microSD を抜いて大丈夫です。");
  print();
  say("ラズパイに挿して、テレビにつないで、電源を入れてください。");
  say("初回は 10 分ほどで、ひとりでにキオスクになります。進み具合はテレビに出ます。");
  say("2 回目からは、20〜30 秒で立ち上がるように最適化しています (Pi 5 で測定)。");
  if (s.ssh === "y") say("中に入るためのコマンドは、導入中のテレビに出ます。");
  return { ...s, lang: LANGS[L] };
}
