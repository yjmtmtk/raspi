#!/bin/bash
#
# microSD を、ラズパイに挿して電源を入れるだけでキオスクになるようにする (Mac で実行する)
#
#   1. Raspberry Pi Imager で「Raspberry Pi OS Lite (64-bit)」を microSD に書く
#   2. microSD を Mac に挿したまま、これを実行する
#
#      curl -fsSL https://raw.githubusercontent.com/yjmtmtk/raspi/main/make-sd.sh | bash
#
# microSD に書くのは、答えた内容と、ラズパイの最初の起動で最新の setup.sh を取ってきて実行する
# 指示だけ。何を入れてどう設定するかは、すべて setup.sh にある。
# 答えた内容はこの Mac に覚えるので、次からは Enter を押すだけでよい。
# macOS に入っている古い bash (3.2) でも動くように書く。

set -eu
umask 077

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
  URL="" ROTATE=0 SSID="" WIFI_PASSWORD="" COUNTRY=JP NAME="" PAGES="" LANGUAGE=0
  local card size pages=0 new="" custom="" key="" remote="" pub again tmp zone

  tmp=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '$tmp'" EXIT

  card=$(find_card)
  size=$(card_size "$card")
  # まだ一度も起動していないか。起動した後では、Linux がもうカードの全体に広がっている
  if grep -qE ' resize( |$)' "$card/cmdline.txt" || [ -f "$card/kiosk-setup/settings" ]; then new=1; fi
  echo "microSD: $card${size:+ (${size}GB)}"
  # Imager の設定画面で決めたものがあれば、それを使う
  if grep -qE '^(users|user):' "$card/user-data" && ! grep -qF "$MARK" "$card/user-data"; then
    custom=1
    echo "ユーザー、Wi-Fi、SSH は、Raspberry Pi Imager で決めた設定を使います。"
  fi

  if load; then
    echo
    echo "前回の設定:"
    if [ -n "$URL" ]; then
      echo "  URL:    $(printf '%s' "$URL" | sed -E 's#^([a-z]+://[^/?#]*).*#\1/...#')"
    else
      echo "  URL:    なし (microSD の public_html の中のページ)"
    fi
    echo "  向き:   $ROTATE"
    echo "  言語:   $(language)"
    [ -n "$custom" ] || echo "  Wi-Fi:  ${SSID:-使わない (有線 LAN)}"
    ask again "この設定で書きますか? (Enter = はい / n = 変える)"
    case "$again" in n | N | no) questions "$custom" ;; esac
  else
    questions "$custom"
  fi
  # 前回の答えは出さない。Enter だけで 2 枚目を作っても、同じ名前にならないようにする
  [ -n "$custom" ] || ask NAME "ラズパイの名前 (Enter = 1 台ごとに違う名前を自動で付ける)"
  check
  if [ -z "$custom" ]; then
    echo
    echo "あとから、この Mac の SSH で中に入って、直したり調べたりできるようにしますか?"
    ask remote "人に渡しきる端末なら n (Enter = はい / n = SSH を使わない)"
    case "$remote" in n | N | no) remote="" ;; *) remote=1 ;; esac
  fi
  choose_pages
  save

  if [ -z "$custom" ]; then
    [ -z "$remote" ] || find_key
    zone=$(readlink /etc/localtime 2>/dev/null | sed -n 's#.*/zoneinfo/##p')
    write_user_data "${zone:-Asia/Tokyo}" >"$tmp/user-data"
    write_network >"$tmp/network-config"
    printf 'dsmode: local\ninstance-id: kiosk-%s\n' "$(date +%s)" >"$tmp/meta-data"
  fi
  write_vendor >"$tmp/vendor-data"
  write_firstboot >"$tmp/firstboot.sh"
  printf '%s\n' "$ROTATE" "$URL" "$([ -n "$custom" ] && echo - || echo "$COUNTRY")" "$pages" "$(language)" >"$tmp/settings"

  echo
  echo "microSD に書いています..."
  mkdir -p "$card/kiosk-setup" "$card/public_html"
  put "$tmp/firstboot.sh" "$card/kiosk-setup/firstboot.sh"
  put "$tmp/settings" "$card/kiosk-setup/settings"
  rm -f "$card/kiosk-log.txt"
  if [ -z "$custom" ]; then
    put "$tmp/user-data" "$card/user-data"
    put "$tmp/network-config" "$card/network-config"
    put "$tmp/meta-data" "$card/meta-data"
  fi
  if [ -n "$new" ]; then
    # resize があると、Linux がカードの全体に広がる。分けるときは外し、代わりに firstboot.sh が広げる
    sed -E "s/ resize( |\$)/\\1/; $([ "$pages" -gt 0 ] || echo '1s/$/ resize/')" "$card/cmdline.txt" >"$tmp/cmdline.txt"
    put "$tmp/cmdline.txt" "$card/cmdline.txt"
  fi
  # これがあると導入が始まるので、最後に書く
  put "$tmp/vendor-data" "$card/vendor-data"
  sync

  if [ -z "$URL" ]; then
    # ページを置けるように、取り出さずに開いておく
    [ "$(uname)" != Darwin ] || open "$card/public_html" || true
    echo "書き終わりました。microSD の public_html に index.html などのページを置いてください。何も置かなければ、使い方のページが出ます。"
    echo "置いたら、取り出してから抜いてください。ページは、導入した後でも置き換えられます。"
    [ "$pages" -eq 0 ] || echo "入りきらない大きいファイルは、導入が終わってから、PUBLIC_HTML というドライブに置いてください。"
  elif [ "$(uname)" = Darwin ]; then
    diskutil eject "$card" >/dev/null || die "取り出せませんでした。Finder で取り出してから抜いてください"
    echo "取り出しました。microSD を抜いて大丈夫です。"
  else
    echo "書き終わりました。取り出してから抜いてください。"
  fi

  echo
  echo "ラズパイに挿して、テレビにつないで、電源を入れてください。"
  echo "10 分ほどで、ひとりでにキオスクになります。進み具合はテレビに出ます。"
  if [ -n "$NAME" ]; then
    # 書き直した microSD は鍵が変わるので、前のものを忘れておく
    ssh-keygen -R "$NAME.local" >/dev/null 2>&1 || true
    [ -z "$remote" ] || echo "中に入りたいときは: ssh pi@$NAME.local"
  elif [ -n "$remote" ]; then
    echo "名前は kiosk-1a2b3c のように付きます。導入中のテレビに、中に入るためのコマンドと一緒に出ます。"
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

# カードの大きさ (GB)。分からなければ何も出さない
card_size() {
  local disk bytes=""
  if [ "$(uname)" = Darwin ]; then
    disk=$(diskutil info "$1" 2>/dev/null | sed -n 's/^ *Part of Whole: *//p')
    [ -z "$disk" ] || bytes=$(diskutil info "$disk" | sed -n 's/^ *Disk Size:.*(\([0-9]*\) Bytes).*/\1/p')
  else
    disk=$(lsblk -no PKNAME "$(findmnt -no SOURCE "$1")" 2>/dev/null) || true
    [ -z "$disk" ] || bytes=$(lsblk -bdno SIZE "/dev/$disk")
  fi
  [ -z "$bytes" ] || echo $((bytes / 1000000000))
}

# パソコンから見える専用の領域 (public_html) の大きさを決める。残りを Linux が使う
choose_pages() {
  local typed max
  if [ -z "$new" ] || [ -z "$size" ] || [ "$size" -lt 14 ]; then return 0; fi
  max=$((size - 8)) # Linux は、導入した後の更新の余裕も見て 8GB は要る
  if [ -z "$PAGES" ] || [ "$PAGES" -gt "$max" ]; then
    # Linux には 16GB あれば足りる。小さいカードでは、分けないのを標準にする
    PAGES=$((size >= 28 ? size - 16 : 0))
  fi
  echo
  echo "microSD の一部を、パソコンからページや動画を入れられる専用の領域 (PUBLIC_HTML) にできます。"
  echo "ネットワークのページだけを開くなら、0 にします。残りは Linux が使います。"
  while :; do
    ask typed "PUBLIC_HTML の大きさ (0 から $max GB)" "$PAGES"
    if [[ $typed =~ ^[0-9]{1,5}$ ]] && [ "$((10#$typed))" -le "$max" ]; then
      PAGES=$((10#$typed))
      break
    fi
    echo "0 から $max までの数字を入れてください。"
  done
  pages=$PAGES
  if [ "$pages" -gt 0 ]; then
    echo "PUBLIC_HTML に ${pages}GB、Linux に $((size - pages))GB を使います。"
  else
    echo "分けずに、全部を Linux が使います。"
  fi
}

questions() {
  echo
  choose_language
  ask URL "表示する URL (microSD の public_html に置いたページを開くなら -)" "${URL:--}"
  [ "$URL" != - ] || URL=""
  ask ROTATE "画面の向き (横 = 0 / 縦 = 90 / 縦で上下が逆 = 270)" "$ROTATE"
  [ -z "$1" ] || return 0
  choose_wifi
}

# 設定ページや使い方のページの言語。導入した後も、設定ページで変えられる
choose_language() {
  local typed
  echo "ラズパイの画面の言語:  1 日本語  2 English  3 한국어  4 简体中文  5 繁體中文"
  while :; do
    ask typed "言語の番号 (Enter か 0 = このパソコンと同じ)" ""
    [[ ! ${typed:-0} =~ ^[0-5]$ ]] || break
    echo "0 から 5 までの数字を入れてください。"
  done
  LANGUAGE=${typed:-0}
}

language() {
  local system=${LANG:-}
  case "$LANGUAGE" in
    1) echo ja ;;
    2) echo en ;;
    3) echo ko ;;
    4) echo zh-Hans ;;
    5) echo zh-Hant ;;
    *)
      [ "$(uname)" != Darwin ] || system=$(defaults read -g AppleLanguages 2>/dev/null | sed -n 's/^ *"\{0,1\}\([A-Za-z_-]*\).*/\1/p' | sed '/^$/d' | head -n 1)
      case "$system" in
        ja*) echo ja ;;
        ko*) echo ko ;;
        zh-Hant* | zh[-_]TW* | zh[-_]HK* | zh[-_]MO*) echo zh-Hant ;;
        zh*) echo zh-Hans ;;
        *) echo en ;;
      esac
      ;;
  esac
}

choose_wifi() {
  local before=$SSID near="" typed problem
  [ "$(uname)" != Darwin ] || near=$(mac_wifi)
  ask SSID "Wi-Fi の名前 (有線 LAN なら - を入れる)" "${near:-$SSID}"
  if [ -z "$SSID" ] || [ "$SSID" = - ]; then
    SSID="" WIFI_PASSWORD=""
    return
  fi
  [ "$SSID" = "$before" ] || WIFI_PASSWORD=""

  echo "Wi-Fi のパスワードは、打ち間違いに気づけるように、そのまま表示します。"
  while :; do
    ask typed "Wi-Fi のパスワード ($([ -n "$WIFI_PASSWORD" ] && echo "Enter = 前回と同じ" || echo "なければ Enter"))"
    typed=${typed:-$WIFI_PASSWORD}
    problem=$(password_problem "$typed")
    [ -n "$problem" ] || break
    echo "$problem もう一度入れてください。"
  done
  WIFI_PASSWORD=$typed
}

# Wi-Fi のパスワードとしてありえない形なら、理由を出す。合っているかどうかは、つないでみるまで分からない
password_problem() {
  if printf '%s' "$1" | LC_ALL=C grep -q '[^ -~]'; then
    echo "全角の文字など、使えない文字が入っています。"
  elif [ "${#1}" -gt 0 ] && [ "${#1}" -lt 8 ]; then
    echo "短すぎます (${#1} 文字)。8 文字以上のはずです。"
  elif [ "${#1}" -gt 63 ] && ! printf '%s' "$1" | grep -qE '^[0-9A-Fa-f]{64}$'; then
    echo "長すぎます (${#1} 文字)。63 文字までのはずです。"
  fi
}

# この Mac がつながっている Wi-Fi の名前。macOS が伏せるときは、よく使うものの先頭を候補にする
mac_wifi() {
  local name device
  name=$(system_profiler SPAirPortDataType 2>/dev/null |
    awk 'found { sub(/^ +/, ""); sub(/:$/, ""); print; exit } /Current Network Information:/ { found = 1 }')
  case "$name" in
    "" | *redacted*)
      device=$(networksetup -listallhardwareports 2>/dev/null | awk '/^Hardware Port: Wi-Fi/ { getline; print $2; exit }')
      name=$(networksetup -listpreferredwirelessnetworks "${device:-en0}" 2>/dev/null |
        awk 'NR == 2 { sub(/^[ \t]+/, ""); print }')
      ;;
  esac
  printf '%s' "$name"
}

check() {
  local text="$URL$SSID$WIFI_PASSWORD"
  case "$ROTATE" in 0 | 90 | 180 | 270) ;; *) die "向きは 0 / 90 / 180 / 270 のどれかです: $ROTATE" ;; esac
  case "$text" in *[[:cntrl:]]*) die "URL か Wi-Fi の設定に、使えない文字が入っています" ;; esac
  if [ -n "$NAME" ] && ! printf '%s' "$NAME" | grep -qE '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$'; then
    die "名前は、英小文字と数字と - だけにしてください: $NAME"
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
      PAGES) PAGES=$value ;;
      LANGUAGE) LANGUAGE=$value ;;
    esac
  done <"$SAVED"
}

# 本人だけが読めるファイルに覚える (umask 077)
save() {
  mkdir -p "$(dirname "$SAVED")"
  printf '%s\n' "URL=$URL" "ROTATE=$ROTATE" "SSID=$SSID" "WIFI_PASSWORD=$WIFI_PASSWORD" "COUNTRY=$COUNTRY" "PAGES=$PAGES" "LANGUAGE=$LANGUAGE" >"$SAVED"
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
${NAME:+hostname: $NAME
}manage_etc_hosts: true
timezone: $1
enable_ssh: $([ -n "$remote" ] && echo true || echo false)
ssh_pwauth: false
users:
- name: pi
  shell: /bin/bash
  lock_passwd: true
  groups: [adm, dialout, cdrom, audio, users, sudo, video, games, plugdev, input, gpio, spi, i2c, netdev, render]
  sudo: "ALL=(ALL) NOPASSWD:ALL"
EOF
  [ -z "$remote" ] || printf '  ssh_authorized_keys:\n  - %s\n' "$(quote "$key")"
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
# Downloads the latest setup.sh on first boot, runs it, and shows the progress on the TV.

SETUP=https://raw.githubusercontent.com/yjmtmtk/raspi/main/setup.sh
DIR=/boot/firmware/kiosk-setup
LOG=/boot/firmware/kiosk-log.txt
UNIT=/etc/systemd/system/kiosk-firstboot.service
SUDOERS=/etc/sudoers.d/zz-kiosk-firstboot
PUBLIC=/srv/public_html
VT=7

if [ "$1" = start ]; then
  cp "$0" /run/kiosk-firstboot.sh # so that /boot/firmware can be unmounted while it runs
  cat >$UNIT <<UNIT
[Unit]
Description=Install the kiosk on first boot
Wants=network-online.target

[Service]
Type=exec
ExecStart=/bin/bash /run/kiosk-firstboot.sh run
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
  if [ -n "$ip" ] && systemctl is-active -q ssh; then
    echo "ssh $user@$(hostname).local   (or $ip)"
  fi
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

# Without a name every Raspberry Pi would be "raspberrypi". Use the end of its serial number instead
set_name() {
  local id
  [ "$(hostname)" = raspberrypi ] || return 0
  id=$(tr -d '\0' 2>/dev/null </proc/device-tree/serial-number)
  id=${id:-$(cat /etc/machine-id)}
  raspi-config nonint do_hostname "kiosk-${id: -6}"
  systemctl try-restart avahi-daemon
  log "name: $(hostname)"
}

# Give the last $pages GB to an exFAT partition that a Mac or PC can open, and the rest to Linux.
# Every step can be repeated after a power failure. The line in fstab means that it is finished
split_card() {
  local root disk part start first
  ! grep -q " $PUBLIC " /etc/fstab || return 0
  root=$(findmnt -no SOURCE /)
  disk=/dev/$(lsblk -no PKNAME "$root")
  part=${root%2}3
  start=$((($(blockdev --getsz "$disk") - pages * 1000000000 / 512) / 8192 * 8192))
  first=$(cat "/sys/class/block/${root##*/}/start")
  if [ ! -b "$part" ]; then
    echo "$start,+,7" | sfdisk -q --no-reread --append "$disk"
    partx -a --nr 3 "$disk"
    udevadm settle
  fi
  if [ -b "$part" ]; then
    echo ",$((start - first))" | sfdisk -q --no-reread -N 2 "$disk"
  else # Without the partition, use the whole card for Linux
    echo ",+" | sfdisk -q --no-reread -N 2 "$disk"
  fi
  partx -u --nr 2 "$disk"
  resize2fs "$root" || return 1
  [ -b "$part" ] || return 1
  mkfs.exfat -q -L PUBLIC_HTML "$part" && mkdir -p $PUBLIC && mount -t exfat "$part" $PUBLIC || return 1
  copy_pages || return 1
  sync
  echo "PARTUUID=$(blkid -s PARTUUID -o value "$part")  $PUBLIC  exfat  defaults,nofail,noatime  0  0" >>/etc/fstab
  sync
  rm -rf /boot/firmware/public_html
  systemctl daemon-reload
}

# Move the pages that were put on the microSD before the first boot
copy_pages() {
  local boot
  boot=$(findmnt -no SOURCE /boot/firmware)
  # Japanese file names can be read only with utf8, which cannot be turned on by a remount
  if umount /boot/firmware; then
    mount -t vfat -o utf8 "$boot" /boot/firmware || mount /boot/firmware
  fi
  [ ! -d /boot/firmware/public_html ] || cp -r /boot/firmware/public_html/. $PUBLIC/
}

install() {
  local home line rc
  home=$(getent passwd "$user" | cut -d: -f6)
  # Only during the setup: setup.sh cannot ask for a password here
  (umask 227 && echo "$user ALL=(ALL) NOPASSWD:ALL" >$SUDOERS)
  : >/run/kiosk-setup.out
  # setup.sh prints "== [step/steps] name"
  while IFS= read -r line; do
    printf '%s\n' "$line" >>/run/kiosk-setup.out
    if [[ $line =~ ^==\ \[([0-9]+)/([0-9]+)\]\ (.*) ]]; then
      screen "[2/3] Installing: step ${BASH_REMATCH[1]} of ${BASH_REMATCH[2]}" "" "${BASH_REMATCH[3]}" "" "Please do not turn off the power."
    elif [[ $line =~ ^(Get:|Unpacking|Setting\ up) ]]; then
      printf '\r\033[K  %s' "${line:0:70}"
    fi
  done < <(runuser -u "$user" -- env HOME="$home" USER="$user" LOGNAME="$user" KIOSK_FIRSTBOOT=1 KIOSK_LANG="$lang" \
    bash -c 'exec 2>&1 </dev/null; cd && curl -fsSLO "$1" && bash setup.sh "${@:2}"; echo "exit=$?"' _ "$SETUP" "$rotate" "$url")
  rm -f $SUDOERS
  rc=$(sed -n 's/^exit=//p' /run/kiosk-setup.out | tail -n 1)
  log "setup.sh: exit ${rc:-?}"
  tail -n 60 /run/kiosk-setup.out >>"$LOG"
  sync
  [ "$rc" = 0 ]
}

run() {
  local try
  { read -r rotate; read -r url; read -r country; read -r pages; read -r lang; } <$DIR/settings
  user=$(getent passwd 1000 | cut -d: -f1)
  setfont Uni2-Terminus32x16 2>/dev/null
  screen "Starting..."
  log "start"

  if [ "$pages" -gt 0 ]; then
    screen "Preparing the microSD..." "" "Please do not turn off the power."
    split_card >/run/kiosk-split.out 2>&1
    log "split: $? $(lsblk -no NAME,SIZE,FSTYPE | tr -s ' \n' ' ')"
    cat /run/kiosk-split.out >>"$LOG"
  fi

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
  set_name

  for try in 1 2 3; do
    wait_network
    log "network ok (try $try)"
    if install; then
      log "done"
      rm -rf "$DIR" /boot/firmware/vendor-data $UNIT
      sync
      screen "[3/3] Done. Restarting..."
      sleep 10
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
