"""見本のページを作る。使い方: python3 demo/build.py 出力先

make-sd.sh の質問、setup.sh の設定ページと使い方のページは、本物から取り出す。
取り出せない文があれば、本物とずれたまま公開しないように、失敗で終わる。
"""

import hashlib
import json
import re
import shutil
import sys
from pathlib import Path

DEMO = Path(__file__).resolve().parent
OUT = Path(sys.argv[1])
MAKE_SD = (DEMO.parent / "make-sd.sh").read_text()
SETUP = (DEMO.parent / "setup.sh").read_text()
LANGS = ["en", "ko", "zh-Hans", "zh-Hant"]  # 日本語のほか。words の表の順


def need(found, what):
    if not found:
        sys.exit(f"本物から取り出せません: {what}")
    return found


def js(name, value):
    return f"const {name} = {json.dumps(value, ensure_ascii=False)};\n"


def questions():
    """make-sd.sh の「m 日本語 英語 韓国語 簡体字 繁体字」を集める。" " の中の $max などはそのまま残す"""
    found = {}
    word = re.compile(r'"([^"]*)"|([^\s")]+)')
    for start in re.finditer(r"(?:\(|&& |\|\| |^\s*|; )m (?=\S)", MAKE_SD, re.M):
        at, words = start.end(), []
        while len(words) < 5 and (one := word.match(MAKE_SD, at)):
            words.append(one[1] if one[1] is not None else one[2])
            at = re.compile(r"(?: \\\n\s*| )?").match(MAKE_SD, one.end()).end()
        if len(words) == 5:
            found[words[0]] = words
    return found


def installed(name):
    """setup.sh が /usr/local/lib/kiosk に置くファイルの中身"""
    return need(re.search(r'"\$LIB/' + re.escape(name) + r"\" <<'EOF'\n(.*?)\nEOF\n", SETUP, re.S), name)[1]


def said(ja):
    """setup.sh の「m 日本語 ...」の 5 言語"""
    others = need(re.search(r'm "' + re.escape(ja) + r'" ((?:"[^"]*" ?){4})', SETUP), ja)[1]
    return [ja, *re.findall(r'"([^"]*)"', others)]


OUT.mkdir(parents=True, exist_ok=True)
for name in ("index.html", "ui.js", "flow.js", "page.js", "tv.js", "settings-demo.js"):
    shutil.copy(DEMO / name, OUT)
flow, tv, answers = ((DEMO / name).read_text() for name in ("flow.js", "tv.js", "settings-demo.js"))

# 質問
words = questions()
for ja in re.findall(r'(?:m|say|die)\("([^"]+)"', flow):
    need(ja in words, ja)
countries = [line.split("\t")[0] for line in Path("/usr/share/zoneinfo/iso3166.tab").read_text().splitlines() if line[0] != "#"]
(OUT / "words.js").write_text(js("WORDS", words) + js("COUNTRIES", countries))

# テレビの画面
tables = {}
exec(installed("words"), tables)
steps = [re.findall(r'"([^"]*)"', step) for step in re.findall(r'step "\$\(m ((?:"[^"]*" ?){5})\)"', SETUP)][:6]
need(len(steps) == 6, "導入の 6 つの段階")
for line in re.findall(r'"((?:\[\d/3\]|Starting|Preparing|Please|- |Setup failed|Turn the|The full)[^"]*)"', tv):
    need(line in MAKE_SD, line)
for ja in re.findall(r'(?:title: |items: \[|, )"([^"]*電源を切[^"]*|やめる[^"]*)"', tv):
    need(ja in tables["WORDS"], ja)
sayings = re.findall(r'TV\.say\["([^"]+)"\]', tv) + re.findall(r'(?:say|no)\("([^"]+)"', answers) + ["すでに最新です。", "新しい版があります。"]
(OUT / "tv-words.js").write_text(js("TV", {
    "words": {lang: {ja: others[i] for ja, others in tables["WORDS"].items()} for i, lang in enumerate(LANGS)},
    "steps": steps,
    "say": {ja: said(ja) for ja in sayings},
}))

# 使い方のページ
drive = need(re.findall(r'text = text\.replace\(("[^"]+", "[^"]+")\)', SETUP), "専用の領域があるときの文")
welcome = {lang: {ja: others[i] for ja, others in tables["WELCOME"].items()} for i, lang in enumerate(LANGS)}
(OUT / "welcome.html").write_text(installed("welcome.html") + """
<script>
// ここから下は見本のためのもの。#en-drive のように、言語と、専用の領域があるかを受け取る
{
const WORDS = """ + json.dumps(welcome, ensure_ascii=False) + """;
const [, lang, drive] = location.hash.match(/^#(.+?)(-drive)?$/) || [, "ja"];
let text = document.body.innerHTML.replace(/<script>[^]*$/, "");
if (drive) text = text""" + "".join(f".replaceAll({pair})" for pair in drive) + """;
for (const [ja, other] of Object.entries(WORDS[lang] || {}).sort((a, b) => b[0].length - a[0].length)) text = text.replaceAll(ja, other);
document.body.innerHTML = text;
document.documentElement.lang = lang;
document.documentElement.style.webkitTextSizeAdjust = "100%";
}
</script>
""")

# 設定ページ。見本ではテレビの外のボタンでも動かすので、選んだ印は :focus でなく .at で付ける
settings = installed("settings.html")
need(settings.count("button:focus") == 2, "button:focus")
(OUT / "settings.html").write_text(
    settings.replace("button:focus", "button.at") + '\n<script src="tv-words.js"></script>\n<script src="settings-demo.js"></script>\n')

# 読み込むファイルの名前に、中身で変わる印を付ける。ブラウザに残った古いファイルと、新しいファイルが混ざらない
made = [OUT / name for name in ("flow.js", "index.html", "page.js", "settings-demo.js", "settings.html", "tv-words.js", "tv.js", "ui.js", "welcome.html", "words.js")]
mark = hashlib.sha256(b"".join(path.read_bytes() for path in made)).hexdigest()[:10]
for name, count in (("index.html", 6), ("settings.html", 2), ("tv.js", 2)):
    text, found = re.subn(r'((?:<script src=|src: )["`][\w-]+\.(?:js|html))', rf"\1?v={mark}", (OUT / name).read_text())
    need(found == count, f"{name} が読み込むファイル")
    (OUT / name).write_text(text)
