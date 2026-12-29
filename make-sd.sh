#!/bin/bash
#
# microSD を、ラズパイに挿して電源を入れるだけでキオスクになるようにする (Mac で実行する)
#
#   1. Raspberry Pi Imager で「Raspberry Pi OS Lite (64-bit)」を microSD に書く
#   2. microSD を Mac に挿したまま、これを実行する
#
#      curl -fsSL https://raw.githubusercontent.com/yjmtmtk/raspi/main/make-sd.sh | bash
#
# 答えた内容はこの Mac に覚えるので、次からは Enter を押すだけでよい。
# macOS に入っている古い bash (3.2) でも動くように書く。

set -eu
umask 077

BASE=${KIOSK_BASE:-https://raw.githubusercontent.com/yjmtmtk/raspi/main}
SAVED=${XDG_CONFIG_HOME:-$HOME/.config}/raspi-kiosk/settings
MARK="# raspi-kiosk make-sd.sh"

die() { printf '\nエラー: %s\n' "$*" >&2; exit 1; }

# ask 変数名 質問 [既定値]
ask() {
  local answer
  if [ -n "${3:-}" ]; then
    read -r -p "$2 [$3]: " answer </dev/tty || true
  else
    read -r -p "$2: " answer </dev/tty || true
  fi
  printf -v "$1" '%s' "${answer:-${3:-}}"
}

# YAML の "" の中に書ける形にする
quote() { printf '"%s"' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"; }

main() {
  URL="" ROTATE=0 SSID="" WIFI_PASSWORD="" COUNTRY=JP NAME=kiosk
  local card custom="" key="" pub again tmp setup zone user

  tmp=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" EXIT

  card=$(find_card)
  echo "microSD: $card"
  # Imager の設定画面で決めたものがあれば、それを使う
  if grep -qE '^(users|user):' "$card/user-data" && ! grep -qF "$MARK" "$card/user-data"; then
    custom=1
    echo "ユーザー、Wi-Fi、SSH は、Raspberry Pi Imager で決めた設定を使います。"
  fi

  if load; then
    echo
    echo "前回の設定:"
    echo "  URL:    $(printf '%s' "$URL" | sed -E 's#^([a-z]+://[^/?#]*).*#\1/...#')"
    echo "  向き:   $ROTATE"
    [ -n "$custom" ] || echo "  Wi-Fi:  ${SSID:-使わない (有線 LAN)}"
    [ -n "$custom" ] || echo "  名前:   $NAME"
    ask again "この設定で書きますか? (Enter = はい / n = 変える)"
    case "$again" in n | N | no) questions "$custom" ;; esac
  else
    questions "$custom"
  fi
  check
  save

  # このファイルの隣に setup.sh があればそれを、なければ最新のものを使う
  setup=""
  [ ! -f "${BASH_SOURCE[0]:-}" ] || setup=$(dirname "${BASH_SOURCE[0]}")/setup.sh
  if [ ! -f "$setup" ]; then
    setup=$tmp/setup.sh
    curl -fsSL -o "$setup" "$BASE/setup.sh" || die "setup.sh をダウンロードできません。ネットワークを確かめてください"
  fi
  tail -n 1 "$setup" | grep -q '^main "\$@"$' || die "setup.sh が最後まで届いていません。もう一度実行してください"

  if [ -z "$custom" ]; then
    find_key
    zone=$(readlink /etc/localtime 2>/dev/null | sed -n 's#.*/zoneinfo/##p')
    write_user_data "${zone:-Asia/Tokyo}" >"$tmp/user-data"
    write_network >"$tmp/network-config"
    printf 'dsmode: local\ninstance-id: kiosk-%s\n' "$(date +%s)" >"$tmp/meta-data"
  fi
  write_vendor >"$tmp/vendor-data"
  write_firstboot >"$tmp/firstboot.sh"
  printf '%s\n%s\n%s\n' "$ROTATE" "$URL" "$([ -n "$custom" ] && echo - || echo "$COUNTRY")" >"$tmp/settings"

  echo
  echo "microSD に書いています..."
  mkdir -p "$card/kiosk-setup"
  put "$setup" "$card/kiosk-setup/setup.sh"
  put "$tmp/firstboot.sh" "$card/kiosk-setup/firstboot.sh"
  put "$tmp/settings" "$card/kiosk-setup/settings"
  rm -f "$card/kiosk-log.txt"
  if [ -z "$custom" ]; then
    put "$tmp/user-data" "$card/user-data"
    put "$tmp/network-config" "$card/network-config"
    put "$tmp/meta-data" "$card/meta-data"
  fi
  # これがあると導入が始まるので、最後に書く
  put "$tmp/vendor-data" "$card/vendor-data"
  sync

  if [ "$(uname)" = Darwin ]; then
    diskutil eject "$card" >/dev/null || die "取り出せませんでした。Finder で取り出してから抜いてください"
    echo "取り出しました。microSD を抜いて大丈夫です。"
  else
    echo "書き終わりました。取り出してから抜いてください。"
  fi

  echo
  echo "ラズパイに挿して、テレビにつないで、電源を入れてください。"
  echo "10 分ほどで、ひとりでにキオスクになります。進み具合はテレビに出ます。"
  if [ -z "$custom" ]; then
    # 書き直した microSD は鍵が変わるので、前のものを忘れておく
    ssh-keygen -R "$NAME.local" >/dev/null 2>&1 || true
    user=pi
    echo "中に入りたいときは: ssh $user@$NAME.local"
  fi
}

find_card() {
  local dir found="" waited=""
  while :; do
    for dir in ${KIOSK_CARD:+"$KIOSK_CARD"} /Volumes/bootfs* "/media/${USER:-}"/bootfs* "/run/media/${USER:-}"/bootfs*; do
      [ -f "$dir/cmdline.txt" ] || continue
      [ -z "$found" ] || die "microSD が 2 枚見つかりました。1 枚だけ挿してください"
      found=$dir
    done
    [ -z "$found" ] || break
    if [ -z "$waited" ]; then
      echo "Raspberry Pi OS を書いた microSD を挿してください (挿してあるなら、一度抜いて挿し直す)..." >&2
      waited=1
    fi
    sleep 2
  done
  [[ -f $found/user-data && -f $found/meta-data ]] ||
    die "この microSD は対応していません。Imager で「Raspberry Pi OS Lite (64-bit)」の新しいものを書いてください"
  [ -f "$found/kernel8.img" ] || die "この microSD は 64-bit の Raspberry Pi OS ではありません"
  [ -w "$found" ] || die "microSD に書き込めません。書き込み禁止のつまみを確かめてください"
  echo "$found"
}

questions() {
  echo
  ask URL "表示する URL" "$URL"
  ask ROTATE "画面の向き (横 = 0 / 縦 = 90 / 縦で上下が逆 = 270)" "$ROTATE"
  [ -z "$1" ] || return 0
  ask SSID "Wi-Fi の名前 (有線 LAN なら - を入れる)" "$SSID"
  if [ "$SSID" = - ]; then
    SSID="" WIFI_PASSWORD=""
  elif [ -n "$SSID" ]; then
    local typed
    # 入力中のパスワードは画面に出さない
    read -r -s -p "Wi-Fi のパスワード${WIFI_PASSWORD:+ [前回と同じ]}: " typed </dev/tty || true
    echo
    WIFI_PASSWORD=${typed:-$WIFI_PASSWORD}
  fi
  ask NAME "ラズパイの名前 (英数字。2 台目からは別の名前に)" "$NAME"
}

check() {
  local text="$URL$SSID$WIFI_PASSWORD"
  [ -n "$URL" ] || die "URL を入れてください"
  case "$ROTATE" in 0 | 90 | 180 | 270) ;; *) die "向きは 0 / 90 / 180 / 270 のどれかです: $ROTATE" ;; esac
  case "$text" in *[[:cntrl:]]*) die "URL か Wi-Fi の設定に、使えない文字が入っています" ;; esac
  if ! printf '%s' "$NAME" | grep -qE '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$'; then
    die "名前は、英小文字と数字と - だけにしてください: $NAME"
  fi
  if [ -n "$WIFI_PASSWORD" ] && [ "${#WIFI_PASSWORD}" -lt 8 ]; then
    die "Wi-Fi のパスワードは 8 文字以上のはずです"
  fi
}

load() {
  local key value
  [ -f "$SAVED" ] || return 1
  while IFS='=' read -r key value; do
    case "$key" in
      URL) URL=$value ;;
      ROTATE) ROTATE=$value ;;
      SSID) SSID=$value ;;
      WIFI_PASSWORD) WIFI_PASSWORD=$value ;;
      COUNTRY) COUNTRY=$value ;;
      NAME) NAME=$value ;;
    esac
  done <"$SAVED"
}

# 本人だけが読めるファイルに覚える (umask 077)
save() {
  mkdir -p "$(dirname "$SAVED")"
  printf '%s\n' "URL=$URL" "ROTATE=$ROTATE" "SSID=$SSID" "WIFI_PASSWORD=$WIFI_PASSWORD" "COUNTRY=$COUNTRY" "NAME=$NAME" >"$SAVED"
}

# SSH はパスワードを使わず、この Mac の鍵で入る
find_key() {
  for pub in ~/.ssh/id_ed25519.pub ~/.ssh/id_ecdsa.pub ~/.ssh/id_rsa.pub; do
    if [ -f "$pub" ]; then
      key=$(head -n 1 "$pub")
      return
    fi
  done
  echo "この Mac に SSH の鍵がないので作ります: ~/.ssh/id_ed25519"
  mkdir -p ~/.ssh
  ssh-keygen -q -t ed25519 -N "" -f ~/.ssh/id_ed25519
  key=$(head -n 1 ~/.ssh/id_ed25519.pub)
}

# 途中で抜かれても半端なファイルが残らないようにする
put() {
  cat "$1" >"$2.new"
  mv -f "$2.new" "$2"
}

write_user_data() {
  cat <<EOF
#cloud-config
$MARK
hostname: $NAME
manage_etc_hosts: true
timezone: $1
enable_ssh: true
ssh_pwauth: false
users:
- name: pi
  shell: /bin/bash
  lock_passwd: true
  groups: [adm, dialout, cdrom, audio, users, sudo, video, games, plugdev, input, gpio, spi, i2c, netdev, render]
  sudo: "ALL=(ALL) NOPASSWD:ALL"
  ssh_authorized_keys:
  - $(quote "$key")
EOF
}

write_network() {
  cat <<EOF
$MARK
network:
  version: 2
  ethernets:
    eth0:
      dhcp4: true
      optional: true
EOF
  [ -n "$SSID" ] || return 0
  cat <<EOF
  wifis:
    wlan0:
      dhcp4: true
      optional: true
      regulatory-domain: $COUNTRY
      access-points:
EOF
  if [ -n "$WIFI_PASSWORD" ]; then
    printf '        %s:\n          password: %s\n' "$(quote "$SSID")" "$(quote "$WIFI_PASSWORD")"
  else
    printf '        %s: {}\n' "$(quote "$SSID")"
  fi
}

# user-data は Imager も使うので、重ならない vendor-data から導入を始める。
# bootcmd は起動のたびに動くので、途中で電源が切れても、次の起動でやり直せる
write_vendor() {
  cat <<'EOF'
#cloud-config
bootcmd:
- 'if [ -f /boot/firmware/kiosk-setup/firstboot.sh ]; then bash /boot/firmware/kiosk-setup/firstboot.sh start; fi'
EOF
}

# ラズパイの最初の起動で動くもの。テレビの文字画面は日本語を出せないので、表示は英語にする
write_firstboot() {
  cat <<'EOF'
#!/bin/bash
# Installs the kiosk on first boot and shows the progress on the TV.

DIR=/boot/firmware/kiosk-setup
LOG=/boot/firmware/kiosk-log.txt
UNIT=/etc/systemd/system/kiosk-firstboot.service
SUDOERS=/etc/sudoers.d/zz-kiosk-firstboot
VT=7

if [ "$1" = start ]; then
  cat >$UNIT <<UNIT
[Unit]
Description=Install the kiosk on first boot
Wants=network-online.target

[Service]
Type=exec
ExecStart=/bin/bash $DIR/firstboot.sh run
StandardInput=tty-force
StandardOutput=tty
StandardError=journal
TTYPath=/dev/tty$VT
TTYReset=yes
UNIT
  systemctl daemon-reload
  systemctl start --no-block kiosk-firstboot.service
  exit
fi

STEPS=("Checking" "Installing packages (takes several minutes)" "Backing up settings"
  "Installing the kiosk" "Changing system settings" "Cleaning up")

log() { echo "$(date '+%F %T') $*" >>"$LOG"; }

# screen <heading> [line...]
screen() {
  chvt $VT
  printf '\033[2J\033[H\n  Kiosk setup\n  -----------\n\n  %s\n' "$1"
  shift
  [ $# -eq 0 ] || printf '  %s\n' "$@"
  printf '\n  %s\n' "$(where)"
}

where() {
  local ip
  ip=$(ip -4 -o addr show scope global 2>/dev/null | awk '{sub("/.*", "", $4); print $4; exit}')
  [ -z "$ip" ] || echo "ssh $user@$(hostname).local   (or $ip)"
}

wait_network() {
  local n=0 site=http://deb.debian.org/debian/dists/trixie/Release
  until curl -fsS -m 5 -o /dev/null $site 2>/dev/null &&
    { [ "$(timedatectl show -p NTPSynchronized --value)" = yes ] || [ $n -ge 20 ]; }; do
    n=$((n + 1))
    if [ $n -lt 20 ]; then
      screen "[1/3] Connecting to the network..."
    else
      screen "[1/3] Cannot connect to the internet. Still trying..." "" \
        "- Check the Wi-Fi name and password (write the microSD again to change them)" \
        "- Or plug in a LAN cable" "" \
        "$(nmcli -t -f DEVICE,STATE,CONNECTION device 2>/dev/null | grep -E '^(wlan|eth|end)' | tr '\n' ' ')"
    fi
    sleep 3
  done
}

install() {
  local home line n rc
  home=$(getent passwd "$user" | cut -d: -f6)
  command install -m 644 -o "$user" "$DIR/setup.sh" "$home/setup.sh" || return 1
  # Only during the setup: setup.sh cannot ask for a password here
  (umask 227 && echo "$user ALL=(ALL) NOPASSWD:ALL" >$SUDOERS)
  : >/run/kiosk-setup.out
  while IFS= read -r line; do
    printf '%s\n' "$line" >>/run/kiosk-setup.out
    if [[ $line =~ ^==\ \[([0-9]+)/([0-9]+)\] ]]; then
      n=${BASH_REMATCH[1]}
      screen "[2/3] Installing: step $n of ${BASH_REMATCH[2]}" "" "${STEPS[n - 1]}" "" "Please do not turn off the power."
    elif [[ $line =~ ^(Get:|Unpacking|Setting\ up) ]]; then
      printf '\r\033[K  %s' "${line:0:70}"
    fi
  done < <(runuser -u "$user" -- env HOME="$home" USER="$user" LOGNAME="$user" KIOSK_NO_REBOOT=1 \
    bash -c 'cd && bash setup.sh "$@" </dev/null 2>&1; echo "exit=$?"' _ "$rotate" "$url")
  rm -f $SUDOERS
  rc=$(sed -n 's/^exit=//p' /run/kiosk-setup.out | tail -n 1)
  log "setup.sh: exit ${rc:-?}"
  tail -n 60 /run/kiosk-setup.out >>"$LOG"
  sync
  [ "$rc" = 0 ]
}

run() {
  local try
  { read -r rotate; read -r url; read -r country; } <$DIR/settings
  user=$(getent passwd 1000 | cut -d: -f1)
  setfont Uni2-Terminus32x16 2>/dev/null
  screen "Starting..."
  log "start"

  # cloud-init がユーザーと Wi-Fi を用意し終えるまで待つ
  for _ in {1..120}; do
    systemctl is-active -q cloud-init-network.service && break
    sleep 1
  done
  user=$(getent passwd 1000 | cut -d: -f1)
  case "$country" in
    [A-Z][A-Z])
      raspi-config nonint do_wifi_country "$country" >/dev/null 2>&1
      nmcli radio wifi on 2>/dev/null
      ;;
  esac

  for try in 1 2 3; do
    wait_network
    log "network ok (try $try)"
    if install; then
      log "done"
      rm -rf "$DIR" /boot/firmware/vendor-data $UNIT
      sync
      screen "[3/3] Done. Restarting..."
      sleep 3
      systemctl reboot
      return
    fi
    if [ "$try" -lt 3 ]; then
      screen "Something went wrong. Trying again in 30 seconds... ($try/3)"
      sleep 30
    fi
  done

  # 日本語の行は画面に出せないので、英数字だけの行を見せる
  mapfile -t last < <(LC_ALL=C grep -av '[^ -~]' /run/kiosk-setup.out | grep -v '^$' | tail -n 6 | cut -c 1-76)
  screen "Setup failed. The settings were put back." "" "${last[@]}" "" \
    "Turn the power off and on to try again." \
    "The full log is kiosk-log.txt on the microSD."
  # 画面を残す
  sleep infinity
}

run
EOF
}

main "$@"
