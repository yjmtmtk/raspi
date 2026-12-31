// 見本の外側の説明の言葉。パソコンが日本語なら日本語、ほかは英語。?ui=en、?ui=ja で選べる
const UI = new URLSearchParams(location.search).get("ui") === "ja" || !location.search.includes("ui=") && /^ja/.test(navigator.language) ? "ja" : "en";
const EN = {
  "ラズパイを、テレビのキオスクに": "Turn a Raspberry Pi into a kiosk",
  "電源を入れると、決めた Web ページを全画面で出します。作り方を、ここで試せます。": "Switch it on, and your web page fills the TV. Try the whole setup here.",
  "見本なので、microSD には書かず、入れた文字も送りません。": "This is a demo. No microSD is written, and nothing you type is sent.",
  "Mac で準備": "On your Mac", "挿して起動": "Start it up", "リモコンで操作": "Use a remote",
  "Mac のデスクトップ": "Mac desktop", "ターミナル": "Terminal", "ターミナルをクリックして": "Click Terminal", "答える": "Answer", "自分で打つ": "Type here",
  "ラズパイに挿して": "Put it in the Pi", "テレビで起動": "and start the TV",
  "戻る": "Back", "電源": "Power", "音量 +": "Vol +", "音量 −": "Vol −", "決定": "OK", "上": "Up", "下": "Down", "左": "Left", "右": "Right",
  "設定を開く": "Open settings", "戻るを 5 回": "Back 5 times", "全体を見る": "Fit", "大きく見る": "Zoom in",
  "使ってみる（GitHub の手順へ）": "Set up your own (guide on GitHub)",

  "空の microSD を、Mac に挿したところです。": "An empty microSD is in the Mac.",
  "この 1 行を、ターミナルに貼り付けて実行します。": "Paste this one line into Terminal and run it.", "貼り付けて Enter": "Paste and press Enter",
  "名前と大きさを見て、消してよい microSD なら y で進みます。": "Check the name and size. Go on with y if this card can be erased.", "y 消して書く": "y erase and write", "Enter だけ → n やめる": "just Enter → n stop",
  "Enter だけなら、何も消さずに終わります。": "If you just press Enter, it stops and erases nothing.",
  "本物では、ここで Mac のパスワードを打ちます。見本では何も打たずに進めます。": "The real one asks for your Mac password here. In this demo, type nothing and go on.",
  "OS は約 560MB です。質問に答えている間に、裏で取ってきています。2 枚目からは、取ってあるものを使います。": "The OS is about 560 MB. It downloads while you answer the questions, and is kept for your next card.",
  "ここから終わるまで、触らなくて大丈夫です。本物は、全部で 5 分くらいが目安です（まだ測っていません）。": "Nothing to do until it is finished. We expect about 5 minutes in total for the real one (not measured yet).",
  "書いたものを読み直して、比べています。急ぐときは、s を押すと飛ばせます。": "Reading it back to compare. In a hurry, press s to skip.",
  "答えた内容を、microSD に書いています。": "Writing your answers to the microSD.",
  "テレビに出る言葉も、この言語になります。": "The TV will use this language too.",
  "テレビに出したいページです。自分で作ったページを置くなら、そのまま Enter。": "The page to show on the TV. To use pages you made yourself, just press Enter.",
  "自分のページや動画を置く場所の大きさです。": "The space for your own pages and videos.",
  "テレビを縦に置くなら、90 か 270 です。": "Use 90 or 270 if the TV stands upright.", "90 縦": "90 portrait", "270 縦（上下が逆）": "270 portrait (the other way up)",
  "見本の名前です。本物では、Mac がつながっている Wi-Fi が出ます。": "A made-up name. The real one suggests the Wi-Fi your Mac is on.",
  "見本なので、そのまま Enter で進めます。": "This is a demo, so just press Enter.",
  "Mac の設定から、自動で入ります。": "Filled in from your Mac.",
  "あとから Mac で直せるようにするかどうかです。": "Lets you log in from your Mac later.", "n 入れない": "n no", "なし": "none",
  "microSD ができました。ラズパイに挿して、テレビで起動します。": "The microSD is ready. Put it in the Raspberry Pi and start the TV.",
  "Finder で開いた所に、自分のファイルを入れるところです。見本では、何も入れずに進めます。": "This is where you put your own files in the folder that opens in Finder. In this demo, go on without any.",
  "microSD を取り出しています。": "Ejecting the microSD.",
  "最初からやり直す": "Start over",

  "電源を入れたら、待つだけです。初回は 10 分ほど、2 回目からは 20〜30 秒です。ここでは早送りします。": "Switch it on and wait. The first start takes about 10 minutes, later ones 20 to 30 seconds. Here it is sped up.",
  "できあがりです。電源を入れるだけで、このページが出ます。次は、設定を開いてみてください。": "Done! From now on, this page appears whenever you switch it on. Next, try opening the settings.",
  "できあがりです。まだページを置いていないので、使い方が出ています。次は、設定を開いてみてください。": "Done! There is no page yet, so it shows a guide. Next, try opening the settings.",
  "矢印と決定で選びます。Wi-Fi、出すページ、画面の向きなどを、テレビの前で変えられます。": "Use the arrows and OK. Change the Wi-Fi, the page, the rotation and more, right at the TV.",
  "「戻る」を、2 秒以内にあと {0} 回で設定ページが開きます。": "Press Back {0} more times within 2 seconds to open the settings.",
  "画面の向きに合わせて、テレビも回しました。": "The TV was turned to match.",
  "使い方のページ": "Guide", "設定ページ": "Settings", "（見本なので、ページの中身は出しません）": "(The demo does not load the page)",
  "電源が切れました。「電源」で入れ直せます。": "The power is off. Press Power to turn it on again.", "起動しています。本物も、しばらく黒い画面です。": "Starting. The real one is also black for a while.",
};
const u = (ja, ...values) => (UI === "ja" ? ja : EN[ja] ?? ja).replace(/\{(\d)\}/g, (_, i) => values[i]);

document.documentElement.lang = UI;
if (UI !== "ja") {
  document.title = `raspi-kiosk: ${u("ラズパイを、テレビのキオスクに")}`;
  const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  while (walk.nextNode()) {
    const node = walk.currentNode, text = node.data.trim();
    if (EN[text] && !node.parentElement.closest("script")) node.data = node.data.replace(text, EN[text]);
  }
  for (const node of document.querySelectorAll("[aria-label],[placeholder]"))
    for (const name of ["aria-label", "placeholder"]) if (node.hasAttribute(name)) node.setAttribute(name, u(node.getAttribute(name)));
  document.querySelector(".use").href = "https://github.com/yjmtmtk/raspi-kiosk#set-up";
}
{
  const link = document.getElementById("ui"), other = UI === "ja" ? "en" : "ja";
  Object.assign(link, { textContent: other === "ja" ? "日本語" : "English", lang: other, href: `?ui=${other}` });
}
