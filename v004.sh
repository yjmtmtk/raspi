#!/bin/bash
#
# Raspberry Pi を、起動すると指定 URL を全画面で開く端末にする (Pi 4 / Pi 5)
#
#   bash v004.sh          横画面
#   bash v004.sh 90       縦画面 (180 / 270 も可)
#   bash v004.sh 90 https://example.com/   URL も一緒に指定
#
# 何度実行してもよい。向きを変えるときは、角度を変えてもう一度実行する。
# v001〜v003 を入れた端末にも、そのまま上から入れられる。

set -euo pipefail

URL_FILE=/boot/firmware/kiosk_url.txt
CMDLINE=/boot/firmware/cmdline.txt

step() { printf '\n== %s\n' "$*"; }
die() { printf '\nエラー: %s\n' "$*" >&2; exit 1; }
put() { sudo install -D -m "$1" /dev/stdin "$2"; }   # 標準入力を root 所有のファイルにする

# 途中までしかダウンロードできなかったときに半端に動かないよう、全体を関数に入れる
main() {
  local rotate=${1:-0} url=${2:-} kernel_rotate model

  case "$rotate" in
    # カーネル (起動中の文字画面) は Sway と回る向きが逆
    0) kernel_rotate="" ;;
    90) kernel_rotate=",rotate=270" ;;
    180) kernel_rotate=",rotate=180" ;;
    270) kernel_rotate=",rotate=90" ;;
    *) die "向きは 0 / 90 / 180 / 270 のどれかです: $rotate" ;;
  esac
  [ "$(id -u)" -ne 0 ] || die "sudo を付けずに、ふだんのユーザーで実行してください"
  [ -f "$CMDLINE" ] || die "$CMDLINE がありません。Raspberry Pi OS (Trixie) で実行してください"

  model=$(tr -d '\0' 2>/dev/null </proc/device-tree/model || true)
  echo "機種: ${model:-不明} / 向き: $rotate"
  case "$model" in
    *"Pi 4"* | *"Compute Module 4"* | *"Pi 5"* | *"Compute Module 5"*) ;;
    *) echo "注意: Pi 4 / Pi 5 以外は想定していません。このまま続けます。" ;;
  esac

  step "表示する URL"
  if [ -z "$url" ] && [ ! -s "$URL_FILE" ]; then
    read -r -p "表示するURLを入力してください: " url </dev/tty || true
    url=${url:-https://example.com}
  fi
  if [ -n "$url" ]; then
    echo "$url" | sudo tee "$URL_FILE" >/dev/null
  fi
  echo "$URL_FILE に保存してあります"

  step "必要なパッケージ"
  sudo apt-get update || die "パッケージ一覧を取得できません。ネットワークを確かめて、もう一度実行してください"
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    sway chromium python3 \
    pipewire pipewire-pulse wireplumber rtkit \
    libgl1-mesa-dri libegl1 \
    fonts-ipafont-gothic fonts-ipafont-mincho \
    cec-utils v4l-utils ir-keytable ||
    die "パッケージを入れられませんでした。もう一度実行してください"

  step "自動ログイン"
  sudo raspi-config nonint do_boot_behaviour B2 || die "自動ログインを設定できませんでした"

  step "起動スクリプト"
  write_kiosk
  write_tv
  write_status
  write_user_files "$rotate"

  step "システム設定"
  write_system_files
  sudo systemctl daemon-reload
  sudo systemctl enable kiosk-tv.service

  step "起動オプション"
  set_cmdline "$kernel_rotate"

  step "完了しました。5秒後に再起動します (やめるときは Ctrl+C)"
  sleep 5
  sudo reboot
}

# ブラウザの起動と見張り
write_kiosk() {
  put 755 /usr/local/bin/kiosk <<'EOF'
#!/usr/bin/python3 -I
"""指定 URL を Chromium の全画面で開き、落ちたり固まったりしたら開き直す (Sway の中で動く)"""

import fcntl
import json
import os
import re
import select
import shutil
import signal
import socket
import ssl
import subprocess
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path
from urllib.parse import urlsplit

URL_FILE = Path(os.environ.get("KIOSK_URL_FILE", "/boot/firmware/kiosk_url.txt"))
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
# 見張りに使う DevTools は、既定のプロファイルでは使えない
PROFILE = CONFIG / "kiosk-chromium"
OLD_PROFILE = CONFIG / "chromium"

NETWORK_WAIT = 60  # 起動時にネットワークを待つ上限 (秒)
CHECK_EVERY = 15  # 見張りの間隔 (秒)
ANSWER_WITHIN = 10  # ページの返事を待つ時間 (秒)
MAX_MISSES = 4  # 続けてこの回数返事がなければ、固まったとみなす

FLAGS = [
    "--ozone-platform=wayland",
    "--disable-features=WebRTCPipeWireCapturer,WebRtcPipeWireCamera,Translate",
    "--kiosk",
    "--no-first-run",
    "--no-default-browser-check",
    "--hide-crash-restore-bubble",
    "--noerrdialogs",
    "--password-store=basic",
    "--autoplay-policy=no-user-gesture-required",
    "--use-fake-ui-for-media-stream",
    "--disable-pinch",
    "--overscroll-history-navigation=0",
    "--enable-gpu",
    "--enable-zero-copy",
    # 見張りのために「自動操作中」とみなされ、表示が変わるサイトがあるのを防ぐ
    "--disable-blink-features=AutomationControlled",
]


def log(message):
    print(message, flush=True)


def local_ip():
    # 外へ出るときに使うアドレス。UDP の connect は何も送らない
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("1.1.1.1", 53))
            return s.getsockname()[0]
    except OSError:
        pass
    out = subprocess.run(["ip", "-4", "addr", "show", "scope", "global"], capture_output=True, text=True).stdout
    found = re.search(r"inet ([0-9.]+)", out)
    return found.group(1) if found else ""


def read_url():
    try:
        url = "".join(URL_FILE.read_text(errors="replace").split())
    except OSError:
        url = ""
    url = url or "https://example.com"
    return url if re.match(r"[a-zA-Z][a-zA-Z0-9+.-]*:", url) and not re.match(r"[^/]+:\d", url) else "https://" + url


def with_ip(url):
    """?ip=… を付ける。# がある URL では、その前に付ける"""
    ip = local_ip()
    if not ip or not url.startswith(("http://", "https://")):
        return url
    base, mark, fragment = url.partition("#")
    return f"{base}{'&' if '?' in base else '?'}ip={ip}{mark}{fragment}"


def wait_for_site(url):
    """サイトが返事をするまで待つ。時計合わせが済むまでの証明書エラーも、ここで待つ"""
    if not url.startswith(("http://", "https://")):
        return
    parts = urlsplit(url)
    origin = f"{parts.scheme}://{parts.netloc.rpartition('@')[2]}/"
    deadline = time.monotonic() + NETWORK_WAIT
    while time.monotonic() < deadline:
        try:
            urllib.request.urlopen(origin, timeout=5).close()
            return
        except urllib.error.HTTPError:
            return  # エラーの返事でも、つながってはいる
        except (OSError, ssl.SSLError, ValueError) as e:
            reason = e
        time.sleep(1)
    log(f"サイトにつながらないまま開きます: {reason}")


def set_volume():
    """音の準備ができしだい最大にする"""
    for _ in range(60):
        if subprocess.run(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "1.0"], capture_output=True).returncode == 0:
            subprocess.run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"], capture_output=True)
            return
        time.sleep(1)
    log("音の出力先が見つかりません")


def prepare_profile():
    """v003 までの設定やログイン状態を引き継ぐ (元のものは残す)"""
    if not PROFILE.exists() and OLD_PROFILE.is_dir():
        temp = PROFILE.with_name(PROFILE.name + ".tmp")
        shutil.rmtree(temp, ignore_errors=True)
        skip = shutil.ignore_patterns("Singleton*", "Cache", "Code Cache", "GPUCache", "*ShaderCache", "Crash Reports")
        try:
            shutil.copytree(OLD_PROFILE, temp, symlinks=True, ignore=skip)
            temp.rename(PROFILE)
            log("以前の Chromium の設定を引き継ぎました")
        except (OSError, shutil.Error) as e:
            log(f"以前の Chromium の設定を引き継げませんでした: {e}")
            shutil.rmtree(temp, ignore_errors=True)
    PROFILE.mkdir(parents=True, exist_ok=True)
    # 電源断やホスト名の変更で残った鍵があると、Chromium が起動を断る
    for lock in PROFILE.glob("Singleton*"):
        lock.unlink(missing_ok=True)


class Gone(Exception):
    """ブラウザが終わった"""


class Browser:
    def __init__(self, url):
        to_child, self.tx = self._pipe()
        self.rx, from_child = self._pipe()

        def connect():
            # Chromium は 3 番から命令を読み、4 番に返事を書く
            os.dup2(to_child, 3)
            os.dup2(from_child, 4)

        self.proc = subprocess.Popen(
            [os.environ.get("KIOSK_CHROMIUM", "/usr/bin/chromium"), *FLAGS]
            + [f"--user-data-dir={PROFILE}", "--remote-debugging-pipe", f"--app={url}"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
            pass_fds=(3, 4),
            preexec_fn=connect,
        )
        os.close(to_child)
        os.close(from_child)
        self.buffer = b""
        self.next_id = 0
        self.session = None
        self.dialog = False
        self.crashed = False

    @staticmethod
    def _pipe():
        # 子で使う 3 番と 4 番に重ならないよう、大きい番号に移す
        ends = []
        for fd in os.pipe():
            ends.append(fcntl.fcntl(fd, fcntl.F_DUPFD_CLOEXEC, 10))
            os.close(fd)
        return ends

    def receive(self, timeout):
        """届いたものを 1 つ返す。時間切れなら None"""
        deadline = time.monotonic() + timeout
        while b"\0" not in self.buffer:
            left = deadline - time.monotonic()
            if left <= 0 or not select.select([self.rx], [], [], left)[0]:
                return None
            data = os.read(self.rx, 65536)
            if not data:
                raise Gone
            self.buffer += data
        raw, _, self.buffer = self.buffer.partition(b"\0")
        message = json.loads(raw)
        method = message.get("method")
        if method == "Inspector.targetCrashed":
            self.crashed = True
        elif method == "Page.javascriptDialogOpening":
            self.dialog = True
        elif method == "Page.javascriptDialogClosed":
            self.dialog = False
        elif method == "Target.detachedFromTarget" and message["params"].get("sessionId") == self.session:
            self.session, self.dialog = None, False
        return message

    def call(self, method, params=None, session=None):
        """命令を送って返事を待つ。時間内に返事がなければ None"""
        self.next_id += 1
        message = {"id": self.next_id, "method": method, "params": params or {}}
        if session:
            message["sessionId"] = session
        try:
            os.write(self.tx, json.dumps(message).encode() + b"\0")
        except BrokenPipeError:
            raise Gone from None
        deadline = time.monotonic() + ANSWER_WITHIN
        while (left := deadline - time.monotonic()) > 0:
            answer = self.receive(left)
            if answer and answer.get("id") == self.next_id:
                return answer
            if self.crashed or self.dialog:
                break
        return None

    def rest(self, seconds):
        """見張りの合間。その間に届く知らせは受け取る"""
        deadline = time.monotonic() + seconds
        while not self.crashed and (left := deadline - time.monotonic()) > 0:
            self.receive(left)

    def look(self):
        """開いているページのアドレスを返す。返事がなければ None"""
        if self.session is None:
            answer = self.call("Target.getTargets")
            targets = (answer or {}).get("result", {}).get("targetInfos", [])
            page = next((t for t in targets if t["type"] == "page"), None)
            if page is None:
                return None
            answer = self.call("Target.attachToTarget", {"targetId": page["targetId"], "flatten": True})
            self.session = (answer or {}).get("result", {}).get("sessionId")
            if self.session is None:
                return None
            self.call("Page.enable", session=self.session)
        answer = self.call("Runtime.evaluate", {"expression": "location.href", "returnByValue": True}, self.session)
        if answer is None:
            return None
        return answer.get("result", {}).get("result", {}).get("value") or ""

    def stop(self):
        # 設定を書き終える時間を与え、それでも残れば強制的に止める
        for sig, wait in ((signal.SIGTERM, 5), (signal.SIGKILL, 5)):
            try:
                if sig == signal.SIGTERM:
                    self.proc.terminate()
                else:
                    os.killpg(self.proc.pid, sig)
            except ProcessLookupError:
                pass
            try:
                self.proc.wait(wait)
            except subprocess.TimeoutExpired:
                pass
        os.close(self.tx)
        os.close(self.rx)


def watch(browser, home):
    """開き直す必要が出るまで見張り、その理由を返す"""
    misses = errors = 0
    while True:
        browser.rest(CHECK_EVERY)
        if browser.crashed:
            return "ページが落ちました"
        if browser.dialog:
            continue  # 確認の小窓が出ている間は、返事がなくて当たり前
        address = browser.look()
        if browser.crashed:
            return "ページが落ちました"
        if address is None and not browser.dialog:
            misses += 1
            if misses >= MAX_MISSES:
                return "画面が固まりました"
            continue
        misses = 0
        # つながらないときの画面のままなら、開き直す
        if address and address.startswith("chrome-error:"):
            errors += 1
            if errors >= 2:
                errors = 0
                log("ページを開けていないので、読み込み直します")
                browser.call("Page.navigate", {"url": with_ip(home)}, browser.session)
        else:
            errors = 0


def sway_alive():
    path = os.environ.get("SWAYSOCK")
    if not path:
        return True
    try:
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(path)
        return True
    except OSError:
        return False


def main():
    # Sway が落ちて起動し直したときに、二重に動かない
    guard = open(Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "kiosk.lock", "w")
    fcntl.flock(guard, fcntl.LOCK_EX)

    threading.Thread(target=set_volume, daemon=True).start()
    home = read_url()
    wait_for_site(home)
    prepare_profile()

    pause = 1
    while sway_alive():
        started = time.monotonic()
        browser = Browser(with_ip(home))
        try:
            reason = watch(browser, home)
        except Gone:
            reason = "ブラウザが終わりました"
        finally:
            browser.stop()
        for lock in PROFILE.glob("Singleton*"):
            lock.unlink(missing_ok=True)
        # すぐ落ちるのを繰り返すときは、間をあける
        pause = 1 if time.monotonic() - started > 60 else min(pause * 2, 30)
        log(f"{reason}。{pause} 秒後に開き直します")
        time.sleep(pause)


if __name__ == "__main__":
    main()
EOF
}

# テレビ (HDMI CEC): 電源を入れて入力を切り替え、テレビのリモコンを使えるようにする
write_tv() {
  put 755 /usr/local/bin/kiosk-tv <<'EOF'
#!/bin/bash
# CEC に対応していないテレビでは何も起きない。失敗しても起動は止めない

if command -v cec-client >/dev/null; then
  echo "on 0" | timeout 20 cec-client -s -d 1 >/dev/null 2>&1
  sleep 1
  echo "as" | timeout 20 cec-client -s -d 1 >/dev/null 2>&1
fi

# cec-client は終わると登録も消えるので、登録が残る cec-ctl で「再生機器」として名乗り直す
for dev in /dev/cec*; do
  [ -e "$dev" ] || continue
  timeout 10 cec-ctl -d "$dev" --playback --osd-name Kiosk >/dev/null 2>&1
  addr=$(timeout 10 cec-ctl -d "$dev" 2>/dev/null | sed -n 's/^[[:space:]]*Physical Address[[:space:]]*:[[:space:]]*//p' | head -n1)
  case "$addr" in
    "" | f.f.f.f | 0.0.0.0) echo "$dev: テレビが見つかりません"; continue ;;
  esac
  timeout 10 cec-ctl -d "$dev" --to 0 --image-view-on >/dev/null 2>&1
  timeout 10 cec-ctl -d "$dev" --active-source "phys-addr=$addr" >/dev/null 2>&1
  echo "$dev: テレビにつながりました ($addr)"
done

# リモコンの「決定」と「戻る」は、そのままではブラウザに届かないので Enter と Esc にする
for rc in /sys/class/rc/rc*; do
  grep -qs '^NAME=rc-cec$' "$rc/uevent" || continue
  ir-keytable -s "${rc##*/}" -k 0x00=KEY_ENTER -k 0x0d=KEY_ESC >/dev/null 2>&1 &&
    echo "${rc##*/}: テレビのリモコンを使えるようにしました"
done
exit 0
EOF

  put 644 /etc/systemd/system/kiosk-tv.service <<'EOF'
[Unit]
Description=Turn on the TV and accept its remote control (HDMI CEC)

[Service]
Type=oneshot
ExecStart=/usr/local/bin/kiosk-tv
TimeoutStartSec=150

[Install]
WantedBy=multi-user.target
EOF
}

# 困ったときに状態を見るコマンド
write_status() {
  put 755 /usr/local/bin/kiosk-status <<'EOF'
#!/bin/bash
echo "機種:     $(tr -d '\0' 2>/dev/null </proc/device-tree/model)"
echo "稼働:     $(uptime -p)"
echo "メモリ:   $(free -h | awk '/^Mem/ {print $3 " / " $2 " 使用"}')"
if command -v vcgencmd >/dev/null; then
  echo "温度:     $(vcgencmd measure_temp 2>/dev/null | cut -d= -f2)"
  bits=$(vcgencmd get_throttled 2>/dev/null | cut -d= -f2)
  if [[ $bits =~ ^0x[0-9a-fA-F]+$ ]]; then
    msg=""
    ((bits & 0x1)) && msg+=" いま電圧不足"
    ((bits & 0xe)) && msg+=" いま速度を制限中"
    ((bits & 0x10000)) && msg+=" 電圧不足があった"
    ((bits & 0xe0000)) && msg+=" 速度の制限があった"
    echo "電源と熱:${msg:- 問題なし}"
  fi
fi
# 招待リンクのような秘密を含むことがあるので、サイトの名前だけを出す
echo "サイト:   $(sed -E 's#^([a-z]+://)([^/?\#]*@)?([^/?\#]+).*#\1\3#' /boot/firmware/kiosk_url.txt 2>/dev/null | head -n1)"
echo "ブラウザ: $(pgrep -f -- '--remote-debugging-pipe' >/dev/null && echo 動いています || echo 動いていません)"
echo "映像出力:"
for c in /sys/class/drm/card*-HDMI-A-*; do
  [ -e "$c/status" ] && echo "  ${c##*card?-}: $(cat "$c/status")"
done
echo "カメラ:"
for c in /sys/class/video4linux/video*; do
  [[ $(readlink -f "$c/device" 2>/dev/null) == */usb* ]] && cat "$c/name"
done | sort -u | sed 's/^/  /'
echo "最近の記録:"
journalctl -b -t kiosk -t kiosk-tv -n 15 --no-pager -o short 2>/dev/null | sed 's/^/  /'
EOF
}

write_user_files() {
  local transform=""
  [ "$1" = 0 ] || transform=" transform $1"

  mkdir -p ~/.config/sway ~/.config/wireplumber/wireplumber.conf.d

  # 音量キーには何も割り当てない。開いているページがリモコンのボタンとして使えるように
  cat >~/.config/sway/config <<EOF
xwayland disable
seat seat0 hide_cursor 3000

output * mode 1920x1080 scale 1$transform
output * bg #000000 solid_color

exec systemd-cat -t kiosk /usr/local/bin/kiosk
EOF

  # 後からつないだスピーカーやテレビも、最初から最大の音量にする
  cat >~/.config/wireplumber/wireplumber.conf.d/50-kiosk.conf <<'EOF'
wireplumber.settings = {
  device.routes.default-sink-volume = 1.0
}
EOF

  # 自分で書いた .bash_profile があれば残す
  if [ -f ~/.bash_profile ] && ! grep -q 'maintenance mode' ~/.bash_profile; then
    cp ~/.bash_profile ~/.bash_profile.before-kiosk
    echo "元の .bash_profile は ~/.bash_profile.before-kiosk に残しました"
  fi
  cat >~/.bash_profile <<'EOF'
[ -f ~/.profile ] && . ~/.profile

if [ -n "$SSH_CONNECTION" ]; then
  return
fi

if [ -z "$WAYLAND_DISPLAY" ] && [ "$(tty)" = /dev/tty1 ]; then
  if compgen -G '/dev/input/by-id/*-kbd' >/dev/null; then
    echo "Press ESC within 3 seconds for maintenance mode..."
    read -r -s -t 3 -n 1 key
    if [ "$key" = $'\e' ]; then
      echo "Maintenance mode"
      return
    fi
  fi

  while true; do
    systemd-cat -t kiosk-sway sway
    sleep 1
  done
fi
EOF
}

write_system_files() {
  # 映像と音声の通信で、受け皿があふれて欠けるのを防ぐ
  put 644 /etc/sysctl.d/99-webrtc-tuning.conf <<'EOF'
net.core.rmem_max = 1048576
net.core.wmem_max = 1048576
net.core.rmem_default = 262144
net.core.wmem_default = 262144
EOF

  # Wi-Fi の省電力は、通信の遅れと途切れのもとになる
  put 644 /etc/NetworkManager/conf.d/50-kiosk-wifi.conf <<'EOF'
[connection]
wifi.powersave = 2
EOF

  # リモコンの電源キーで本体が切れないようにする。本体の電源ボタンは、5 秒の長押しで切れる
  put 644 /etc/systemd/logind.conf.d/50-kiosk.conf <<'EOF'
[Login]
HandlePowerKey=ignore
HandlePowerKeyLongPress=poweroff
HandleSuspendKey=ignore
HandleHibernateKey=ignore
EOF
  put 644 /etc/udev/rules.d/99-disable-remote-power.rules <<'EOF'
ACTION=="add", SUBSYSTEM=="input", ATTRS{idVendor}=="1915", ATTRS{idProduct}=="1025", TAG-="power-switch"
EOF
}

# cmdline.txt は 1 行だけのファイル。自分が足した分を取り除いてから足し直す
set_cmdline() {
  local line word kept=()
  line=$(head -n1 "$CMDLINE")
  [[ $line == *root=* ]] || die "$CMDLINE の中身が想定と違うので、変えずに止めました"
  read -ra words <<<"$line"
  for word in "${words[@]}"; do
    case "$word" in
      video=HDMI-A-[12]:* | quiet | loglevel=* | consoleblank=*) ;;
      *) kept+=("$word") ;;
    esac
  done
  # Pi 4 と Pi 5 は HDMI の口が 2 つある。どちらに挿しても同じにする
  kept+=(quiet loglevel=0 consoleblank=0)
  kept+=("video=HDMI-A-1:1920x1080@60$1" "video=HDMI-A-2:1920x1080@60$1")
  [ -f "$CMDLINE.before-kiosk" ] || sudo cp "$CMDLINE" "$CMDLINE.before-kiosk"
  # 途中で電源が切れても起動できなくならないよう、書き終えてから入れ替える
  echo "${kept[*]}" | sudo tee "$CMDLINE.new" >/dev/null
  sync
  sudo mv "$CMDLINE.new" "$CMDLINE"
  sync
}

main "$@"
