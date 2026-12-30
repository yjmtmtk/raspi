#!/bin/bash
#
# Raspberry Pi を、起動すると指定 URL を全画面で開く端末にする (Pi 4 / Pi 5)
#
#   curl -L https://pi.yjm.app | bash          横画面
#   curl -L https://pi.yjm.app | bash -s 90    縦画面 (180 / 270 も可)
#
# このファイルを直接実行してもよい。URL も一緒に指定できる。
#
#   bash setup.sh 90 https://example.com/
#
# 入れた後は、同じことを kiosk-setup でできる。
#
#   kiosk-url             表示する URL を変える
#   kiosk-setup 90        向きを変える
#   kiosk-setup undo      キオスクにする前の状態に戻す
#
# 何度実行してもよい。設定済みの端末にも、そのまま上から入れられる。
# 途中で失敗したら、変えた設定は自動で元に戻る。

set -Eeuo pipefail

URL_FILE=/boot/firmware/kiosk_url.txt
CMDLINE=/boot/firmware/cmdline.txt
AUTOLOGIN=/etc/systemd/system/getty@tty1.service.d/autologin.conf
SETUP=/usr/local/bin/kiosk-setup

STATE=/var/lib/kiosk
BEFORE=$STATE/before # キオスクにする前の控え。最初の 1 回だけ取り、undo で使う
RUN=$STATE/run       # 今回の実行の前の控え。成功したら消す。残っていれば、途中で止まったしるし

# 以前の版が、起動を早くするために止めていたもの。残っていれば、OS の標準の状態に戻す
STOPPED=(
  /etc/systemd/system/{systemd-networkd.service,systemd-networkd.socket,systemd-networkd-wait-online.service}
  /etc/systemd/system/{NetworkManager-wait-online.service,rpi-usb-gadget-ics.service,udisks2.service}
  /etc/systemd/system/{e2scrub_all.timer,e2scrub_reap.service,man-db.timer,apt-listchanges.timer}
  /etc/systemd/system/{apt-daily.timer,apt-daily-upgrade.timer}
)

# この設定が作るか書き換えるファイルの全部。控えを取るのも戻すのも、この一覧で行う
FILES=(
  "$URL_FILE"
  "$CMDLINE"
  "$AUTOLOGIN"
  /etc/systemd/system/getty@tty1.service.d/kiosk.conf
  /etc/systemd/system/default.target
  /etc/systemd/system/kiosk-warm.service
  /etc/systemd/system/sysinit.target.wants/kiosk-warm.service
  /etc/systemd/system/kiosk-tv.service
  /etc/systemd/system/multi-user.target.wants/kiosk-tv.service
  /etc/sysctl.d/99-webrtc-tuning.conf
  /etc/cloud/cloud-init.disabled
  "${STOPPED[@]}"
  /etc/NetworkManager/conf.d/50-kiosk-wifi.conf
  /etc/chromium/policies/managed/kiosk.json
  /etc/systemd/logind.conf.d/50-kiosk.conf
  /etc/udev/rules.d/99-disable-remote-power.rules
  /usr/local/bin/kiosk
  /usr/local/bin/kiosk-tv
  /usr/local/bin/kiosk-status
  /usr/local/bin/kiosk-power
  /usr/local/bin/kiosk-maintenance
  /usr/local/bin/kiosk-url
  /usr/local/bin/kiosk-screen
  "$SETUP"
  "$HOME/.config/sway/config"
  "$HOME/.config/kiosk-screen"
  "$HOME/.config/wireplumber/wireplumber.conf.d/50-kiosk.conf"
  "$HOME/.bash_profile"
)

STEP=0
STEPS=6
STEP_NAME="準備"
REASON="" # die で伝えた理由
FAILED="" # 理由を伝えられずに失敗した命令
CHANGED="" # 控えを取り、設定を変え始めたら 1
KEEPALIVE=""

# step 名前 [英語の名前]: 最初の起動での導入 (make-sd.sh) は、日本語を出せない文字画面に出すので英語にする
step() {
  STEP=$((STEP + 1))
  STEP_NAME=${KIOSK_FIRSTBOOT:+${2:-}}
  STEP_NAME=${STEP_NAME:-$1}
  printf '\n== [%d/%d] %s\n' "$STEP" "$STEPS" "$STEP_NAME"
}
die() { REASON=$1; exit 1; }
put() { sudo install -D -m "$1" /dev/stdin "$2"; }   # 標準入力を root 所有のファイルにする
exists() { sudo test -e "$1" || sudo test -L "$1"; }

# 途中までしかダウンロードできなかったときに半端に動かないよう、全体を関数に入れる
main() {
  trap 'FAILED="$LINENO 行目: $BASH_COMMAND"' ERR
  trap 'die "中断されました"' INT TERM HUP
  trap 'finish $?' EXIT

  [ "$(id -u)" -ne 0 ] || die "sudo を付けずに、ふだんのユーザーで実行してください"
  [ -f "$CMDLINE" ] || die "$CMDLINE がありません。Raspberry Pi OS (Trixie) で実行してください"
  exec 8<"${CMDLINE%/*}"
  flock -n 8 || die "別の kiosk-setup が動いています。終わるのを待ってから実行してください"
  sudo true || die "sudo を使えるユーザーで実行してください"
  # 時間がかかっても、途中でパスワードを聞き直されないようにする
  while sleep 60 && kill -0 $$; do sudo -n true; done >/dev/null 2>&1 8<&- &
  KEEPALIVE=$!

  local owner
  owner=$(sudo cat "$BEFORE/home" 2>/dev/null || true)
  [ -z "$owner" ] || [ "$owner" = "$HOME" ] || die "前回と同じユーザー (ホームが $owner) で実行してください"

  if exists "$RUN"; then
    CHANGED=1
    echo "前回が途中で止まっていたので、その前の状態に戻してから始めます"
    restore "$RUN"
    sudo rm -rf "$RUN"
    CHANGED=""
  fi

  if [ "${1:-}" = undo ]; then
    undo
  else
    setup "$@"
  fi
}

setup() {
  local rotate=${1:-0} url=${2:-} kernel_rotate model self free

  STEPS=6
  step "確認" "Checking"
  case "$rotate" in
    # カーネル (起動中の文字画面) は Sway と回る向きが逆
    0) kernel_rotate="" ;;
    90) kernel_rotate=",rotate=270" ;;
    180) kernel_rotate=",rotate=180" ;;
    270) kernel_rotate=",rotate=90" ;;
    *) die "向きは 0 / 90 / 180 / 270 のどれかです: $rotate" ;;
  esac
  self=$(realpath -- "${BASH_SOURCE[0]:-}" 2>/dev/null || true)
  [ -f "$self" ] || die "ファイルに保存してから、bash setup.sh のように実行してください"

  model=$(tr -d '\0' 2>/dev/null </proc/device-tree/model || true)
  echo "機種: ${model:-不明} / 向き: $rotate"
  case "$model" in
    *"Pi 4"* | *"Compute Module 4"* | *"Pi 5"* | *"Compute Module 5"*) ;;
    *) echo "注意: Pi 4 / Pi 5 以外は想定していません。このまま続けます。" ;;
  esac
  free=$(df --output=avail -m / | tail -n1 | tr -d ' ')
  [ -x /usr/bin/chromium ] || [ "$free" -ge 1500 ] ||
    die "SD カードの空きが足りません (残り ${free}MB)。1500MB 以上あけてください"

  if [ -z "$url" ] && [ ! -s "$URL_FILE" ]; then
    read -r -p "表示するURLを入力してください: " url </dev/tty || true
    url=${url:-https://example.com}
  fi

  step "必要なパッケージ (数分かかります)" "Installing packages (takes several minutes)"
  # 前に電源が切れるなどして、入れかけのまま残ったものがあれば済ませる
  sudo dpkg --configure -a || echo "注意: 入れかけのパッケージを直せませんでした。このまま続けます。"
  sudo apt-get update -o APT::Update::Error-Mode=any ||
    echo "注意: パッケージ一覧の一部を取得できませんでした。手元の一覧で続けます。"
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    -o DPkg::Lock::Timeout=300 -o APT::Keep-Downloaded-Packages=false \
    sway chromium python3 fuzzel \
    pipewire pipewire-pulse wireplumber rtkit \
    fonts-ipafont-gothic fonts-ipafont-mincho \
    cec-utils v4l-utils ir-keytable ||
    die "パッケージを入れられませんでした。ネットワークと SD カードの空きを確かめてください"

  step "いまの設定の控え" "Backing up settings"
  exists "$BEFORE" || save "$BEFORE"
  save "$RUN"
  CHANGED=1
  echo "$STATE に保存しました"

  step "起動スクリプト" "Installing the kiosk"
  if [ -n "$url" ]; then
    echo "$url" | sudo tee "$URL_FILE" >/dev/null
  fi
  write_kiosk
  write_tv
  write_status
  write_power
  write_maintenance
  write_url
  write_screen
  write_user_files "$rotate"
  [ "$self" = "$SETUP" ] || put 755 "$SETUP" <"$self"

  step "システム設定" "Changing system settings"
  sudo raspi-config nonint do_boot_behaviour B2 || die "自動ログインを設定できませんでした"
  [ -f "$AUTOLOGIN" ] || die "自動ログインを設定できませんでした"
  write_system_files
  sudo systemctl daemon-reload
  sudo systemctl enable kiosk-tv.service kiosk-warm.service
  # Pi 4 と Pi 5 は HDMI の口が 2 つある。どちらに挿しても同じにする
  set_cmdline quiet loglevel=0 \
    "video=HDMI-A-1:1920x1080@60$kernel_rotate" "video=HDMI-A-2:1920x1080@60$kernel_rotate"

  step "片付け" "Cleaning up"
  commit
  # 中身は kiosk-setup に入ったので、ダウンロードしたものは消す。git で管理しているものは残す
  if [[ $self != "$SETUP" && ${self##*/} == setup*.sh ]] && ! in_git "${self%/*}"; then
    rm -f -- "$self" && echo "$self を消しました (次からは kiosk-setup で実行できます)"
  fi

  echo
  echo "できました。URL を変えるときは kiosk-url、向きを変えるときは kiosk-setup 90、元に戻すときは kiosk-setup undo です。"
  restart
}

undo() {
  STEPS=3
  exists "$BEFORE" || die "控えがないので戻せません (まだ導入していないか、すでに戻してあります)"

  step "いまの設定の控え"
  save "$RUN"
  CHANGED=1

  step "キオスクにする前の状態に戻す"
  restore "$BEFORE" undo
  echo "戻しました"

  step "片付け"
  commit
  sudo rm -rf "$STATE"

  echo
  echo "入れたパッケージは、ほかで使っているかもしれないので残しています。"
  if [ -d ~/.config/kiosk-chromium ]; then
    echo "キオスクで使っていたログイン状態などは ~/.config/kiosk-chromium に残っています。不要なら消してください。"
  fi
  restart
}

# ここまで来たら成功。以後は、中断されても元に戻さない
commit() {
  sync
  sudo rm -rf "$RUN.done"
  sudo mv "$RUN" "$RUN.done"
  CHANGED=""
  sudo rm -rf "$RUN.done"
  sync
}

restart() {
  trap - INT TERM HUP ERR
  trap 'stop_keepalive' EXIT
  [ -z "${KIOSK_FIRSTBOOT:-}" ] || return 0 # 呼び出した側が再起動する (make-sd.sh)
  echo "5秒後に再起動します (やめるときは Ctrl+C。設定は次の起動から効きます)"
  sleep 5
  sudo reboot
}

in_git() {
  local dir=$1
  while [ -n "$dir" ]; do
    [ ! -e "$dir/.git" ] || return 0
    dir=${dir%/*}
  done
  return 1
}

stop_keepalive() { [ -z "$KEEPALIVE" ] || kill "$KEEPALIVE" 2>/dev/null || true; }

# 終わるときに必ず通る。失敗なら、場所と理由を伝えて元に戻す
finish() {
  local code=$1 code_restore
  trap - ERR EXIT
  trap '' INT TERM HUP # 戻している途中で止められないようにする
  set +e
  stop_keepalive
  [ "$code" -ne 0 ] || return 0

  {
    echo
    echo "== 失敗しました: [$STEP/$STEPS] $STEP_NAME"
    echo "理由: ${REASON:-命令が失敗しました ($FAILED)}"
    if [ -n "$CHANGED" ]; then
      # if の条件の中では set -e が効かないので、結果を受け取ってから分ける
      (set -e; restore "$RUN")
      code_restore=$?
      if [ "$code_restore" -eq 0 ]; then
        sudo rm -rf "$RUN"
        echo "変えた設定は、実行する前の状態に戻しました。入れたパッケージは残しています。"
      else
        echo "設定を元に戻せませんでした。再起動せずに、もう一度実行してください。続きから戻します。"
      fi
    else
      echo "設定は変えていません。"
    fi
    echo "直してから、同じコマンドをもう一度実行してください。繰り返すときは、この表示をそのまま控えてください。"
  } >&2
  exit "$code"
}

# FILES のいまの状態を控える。書き終えてから名前を付けるので、半端な控えは残らない
save() {
  local dir=$1 file parent
  sudo rm -rf "$dir.new"
  sudo install -d -m 700 "$STATE" # 控えには URL が入るので、ほかのユーザーに見せない
  sudo mkdir -p "$dir.new/files"
  echo "$HOME" | sudo tee "$dir.new/home" >/dev/null
  sudo touch "$dir.new/absent-dirs"
  for file in "${FILES[@]}"; do
    if exists "$file"; then
      sudo mkdir -p "$dir.new/files${file%/*}"
      sudo cp -a "$file" "$dir.new/files$file"
    else
      parent=${file%/*}
      while ! exists "$parent"; do
        echo "$parent" | sudo tee -a "$dir.new/absent-dirs" >/dev/null
        parent=${parent%/*}
      done
    fi
  done
  sync
  sudo mv -T "$dir.new" "$dir"
  sync
}

# 控えのとおりに戻す。1 つずつ入れ替えるので、途中で止まってもやり直せる
restore() {
  local dir=$1 undo=${2:-} file absent parent old
  sudo test -d "$dir/files" # 控えを読めないまま、消し始めないように
  for file in "${FILES[@]}"; do
    if exists "$dir/files$file"; then
      if [ -n "$undo" ] && [ "$file" = "$URL_FILE" ]; then
        continue # 後から変えた URL を、古いものに戻さない
      fi
      if [ -n "$undo" ] && [ "$file" = "$CMDLINE" ]; then
        # 丸ごと戻すと、後で変わったディスクの指定まで戻って起動できなくなりうる。自分の分だけ戻す
        old=$(sudo head -n1 "$dir/files$file")
        read -ra old <<<"$old"
        mapfile -t old < <(printf '%s\n' "${old[@]}" | grep -E "$OURS" || true)
        set_cmdline "${old[@]}"
        continue
      fi
      sudo mkdir -p "${file%/*}"
      sudo cp -aT "$dir/files$file" "$file.kiosk-new"
      sudo mv -fT "$file.kiosk-new" "$file"
    else
      sudo rm -f "$file" "$file.kiosk-new"
    fi
  done
  # この設定のために作ったフォルダーは、空なら消す
  absent=$(sudo sort -ru "$dir/absent-dirs")
  while read -r parent; do
    if [ -n "$parent" ] && [ -d "$parent" ]; then
      sudo rmdir --ignore-fail-on-non-empty "$parent"
    fi
  done <<<"$absent"
  sudo systemctl daemon-reload
  sync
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
    # これがないと、カメラを PipeWire 経由で探し、必要な部品 (xdg-desktop-portal) がないので 1 つも見つからない
    "--disable-features=WebRtcPipeWireCamera",
    "--kiosk",
    "--hide-scrollbars",  # 見た目だけ消す。スクロールはできる
    "--noerrdialogs",
    "--password-store=basic",
    "--autoplay-policy=no-user-gesture-required",
    "--use-fake-ui-for-media-stream",
    # タッチ画面で、誤って拡大したり前のページに戻ったりしないように
    "--disable-pinch",
    "--overscroll-history-navigation=0",
    # 見張りのために「自動操作中」とみなされ、表示が変わるサイトがあるのを防ぐ
    "--disable-blink-features=AutomationControlled",
]

# 開いたページの中で動かし、ブラウザのショートカットだけを止める。キーは先にページに届く
GUARD = r"""
(() => {
  // 入力欄の編集に使うものだけは、ブラウザに任せる
  const EDIT = /^([acvxzybi]|arrow.*|home|end|backspace|delete|insert|enter)$/;
  const EDIT_SHIFT = /^([vz]|arrow.*|home|end)$/;
  const BROWSER = /^(f\d+|browser(?!back$).*|launch.*|print|printscreen|new|open|close|save|zoom.*|find|help)$/;
  const isShortcut = e => {
    const key = (e.key || "").toLowerCase();
    if (/^(control|shift|alt|meta|altgraph)$/.test(key)) return false;
    if (e.altKey || e.metaKey) return true;
    if (e.ctrlKey) return !(e.shiftKey ? EDIT_SHIFT : EDIT).test(key);
    return BROWSER.test(key) || (e.shiftKey && key === "escape");
  };
  const opensWindow = e => {
    const link = e.composedPath().find(n => n.localName === "a" && n.href);
    return link && (e.button === 1 || e.ctrlKey || e.shiftKey || e.metaKey) ? link : null;
  };
  // ページの処理が先に動くよう、最後に止める。ページが途中で伝わるのを止めたときは、そこで止める
  const block = (type, match) => {
    addEventListener(type, e => {
      if (!match(e)) return;
      for (const name of ["stopPropagation", "stopImmediatePropagation"]) {
        const original = e[name];
        e[name] = function () { e.preventDefault(); original.call(e); };
      }
    }, true);
    addEventListener(type, e => { if (match(e)) e.preventDefault(); });
  };
  block("keydown", isShortcut);
  block("contextmenu", () => true);
  // Shift+Enter などでリンクを開くと別の窓が出る。同じ窓で開き直す
  addEventListener("click", e => {
    const link = opensWindow(e);
    if (!link || e.defaultPrevented) return;
    e.preventDefault();
    setTimeout(() => link.click()); // Enter で押している最中は、重ねて押せない
  });
  block("auxclick", opensWindow);
  // Ctrl とホイールの拡大。ふだんのスクロールを遅くしないよう、Ctrl を押している間だけ見る
  const noZoom = e => e.preventDefault();
  addEventListener("keydown", e => { if (e.key === "Control") addEventListener("wheel", noZoom, { passive: false }); }, true);
  addEventListener("keyup", e => { if (e.key === "Control") removeEventListener("wheel", noZoom); }, true);
})();
"""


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


def wait_for_site():
    """サイトが返事をするまで待つ。時計合わせが済むまでの証明書エラーも、ここで待つ"""
    deadline = time.monotonic() + NETWORK_WAIT
    reason = ""
    while time.monotonic() < deadline:
        url = read_url()  # 待っている間に kiosk-url で変わることがある
        if not url.startswith(("http://", "https://")):
            return
        try:
            parts = urlsplit(url)
            origin = f"{parts.scheme}://{parts.netloc.rpartition('@')[2]}/"
            urllib.request.urlopen(origin, timeout=5).close()
            return
        except urllib.error.HTTPError:
            return  # エラーの返事でも、つながってはいる
        except (OSError, ssl.SSLError, ValueError) as e:
            reason = e
        time.sleep(0.2)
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
    """以前の版で使っていた設定やログイン状態を引き継ぐ (元のものは残す)"""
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
        elif method == "Target.attachedToTarget" and message["params"]["targetInfo"]["type"] == "iframe":
            self.guard(message["params"]["sessionId"])  # ほかのサイトのページが、中に埋め込まれている
        elif method == "Target.detachedFromTarget" and message["params"].get("sessionId") == self.session:
            self.session, self.dialog = None, False
        return message

    def send(self, method, params=None, session=None):
        self.next_id += 1
        message = {"id": self.next_id, "method": method, "params": params or {}}
        if session:
            message["sessionId"] = session
        try:
            os.write(self.tx, json.dumps(message).encode() + b"\0")
        except BrokenPipeError:
            raise Gone from None

    def guard(self, session):
        """ショートカットを止める。いま開いているページにも、この後に開くページにも効く"""
        self.send("Page.enable", session=session)
        self.send("Page.addScriptToEvaluateOnNewDocument", {"source": GUARD, "runImmediately": True}, session)
        self.send("Target.setAutoAttach", {"autoAttach": True, "waitForDebuggerOnStart": False, "flatten": True}, session)

    def call(self, method, params=None, session=None):
        """命令を送って返事を待つ。時間内に返事がなければ None"""
        self.send(method, params, session)
        wanted = self.next_id
        deadline = time.monotonic() + ANSWER_WITHIN
        while (left := deadline - time.monotonic()) > 0:
            answer = self.receive(left)
            if answer and answer.get("id") == wanted:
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
            self.guard(self.session)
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
    for _ in range(20):  # ページができたら、すぐにショートカットを止める
        browser.rest(0.5)
        if browser.crashed or browser.look() is not None:
            break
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
    wait_for_site()
    prepare_profile()

    pause = 1
    while sway_alive():
        started = time.monotonic()
        home = read_url()  # kiosk-url で変わっていれば、新しい方を開く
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
        if time.monotonic() - started > 60 or read_url() != home:
            pause = 1
        else:
            pause = min(pause * 2, 30)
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
echo "名前:     $(hostname).local"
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
# 起動してから、読み取りが間に合わずに捨てた UDP の数。通話の後に増えていたら、受け皿が足りていない
dropped=$(cat /proc/net/snmp /proc/net/snmp6 2>/dev/null | awk '
  $1 == "Udp:" && !n { for (i = 2; i <= NF; i++) if ($i == "RcvbufErrors") n = i; next }
  $1 == "Udp:" { sum += $n }
  $1 == "Udp6RcvbufErrors" { sum += $2 }
  END { print sum + 0 }')
echo "UDP あふれ: $dropped 個 (起動してから)"
echo "映像出力:"
for c in /sys/class/drm/card*-HDMI-A-*; do
  [ -e "$c/status" ] && echo "  ${c##*card?-}: $(cat "$c/status")"
done
kiosk-screen | sed 's/^/  いまの表示 /'
echo "カメラ:"
for c in /sys/class/video4linux/video*; do
  [[ $(readlink -f "$c/device" 2>/dev/null) == */usb* ]] && cat "$c/name"
done | sort -u | sed 's/^/  /' | grep . || echo "  USB カメラが見つかりません。ケーブルと差し込み口を確かめてください"
echo "最近の記録:"
journalctl -b -t kiosk -t kiosk-tv -n 15 --no-pager -o short 2>/dev/null | sed 's/^/  /'
EOF
}

# 電源ボタンを押したときの動き。ページが固まっていても使えるよう、確認はブラウザとは別に出す
write_power() {
  put 755 /usr/local/bin/kiosk-power <<'EOF'
#!/usr/bin/python3 -I
"""電源ボタンを押したときの動き。本体のボタンもリモコンも同じ

短く押す              確認を出す。最初に選ばれているのは「やめる」
確認中に短く押す      確認を閉じる。戻る (Esc) でも閉じる
確認中に 10 秒放置    確認を閉じる。キーを押すと数え直す
1.5 秒押し続ける      確認が出ていてもいなくても、電源を切る
"""

import fcntl
import glob
import os
import select
import struct
import subprocess
import sys
import time

HOLD = 1.5  # 長押しとみなす長さ (秒)
IDLE = 10  # 放っておくと確認を閉じるまでの長さ (秒)
EVIOCGKEY = 0x80604518  # いま押されているキーの一覧 (96 バイト) を読む
EV_KEY = 1
KEY_POWER = 116
EVENT = struct.Struct("llHHi")

KEYS = b"""[key-bindings]
cancel=Escape XF86Back
execute=Return KP_Enter
prev=Up Left
next=Down Right
cursor-left=none
cursor-right=none
"""
LOOK = """--width=22 --layer=overlay --font=sans-serif:size=32 --line-height=80
--horizontal-pad=60 --vertical-pad=40 --inner-pad=24
--background-color=1c1c1eff --text-color=d0d0d0ff --prompt-color=ffffffff --input-color=ffffffff
--selection-color=ffffffff --selection-text-color=000000ff
--border-color=ffffffff --border-width=3 --border-radius=24""".split()

inputs = []
for path in glob.glob("/dev/input/event*"):
    try:
        inputs.append(os.open(path, os.O_RDONLY | os.O_NONBLOCK))
    except OSError:
        pass


def power_is_down():
    for fd in inputs:
        try:
            keys = fcntl.ioctl(fd, EVIOCGKEY, bytes(96))
        except OSError:  # 途中で抜かれた
            continue
        if keys[KEY_POWER // 8] >> KEY_POWER % 8 & 1:
            return True
    return False


def held():
    end = time.monotonic() + HOLD
    while power_is_down():
        if time.monotonic() >= end:
            return True
        time.sleep(0.05)
    return False


def key_pressed(wait):
    """wait 秒の間にキーが押されたか"""
    pressed = False
    for fd in select.select(inputs, [], [], wait)[0]:
        try:
            data = os.read(fd, EVENT.size * 64)
        except OSError:
            inputs.remove(fd)
            continue
        pressed |= any(kind == EV_KEY and value for _, _, kind, _, value in EVENT.iter_unpack(data))
    return pressed


def show(prompt, *choices):
    config = os.memfd_create("fuzzel")
    os.write(config, KEYS)
    menu = subprocess.Popen(
        ["fuzzel", "--dmenu", "--index", f"--config=/proc/self/fd/{config}", f"--prompt={prompt}", f"--lines={len(choices)}", *LOOK],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, pass_fds=[config],
        env={**os.environ, "LC_ALL": "C.UTF-8"},  # 日本語の設定がない端末でも、文字を出せるように
    )
    menu.stdin.write("\n".join(choices))
    menu.stdin.close()
    return menu


def close_dialog():
    subprocess.run(["pkill", "-x", "-u", str(os.getuid()), "fuzzel"])


def power_off():
    os.sync()  # 本体のボタンは、押し続けると 5 秒ほどで強制的に切れる。その前に書き込みを済ませる
    if subprocess.run(["systemctl", "poweroff"]).returncode:
        subprocess.run(["sudo", "-n", "systemctl", "poweroff"])


if held():
    close_dialog()
    time.sleep(0.1)
    show("電源を切ります。指を離してください")
    power_off()
    sys.exit()

lock = open(os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "kiosk-power.lock"), "w")
try:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:  # もう出ているので閉じる
    close_dialog()
    sys.exit()

menu = show("電源を切りますか？", f"やめる（{IDLE} 秒で閉じます）", "電源を切る（ボタン長押しでも切れます）")
last = time.monotonic()
while menu.poll() is None:
    if key_pressed(0.1):
        last = time.monotonic()
    elif time.monotonic() - last >= IDLE:
        menu.terminate()
        menu.wait()
if menu.stdout.read().strip() == "1":
    power_off()
EOF
}

# 起動中の Esc の長押しで、キオスクをやめて文字の画面にする
write_maintenance() {
  put 755 /usr/local/bin/kiosk-maintenance <<'EOF'
#!/usr/bin/python3 -I
"""起動してから 20 秒の間に Esc が 1 秒押され続けたら、Sway を終わらせる"""

import fcntl
import glob
import os
import subprocess
import time
from pathlib import Path

WATCH = 20  # 見張る長さ (秒)
HOLD = 1  # 押し続ける長さ (秒)
EVIOCGKEY = 0x80604518  # いま押されているキーの一覧 (96 バイト) を読む
KEY_ESC = 1

opened = {}


def esc_is_down():
    for path in glob.glob("/dev/input/event*"):  # 後から認識されるキーボードもある
        try:
            if path not in opened:
                opened[path] = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC)
            keys = fcntl.ioctl(opened[path], EVIOCGKEY, bytes(96))
            if keys[KEY_ESC // 8] >> KEY_ESC % 8 & 1:
                return True
        except OSError:
            opened.pop(path, None)
    return False


end = time.monotonic() + WATCH
since = None
while (now := time.monotonic()) < end or since is not None:
    if not esc_is_down():
        since = None
    elif since is None:
        since = now
    elif now - since >= HOLD:
        Path(os.environ["XDG_RUNTIME_DIR"], "kiosk-maintenance").touch()
        for _ in range(20):  # ちょうど起動するところだったときのために、少しの間くり返す
            subprocess.run(["pkill", "-x", "-u", str(os.getuid()), "sway"])
            time.sleep(0.1)
        break
    time.sleep(0.05)
EOF
}

# 表示する URL を変えるコマンド
write_url() {
  put 755 /usr/local/bin/kiosk-url <<'EOF'
#!/bin/bash
# kiosk-url              今の URL を見て、新しい URL を入れる
# kiosk-url "https://…"  すぐに変える

FILE=/boot/firmware/kiosk_url.txt
BROWSER='^/usr/lib/chromium/chromium .*--remote-debugging-pipe'

die() { echo "変えませんでした: $*" >&2; exit 1; }

if [ $# -gt 1 ]; then
  die "URL に空白が入っています。kiosk-url だけを実行して、後から貼り付けてください"
elif [ $# -eq 1 ]; then
  url=$1
else
  echo "今の URL: $(cat "$FILE" 2>/dev/null)"
  read -r -p "新しい URL (変えないなら Enter だけ): " url
fi

# 前後の空白と、一緒に貼り付けた引用符を取る
url=$(printf '%s' "$url" | sed -E "s/^[[:space:]\"']+//; s/[[:space:]\"']+\$//")
if [ -z "$url" ]; then
  echo "変えていません。"
  exit 0
fi
[[ $url != *[[:space:]]* ]] || die "URL に空白が入っています"
if [[ $url =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}(:[0-9]+)?([/?#].*)?$ ]]; then
  url="https://$url"
fi
[[ $url =~ ^(https?://[^/?#]+|file:///.) ]] || die "https:// か http:// で始まる URL を入れてください"

# 途中で電源が切れても空にならないよう、書き終えてから入れ替える
echo "$url" | sudo tee "$FILE.new" >/dev/null || die "保存できませんでした"
sudo mv "$FILE.new" "$FILE" || die "保存できませんでした"
sync
echo "変えました: $url"

# ブラウザを閉じると、見張りが新しい URL で開き直す
if sudo pkill -TERM -f -- "$BROWSER"; then
  echo "画面は数秒で切り替わります。"
elif pgrep -x sway >/dev/null; then
  echo "まもなく画面に出ます。"
else
  echo "次の起動から表示します。今すぐ表示するには sudo reboot を実行してください。"
fi
EOF
}

# 画面の大きさに合わせて、表示の倍率を決めるコマンド
write_screen() {
  put 755 /usr/local/bin/kiosk-screen <<'EOF'
#!/usr/bin/python3 -I
"""画面の大きさに関わらず、ページからはいつも 1920x1080 (縦なら 1080x1920) に見えるようにする

kiosk-screen        いまの画面の大きさと倍率を見る
kiosk-screen fhd    フル HD で出す (標準)。出せない画面には、その画面の大きさに縮めて出す
kiosk-screen 4k     4K の画面には 4K の細かさで出す。4K でない画面では fhd と同じ
"""

import ctypes
import fcntl
import glob
import json
import math
import os
import struct
import subprocess
import sys
from pathlib import Path

CHOICE = Path.home() / ".config/kiosk-screen"
WIDTH, HEIGHT = 1920, 1080

GETCONNECTOR = 0xC05064A7  # 画面につながる口の情報を読む DRM の命令
CONNECTOR = struct.Struct("4Q12I")
MODE = struct.Struct("I10H3I32s")
PREFERRED, FROM_SCREEN = 1 << 3, 1 << 6  # 画面が勧める大きさ / 画面が自分で伝えてきた大きさ
INTERLACE = 1 << 4


def real_modes(name):
    """画面が自分で「出せる」と伝えてきた大きさ {(幅, 高さ, mHz): 画面の勧めか}。わからなければ空

    Sway の一覧には cmdline.txt の video= で足した 1920x1080 も混ざるので、カーネルに直接聞く
    """
    modes = {}
    for port in glob.glob(f"/sys/class/drm/card*-{name}"):
        try:
            if not Path(port, "edid").read_bytes():
                continue
            connector = int(Path(port, "connector_id").read_text())
            card = os.open("/dev/dri/" + Path(port).name.split("-")[0], os.O_RDWR | os.O_CLOEXEC)
        except (OSError, ValueError):
            continue
        try:
            ask = [0] * 16
            ask[8] = connector
            count = CONNECTOR.unpack(fcntl.ioctl(card, GETCONNECTOR, CONNECTOR.pack(*ask)))[4]
            if not count:
                continue
            room = ctypes.create_string_buffer(MODE.size * count)
            ask[1], ask[4] = ctypes.addressof(room), count
            count = min(count, CONNECTOR.unpack(fcntl.ioctl(card, GETCONNECTOR, CONNECTOR.pack(*ask)))[4])
        except OSError:
            continue
        finally:
            os.close(card)
        for m in MODE.iter_unpack(room.raw[: MODE.size * count]):
            clock, width, total_w, height, total_h, flags, kind = m[0], m[1], m[4], m[6], m[9], m[12], m[13]
            if kind & FROM_SCREEN and not flags & INTERLACE and total_w and total_h:
                modes[width, height, clock * 1000000 // (total_w * total_h)] = bool(kind & PREFERRED)
    return modes


def pick(modes, real, choice):
    """使う大きさ (幅, 高さ, mHz) を選ぶ。modes は Sway が出せる大きさ"""

    def best(width, height, among):
        same = [m for m in among if m[:2] == (width, height)]
        return min(same, key=lambda m: abs(m[2] - 60000), default=None)

    known = {m: any(m[:2] == r[:2] and abs(m[2] - r[2]) < 100 and p for r, p in real.items())
             for m in modes if any(m[:2] == r[:2] and abs(m[2] - r[2]) < 100 for r in real)}
    if not known:  # 画面の情報を読めない。ほとんどの画面で映るフル HD にする
        return best(WIDTH, HEIGHT, modes)
    if choice == "4k" and (found := best(3840, 2160, known)):
        return found
    return best(WIDTH, HEIGHT, known) or max(known, key=lambda m: (known[m], m[0] * m[1], -abs(m[2] - 60000)))


def scale_for(width, height):
    """ページに 1920x1080 以上が入る、いちばん大きい倍率。Sway が扱える 1/120 きざみにする"""
    return math.floor(min(width / WIDTH, height / HEIGHT) * 120 + 1e-6) / 120


def sway(*args):
    return subprocess.run(["swaymsg", *args], capture_output=True, text=True)


def outputs():
    try:
        return [o for o in json.loads(sway("-t", "get_outputs").stdout) if o.get("active") and o.get("current_mode")]
    except ValueError:
        return []


tried = {}


def adjust():
    try:
        choice = CHOICE.read_text().strip()
    except OSError:
        choice = "fhd"
    for output in outputs():
        name, now = output["name"], output["current_mode"]
        modes = [(m["width"], m["height"], m["refresh"]) for m in output["modes"]]
        mode = pick(modes, real_modes(name), choice)
        if mode is None:
            continue
        scale = scale_for(*mode[:2])
        if (now["width"], now["height"], now["refresh"]) == mode and abs(output["scale"] - scale) < 0.001:
            tried.pop(name, None)
            continue
        want = (mode, tuple(modes))
        if tried.get(name) == want:
            continue  # 一度頼んでもだめだった。繰り返さない
        tried[name] = want
        width, height, refresh = mode
        print(f"{name}: {width}x{height} 倍率 {scale:.3g} にします", flush=True)
        sway(f"output {name} mode {width}x{height}@{refresh / 1000:.3f}Hz scale {scale:.7f}")


def show():
    found = outputs()
    for o in found:
        mode, page = o["current_mode"], o["rect"]
        print(f"{o['name']}: {mode['width']}x{mode['height']} {mode['refresh'] / 1000:.0f}Hz、倍率 {o['scale']:.3g}"
              f" (ページからは {page['width']}x{page['height']})")
    if not found:
        print("画面が見つかりません")


if "SWAYSOCK" not in os.environ:  # SSH から使うとき
    socks = sorted(glob.glob(f"/run/user/{os.getuid()}/sway-ipc.*.sock"), key=os.path.getmtime)
    if socks:
        os.environ["SWAYSOCK"] = socks[-1]

match sys.argv[1:]:
    case []:
        show()
    case ["4k" | "fhd" as choice]:
        CHOICE.write_text(choice + "\n")
        adjust()
        show()
    case ["watch"]:  # Sway から動かす。画面をつなぎ替えたら合わせ直す
        with subprocess.Popen(["swaymsg", "-t", "subscribe", "-m", '["output"]'], stdout=subprocess.PIPE, text=True) as events:
            adjust()
            for _ in events.stdout:
                adjust()
    case _:
        sys.exit(__doc__.strip())
EOF
}

write_user_files() {
  local transform=""
  [ "$1" = 0 ] || transform=" transform $1"

  mkdir -p ~/.config/sway ~/.config/wireplumber/wireplumber.conf.d

  # 音量キーには何も割り当てない。開いているページがリモコンのボタンとして使えるように
  cat >~/.config/sway/config <<EOF
seat seat0 hide_cursor 3000

# 起動してすぐはフル HD。出せない画面なら、kiosk-screen がその画面に合わせて直す
output * mode 1920x1080 scale 1$transform
exec systemd-cat -t kiosk /usr/local/bin/kiosk-screen watch

# Ctrl+Alt+F2 などで、文字の画面に切り替わらないようにする
input type:keyboard xkb_options srvrkeys:none

# 電源ボタン。ページがキーを独り占めしていても効くようにする
bindsym --inhibited --no-repeat XF86PowerOff exec /usr/local/bin/kiosk-power

exec systemd-cat -t kiosk /usr/local/bin/kiosk
EOF

  # 後からつないだスピーカーやテレビも、最初から最大の音量にする
  cat >~/.config/wireplumber/wireplumber.conf.d/50-kiosk.conf <<'EOF'
wireplumber.settings = {
  device.routes.default-sink-volume = 1.0
}
EOF

  cat >~/.bash_profile <<'EOF'
[ -f ~/.profile ] && . ~/.profile

if [ -n "$SSH_CONNECTION" ]; then
  return
fi

if [ -z "$WAYLAND_DISPLAY" ] && [ "$(tty)" = /dev/tty1 ]; then
  # Esc の長押しは裏で見張るので、起動は待たせない
  rm -f "$XDG_RUNTIME_DIR/kiosk-maintenance"
  stty -echo
  (/usr/local/bin/kiosk-maintenance &)

  while [ ! -e "$XDG_RUNTIME_DIR/kiosk-maintenance" ]; do
    systemd-cat -t kiosk-sway sway
    sleep 1
  done
  echo "Maintenance mode (type 'exit' to go back to the kiosk)"
  while read -r -s -t 0.5 -n 1; do :; done # 押し続けた Esc を読み捨てる
  stty echo
fi
EOF
}

write_system_files() {
  # 以前はここで UDP の受け皿を広げていた。標準の大きさで足りるので、残っていれば消す
  sudo rm -f /etc/sysctl.d/99-webrtc-tuning.conf

  # キオスクにする前から止めてあったものは、そのままにする
  local file
  for file in "${STOPPED[@]}"; do
    # 中身があれば、この設定が置いたものではない
    exists "$BEFORE/files$file" || sudo test -s "$file" || sudo rm -f "$file"
  done

  # 起動を早くする 3 つ。Pi 5 の実機で測り、効いたものだけを入れている (再起動からページが出るまで 28 秒が 21 秒)
  # 自動ログインは標準だと、ほかのサービスの起動が終わるのを最大 5 秒待つ (Type=idle)
  put 644 /etc/systemd/system/getty@tty1.service.d/kiosk.conf <<'EOF'
[Service]
Type=simple
EOF
  # 最初の設定を済ませるためのもので、2 回目からの起動では要らない
  [ ! -d /etc/cloud ] || put 644 /etc/cloud/cloud-init.disabled </dev/null
  # 大きい Chromium 本体を、ほかの読み込みのじゃまをしない優先度で、先に読んでおく
  put 644 /etc/systemd/system/kiosk-warm.service <<'EOF'
[Unit]
Description=Read the browser into memory early
DefaultDependencies=no
After=local-fs.target
Conflicts=shutdown.target
Before=shutdown.target

[Service]
ExecStart=-/usr/bin/cat /usr/lib/chromium/chromium
StandardOutput=null
IOSchedulingClass=idle

[Install]
WantedBy=sysinit.target
EOF

  # 端末の言語と違うページで出る、翻訳の案内を止める (起動時の --disable-features=Translate では出てしまう)
  put 644 /etc/chromium/policies/managed/kiosk.json <<'EOF'
{ "TranslateEnabled": false }
EOF

  # Wi-Fi の省電力は、通信の遅れと途切れのもとになる
  put 644 /etc/NetworkManager/conf.d/50-kiosk-wifi.conf <<'EOF'
[connection]
wifi.powersave = 2
EOF

  # 電源キーですぐに切れないようにする (代わりに kiosk-power が確認し、1.5 秒の長押しで切る)。
  # 画面が動いていないときも、本体の電源ボタンは 5 秒の長押しで切れる
  put 644 /etc/systemd/logind.conf.d/50-kiosk.conf <<'EOF'
[Login]
HandlePowerKey=ignore
HandlePowerKeyLongPress=poweroff
# キーボードのスリープや再起動のキーで止まらないように
HandleSuspendKey=ignore
HandleSuspendKeyLongPress=ignore
HandleHibernateKey=ignore
HandleHibernateKeyLongPress=ignore
HandleRebootKey=ignore
HandleRebootKeyLongPress=ignore
EOF
  # 以前はここで、特定のリモコンの電源ボタンだけを止めていた。今はどの機器でも kiosk-power が受けるので、残っていれば消す
  sudo rm -f /etc/udev/rules.d/99-disable-remote-power.rules
}

# cmdline.txt のうち、この設定が扱う単語
OURS='^(video=HDMI-A-[12]:.*|quiet|loglevel=.*|consoleblank=.*)$'

# cmdline.txt は 1 行だけのファイル。自分が扱う単語を取り除いてから、引数の単語を足す
set_cmdline() {
  local line word words kept=()
  line=$(head -n1 "$CMDLINE")
  [[ $line == *root=* ]] || die "$CMDLINE の中身が想定と違います"
  read -ra words <<<"$line"
  for word in "${words[@]}"; do
    [[ $word =~ $OURS ]] || kept+=("$word")
  done
  kept+=("$@")
  # 途中で電源が切れても起動できなくならないよう、書き終えてから入れ替える
  echo "${kept[*]}" | sudo tee "$CMDLINE.kiosk-new" >/dev/null
  sync
  sudo mv "$CMDLINE.kiosk-new" "$CMDLINE"
  sync
}

main "$@"
