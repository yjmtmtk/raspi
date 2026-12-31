// 見本の外側の説明の言葉。パソコンが日本語なら日本語、ほかは英語。?ui=en、?ui=ja で選べる
const UI = new URLSearchParams(location.search).get("ui") || (/^ja/.test(navigator.language) ? "ja" : "en");
const EN = {
  "make-sd.sh の体験": "Try raspi-kiosk",
  "見本なので、microSD には何も書きません。入れた文字は、保存も送信もしません。": "This is a demo. Nothing is written to a microSD, and nothing you type is saved or sent.",
  "質問に答える": "Prepare the microSD", "テレビの画面": "See the TV",
  "Mac の言語": "Language of the Mac", "どんなとき": "Situation",
  "1 枚目を作る": "First card", "2 枚目を作る（前回の答えがある）": "Second card (answers are saved)", "microSD がまだ挿さっていない": "The microSD is not inserted yet",
  "Imager で Wi-Fi などを設定済み": "Wi-Fi was already set in Imager", "Mac の Wi-Fi が分からない": "The Wi-Fi of the Mac is unknown", "8GB の小さい microSD": "Small 8 GB microSD",
  "microSD が 2 枚挿さっている": "Two microSD cards are inserted", "対応していない OS の microSD": "microSD with an unsupported OS", "書き込み禁止の microSD": "Write-protected microSD",
  "最初から": "Restart", "Mac のデスクトップ": "Mac desktop", "ターミナル": "Terminal", "ターミナルをクリックして": "Click Terminal", "答える": "Answer", "自分で打つ": "Type here",
  "戻る": "Back", "5 回": "5 times", "電源": "Power", "長押し": "(hold)", "音量 +": "Vol +", "音量 −": "Vol −", "決定": "OK", "消音": "Mute", "テレビを": "Turn", "回す": "the TV",
  "上": "Up", "下": "Down", "左": "Left", "右": "Right", "全体を見る": "Fit", "大きく見る": "Zoom in",

  "続きの質問と、テレビの画面の言語です。": "The language of the next questions and of the screens on the TV.",
  "前回の答えのまま書くなら、Enter だけです。": "To use your last answers, just press Enter.", "y はい": "y yes", "n 変える": "n change", "たぶん": "maybe",
  "テレビに出すページです。": "The page to show on the TV.", "- 自分のページ": "- your own pages",
  "縦は 2 通りです。90 はテレビの右側、270 は左側を上にしたときです。": "Portrait works both ways: 90 if the right side of the TV is up, 270 if the left side is up.",
  "0 横": "0 landscape", "90 縦（右が上）": "90 portrait (right side up)", "270 縦（左が上）": "270 portrait (left side up)",
  "名前は作りものです。本物は、Mac がつながっている Wi-Fi が出ます。": "This name is made up. The real one is the Wi-Fi your Mac is on.", "- 有線 LAN": "- Ethernet",
  "作りもののパスワードで試してください。": "Try it with a made-up password.", "ぱすわーど": "ぱすわーど",
  "最初の値は、Mac の地域です。": "It starts with the region of the Mac.", "JP 日本": "JP Japan", "US アメリカ": "US United States", "TW 台湾": "TW Taiwan",
  "後から直すなら y、人に渡しきるなら n です。": "y if you will maintain it later, n if you are giving it away.", "y 入れる": "y yes", "n 入れない": "n no",
  "URL を入れたときは、0 が最初の値です。": "It starts with 0 if you entered a URL.", "0 作らない": "0 no drive",
  "間違い: {0}": "Mistake: {0}",
  "microSD は、まだ挿さっていません。": "The microSD is not inserted yet.", "Imager で OS を書いた microSD は、bootfs という名前で出ます。": "A microSD written with Imager appears as bootfs.",
  "本物では、microSD を挿すとひとりでに進みます。": "The real one continues by itself when you insert the microSD.", "microSD を挿す": "Insert the microSD",
  "本物では、ここで microSD に書きます。": "The real one writes to the microSD here.",
  "ラズパイに挿して電源を入れる": "Put it in the Raspberry Pi and turn it on", "同じ答えで 2 枚目を作る": "Make a second card with the same answers", "1 枚目からやり直す": "Start over",
  "本物の Mac では、ここで Finder に public_html のフォルダーが開きます。": "On a real Mac, Finder opens the public_html folder here.", "ページを置いて、bootfs を取り出す": "Put in your pages and eject bootfs",
  "bootfs が消えました。続けて、テレビの画面も見られます。": "bootfs is gone. Next, see what the TV shows.", "ここで止まります。microSD には何も書いていません。": "It stops here. Nothing was written to the microSD.",
  "Raspberry Pi Imager です。先にこれで、Raspberry Pi OS Lite (64-bit) を microSD に書いておきます。": "This is Raspberry Pi Imager. Use it first to write Raspberry Pi OS Lite (64-bit) to the microSD.",

  "無": "none", "導入": "Setup", "できあがり": "Finished", "設定ページ": "Settings", "つながらないとき": "No connection", "失敗したとき": "Setup failed", "使い方のページ": "How-to page",
  "電源を入れた直後です。導入中の画面は、どの言語を選んでも英語です。": "Just turned on. The screens during the setup are in English in every language.",
  "PUBLIC_HTML を作っています。0 GB にしたときは出ません。": "Making PUBLIC_HTML. This is skipped if you chose 0 GB.",
  "下の ssh の行が、Mac から中に入るためのコマンドです。": "The ssh line is the command to log in from your Mac.", "SSH を n にしたので、中に入るためのコマンドは出ません。": "You answered n to SSH, so no login command is shown.",
  "最新の setup.sh を取ってきて入れています。本物は、全部で 10 分ほどです。": "Installing with the latest setup.sh. The real one takes about 10 minutes in total.", "ひとりでに再起動します。": "It restarts by itself.",
  "ここに、決めたページが全画面で出ます。「戻る」を 5 回押すと、設定ページが開きます。": "Your page fills the screen here. Press Back 5 times to open the settings.",
  "public_html が空なので、使い方のページが出ます。「戻る」を 5 回押すと、設定ページが開きます。": "public_html is empty, so the how-to page is shown. Press Back 5 times to open the settings.",
  "矢印と決定で動かします。テレビの中のボタンを直接押しても動きます。": "Move with the arrows and OK. You can also press the buttons on the TV.",
  "Wi-Fi のパスワードが違うときなどです。LAN ケーブルを挿せば、そのまま続きます。": "For example, when the Wi-Fi password is wrong. It continues if you plug in a LAN cable.",
  "3 回試してだめだったときです。変えた設定は、自動で元に戻ります。": "After three failed tries. The changes are undone automatically.",
  "向きの設定が効くのは導入の後なので、文字は横向きに出ます。": " The rotation starts after the setup, so the text is sideways.",
  "（見本なので、ページの中身は出しません）": "(The demo does not load the page)",
  "電源が切れました。「電源」で入れ直せます。": "The power is off. Press Power to turn it on again.", "起動しています。本物も、しばらく黒い画面です。": "Starting. The real one is also black for a while.",
  "右側": "right side", "下側": "bottom", "左側": "left side", "上側": "top",
  "画面の向き {0}、テレビはふつうの置き方": "Rotation {0}, TV upright", "画面の向き {0}、テレビは{1}が上": "Rotation {0}, TV with its {1} up",
  "導入中の文字の画面は、設定に関係なく、いつもテレビの横向きに出ます。": "The text during the setup always follows the landscape side of the TV.", "導入中の文字の画面は、この置き方で正しく見えます。": "The text during the setup looks right this way.",
  "上下が逆に見えます。画面の向き {0} は、テレビの{1}を上にしたときの設定です。": "It is upside down. Rotation {0} is for a TV with its {1} up.", "横倒しに見えます。画面の向き {0} は、テレビの{1}を上にしたときの設定です。": "It is sideways. Rotation {0} is for a TV with its {1} up.",
  "正しく見えます。画面の向き {0} は、テレビの{1}を上にしたときの設定です。": "It looks right. Rotation {0} is for a TV with its {1} up.",
  "導入中は、リモコンは使いません。": "The remote is not used during the setup.", "「戻る」を、2 秒以内にあと {0} 回で設定ページが開きます。": "Press Back {0} more times within 2 seconds to open the settings.",
  "画面の向きを {0} にしました。テレビの{1}が上になるように、「テレビを回す」で回すと正しく見えます。": "The rotation is now {0}. Press “Turn the TV” until its {1} is up.",
};
const u = (ja, ...values) => (UI === "ja" ? ja : EN[ja] ?? ja).replace(/\{(\d)\}/g, (_, i) => values[i]);

document.documentElement.lang = UI;
if (UI !== "ja") {
  document.title = u("make-sd.sh の体験");
  const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  while (walk.nextNode()) {
    const node = walk.currentNode, text = node.data.trim();
    if (EN[text] && !node.parentElement.closest("script,#mac")) node.data = node.data.replace(text, EN[text]);
  }
  for (const node of document.querySelectorAll("[aria-label],[placeholder]"))
    for (const name of ["aria-label", "placeholder"]) if (node.hasAttribute(name)) node.setAttribute(name, u(node.getAttribute(name)));
}
{
  const link = document.getElementById("ui"), other = UI === "ja" ? "en" : "ja";
  Object.assign(link, { textContent: other === "ja" ? "日本語" : "English", lang: other, href: `?ui=${other}` });
}
