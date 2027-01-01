// 設定ページの見本。本物の settings の代わりに、作りものの値で返事をする。
// 親のページ (tv.js) から始めの値とキーを受け取り、画面の向きや電源の変化を知らせる
{
document.documentElement.style.webkitTextSizeAdjust = "100%";
const ORDER = ["ja", "en", "ko", "zh-Hans", "zh-Hant"];
const tell = (what, value) => parent.postMessage({ from: "settings", what, value }, "*");
const wait = ms => new Promise(done => setTimeout(done, ms));
const say = ja => TV.say[ja][ORDER.indexOf(S.lang)];
let S, trial, step = "", rebootAs = "reboot";

const HERE = "microSD の中のページ";
const host = url => url ? new URL(url).hostname : HERE;
const setUrl = url => {
  if (S.url) S.urls = [S.url, ...S.urls.filter(old => old !== S.url && old !== url)].slice(0, 5);
  S.urls = S.urls.filter(old => old !== url);
  S.url = url;
};
const back = () => { if (trial) { clearTimeout(trial.timer); S[trial.kind] = trial.old; if (trial.kind === "rotate") tell("rotate", trial.old); trial = null; } return {}; };

const DO = {
  speak: () => ({ lang: S.lang, words: TV.words[S.lang] || {} }),
  lang: lang => { S.lang = lang; tell("state", S); return { here: !S.url, ...DO.speak() }; },
  status: async () => (await wait(250), {
    site: host(S.url), api: S.api, urls: S.urls, volume: DO.volume(), sound: DO.sound(S.sound), rotate: S.rotate, size: S.size, night: S.night,
    info: [
      ["名前", "kiosk-1a2b3c.local"],
      ["ネットワーク", S.ssid ? ["{0}（電波 {1}%）", S.ssid, 82] : "有線 LAN"],
      ["IP アドレス", "192.168.1.23"],
      ["microSD の空き", S.pages ? `${27 - S.pages} GB / ${32 - S.pages} GB` : "27 GB / 32 GB"],
      ...(S.pages ? [["PUBLIC_HTML の空き", `${S.pages.toFixed(1)} GB / ${S.pages} GB`]] : []),
      ["バージョン", ["{0} に導入 / Chromium {1}", "2026-12-31", "156.0.8078.159"]],
    ],
  }),
  connection: () => ({ state: "good", router: { latency: 5.8, worst: 30.6, loss: 0 }, internet: { latency: 27.1, worst: 41.5, loss: 0 }, wifi: S.ssid ? { strength: -58 } : null }),
  volume: way => {
    if (way) { S.level = Math.max(0, Math.min(100, S.level + (way === "up" ? 5 : -5))); S.muted = false; tell("volume", S); }
    return { level: S.level, muted: S.muted };
  },
  // テレビと、USB のマイク（イヤホン端子つき）がつながっていることにする
  sound: name => {
    S.sound = name || null;
    tell("state", S);
    const outputs = [{ name: "hdmi", label: "テレビ（HDMI）" }, { name: "usb", label: "USB Microphone" }];
    return { outputs, chosen: S.sound, now: outputs.find(o => o.name === (S.sound || "hdmi")) };
  },
  networks: async () => (await wait(900), { networks: [
    ...(S.ssid ? [{ ssid: S.ssid, signal: 82, used: true, saved: true, kind: "psk" }] : []),
    { ssid: "Sample-Cafe", signal: 64, used: false, saved: false, kind: "psk" },
    { ssid: "Sample-Free", signal: 48, used: false, saved: false, kind: "open" },
    { ssid: "Sample-Office", signal: 31, used: false, saved: false, kind: "eap" },
  ].filter((n, i, all) => all.findIndex(o => o.ssid === n.ssid) === i) }),
  // 「wrong」で始まるパスワードなら、つながらなかったときを見せる
  join: async want => { await wait(1800); if (/^wrong/.test(want.password || "")) return { ok: false, back: true }; S.ssid = want.ssid; tell("state", S); return { ok: true }; },
  url: async typed => {
    await wait(300);
    let url = typed.trim();
    const no = why => ({ error: say("変えませんでした: ") + say(why) });
    const old = url.match(/^back (\d)$/);
    if (url === "-") url = "";
    else if (old) url = S.urls[old[1] - 1];
    else {
      if (/\s/.test(url)) return no("URL に空白が入っています");
      if (/^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}(:[0-9]+)?([/?#].*)?$/.test(url)) url = "https://" + url;
      if (!/^https?:\/\/[^/?#]+/.test(url) || !URL.canParse(url)) return no("https:// か http:// で始まる URL を入れてください");
    }
    if (url !== S.url) setUrl(url);
    tell("state", S);
    return {};
  },
  forget: number => { S.urls.splice(number - 1, 1); tell("state", S); return {}; },
  try: (kind, value) => {
    back();
    trial = { kind, old: S[kind], timer: setTimeout(back, 15000) };
    S[kind] = value;
    if (kind === "rotate") tell("rotate", value);
    return { seconds: 15 };
  },
  keep: () => { clearTimeout(trial?.timer); trial = null; tell("state", S); return {}; },
  back,
  night: times => { S.night = times; tell("state", S); return {}; },
  update: async () => {
    if (S.updated) return { latest: true };
    for (const [i, names] of TV.steps.entries()) { step = ["{0} {1}", `[${i + 1}/6]`, names[ORDER.indexOf(S.lang)]]; await wait(2100); }
    setTimeout(() => tell("reboot"), 1500);
    S.updated = true; tell("state", S);
    return { latest: false };
  },
  step: () => ({ step }),
  latest: async () => (await wait(700), { text: say(S.updated ? "すでに最新です。" : "新しい版があります。") }),
  api: on => { S.api = on; tell("state", S); return {}; },
  clear: () => { S.data = []; return {}; },
  data: async clear => {
    await wait(clear ? 1500 : 600);
    S.data ||= [[S.url ? new URL(S.url).origin : "http://localhost:8080", 48213004], ["https://www.example.com", 2140300], ["https://photos.example.net", 61022], ["https://example.org", 312]];
    S.data = S.data.filter(([site]) => site !== clear);
    return { sites: S.data };
  },
  reset: async () => {
    await wait(1200);
    Object.assign(S, { url: "", urls: [], ssid: "", night: null, size: "fhd", level: 100, muted: false, sound: null, api: false });
    tell("state", S); setTimeout(() => tell("reboot"), 1200);
    return {};
  },
  reboot: () => { setTimeout(() => tell("reboot"), 1200); return {}; },
  poweroff: () => { setTimeout(() => tell("off"), 1200); return {}; },
  close: () => { back(); tell("close"); return {}; },
};

// 選んでいるボタンに印を付ける。本物は、いつも画面が前にあるので :focus だけで済む
// 外のボタンを押すと、ここの :focus は外れることがあるので、最後に選んだものを覚えておく
let picked;
const mark = () => {
  if (document.activeElement?.tagName === "BUTTON") picked = document.activeElement;
  const now = picked?.isConnected ? picked : null;
  for (const b of document.querySelectorAll(".at")) if (b !== now) b.classList.remove("at");
  if (now?.tagName === "BUTTON" && !now.classList.contains("at")) {
    now.classList.add("at");
    const r = now.getBoundingClientRect();
    tell("at", [r.x, r.y, r.right, r.bottom]);
  }
};
setInterval(mark, 60);

addEventListener("message", e => {
  if (e.data?.start) {
    S = e.data.start;
    window.kiosk = async text => {
      const { id, do: what, with: args } = JSON.parse(text);
      let result;
      try { result = await DO[what](...args); } catch (error) { console.error(error); result = { error: "うまくいきませんでした" }; }
      answer(id, result);
    };
  }
  if (e.data?.key) {
    if (picked?.isConnected) picked.focus();
    const now = document.activeElement;
    if (e.data.key === "Enter") now?.click?.();
    else dispatchEvent(new KeyboardEvent("keydown", { key: e.data.key, cancelable: true }));
    mark();
  }
});
tell("ready");
}
