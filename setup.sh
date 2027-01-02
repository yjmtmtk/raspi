#!/bin/bash
#
# Raspberry Pi を、起動すると指定 URL を全画面で開く端末にする (Pi 4 / Pi 5)
#
# Mac で microSD を準備するときは make-sd.sh を使う。最初の起動で、このファイルが自動で動く。
# 動いているラズパイに入れるときは、ダウンロードして実行する。
#
#   bash setup.sh                             横画面。導入済みなら、いまの向きのまま
#   bash setup.sh 90                          縦画面 (180 / 270 も可)
#   bash setup.sh 90 https://example.com/     URL も一緒に指定する
#
# 入れた後は kiosk だけを打つと、更新や URL の変更など、できることの一覧が出る。
#
# 何度実行してもよい。設定済みの端末にも、そのまま上から入れられる。
# 途中で失敗したら、変えた設定は自動で元に戻る。

set -Eeuo pipefail

URL_FILE=/boot/firmware/kiosk_url.txt # 空なら、PUBLIC の中のページを開く
PUBLIC=/boot/firmware/public_html # microSD をパソコンに挿しても見える場所。専用の領域 (make-sd.sh) があるときは /srv/public_html を使う
CMDLINE=/boot/firmware/cmdline.txt
AUTOLOGIN=/etc/systemd/system/getty@tty1.service.d/autologin.conf
LIB=/usr/local/lib/kiosk
SETUP=$LIB/setup.sh

STATE=/var/lib/kiosk
BEFORE=$STATE/before # キオスクにする前の控え。最初の 1 回だけ取り、undo で使う
RUN=$STATE/run       # 今回の実行の前の控え。成功したら消す。残っていれば、途中で止まったしるし

# この設定が作るか書き換えるファイルの全部。控えを取るのも戻すのも、この一覧で行う
FILES=(
  "$URL_FILE"
  "$CMDLINE"
  "$AUTOLOGIN"
  /etc/systemd/system/getty@tty1.service.d/kiosk.conf
  /etc/systemd/system/default.target
  /etc/systemd/system/kiosk-warm.service
  /etc/systemd/system/sysinit.target.wants/kiosk-warm.service
  /etc/systemd/system/kiosk-identity.service
  /etc/systemd/system/multi-user.target.wants/kiosk-identity.service
  /etc/systemd/system/kiosk-tv.service
  /etc/systemd/system/multi-user.target.wants/kiosk-tv.service
  /etc/cloud/cloud-init.disabled
  /etc/NetworkManager/conf.d/50-kiosk-wifi.conf
  /etc/chromium/policies/managed/kiosk.json
  /etc/fonts/conf.d/50-kiosk.conf
  /etc/systemd/logind.conf.d/50-kiosk.conf
  /etc/sudoers.d/kiosk
  /usr/local/bin/kiosk
  "$LIB"/{browser,tv,status,power,maintenance,url,screen,dot.ini,volume,wifi,identity,settings,settings.html,system,welcome.html,words,say}
  "$SETUP"
  "$HOME/.config/sway/config"
  "$HOME/.config/sway/outputs"
  "$HOME/.config/kiosk-screen"
  "$HOME/.config/kiosk-night"
  "$HOME/.config/kiosk-clear"
  "$HOME/.config/kiosk-lang"
  "$HOME/.config/kiosk-api"
  "$HOME/.config/wireplumber/wireplumber.conf.d/50-kiosk.conf"
  "$HOME/.bash_profile"
)

STEP=0
STEPS=6
STEP_NAME=""
REASON="" # die で伝えた理由
FAILED="" # 理由を伝えられずに失敗した命令
CHANGED="" # 控えを取り、設定を変え始めたら 1
KEEPALIVE=""

LANGS=(ja en ko zh-Hans zh-Hant)
NAMES=(日本語 English 한국어 简体中文 繁體中文)

# 端末に出す言葉の決まり。kiosk の各コマンドも同じものを使う (write_say)
# L に、いまの言語の番号 (LANGS の何番目か) を入れる
pick_language() {
  local uid=${SUDO_UID:-$UID} lang=${KIOSK_LANG:-}
  [ "$uid" != 0 ] || uid=1000 # サービスとして動くとき
  if plain_console; then
    lang=en
  elif [ -z "$lang" ]; then
    lang=$(cat "$(getent passwd "$uid" | cut -d: -f6)/.config/kiosk-lang" 2>/dev/null) || lang=${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}
  fi
  case "$lang" in
    ja*) L=0 ;;
    ko*) L=2 ;;
    zh-Hant* | zh[-_]TW* | zh[-_]HK* | zh[-_]MO*) L=4 ;;
    zh*) L=3 ;;
    *) L=1 ;;
  esac
}
# 本体の文字だけの画面。日本語などの字を出せないので、いつも英語にする
plain_console() { [ -n "${KIOSK_FIRSTBOOT:-}" ] || { [ "${TERM:-}" = linux ] && [ -t 2 ]; }; }
# m 日本語 英語 韓国語 簡体字 繁体字: いまの言語の文を出す
m() { shift "$L"; printf '%s\n' "$1"; }

step() {
  STEP=$((STEP + 1))
  STEP_NAME=$1
  printf '\n== [%d/%d] %s\n' "$STEP" "$STEPS" "$STEP_NAME"
}
die() { REASON=$1; exit 1; }
put() { sudo install -D -m "$1" /dev/stdin "$2"; }   # 標準入力を root 所有のファイルにする
exists() { sudo test -e "$1" || sudo test -L "$1"; }

# 途中までしかダウンロードできなかったときに半端に動かないよう、全体を関数に入れる
main() {
  pick_language
  STEP_NAME="$(m "準備" "Starting" "준비" "准备" "準備")"
  trap 'FAILED="$LINENO: $BASH_COMMAND"' ERR
  trap 'die "$(m "中断されました" "Interrupted" "중단되었습니다" "已中断" "已中斷")"' INT TERM HUP
  trap 'finish $?' EXIT

  [ "$(id -u)" -ne 0 ] || die "$(m "sudo を付けずに、ふだんのユーザーで実行してください" "Run it as your normal user, without sudo" "sudo 없이 평소 사용자로 실행하세요" "请不要加 sudo，用平时的用户运行" "請不要加 sudo，用平時的使用者執行")"
  [ -f "$CMDLINE" ] || die "$(m "$CMDLINE がありません。Raspberry Pi OS (Trixie) で実行してください" "$CMDLINE is missing. Run it on Raspberry Pi OS (Trixie)" "$CMDLINE 파일이 없습니다. Raspberry Pi OS (Trixie)에서 실행하세요" "找不到 $CMDLINE。请在 Raspberry Pi OS (Trixie) 上运行" "找不到 $CMDLINE。請在 Raspberry Pi OS (Trixie) 上執行")"
  exec 8<"${CMDLINE%/*}"
  flock -n 8 || die "$(m "別の導入か更新が動いています。終わるのを待ってから実行してください" "Another setup or update is running. Wait until it finishes" "다른 설치나 업데이트가 진행 중입니다. 끝난 후 다시 하세요" "另一个安装或更新正在进行，请等待完成" "另一個安裝或更新正在進行，請等待完成")"
  sudo true || die "$(m "sudo を使えるユーザーで実行してください" "Run it as a user who can use sudo" "sudo를 쓸 수 있는 사용자로 실행하세요" "请用可以使用 sudo 的用户运行" "請用可以使用 sudo 的使用者執行")"
  # 時間がかかっても、途中でパスワードを聞き直されないようにする
  while sleep 60 && kill -0 $$; do sudo -n true; done >/dev/null 2>&1 8<&- &
  KEEPALIVE=$!

  local owner
  owner=$(sudo cat "$BEFORE/home" 2>/dev/null || true)
  [ -z "$owner" ] || [ "$owner" = "$HOME" ] || die "$(m "前回と同じユーザー (ホームが $owner) で実行してください" "Run it as the same user as before (home: $owner)" "지난번과 같은 사용자(홈: $owner)로 실행하세요" "请用和上次相同的用户（主目录为 $owner）运行" "請用和上次相同的使用者（家目錄為 $owner）執行")"

  if exists "$RUN"; then
    CHANGED=1
    m "前回が途中で止まっていたので、その前の状態に戻してから始めます" "The last run stopped halfway. Putting the settings back first" "지난번 실행이 도중에 멈췄으므로, 그 전 상태로 되돌린 후 시작합니다" "上次运行中途停止，先恢复到之前的状态再开始" "上次執行中途停止，先恢復到之前的狀態再開始"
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

# いまの向き。まだ導入していなければ 0
current_rotate() {
  local now
  now=$(sed -nE 's/^output .* transform (90|180|270)$/\1/p' ~/.config/sway/config 2>/dev/null || true)
  echo "${now:-0}"
}

# これからの表示と、テレビの画面の言語。画面の言語は、後から設定ページで変えられる
choose_language() {
  local typed i line=""
  ! plain_console || NAMES=(Japanese English Korean "Simplified Chinese" "Traditional Chinese")
  for i in 0 1 2 3 4; do line="$line  $((i + 1)) ${NAMES[i]}"; done
  echo "Language:$line"
  while :; do
    typed=""
    read -r -p "1-5 [$((L + 1)) ${NAMES[L]}]: " typed </dev/tty || true
    typed=${typed:-$((L + 1))}
    [[ ! $typed =~ ^[1-5]$ ]] || break
  done
  KIOSK_LANG=${LANGS[typed - 1]}
  pick_language
}

setup() {
  local rotate=${1:-$(current_rotate)} url=${2:-} kernel_rotate model self free

  # Enter だけなら [ ] に出ている値になる。make-sd.sh の質問と同じ
  [ -n "${KIOSK_LANG:-}" ] || [ -e ~/.config/kiosk-lang ] || choose_language
  STEPS=6
  step "$(m "確認" "Checking" "확인" "检查" "檢查")"
  case "$rotate" in
    # カーネル (起動中の文字画面) は Sway と回る向きが逆
    0) kernel_rotate="" ;;
    90) kernel_rotate=",rotate=270" ;;
    180) kernel_rotate=",rotate=180" ;;
    270) kernel_rotate=",rotate=90" ;;
    *) die "$(m "向きは 0 / 90 / 180 / 270 のどれかです: $rotate" "The rotation must be 0, 90, 180 or 270: $rotate" "방향은 0, 90, 180, 270 중 하나여야 합니다: $rotate" "方向只能是 0、90、180 或 270：$rotate" "方向只能是 0、90、180 或 270：$rotate")" ;;
  esac
  self=$(realpath -- "${BASH_SOURCE[0]:-}" 2>/dev/null || true)
  [ -f "$self" ] || die "$(m "ファイルに保存してから、bash setup.sh のように実行してください" "Save it to a file first, then run: bash setup.sh" "파일로 저장한 다음 bash setup.sh처럼 실행하세요" "请先保存为文件，再运行 bash setup.sh" "請先儲存為檔案，再執行 bash setup.sh")"

  model=$(tr -d '\0' 2>/dev/null </proc/device-tree/model || true)
  m "機種: ${model:-不明} / 向き: $rotate" "Model: ${model:-unknown} / Rotation: $rotate" "기종: ${model:-알 수 없음} / 방향: $rotate" "机型：${model:-未知} / 方向：$rotate" "機型：${model:-未知} / 方向：$rotate"
  case "$model" in
    *"Pi 4"* | *"Compute Module 4"* | *"Pi 5"* | *"Compute Module 5"*) ;;
    *) m "注意: Pi 4 / Pi 5 以外は想定していません。このまま続けます。" "Note: this is made for Pi 4 and Pi 5. Continuing anyway." "주의: Pi 4 / Pi 5용입니다. 그대로 계속합니다." "注意：仅针对 Pi 4 / Pi 5 设计。将继续运行。" "注意：僅針對 Pi 4 / Pi 5 設計。將繼續執行。" ;;
  esac
  free=$(df --output=avail -m / | tail -n1 | tr -d ' ')
  [ -x /usr/bin/chromium ] || [ "$free" -ge 1500 ] ||
    die "$(m "SD カードの空きが足りません (残り ${free}MB)。1500MB 以上あけてください" "Not enough free space on the microSD (${free}MB left). Free up at least 1500MB" "microSD 여유 공간이 부족합니다 (${free}MB 남음). 1500MB 이상 비우세요" "microSD 可用空间不足（剩余 ${free}MB）。请腾出至少 1500MB" "microSD 可用空間不足（剩餘 ${free}MB）。請騰出至少 1500MB")"

  if [ -z "$url" ] && [ ! -e "$URL_FILE" ] && [ -z "${KIOSK_FIRSTBOOT:-}" ]; then
    read -r -p "$(m "表示する URL (- = microSD の public_html に置いたページ)" "URL to show (- = pages in public_html on the microSD)" "표시할 URL (- = microSD의 public_html 페이지)" "要显示的 URL（- = microSD 中 public_html 的页面）" "要顯示的 URL（- = microSD 中 public_html 的頁面）") [-]: " url </dev/tty || true
  fi

  step "$(m "必要なパッケージ (数分かかります)" "Installing packages (takes several minutes)" "필요한 패키지 설치 (몇 분 소요)" "安装所需软件包（需要几分钟）" "安裝所需套件（需要幾分鐘）")"
  # 前に電源が切れるなどして、入れかけのまま残ったものがあれば済ませる
  sudo dpkg --configure -a || m "注意: 入れかけのパッケージを直せませんでした。このまま続けます。" "Note: could not repair half-installed packages. Continuing anyway." "주의: 설치하다 만 패키지를 고치지 못했습니다. 그대로 계속합니다." "注意：无法修复未装完的软件包。将继续运行。" "注意：無法修復未裝完的套件。將繼續執行。"
  sudo apt-get update -o APT::Update::Error-Mode=any ||
    m "注意: パッケージ一覧の一部を取得できませんでした。手元の一覧で続けます。" "Note: could not download all package lists. Using the ones already here." "주의: 패키지 목록 일부를 받지 못했습니다. 기존 목록으로 계속합니다." "注意：无法获取部分软件包列表。将使用现有列表继续。" "注意：無法取得部分套件清單。將使用現有清單繼續。"
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    -o DPkg::Lock::Timeout=300 -o APT::Keep-Downloaded-Packages=false \
    sway chromium python3 fuzzel wob \
    pipewire pipewire-pulse wireplumber rtkit \
    fonts-liberation fonts-noto-color-emoji \
    cec-utils v4l-utils ir-keytable iw iputils-ping ||
    die "$(m "パッケージを入れられませんでした。ネットワークと SD カードの空きを確かめてください" "Could not install the packages. Check the network and the free space on the microSD" "패키지를 설치하지 못했습니다. 네트워크와 microSD 여유 공간을 확인하세요" "无法安装软件包。请检查网络和 microSD 可用空间" "無法安裝套件。請檢查網路和 microSD 可用空間")"
  install_cjk

  step "$(m "いまの設定の控え" "Backing up settings" "현재 설정 백업" "备份当前设置" "備份目前設定")"
  exists "$BEFORE" || save "$BEFORE"
  save "$RUN"
  CHANGED=1
  m "$STATE に保存しました" "Saved in $STATE" "$STATE 에 저장했습니다" "已保存到 $STATE" "已儲存到 $STATE"

  step "$(m "起動スクリプト" "Installing the kiosk" "키오스크 설치" "安装启动脚本" "安裝啟動指令碼")"
  if [ -n "$url" ] || [ ! -e "$URL_FILE" ]; then
    echo "${url#-}" | sudo tee "$URL_FILE" >/dev/null
  fi
  write_say
  write_command
  write_browser
  write_tv
  write_status
  write_power
  write_maintenance
  write_url
  write_screen
  write_volume
  write_words
  write_welcome
  write_wifi
  write_settings
  write_identity
  write_user_files "$rotate"
  [ -z "${KIOSK_LANG:-}" ] || echo "$KIOSK_LANG" >~/.config/kiosk-lang # いま選んだか、make-sd.sh で選んだ言語
  [ "$self" = "$SETUP" ] || put 755 "$SETUP" <"$self"

  step "$(m "システム設定" "Changing system settings" "시스템 설정" "系统设置" "系統設定")"
  sudo raspi-config nonint do_boot_behaviour B2 || die "$(m "自動ログインを設定できませんでした" "Could not set up automatic login" "자동 로그인을 설정하지 못했습니다" "无法设置自动登录" "無法設定自動登入")"
  [ -f "$AUTOLOGIN" ] || die "$(m "自動ログインを設定できませんでした" "Could not set up automatic login" "자동 로그인을 설정하지 못했습니다" "无法设置自动登录" "無法設定自動登入")"
  write_system_files
  sudo systemctl daemon-reload
  sudo systemctl enable kiosk-tv.service kiosk-warm.service kiosk-identity.service
  # Pi 4 と Pi 5 は HDMI の口が 2 つある。どちらに挿しても同じにする
  set_cmdline quiet loglevel=0 \
    "video=HDMI-A-1:$(boot_size HDMI-A-1)$kernel_rotate" "video=HDMI-A-2:$(boot_size HDMI-A-2)$kernel_rotate"

  step "$(m "片付け" "Cleaning up" "정리" "清理" "清理")"
  commit
  grep -q " /srv/public_html " /etc/fstab || sudo mkdir -p "$PUBLIC"
  # 中身は $SETUP に入ったので、ダウンロードしたものは消す。git で管理しているものは残す
  if [[ $self != "$SETUP" && ${self##*/} == setup*.sh ]] && ! in_git "${self%/*}"; then
    rm -f -- "$self" && m "$self を消しました (次からは kiosk コマンドを使います)" "Removed $self (from now on, use the kiosk command)" "$self 파일을 지웠습니다 (다음부터는 kiosk 명령을 사용합니다)" "已删除 $self（以后请使用 kiosk 命令）" "已刪除 $self（以後請使用 kiosk 指令）"
  fi

  echo
  m "できました。後から変えるときは、kiosk と打つと、できることの一覧が出ます。" "Done. To change something later, type kiosk to see what you can do." "완료했습니다. 나중에 바꾸려면 kiosk를 입력하세요. 할 수 있는 일이 표시됩니다." "完成。以后要更改时，输入 kiosk 即可查看可用的操作。" "完成。以後要變更時，輸入 kiosk 即可查看可用的操作。"
  restart
}

undo() {
  STEPS=3
  exists "$BEFORE" || die "$(m "控えがないので戻せません (まだ導入していないか、すでに戻してあります)" "There is no backup to go back to (not set up yet, or already undone)" "백업이 없어 되돌릴 수 없습니다 (아직 설치하지 않았거나 이미 되돌렸습니다)" "没有备份，无法恢复（尚未安装，或已经恢复）" "沒有備份，無法恢復（尚未安裝，或已經恢復）")"

  step "$(m "いまの設定の控え" "Backing up settings" "현재 설정 백업" "备份当前设置" "備份目前設定")"
  save "$RUN"
  CHANGED=1

  step "$(m "キオスクにする前の状態に戻す" "Putting back the settings from before the kiosk" "키오스크 설치 전 상태로 되돌리기" "恢复到安装信息亭之前的状态" "恢復到安裝資訊站之前的狀態")"
  restore "$BEFORE" undo
  m "戻しました" "Done" "되돌렸습니다" "已恢复" "已恢復"

  step "$(m "片付け" "Cleaning up" "정리" "清理" "清理")"
  commit
  sudo rm -rf "$STATE"
  [ ! -d "$PUBLIC" ] || sudo rmdir --ignore-fail-on-non-empty "$PUBLIC"

  echo
  m "入れたパッケージは、ほかで使っているかもしれないので残しています。" "The installed packages are kept, because something else may use them." "설치한 패키지는 다른 곳에서 쓸 수 있으므로 남겨 두었습니다." "已安装的软件包可能另有用途，因此保留。" "已安裝的套件可能另有用途，因此保留。"
  if [ -d ~/.config/kiosk-chromium ]; then
    m "キオスクで使っていたログイン状態などは ~/.config/kiosk-chromium に残っています。不要なら消してください。" "Logins and other browser data are still in ~/.config/kiosk-chromium. Delete it if you do not need it." "로그인 상태 등은 ~/.config/kiosk-chromium 에 남아 있습니다. 필요 없으면 지우세요." "登录状态等数据仍保留在 ~/.config/kiosk-chromium。不需要时请删除。" "登入狀態等資料仍保留在 ~/.config/kiosk-chromium。不需要時請刪除。"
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
  m "5秒後に再起動します (やめるときは Ctrl+C。設定は次の起動から効きます)" "Restarting in 5 seconds (Ctrl+C to cancel. The settings take effect at the next start)" "5초 후 다시 시작합니다 (취소: Ctrl+C. 설정은 다음 시작부터 적용됩니다)" "5 秒后重启（按 Ctrl+C 取消。设置在下次启动时生效）" "5 秒後重新啟動（按 Ctrl+C 取消。設定在下次啟動時生效）"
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
    m "== 失敗しました: [$STEP/$STEPS] $STEP_NAME" "== Failed: [$STEP/$STEPS] $STEP_NAME" "== 실패했습니다: [$STEP/$STEPS] $STEP_NAME" "== 失败：[$STEP/$STEPS] $STEP_NAME" "== 失敗：[$STEP/$STEPS] $STEP_NAME"
    echo "$(m "理由" "Reason" "이유" "原因" "原因"): ${REASON:-$(m "命令が失敗しました" "a command failed" "명령이 실패했습니다" "命令执行失败" "指令執行失敗") ($FAILED)}"
    if [ -n "$CHANGED" ]; then
      # if の条件の中では set -e が効かないので、結果を受け取ってから分ける
      (set -e; restore "$RUN")
      code_restore=$?
      if [ "$code_restore" -eq 0 ]; then
        sudo rm -rf "$RUN"
        m "変えた設定は、実行する前の状態に戻しました。入れたパッケージは残しています。" "The settings were put back. The installed packages are kept." "바꾼 설정은 실행 전 상태로 되돌렸습니다. 설치한 패키지는 남겨 두었습니다." "已将设置恢复到运行之前的状态。已安装的软件包保留。" "已將設定恢復到執行之前的狀態。已安裝的套件保留。"
      else
        m "設定を元に戻せませんでした。再起動せずに、もう一度実行してください。続きから戻します。" "Could not put the settings back. Do not restart. Run it again to continue." "설정을 되돌리지 못했습니다. 다시 시작하지 말고 한 번 더 실행하세요. 이어서 되돌립니다." "无法恢复设置。请不要重启，再运行一次，将继续恢复。" "無法恢復設定。請不要重新啟動，再執行一次，將繼續恢復。"
      fi
    else
      m "設定は変えていません。" "No settings were changed." "설정은 바꾸지 않았습니다." "没有更改设置。" "沒有變更設定。"
    fi
    m "直してから、同じコマンドをもう一度実行してください。繰り返すときは、この表示をそのまま控えてください。" "Fix the problem and run the same command again. If it keeps failing, save this message." "문제를 해결한 후 같은 명령을 다시 실행하세요. 계속되면 이 화면의 내용을 기록해 두세요." "解决问题后，请再次运行同一命令。如果反复失败，请保存此信息。" "解決問題後，請再次執行同一指令。如果反覆失敗，請儲存此訊息。"
  } >&2
  exit "$code"
}

# 日本語、韓国語、中国語の字。太さを細かく変えられるもの (バリアブル) は Debian にないので、配布元から取る。
# 取れなければ、Debian にある、ふつうと太字だけのものを使う
install_cjk() {
  local dir=/usr/local/share/fonts/kiosk sum path file
  sudo mkdir -p "$dir"
  while read -r sum path; do
    file=$dir/${path##*/}
    ! echo "$sum  $file" | sha256sum -c --status 2>/dev/null || continue
    m "フォントを取っています: ${path##*/}" "Downloading a font: ${path##*/}" "글꼴을 받는 중: ${path##*/}" "正在下载字体：${path##*/}" "正在下載字型：${path##*/}"
    if ! sudo curl -fsSL --retry 3 --connect-timeout 10 --speed-limit 10000 --speed-time 30 \
      -o "$file.new" "https://raw.githubusercontent.com/notofonts/noto-cjk/$path" ||
      ! echo "$sum  $file.new" | sha256sum -c --status; then
      m "注意: 太さを細かく変えられるフォントを取れませんでした。ふつうと太字だけのものを使います。" "Note: could not download the fonts with all weights. Using regular and bold only." "주의: 굵기를 세밀하게 바꿀 수 있는 글꼴을 받지 못했습니다. 보통과 굵게만 사용합니다." "注意：无法下载可变粗细的字体。将只使用常规和粗体。" "注意：無法下載可變粗細的字型。將只使用標準和粗體。"
      sudo rm -rf "$dir"
      sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        -o DPkg::Lock::Timeout=300 -o APT::Keep-Downloaded-Packages=false fonts-noto-cjk ||
        die "$(m "フォントを入れられませんでした。ネットワークと SD カードの空きを確かめてください" "Could not install the fonts. Check the network and the free space on the microSD" "글꼴을 설치하지 못했습니다. 네트워크와 microSD 여유 공간을 확인하세요" "无法安装字体。请检查网络和 microSD 可用空间" "無法安裝字型。請檢查網路和 microSD 可用空間")"
      return
    fi
    sudo mv "$file.new" "$file"
  done <<'EOF'
d3d8256cdec8dbcb3552284bc6b20c734dd60c2ee9df83b5758e34807c4bac32 523d033d6cb47f4a80c58a35753646f5c3608a78/Sans/Variable/OTC/NotoSansCJK-VF.otf.ttc
24720ea76c8b13e822059d155cefb0f9f6be1cfdee1e2bb67b61c96067de42c9 9b0f1436e455d902de067a2501422e5dc71ad16b/Serif/Variable/OTC/NotoSerifCJK-VF.otf.ttc
EOF
  # 両方あると、ふつうと太字だけのほうが使われることがある
  [ ! -e /usr/share/doc/fonts-noto-cjk ] || sudo apt-get remove -y -o DPkg::Lock::Timeout=300 fonts-noto-cjk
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

# kiosk の各コマンドが、いまの言語で文を出すためのもの
write_say() {
  { declare -f pick_language plain_console m; echo pick_language; } | put 644 "$LIB/say"
}

# 人が使うのは、この kiosk だけ
write_command() {
  put 755 /usr/local/bin/kiosk <<'EOF'
#!/bin/bash
LIB=/usr/local/lib/kiosk
LATEST=https://raw.githubusercontent.com/yjmtmtk/raspi-kiosk/main/setup.sh
. /usr/local/lib/kiosk/say

usage() {
  printf 'kiosk %-12s' 'status'
  m "いまの状態を見る" "Show the current state" "현재 상태 보기" "查看当前状态" "查看目前狀態"
  printf 'kiosk %-12s' 'url'
  m "表示する URL を変える" "Change the URL to show" "표시할 URL 바꾸기" "更改要显示的 URL" "變更要顯示的 URL"
  printf 'kiosk %-12s' 'wifi'
  m "Wi-Fi につなぐ" "Connect to Wi-Fi" "Wi-Fi 연결하기" "连接 Wi-Fi" "連線 Wi-Fi"
  printf 'kiosk %-12s' 'rotate 90'
  m "画面の向きを変える (0 = 横 / 90 = 縦 / 180 と 270 は上下が逆)" "Rotate the screen (0 = landscape / 90 = portrait / 180 and 270 = upside down)" "화면 방향 바꾸기 (0 = 가로 / 90 = 세로 / 180과 270은 상하 반전)" "更改屏幕方向（0 = 横向 / 90 = 纵向 / 180 和 270 为倒置）" "變更螢幕方向（0 = 橫向 / 90 = 直向 / 180 和 270 為倒置）"
  printf 'kiosk %-12s' 'screen'
  m "画面の細かさを見る、変える (kiosk screen 4k / fhd)" "Show or change the resolution (kiosk screen 4k / fhd)" "해상도 보기, 바꾸기 (kiosk screen 4k / fhd)" "查看或更改分辨率（kiosk screen 4k / fhd）" "查看或變更解析度（kiosk screen 4k / fhd）"
  printf 'kiosk %-12s' 'update'
  m "キオスクと Chromium を最新版に更新する。URL や向きはそのまま (kiosk update check は、新しい版があるかを見るだけ)" "Update the kiosk and Chromium to the latest version. Keeps the URL and rotation (kiosk update check only looks for a new version)" "키오스크와 Chromium을 최신 버전으로 업데이트. URL과 방향은 그대로 (kiosk update check는 새 버전이 있는지만 확인)" "将信息亭和 Chromium 更新到最新版本。URL 和方向保持不变（kiosk update check 只检查是否有新版本）" "將資訊站和 Chromium 更新到最新版本。URL 和方向維持不變（kiosk update check 只檢查是否有新版本）"
  printf 'kiosk %-12s' 'undo'
  m "キオスクにする前の状態に戻す" "Go back to how it was before the kiosk" "키오스크 설치 전 상태로 되돌리기" "恢复到安装信息亭之前的状态" "恢復到安裝資訊站之前的狀態"
}

# Chromium の新しい版があれば、newer に入れる。確かめられなければ失敗を返す
# sudo が要らないよう、一覧は自分の場所に取る。メモリの上なので、電源を切ると消える
find_chromium() {
  local place=${XDG_RUNTIME_DIR:-$tmp}/kiosk-apt source options now found
  options=(-o "Dir::State::Lists=$place/lists" -o "Dir::Cache=$place/cache" -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= -o Debug::NoLocking=1)
  # Chromium を配っている所だけを見る。Debian の一覧は大きく、時間がかかる
  for source in /etc/apt/sources.list.d/raspi.{sources,list}; do
    [ ! -e "$source" ] || { options+=(-o "Dir::Etc::SourceList=$source" -o Dir::Etc::SourceParts=-); break; }
  done
  mkdir -p "$place/lists/partial" "$place/cache/archives/partial" &&
    apt-get "${options[@]}" -qq -o Acquire::Languages=none -o APT::Update::Error-Mode=any update >/dev/null 2>&1 || return 1
  now=$(dpkg-query -W -f '${Version}' chromium 2>/dev/null) || return 1
  found=$(LC_ALL=C apt-cache "${options[@]}" policy chromium | sed -n 's/^ *Candidate: //p')
  newer=
  ! dpkg --compare-versions "$found" gt "$now" || { newer=${found#*:}; newer=${newer%%-*}; }
}

update_chromium() {
  printf '\n== [1/1] %s\n' "$(m "Chromium を $newer に更新" "Updating Chromium to $newer" "Chromium을 $newer 버전으로 업데이트" "将 Chromium 更新到 $newer" "將 Chromium 更新到 $newer")"
  sudo dpkg --configure -a
  if ! sudo apt-get update || ! sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends --only-upgrade \
    -o DPkg::Lock::Timeout=300 -o APT::Keep-Downloaded-Packages=false chromium; then
    m "Chromium を更新できませんでした。ネットワークと SD カードの空きを確かめてください。" "Could not update Chromium. Check the network and the free space on the microSD." "Chromium을 업데이트하지 못했습니다. 네트워크와 microSD 여유 공간을 확인하세요." "无法更新 Chromium。请检查网络和 microSD 可用空间。" "無法更新 Chromium。請檢查網路和 microSD 可用空間。" >&2
    exit 1
  fi
  sync
  m "5秒後に再起動します (やめるときは Ctrl+C。新しい Chromium は次の起動から使います)" "Restarting in 5 seconds (Ctrl+C to cancel. The new Chromium is used from the next start)" "5초 후 다시 시작합니다 (취소: Ctrl+C. 새 Chromium은 다음 시작부터 사용합니다)" "5 秒后重启（按 Ctrl+C 取消。下次启动时使用新的 Chromium）" "5 秒後重新啟動（按 Ctrl+C 取消。下次啟動時使用新的 Chromium）"
  sleep 5
  sudo reboot
}

update() {
  tmp=$(mktemp -d) || exit 1
  trap 'rm -rf "$tmp"' EXIT
  # 途中で切れたものを実行しないよう、最後の行まで届いたかを見る
  if ! curl -fsSL --retry 2 -o "$tmp/latest.sh" "$LATEST" || [ "$(tail -n 1 "$tmp/latest.sh")" != 'main "$@"' ]; then
    m "最新版を取得できませんでした。ネットワークを確かめてください。何も変えていません。" "Could not download the latest version. Check the network. Nothing was changed." "최신 버전을 받지 못했습니다. 네트워크를 확인하세요. 아무것도 바꾸지 않았습니다." "无法获取最新版本。请检查网络。没有做任何更改。" "無法取得最新版本。請檢查網路。沒有做任何變更。" >&2
    exit 1
  fi
  if cmp -s "$tmp/latest.sh" "$LIB/setup.sh"; then
    # キオスクが新しくなるときは、setup.sh が Chromium も新しくする。ここでは Chromium だけが古いときを見る
    if ! find_chromium; then
      m "Chromium の新しい版があるかを確かめられませんでした。ネットワークを確かめてください。何も変えていません。" "Could not check for a new version of Chromium. Check the network. Nothing was changed." "Chromium의 새 버전이 있는지 확인하지 못했습니다. 네트워크를 확인하세요. 아무것도 바꾸지 않았습니다." "无法检查 Chromium 是否有新版本。请检查网络。没有做任何更改。" "無法檢查 Chromium 是否有新版本。請檢查網路。沒有做任何變更。" >&2
      exit 1
    elif [ -n "$newer" ] && [ "${1:-}" = check ]; then
      m "Chromium の新しい版があります ($newer)。" "A new version of Chromium is available ($newer)." "Chromium의 새 버전이 있습니다 ($newer)." "Chromium 有新版本（$newer）。" "Chromium 有新版本（$newer）。"
      exit 0
    elif [ -n "$newer" ]; then
      update_chromium
      exit 0
    fi
    m "すでに最新です。" "Already up to date." "이미 최신 버전입니다." "已经是最新版本。" "已經是最新版本。"
    exit 0
  elif [ "${1:-}" = check ]; then
    m "新しい版があります。" "A new version is available." "새 버전이 있습니다." "有新版本。" "有新版本。"
    exit 0
  fi
  bash "$tmp/latest.sh"
}

command=${1:-}
[ $# -eq 0 ] || shift
case "$command" in
  status | url | wifi | screen) exec "$LIB/$command" "$@" ;;
  rotate)
    [ $# -eq 1 ] || { m "向きを付けてください。例: kiosk rotate 90 (0 = 横 / 90 = 縦 / 180 と 270 は上下が逆)" "Add the rotation. Example: kiosk rotate 90 (0 = landscape / 90 = portrait / 180 and 270 = upside down)" "방향을 붙이세요. 예: kiosk rotate 90 (0 = 가로 / 90 = 세로 / 180과 270은 상하 반전)" "请加上方向。例：kiosk rotate 90（0 = 横向 / 90 = 纵向 / 180 和 270 为倒置）" "請加上方向。例：kiosk rotate 90（0 = 橫向 / 90 = 直向 / 180 和 270 為倒置）" >&2; exit 1; }
    exec bash "$LIB/setup.sh" "$1"
    ;;
  update) update "$@" ;;
  undo) exec bash "$LIB/setup.sh" undo ;;
  "" | help | -h | --help) usage ;;
  *) m "「$command」という使い方はありません。" "There is no “$command” command." "'$command' 명령은 없습니다." "没有“$command”这个用法。" "沒有「$command」這個用法。" >&2; usage >&2; exit 1 ;;
esac
EOF
}

# ブラウザの起動と見張り
write_browser() {
  put 755 "$LIB/browser" <<'EOF'
#!/usr/bin/python3 -I
"""指定 URL を Chromium の全画面で開き、落ちたり固まったりしたら開き直す (Sway の中で動く)"""

import contextlib
import errno
import fcntl
import functools
import hashlib
import hmac
import http.server
import io
import json
import mimetypes
import os
import re
import select
import shutil
import signal
import socket
import sqlite3
import ssl
import statistics
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from importlib.machinery import SourceFileLoader
from pathlib import Path
from urllib.parse import parse_qs, quote, urlsplit

sys.dont_write_bytecode = True
words = SourceFileLoader("words", "/usr/local/lib/kiosk/words").load_module()
m = words.m

URL_FILE = Path(os.environ.get("KIOSK_URL_FILE", "/boot/firmware/kiosk_url.txt"))
# URL が空のときは、ここに置いたページを自分で配って開く。ほかの機器からは見えない
PUBLIC = Path(os.environ.get("KIOSK_PUBLIC", "/boot/firmware/public_html"))
DRIVE = Path("/srv/public_html")  # microSD に専用の領域 (PUBLIC_HTML) を作った端末では、こちらだけを使う
WELCOME = "/usr/local/lib/kiosk/welcome.html"  # index.html がないときに出す、使い方のページ
PORT = 8080
LOCAL = f"http://localhost:{PORT}/"
CONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
# 見張りに使う DevTools は、既定のプロファイルでは使えない
PROFILE = CONFIG / "kiosk-chromium"
CLEAR = CONFIG / "kiosk-clear"  # 設定ページが置く。次に開く前に、ブラウザのデータを消す (all は全部、cache はキャッシュだけ)
API = CONFIG / "kiosk-api"  # 設定ページで、開いたサイトに API を許可すると置く。中身は all (前の版ではサイトの名前)
SCREEN = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp")) / "kiosk-screen-asked"  # API で頼まれた画面の on / off。settings が見る
DATA_ASKED = SCREEN.with_name("kiosk-data-asked")  # 設定ページからの、サイトごとのデータを調べる・消す頼みごと。返事は DATA_ANSWER に書く
DATA_ANSWER = SCREEN.with_name("kiosk-data")
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / PROFILE.name  # Chromium がキャッシュを置く場所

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
        url = "".join(URL_FILE.read_text("utf-8-sig", "replace").split())  # メモ帳などが先頭に付ける印は読み飛ばす
    except OSError:
        url = ""
    if not url:
        return LOCAL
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
        url = read_url()  # 待っている間に kiosk url で変わることがある
        if url == LOCAL or not url.startswith(("http://", "https://")):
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
    log(m(f"サイトにつながらないまま開きます: {reason}", f"Could not reach the site. Opening it anyway: {reason}", f"사이트에 연결되지 않은 채로 엽니다: {reason}", f"无法连接网站，仍将打开：{reason}", f"無法連線網站，仍將開啟：{reason}"))


def find_pages():
    """ページのある場所を決める。専用の領域があれば、使えるようになるのを待つ"""
    global PUBLIC
    if f" {DRIVE} " not in Path("/etc/fstab").read_text():
        return
    for _ in range(300):
        if DRIVE.is_mount():
            break
        time.sleep(0.1)
    else:
        log(m("microSD の PUBLIC_HTML を開けません", "Could not open PUBLIC_HTML on the microSD", "microSD의 PUBLIC_HTML을 열 수 없습니다", "无法打开 microSD 中的 PUBLIC_HTML", "無法開啟 microSD 中的 PUBLIC_HTML"))
    PUBLIC = DRIVE


def welcome():
    """使い方のページ。この端末で使う場所と、いまの言語にする"""
    text = Path(WELCOME).read_text()
    if PUBLIC == DRIVE:
        text = text.replace("<code>bootfs</code> の <code>public_html</code> に、", "<code>PUBLIC_HTML</code> というドライブに、")
        text = text.replace("置けるのは約 400MB まで、名前は半角の英数字です。", "動画などの大きいファイルも置けます。")
    for ja, other in sorted(words.table(words.WELCOME).items(), key=lambda pair: -len(pair[0])):
        text = text.replace(ja, other)
    return text.encode()


def site_of(url):
    """サイトを表す文字列 (オリジン)。http と https でなければ None"""
    parts = urlsplit(url)
    host = parts.netloc.rpartition("@")[2].lower().removesuffix({"http": ":80", "https": ":443"}.get(parts.scheme, "-"))
    return f"{parts.scheme}://{host}" if parts.scheme in ("http", "https") else None


def allowed():
    """外のサイトに API を使わせるか。前の版での許可は、そのサイトを開く間だけ生きる"""
    try:
        text = API.read_text().strip()
    except OSError:
        return False
    return text == "all" or text == site_of(read_url())


shown = None  # いま画面に開いているサイト。見張りが、ページが変わるたびに書き換える


def on_screen(site):
    """画面に開いているサイトか。開いた直後は、見張りに知らせが届くまで少し待つ"""
    for _ in range(6):
        if site == shown:
            return True
        time.sleep(0.05)
    return False


class Refused(Exception):
    """頼みごとに応えられない。中身は返事の番号と理由"""


def output(*args):
    return subprocess.run(args, capture_output=True, text=True, timeout=10, env={**os.environ, "LC_ALL": "C.UTF-8"}).stdout


def api_info(own, asked):
    disk = shutil.disk_usage(PUBLIC if PUBLIC.exists() else "/")
    try:
        temperature = round(int(Path("/sys/class/thermal/thermal_zone0/temp").read_text()) / 1000, 1)
        model = Path("/proc/device-tree/model").read_text().strip("\0")
    except (OSError, ValueError):
        temperature = model = None
    # 名前は、別々のサイトが同じ端末だと見分ける手がかりになるので、外のサイトには返さない
    return {**({"name": os.uname().nodename} if own else {}), "model": model, "language": words.lang(), "temperature": temperature,
            "uptime": int(time.monotonic()), "storage": {"free": disk.free, "total": disk.total}}


making = threading.Lock()


@functools.cache
def device_key():
    """この端末だけの鍵。本体の番号と有線の MAC アドレスから作るので、microSD を作り直しても変わらず、複製した別の端末とは違う。
    番号は桁が少ない機種があり、サイトが総当たりで割り出せないよう、わざと時間のかかる計算 (Pi 5 で約 0.4 秒) にする。
    作り方を変えると、登録済みの ID が全部変わる。変えないこと"""
    tree = Path("/proc/device-tree")
    wired = (tree / "aliases/ethernet0").read_text().strip("\0/")
    parts = (tree / "serial-number").read_bytes().strip(b"\0") + b"/" + (tree / wired / "local-mac-address").read_bytes()
    return hashlib.scrypt(parts, salt=b"raspi-kiosk device id 1", n=2**17, r=8, p=1, maxmem=2**28, dklen=32)


def api_id(own, asked):
    """サイトごとに違い、同じ端末と同じサイトならいつも同じ ID。別々のサイトが突き合わせても、同じ端末とはわからない"""
    try:
        with making:
            key = device_key()
    except OSError:
        raise Refused(503, m("本体の番号を読めません", "Could not read the serial number", "본체 번호를 읽을 수 없습니다", "无法读取本机编号", "無法讀取本機編號")) from None
    return {"id": hmac.digest(key, asked["site"].encode(), "sha256").hex()[:32]}


def api_network(own, asked):
    kinds = [line.split(":") for line in output("nmcli", "-t", "-f", "TYPE,STATE", "device").splitlines()]
    now = [kind for kind, state in kinds if state == "connected" and kind in ("ethernet", "wifi")]
    result = {"connected": bool(now), "type": {"ethernet": "wired", "wifi": "wifi"}[now[0]] if now else None, "signal": None}
    ssid = None
    for line in output("nmcli", "-t", "-e", "no", "-f", "IN-USE,SIGNAL,SSID", "device", "wifi", "list", "--rescan", "no").splitlines():
        used, signal_, name = line.split(":", 2)
        if used == "*":
            result["signal"], ssid = int(signal_), name
    # どこにある端末かが分かるものは、外のサイトには渡さない
    return {**result, "ssid": ssid, "ip": local_ip()} if own else result


def api_files(own, asked):
    if not own:
        raise Refused(403, m("外のサイトには見せません", "Not available to other sites", "외부 사이트에는 알리지 않습니다", "不向外部网站提供", "不向外部網站提供"))
    top = PUBLIC.resolve()
    folder = (top / asked.get("path", "").strip("/")).resolve()
    if folder == top / DATA and not folder.exists():
        return {"files": [], "free": room()}  # まだ何も書いていない
    if not folder.is_relative_to(top) or not folder.is_dir():
        raise Refused(404, m("そのフォルダーはありません", "There is no such folder", "그런 폴더가 없습니다", "没有该文件夹", "沒有該資料夾"))
    files = []
    for path in sorted(folder.iterdir(), key=lambda path: path.name):
        # Mac と Windows が自分で作るものは出さない
        if path.name.startswith(".") or path.name == "System Volume Information":
            continue
        files.append(about_file(path, top))
    return {"files": files, "free": room()}


def about_file(path, top):
    about, folder = path.stat(), path.is_dir()
    return {"name": path.name, "folder": folder, "url": "/" + quote(str(path.relative_to(top))) + "/" * folder,
            "type": None if folder else mimetypes.guess_type(path.name)[0], "size": about.st_size, "modified": int(about.st_mtime)}


# ここから、中のページがファイルを書くところ。書けるのは、専用の領域 (PUBLIC_HTML) の data の中だけ。
# bootfs の public_html は、空きが少なく、壊れると起動できなくなる領域なので書かせない
DATA = "data"
WRITING = ".kiosk-writing"  # data の中の、書きかけを置く所。書き終えてから本当の名前にするので、途中で電源が切れても前の中身が残る
KEEP_FREE = 100_000_000  # いつも残しておく空き (バイト)
BAD_NAME = re.compile(r'[\x00-\x1f\x7f"*:<>?\\|]|^\.|[. ]$')  # exFAT と Windows で使えない名前と、隠しファイル
changing = threading.Lock()


def room():
    """あと何バイト書けるか。書けない端末では 0"""
    return max(0, shutil.disk_usage(PUBLIC).free - KEEP_FREE) if PUBLIC == DRIVE and DRIVE.is_mount() else 0


def writable(asked):
    """書いてよい場所かを確かめ、本当の場所を返す"""
    if PUBLIC != DRIVE or not DRIVE.is_mount():
        raise Refused(403, m("この端末には PUBLIC_HTML がないので、書けません", "This device has no PUBLIC_HTML drive to write to", "이 기기에는 PUBLIC_HTML이 없어 쓸 수 없습니다", "此设备没有 PUBLIC_HTML，无法写入", "此裝置沒有 PUBLIC_HTML，無法寫入"))
    names = asked.get("path", "").strip("/").split("/")
    if names[0] != DATA or len(names) < 2:
        raise Refused(403, m("書けるのは data フォルダーの中だけです", "You can only write inside the data folder", "data 폴더 안에만 쓸 수 있습니다", "只能写入 data 文件夹内", "只能寫入 data 資料夾內"))
    if any(not name or BAD_NAME.search(name) or len(name.encode("utf-16-le")) > 510 for name in names):
        raise Refused(400, m("使えない名前です", "This name cannot be used", "사용할 수 없는 이름입니다", "无法使用该名称", "無法使用該名稱"))
    path = PUBLIC.resolve().joinpath(*names)
    if path.resolve() != path:  # 途中にリンクがあり、ほかの場所に出る
        raise Refused(403, m("書けるのは data フォルダーの中だけです", "You can only write inside the data folder", "data 폴더 안에만 쓸 수 있습니다", "只能写入 data 文件夹内", "只能寫入 data 資料夾內"))
    return path


def settle(folder):
    """名前の変更を microSD に書き終える"""
    fd = os.open(folder, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def make_folder(path):
    try:
        path.mkdir(parents=True, exist_ok=True)
    except (FileExistsError, NotADirectoryError):
        raise Refused(409, m("同じ名前のファイルがあります", "There is a file with the same name", "같은 이름의 파일이 있습니다", "已有同名文件", "已有同名檔案")) from None


def write_file(asked, body, size):
    """body から size バイトを読んで書く。同じ名前のファイルは置き換える。/ で終わる名前なら、フォルダーを作る"""
    path = writable(asked)
    top = PUBLIC.resolve()
    full = Refused(507, m("空きが足りません", "Not enough free space", "여유 공간이 부족합니다", "可用空间不足", "可用空間不足"))
    if asked["path"].endswith("/"):
        make_folder(path)
        return about_file(path, top)
    if size > room():
        raise full
    (top / DATA / WRITING).mkdir(parents=True, exist_ok=True)
    fd, part = tempfile.mkstemp(dir=top / DATA / WRITING)
    try:
        with open(fd, "wb") as file:
            left = size
            while left:
                chunk = body.read(min(left, 1 << 20))
                if not chunk:
                    raise ConnectionError  # 送る側が途中でやめた
                if len(chunk) > room():  # ほかの書き込みと重なったとき
                    raise full
                file.write(chunk)
                left -= len(chunk)
            file.flush()
            os.fsync(file.fileno())
        with changing:
            make_folder(path.parent)
            if path.is_dir():
                raise Refused(409, m("同じ名前のフォルダーがあります", "There is a folder with the same name", "같은 이름의 폴더가 있습니다", "已有同名文件夹", "已有同名資料夾"))
            os.replace(part, path)
            settle(path.parent)
        return about_file(path, top)
    except OSError as e:
        if e.errno == errno.ENOSPC:
            raise full from None
        raise
    finally:
        Path(part).unlink(missing_ok=True)


def delete_file(asked):
    """ファイルか、フォルダーを中身ごと消す"""
    path = writable(asked)
    with changing:
        if path.is_dir():
            shutil.rmtree(path)
        elif path.exists():
            path.unlink()
        else:
            raise Refused(404, m("そのファイルはありません", "There is no such file", "그런 파일이 없습니다", "没有该文件", "沒有該檔案"))
        settle(path.parent)
    return {}


def clear_writing():
    """前に電源が切れたときの、書きかけを消す"""
    if PUBLIC == DRIVE:
        shutil.rmtree(PUBLIC / DATA / WRITING, ignore_errors=True)


def api_screen(own, asked):
    if asked:
        on = asked.get("on")
        if not isinstance(on, bool):
            raise Refused(400, m('{"on": true} か {"on": false} を送ってください', 'Send {"on": true} or {"on": false}', '{"on": true} 또는 {"on": false}를 보내세요', '请发送 {"on": true} 或 {"on": false}', '請傳送 {"on": true} 或 {"on": false}'))
        SCREEN.write_text("on" if on else "off")  # キーを押したら必ずつくように、キーの見張りにも伝える
        output("swaymsg", f"output * power {'on' if on else 'off'}")
    screens = json.loads(output("swaymsg", "-t", "get_outputs") or "[]")
    if not screens:
        raise Refused(503, m("画面がつながっていません", "No screen is connected", "화면이 연결되어 있지 않습니다", "未连接屏幕", "未連接螢幕"))
    return {"on": screens[0]["power"], "width": screens[0]["rect"]["width"], "height": screens[0]["rect"]["height"]}


def api_volume(own, asked):
    level, muted = asked.get("level"), asked.get("muted")
    if asked and (level is None and muted is None or level is not None and (type(level) not in (int, float) or not 0 <= level <= 100)
                  or muted is not None and not isinstance(muted, bool)):
        raise Refused(400, m('{"level": 0 から 100, "muted": true か false} を送ってください。片方だけでもかまいません', 'Send {"level": 0 to 100, "muted": true or false}. You can also send just one of them', '{"level": 0~100, "muted": true 또는 false}를 보내세요. 하나만 보내도 됩니다', '请发送 {"level": 0 到 100, "muted": true 或 false}。也可以只发送其中一个', '請傳送 {"level": 0 到 100, "muted": true 或 false}。也可以只傳送其中一個'))
    if level is not None:
        output("wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", f"{round(level)}%")
    if muted is not None:
        output("wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", str(int(muted)))
    now = output("wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@").split()  # 例: Volume: 0.45 [MUTED]
    if len(now) < 2:
        raise Refused(503, m("音の出力先がありません", "There is no audio output", "소리 출력 장치가 없습니다", "没有音频输出", "沒有音訊輸出"))
    return {"level": round(float(now[1]) * 100), "muted": len(now) > 2}


class Line:
    """ルーターと外への往復時間を測り続け、つながりの調子と、悪いときの理由を見分ける。

    聞かれている間だけ測り、しばらく聞かれなければ止める。使わない端末では何も送らない。"""

    OUTSIDE = "1.1.1.1"
    WINDOW = 20  # 直近の何秒で決めるか
    HISTORY = 120  # 通信の量との関係は、空いていたときとも比べたいので、長めに見る
    LOST = 3  # 何秒返事がなければ、なくなったとみなすか
    IDLE = 60  # 何秒聞かれなければ止めるか
    SLOW = 100  # ルーターまでは、ふつう数ミリ秒。これを超えたら乱れ
    WEAK = -70  # これより弱いと、乱れの理由は電波の弱さとみる (dBm)

    def __init__(self):
        self.lock = threading.Lock()
        self.running = False
        self.asked = 0
        self.clear()

    def clear(self):
        self.started = time.monotonic()
        self.online = None
        self.sent = {"router": {}, "internet": {}}  # 番号ごとの [送った時刻, 往復 (ミリ秒) か None]
        self.ever = set()  # 一度でも返事のあった相手。返事をしない設定のルーターもあるので、ない相手では決めない
        self.reachable = None  # 外の返事が一度もないとき、代わりにつないでみた結果
        self.traffic = []  # [時刻, 送信 kbps, 受信 kbps]
        self.wifi = None

    def read(self):
        with self.lock:
            self.asked = time.monotonic()
            if not self.running:
                self.running = True
                self.clear()
                threading.Thread(target=self.run, daemon=True).start()
            return self.result(time.monotonic())

    def run(self):
        pings, route, last, turn = [], False, None, 0
        try:
            while time.monotonic() - self.asked < self.IDLE:
                now = self.route()
                if now != route:  # つなぎ先が変わった。前の数字は混ぜない
                    self.stop(pings)
                    route, last = now, None
                    with self.lock:
                        self.clear()
                        self.online = bool(route)
                    if route:
                        pings = [self.ping("router", route[0], 0.2), self.ping("internet", self.OUTSIDE, 0.5)]
                if route:
                    last = self.count(route[1], last)
                    if turn % 5 == 0:
                        self.wifi = self.radio(route[1])
                        if "internet" not in self.ever:
                            self.reachable = self.reach()
                turn += 1
                time.sleep(1)
        except Exception as e:
            log(m(f"つながりを測れませんでした ({type(e).__name__})", f"Could not measure the connection ({type(e).__name__})", f"연결을 측정하지 못했습니다 ({type(e).__name__})", f"无法测量连接（{type(e).__name__}）", f"無法測量連線（{type(e).__name__}）"))
        finally:
            self.stop(pings)
            self.running = False

    def route(self):
        """外へ出るときに通るルーターと、使う口。例: ("192.168.1.1", "wlan0")"""
        found = re.search(r"^default via (\S+) dev (\S+)", output("ip", "-4", "route", "show", "default"), re.M)
        return found.groups() if found else None

    def ping(self, name, to, every):
        process = subprocess.Popen(["ping", "-n", "-O", "-i", str(every), to], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                   text=True, env={**os.environ, "LC_ALL": "C.UTF-8"})
        threading.Thread(target=self.listen, args=(process, self.sent[name], name), daemon=True).start()
        return process

    def listen(self, process, sent, name):
        for line in process.stdout:
            number, took, now = re.search(r"icmp_seq=(\d+)", line), re.search(r"time=([\d.]+) ms", line), time.monotonic()
            if not number:
                continue
            with self.lock:
                if sent is not self.sent[name]:
                    return
                if took:
                    self.ever.add(name)
                    sent[int(number[1])] = [now - float(took[1]) / 1000, float(took[1])]
                elif "no answer yet" in line:  # 遅れて届くこともある。届けば上で書き直す
                    sent.setdefault(int(number[1]), [now, None])
                for old in [n for n, (at, _) in sent.items() if now - at > self.HISTORY]:
                    del sent[old]

    def stop(self, pings):
        for process in pings:
            process.terminate()
            process.wait()
        pings.clear()

    def count(self, device, last):
        folder = Path("/sys/class/net", device, "statistics")
        try:
            now = (time.monotonic(), int((folder / "tx_bytes").read_text()), int((folder / "rx_bytes").read_text()))
        except (OSError, ValueError):
            return None
        if last:
            took = (now[0] - last[0]) * 125  # バイト/秒 から kbps へ
            with self.lock:
                self.traffic = [row for row in self.traffic if now[0] - row[0] <= self.HISTORY] + [[now[0], (now[1] - last[1]) / took, (now[2] - last[2]) / took]]
        return now

    def radio(self, device):
        if not Path("/sys/class/net", device, "wireless").exists():
            return None
        text = output("/usr/sbin/iw", "dev", device, "link")
        strength, send, receive = (re.search(rf"{key}: (-?[\d.]+)", text) for key in ("signal", "tx bitrate", "rx bitrate"))
        return {"strength": int(float(strength[1])), "send": float(send[1]) if send else None, "receive": float(receive[1]) if receive else None} if strength else None

    def reach(self):
        try:
            socket.create_connection((self.OUTSIDE, 443), timeout=2).close()
            return True
        except OSError:
            return False

    def result(self, now):
        router, internet = (self.sum_up(name, now) for name in ("router", "internet"))
        rows = [row for row in self.traffic if now - row[0] <= self.WINDOW]
        send, receive = (round(sum(row[i] for row in rows) / len(rows)) if rows else None for i in (1, 2))
        return {"state": self.judge(router, internet, now), "router": router, "internet": internet, "wifi": self.wifi,
                "traffic": {"send": send, "receive": receive}}

    def recent(self, name, now, window=WINDOW):
        """[送った時刻, 往復] の並び。まだ待っている分は、待った長さがもう乱れなら、その長さで数える"""
        rows = []
        for at, took in list(self.sent[name].values()):
            if now - at > window + self.LOST:
                continue
            if took is None and now - at < self.LOST:
                took = (now - at) * 1000
                if took < self.SLOW:
                    continue
            rows.append((at, took))
        return sorted(rows)

    def sum_up(self, name, now):
        if name not in self.ever:
            return None
        rows = self.recent(name, now)
        took = sorted(t for _, t in rows if t is not None)
        if not rows:
            return {"latency": None, "worst": None, "loss": 100}
        return {"latency": round(took[len(took) // 2], 1) if took else None, "worst": round(took[-1], 1) if took else None,
                "loss": round(100 * (len(rows) - len(took)) / len(rows), 1)}

    def rough(self, name, now, slow):
        """1 割より多くが slow より遅いか、なくなっている"""
        rows = self.recent(name, now)
        return not rows or sum(t is None or t > slow for _, t in rows) > len(rows) / 10

    def judge(self, router, internet, now):
        if self.online is False:
            return "offline"
        if now - self.started < 5:
            return "measuring"
        if router and self.rough("router", now, self.SLOW):
            if self.wifi and self.wifi["strength"] <= self.WEAK:
                return "weak"
            return "busy" if self.own_fault("router", now) else "unstable"
        if internet and self.rough("internet", now, self.SLOW + 100) or not internet and self.reachable is False:
            return "busy" if internet and self.own_fault("internet", now) else "internet"
        return "good"

    def own_fault(self, name, now):
        """送受信が多い秒ほど、いちばん速い返事まで遅いか。電波の乱れなら、一部だけが遅く、通信の量とは関係しない"""
        rows, pairs = self.recent(name, now, self.HISTORY), []
        for at, send, receive in list(self.traffic):
            took = [t for sent, t in rows if t is not None and at - 1 < sent <= at]
            if took:
                pairs.append((send + receive, min(took)))
        # 詰まりは通信が増えてから少し遅れてたまるので、3 秒ずつならして比べる
        pairs = [[sum(column) / 3 for column in zip(*pairs[i:i + 3])] for i in range(len(pairs) - 2)]
        if len(pairs) < 8 or max(amount for amount, _ in pairs) < 1000:
            return False
        try:
            return statistics.correlation(*zip(*pairs)) > 0.6
        except statistics.StatisticsError:  # どちらかがずっと同じ値
            return False


line = Line()


def api_connection(own, asked):
    return line.read()


# 見るもの (GET) と、変えるもの (POST)
READ = {"info": api_info, "id": api_id, "network": api_network, "connection": api_connection, "files": api_files, "screen": api_screen, "volume": api_volume}
CHANGE = {"screen": api_screen, "volume": api_volume}


class Body:
    """送られてきた中身。決まった長さまでしか読まない"""

    def __init__(self, file, left):
        self.file, self.left = file, left

    def read(self, size):
        chunk = self.file.read(min(size, self.left)) if self.left else b""
        self.left -= len(chunk)
        return chunk


class Pages(http.server.SimpleHTTPRequestHandler):
    """public_html の中身を返す。標準のものに、動画の頭出しに要る「途中から」(Range) を足している"""

    protocol_version = "HTTP/1.1"
    left = None  # 途中から送るときの、残りの大きさ

    def __init__(self, *args):
        super().__init__(*args, directory=str(PUBLIC))

    def end_headers(self):
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Cache-Control", "no-store")  # 差し替えたファイルが、必ず次から出るように
        super().end_headers()

    def caller(self):
        """API を呼んだのは、自分のページ (own) か、許可された外のサイト (site) か。どちらでもなければ None"""
        if self.headers.get("Host") != f"localhost:{PORT}":
            return None
        # この 2 つはブラウザが付け、ページからは偽れない。埋め込みの広告などは、そのサイト自身の名前になる
        if self.headers.get("Sec-Fetch-Site") == "same-origin":
            return "own"
        origin = self.headers.get("Origin")
        return "site" if origin and allowed() and on_screen(origin) else None

    def reply(self, status, result=None):
        text = json.dumps(result, ensure_ascii=False).encode() if result is not None else b""
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(text)))
        if self.caller() == "site":
            self.send_header("Access-Control-Allow-Origin", self.headers["Origin"])
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.end_headers()
        self.wfile.write(text)

    def api(self, actions, asked):
        caller = self.caller()
        if not caller:
            return self.reply(403, {"error": m("このページからは使えません", "This page cannot use the API", "이 페이지에서는 사용할 수 없습니다", "此页面无法使用", "此頁面無法使用")})
        action = actions.get(urlsplit(self.path).path.removeprefix("/api/"))
        if not action:
            return self.reply(404, {"error": m("そのような API はありません", "There is no such API", "그런 API는 없습니다", "没有该 API", "沒有該 API")})
        try:
            result = action(caller == "own", asked)
        except Refused as e:
            return self.reply(e.args[0], {"error": e.args[1]})
        except Exception as e:
            log(m(f"API に失敗しました ({type(e).__name__})", f"The API failed ({type(e).__name__})", f"API가 실패했습니다 ({type(e).__name__})", f"API 失败（{type(e).__name__}）", f"API 失敗（{type(e).__name__}）"))
            return self.reply(500, {"error": words.t("うまくいきませんでした")})
        self.reply(200, result)

    def do_GET(self):
        if not self.path.startswith("/api/"):
            return super().do_GET()
        # 見るだけのときは、画面や音量を変えるための値を受け取らない
        path = parse_qs(urlsplit(self.path).query).get("path")
        name = urlsplit(self.path).path
        asked = {"path": path[0]} if path and name == "/api/files" else {}
        if name == "/api/id":
            asked = {"site": self.headers.get("Origin") or site_of(LOCAL)}
        self.api(READ, asked)

    def do_POST(self):
        try:
            size = int(self.headers.get("Content-Length", ""))
            asked = json.loads(self.rfile.read(size)) if 0 < size <= 4096 else None
        except ValueError:
            asked = None
        if not isinstance(asked, dict) or not asked:
            self.close_connection = True  # 読み残しを、次の頼みごとと間違えない
            return self.reply(400, {"error": m("変えたいことを JSON で送ってください", "Send what you want to change as JSON", "바꿀 내용을 JSON으로 보내세요", "请用 JSON 发送要更改的内容", "請用 JSON 傳送要變更的內容")})
        self.api(CHANGE, asked)

    def change_file(self, act):
        """ファイルを書く、消す。中のページだけができ、外のサイトは、許可があってもできない"""
        address = urlsplit(self.path)
        size = self.headers.get("Content-Length", "0")
        # 断るときに読み残しがあると、次の頼みごとと混ざる
        self.close_connection = True
        if self.caller() != "own":
            return self.reply(403, {"error": m("外のサイトからは書けません", "Other sites cannot write files", "외부 사이트에서는 쓸 수 없습니다", "外部网站无法写入", "外部網站無法寫入")})
        if address.path != "/api/files" or not size.isdecimal() or "Transfer-Encoding" in self.headers:
            return self.reply(400, {"error": m("送り方が違います", "This request is not valid", "요청 형식이 잘못되었습니다", "请求格式不正确", "請求格式不正確")})
        body = Body(self.rfile, int(size))
        self.connection.settimeout(60)  # 送る側が黙ったままになったら、あきらめる
        try:
            status, result = 200, act({"path": parse_qs(address.query).get("path", [""])[0]}, body, int(size))
        except Refused as e:
            status, result = e.args[0], {"error": e.args[1]}
        except (ConnectionError, TimeoutError):
            return None
        except Exception as e:
            log(m(f"ファイルの書き込みに失敗しました ({type(e).__name__})", f"Could not write a file ({type(e).__name__})", f"파일을 쓰지 못했습니다 ({type(e).__name__})", f"写入文件失败（{type(e).__name__}）", f"寫入檔案失敗（{type(e).__name__}）"))
            status, result = 500, {"error": words.t("うまくいきませんでした")}
        try:
            while body.read(1 << 20):  # 途中で断っても、最後まで受け取らないと、ブラウザは返事を読まずに失敗にする
                pass
        except OSError:
            return None
        self.reply(status, result)

    def do_PUT(self):
        self.change_file(write_file)

    def do_DELETE(self):
        self.change_file(lambda asked, body, size: delete_file(asked))

    def do_OPTIONS(self):  # 外のサイトが変える前に、ブラウザがしてくる問い合わせ
        self.reply(204 if self.caller() else 403)

    def outsider(self):
        """ほかのサイトが、中のファイルを埋め込もうとしているか。リンクをたどって開くのはよい"""
        if self.headers.get("Host") != f"localhost:{PORT}":
            return True
        return self.headers.get("Sec-Fetch-Site", "none") not in ("same-origin", "none") and self.headers.get("Sec-Fetch-Dest") != "document"

    def send_head(self):
        self.left = None
        if self.outsider():
            self.send_error(403)
            return None
        path = self.translate_path(self.path)
        if Path(path) == PUBLIC and not any(Path(path, name).is_file() for name in self.index_pages):
            text = welcome()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(text)))
            self.end_headers()
            return io.BytesIO(text)
        wanted = re.fullmatch(r"bytes=(\d*)-(\d*)", self.headers.get("Range", ""))
        if not wanted or wanted[0] == "bytes=-" or not os.path.isfile(path):
            return super().send_head()
        file = open(path, "rb")
        size = os.fstat(file.fileno()).st_size
        if wanted[1]:
            first, last = int(wanted[1]), min(int(wanted[2] or size), size - 1)
        else:  # 最後の何バイト
            first, last = max(size - int(wanted[2]), 0), size - 1
        if first > last:
            file.close()
            self.send_response(416)
            self.send_header("Content-Range", f"bytes */{size}")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return None
        file.seek(first)
        self.left = last - first + 1
        self.send_response(206)
        self.send_header("Content-Type", self.guess_type(path))
        self.send_header("Content-Range", f"bytes {first}-{last}/{size}")
        self.send_header("Content-Length", str(self.left))
        self.end_headers()
        return file

    def copyfile(self, source, outputfile):
        if self.left is None:
            return super().copyfile(source, outputfile)
        while self.left > 0 and (data := source.read(min(self.left, 256 * 1024))):
            outputfile.write(data)
            self.left -= len(data)

    def guess_type(self, path):
        kind = super().guess_type(path)
        return kind + "; charset=utf-8" if kind.startswith("text/") else kind

    def list_directory(self, path):
        self.send_error(404)

    def log_message(self, *args):
        pass


class PageServer(http.server.ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        pass  # 動画の途中でブラウザが読むのをやめるのは、ふつうのこと


server = None


def serve_pages():
    global server
    if server is None:
        find_pages()
        clear_writing()
        try:
            server = PageServer(("127.0.0.1", PORT), Pages)
        except OSError as e:
            log(m(f"public_html を配れません: {e}", f"Could not serve public_html: {e}", f"public_html을 제공할 수 없습니다: {e}", f"无法提供 public_html：{e}", f"無法提供 public_html：{e}"))
            return
        threading.Thread(target=server.serve_forever, daemon=True).start()


def unmute():
    """音の準備ができしだい、消音を解く。音量は、前に電源を切ったときのまま"""
    for _ in range(60):
        if subprocess.run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"], capture_output=True).returncode == 0:
            return
        time.sleep(1)
    log(m("音の出力先が見つかりません", "No audio output found", "소리 출력 장치를 찾을 수 없습니다", "找不到音频输出", "找不到音訊輸出"))


def prepare_profile():
    if CLEAR.exists():
        # Service Worker とその控えも、消しても取り直せる。残すと古い表示が直らない
        caches = [PROFILE / "Default/Service Worker", *PROFILE.glob("Default/WebStorage/*/CacheStorage")]
        for path in [CACHE, *([PROFILE] if CLEAR.read_text() == "all" else caches)]:
            shutil.rmtree(path, ignore_errors=True)
        CLEAR.unlink()
    PROFILE.mkdir(parents=True, exist_ok=True)
    # 電源断やホスト名の変更で残った鍵があると、Chromium が起動を断る
    for lock in PROFILE.glob("Singleton*"):
        lock.unlink(missing_ok=True)


# ブラウザに渡す 3 番と 4 番は、いつも開いておく。空いていると起動に失敗する (ほかのスレッドと重なったときだけ起きる)
for number in (3, 4):
    try:
        os.fstat(number)
    except OSError:
        nothing = os.open(os.devnull, os.O_RDWR)
        if nothing != number:
            os.dup2(nothing, number, inheritable=False)
            os.close(nothing)


class Gone(Exception):
    """ブラウザが終わった"""


class Browser:
    def __init__(self, url, profile=PROFILE):
        to_child, self.tx = self._pipe()
        self.rx, from_child = self._pipe()

        def connect():
            # Chromium は 3 番から命令を読み、4 番に返事を書く
            os.dup2(to_child, 3)
            os.dup2(from_child, 4)

        self.proc = subprocess.Popen(
            [os.environ.get("KIOSK_CHROMIUM", "/usr/bin/chromium"), *FLAGS]
            + [f"--accept-lang={words.ACCEPT[words.lang()]}", f"--user-data-dir={profile}", "--remote-debugging-pipe", f"--app={url}"],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
            pass_fds=(3, 4),
            preexec_fn=connect,
        )
        os.close(to_child)
        os.close(from_child)
        self.show(url)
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

    @staticmethod
    def show(url):
        global shown
        shown = site_of(url)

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
        elif method == "Page.frameNavigated" and message.get("sessionId") == self.session and "parentId" not in message["params"]["frame"]:
            self.show(message["params"]["frame"]["url"])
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
        address = answer.get("result", {}).get("result", {}).get("value") or ""
        self.show(address)  # つなぐ前に移っていたときのため
        return address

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


class Peek:
    """画面に出ないページ。サイトのデータを調べるのに使う"""

    def __init__(self, browser):
        self.browser = browser
        self.target = browser.call("Target.createTarget", {"url": "about:blank", "hidden": True, "background": True})["result"]["targetId"]
        self.session = browser.call("Target.attachToTarget", {"targetId": self.target, "flatten": True})["result"]["sessionId"]
        self.call("Fetch.enable")
        self.call("Network.enable")
        self.call("Network.setBypassServiceWorker", {"bypass": True})

    def call(self, method, params=None):
        return (self.browser.call(method, params, self.session) or {}).get("result", {})

    def local_storage(self, site):
        """localStorage の大きさ。Chromium の集計に入らないので、そのサイトの空のページを作って数える。サイトにはつながない"""
        self.browser.send("Page.navigate", {"url": site + "/"}, self.session)
        deadline = time.monotonic() + 3
        while (left := deadline - time.monotonic()) > 0:
            message = self.browser.receive(left)
            if message and message.get("method") == "Fetch.requestPaused" and message.get("sessionId") == self.session:
                self.call("Fetch.fulfillRequest", {"requestId": message["params"]["requestId"], "responseCode": 200,
                                                   "responseHeaders": [{"name": "Content-Type", "value": "text/html"}], "body": ""})
                break
        count = "location.origin === %s ? Object.entries(localStorage).reduce((n, [k, v]) => n + k.length + v.length, 0) : 0" % json.dumps(site)
        return self.call("Runtime.evaluate", {"expression": count, "returnByValue": True}).get("result", {}).get("value") or 0

    def close(self):
        self.browser.call("Target.closeTarget", {"targetId": self.target})


def records(name, question):
    """ブラウザの記録 (SQLite) を読む。動いている間は鍵がかかっているので、写しを読む"""
    with tempfile.TemporaryDirectory(prefix="kiosk-", dir=SCREEN.parent) as copy:
        try:
            for end in ("", "-wal"):
                if (path := PROFILE / "Default" / (name + end)).exists():
                    shutil.copyfile(path, Path(copy, "records" + end))
            with contextlib.closing(sqlite3.connect(Path(copy, "records"))) as book:
                return book.execute(question).fetchall()
        except (OSError, sqlite3.Error):
            return []  # まだないか、版が違う


def stored():
    """データを持つサイトを、ブラウザの記録から拾う。[サイト, 大きさ, 埋め込まれて保存したときの鍵か None]
    大きさは、別のサイトに埋め込まれて保存したものだけ。ほかは DevTools で聞ける"""
    found = []
    for number, key in records("WebStorage/QuotaManager", "SELECT id, storage_key FROM buckets"):
        kept = (PROFILE / "Default/WebStorage" / str(number)).rglob("*") if "^" in key else ()
        found.append([key, sum(path.stat().st_size for path in kept if path.is_file())])
    # localStorage は別の記録にある。新しい Chromium は SQLite、前のものは LevelDB
    found += [[key.decode(), size if b"^" in key else 0] for key, size in records("LocalStorage", "SELECT storage_key, total_size FROM maps")]
    for path in PROFILE.glob("Default/Local Storage/leveldb/*.l[do][bg]"):
        found += [[key.decode(), 0] for key in re.findall(rb"META(?:ACCESS)?:(https?://[\w.:\[\]-]+)", path.read_bytes())]
    return [[site_of(key.partition("^")[0]), size, key if "^" in key else None] for key, size in found if site_of(key)]


def indexed_db(site):
    """IndexedDB のファイルの大きさ。フォルダーの名前は https_example.com_0 (0 はいつものポート)。前の Chromium では、後ろに .indexeddb.leveldb などが付く"""
    at = urlsplit(site)
    name = f"{at.scheme}_{at.netloc.removesuffix(f':{at.port}').replace(':', '_')}_{at.port or 0}"
    kept = [path for top in (PROFILE / "Default/IndexedDB").glob("*") if f"{top.name}.".startswith(f"{name}.") for path in (top, *top.rglob("*"))]
    return sum(path.stat().st_size for path in kept if path.is_file())


def site_data(browser, home, asked):
    """サイトごとの、残っているデータの大きさ (大きい順)。asked の clear にサイトがあれば、先に消す"""
    clear = asked.get("clear")
    peek = Peek(browser)
    try:
        if clear:
            # 開いたままだと、消した後に書き戻すことがある。離れてから消し、開き直す
            browser.call("Page.navigate", {"url": "about:blank"}, browser.session)
            if browser.dialog:
                browser.call("Page.handleJavaScriptDialog", {"accept": True}, browser.session)
            peek.call("Storage.clearDataForOrigin", {"origin": clear, "storageTypes": "all"})
            for site, _, key in stored():
                if key and site == clear:
                    peek.call("Storage.clearDataForStorageKey", {"storageKey": key, "storageTypes": "all"})
            # .example.com のように、下のサイトとも共有する Cookie は、上では消えない
            for cookie in peek.call("Storage.getCookies").get("cookies", []):
                if cookie["domain"].lstrip(".") == urlsplit(clear).hostname:
                    peek.call("Network.deleteCookies", {key: cookie[key] for key in ("name", "domain", "path", "partitionKey") if key in cookie})
        cookies = peek.call("Storage.getCookies").get("cookies", [])
        sizes = dict.fromkeys([site_of(LOCAL), site_of(home), shown, *map(site_of, asked.get("urls", []))], 0)
        for site, size, _ in stored():
            sizes[site] = sizes.get(site, 0) + size
        sizes.pop(None, None)
        for site in sizes:
            used = peek.call("Storage.getUsageAndQuota", {"origin": site})
            # 起動してから一度も開いていないサイトの IndexedDB は 0 と返るので、ファイルの大きさと比べ、大きいほうをとる
            listed = sum(one["usage"] for one in used.get("usageBreakdown", []) if one["storageType"] == "indexeddb")
            sizes[site] += int(used.get("usage", 0) - listed + max(listed, indexed_db(site))) + peek.local_storage(site)
        for cookie in cookies:
            # Cookie にはポートの区別がない。同じ名前のサイトがなければ、Cookie だけのサイトとして出す
            host = cookie["domain"].lstrip(".")
            same = [site for site in sizes if urlsplit(site).hostname == host] or [f"https://{host}"]
            for site in same:
                sizes[site] = sizes.get(site, 0) + cookie["size"]
        return sorted(([site, size] for site, size in sizes.items() if size), key=lambda one: -one[1])
    finally:
        peek.close()
        if clear:
            browser.call("Page.navigate", {"url": with_ip(home)}, browser.session)


def attend(browser, home, seconds):
    """見張りの合間に、設定ページからの頼みごとを引き受ける"""
    deadline = time.monotonic() + seconds
    while not browser.crashed and (left := deadline - time.monotonic()) > 0:
        browser.rest(min(left, 0.5))
        if DATA_ASKED.exists() and browser.session and not browser.dialog:
            asked = json.loads(DATA_ASKED.read_text())
            DATA_ASKED.unlink()
            try:
                answer = {"sites": site_data(browser, home, asked)}
            except (KeyError, TypeError, OSError) as e:
                log(m(f"サイトのデータを調べられません ({type(e).__name__})", f"Could not check site data ({type(e).__name__})", f"사이트 데이터를 확인할 수 없습니다 ({type(e).__name__})", f"无法检查网站数据（{type(e).__name__}）", f"無法檢查網站資料（{type(e).__name__}）"))
                answer = {"error": "確かめられません"}
            new = DATA_ANSWER.with_suffix(".new")
            new.write_text(json.dumps({"id": asked["id"], **answer}))
            new.replace(DATA_ANSWER)


def watch(browser, home):
    """開き直す必要が出るまで見張り、その理由を返す"""
    misses = errors = 0
    for _ in range(20):  # ページができたら、すぐにショートカットを止める
        browser.rest(0.5)
        if browser.crashed or browser.look() is not None:
            break
    while True:
        attend(browser, home, CHECK_EVERY)
        if browser.crashed:
            return m("ページが落ちました", "The page crashed", "페이지가 비정상 종료되었습니다", "页面已崩溃", "頁面已當機")
        if browser.dialog:
            continue  # 確認の小窓が出ている間は、返事がなくて当たり前
        address = browser.look()
        if browser.crashed:
            return m("ページが落ちました", "The page crashed", "페이지가 비정상 종료되었습니다", "页面已崩溃", "頁面已當機")
        if address is None and not browser.dialog:
            misses += 1
            if misses >= MAX_MISSES:
                return m("画面が固まりました", "The page stopped responding", "페이지가 응답하지 않습니다", "页面没有响应", "頁面沒有回應")
            continue
        misses = 0
        # つながらないときの画面のままなら、開き直す
        if address and address.startswith("chrome-error:"):
            errors += 1
            if errors >= 2:
                errors = 0
                log(m("ページを開けていないので、読み込み直します", "The page could not be opened. Loading it again", "페이지가 열리지 않아 다시 불러옵니다", "页面未能打开，正在重新加载", "頁面未能開啟，正在重新載入"))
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

    threading.Thread(target=unmute, daemon=True).start()
    wait_for_site()

    pause = 1
    while sway_alive():
        started = time.monotonic()
        home = read_url()  # kiosk url で変わっていれば、新しい方を開く
        api = allowed()
        if home == LOCAL or api:
            serve_pages()
        prepare_profile()
        browser = Browser(with_ip(home))
        try:
            # 外のサイトが localhost を呼ぶと、ブラウザが画面で許可を求める。ここで答えておき、出さないようにする。
            # origin を書かなければ、どのサイトにも効く
            browser.call("Browser.setPermission", {"permission": {"name": "loopback-network"}, "setting": "granted" if api else "denied"})
            reason = watch(browser, home)
        except Gone:
            reason = m("ブラウザが終わりました", "The browser closed", "브라우저가 종료되었습니다", "浏览器已退出", "瀏覽器已結束")
        finally:
            browser.stop()
        # すぐ落ちるのを繰り返すときは、間をあける
        if time.monotonic() - started > 60 or read_url() != home:
            pause = 1
        else:
            pause = min(pause * 2, 30)
        log(m(f"{reason}。{pause} 秒後に開き直します", f"{reason}. Opening it again in {pause} seconds", f"{reason}. {pause}초 후 다시 엽니다", f"{reason}。{pause} 秒后重新打开", f"{reason}。{pause} 秒後重新開啟"))
        time.sleep(pause)


if __name__ == "__main__":
    main()
EOF
}

# テレビ (HDMI CEC): 電源を入れて入力を切り替え、テレビのリモコンを使えるようにする
write_tv() {
  put 755 "$LIB/tv" <<'EOF'
#!/bin/bash
. /usr/local/lib/kiosk/say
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
    "" | f.f.f.f | 0.0.0.0) m "$dev: テレビが見つかりません" "$dev: no TV found" "$dev: TV를 찾을 수 없습니다" "$dev：找不到电视" "$dev：找不到電視"; continue ;;
  esac
  timeout 10 cec-ctl -d "$dev" --to 0 --image-view-on >/dev/null 2>&1
  timeout 10 cec-ctl -d "$dev" --active-source "phys-addr=$addr" >/dev/null 2>&1
  m "$dev: テレビにつながりました ($addr)" "$dev: connected to the TV ($addr)" "$dev: TV에 연결되었습니다 ($addr)" "$dev：已连接电视（$addr）" "$dev：已連線電視（$addr）"
done

# リモコンの「決定」と「戻る」は、そのままではブラウザに届かないので Enter と Esc にする
for rc in /sys/class/rc/rc*; do
  grep -qs '^NAME=rc-cec$' "$rc/uevent" || continue
  ir-keytable -s "${rc##*/}" -k 0x00=KEY_ENTER -k 0x0d=KEY_ESC >/dev/null 2>&1 &&
    m "${rc##*/}: テレビのリモコンを使えるようにしました" "${rc##*/}: the TV remote control is ready" "${rc##*/}: TV 리모컨을 사용할 수 있습니다" "${rc##*/}：已可使用电视遥控器" "${rc##*/}：已可使用電視遙控器"
done
exit 0
EOF

  put 644 /etc/systemd/system/kiosk-tv.service <<'EOF'
[Unit]
Description=Turn on the TV and accept its remote control (HDMI CEC)

[Service]
Type=oneshot
ExecStart=/usr/local/lib/kiosk/tv
SyslogIdentifier=kiosk-tv
TimeoutStartSec=150

[Install]
WantedBy=multi-user.target
EOF
}

# 困ったときに状態を見るコマンド
write_status() {
  put 755 "$LIB/status" <<'EOF'
#!/bin/bash
. /usr/local/lib/kiosk/say
echo "$(m "名前" "Name" "이름" "名称" "名稱"): $(hostname).local"
echo "$(m "機種" "Model" "기종" "机型" "機型"): $(tr -d '\0' 2>/dev/null </proc/device-tree/model)"
echo "$(m "稼働" "Uptime" "가동 시간" "运行时间" "運作時間"): $(uptime -p)"
echo "$(m "メモリ" "Memory" "메모리" "内存" "記憶體"): $(free -h | awk '/^Mem/ {print $3 " / " $2}')"
if command -v vcgencmd >/dev/null; then
  echo "$(m "温度" "Temperature" "온도" "温度" "溫度"): $(vcgencmd measure_temp 2>/dev/null | cut -d= -f2)"
  bits=$(vcgencmd get_throttled 2>/dev/null | cut -d= -f2)
  if [[ $bits =~ ^0x[0-9a-fA-F]+$ ]]; then
    msg=""
    ((bits & 0x1)) && msg+=", $(m "いま電圧不足" "low voltage now" "현재 전압 부족" "当前电压不足" "目前電壓不足")"
    ((bits & 0xe)) && msg+=", $(m "いま速度を制限中" "slowed down now" "현재 속도 제한 중" "当前正在限速" "目前正在限速")"
    ((bits & 0x10000)) && msg+=", $(m "電圧不足があった" "low voltage earlier" "전압 부족이 있었음" "曾经电压不足" "曾經電壓不足")"
    ((bits & 0xe0000)) && msg+=", $(m "速度の制限があった" "slowed down earlier" "속도 제한이 있었음" "曾经限速" "曾經限速")"
    msg=${msg#, }
    echo "$(m "電源と熱" "Power and heat" "전원과 온도" "电源和温度" "電源和溫度"): ${msg:-$(m "問題なし" "OK" "문제없음" "正常" "正常")}"
  fi
fi
# 招待リンクのような秘密を含むことがあるので、サイトの名前だけを出す
if grep -q '[^[:space:]]' /boot/firmware/kiosk_url.txt 2>/dev/null; then
  echo "$(m "サイト" "Site" "사이트" "网站" "網站"): $(sed -E 's#^([a-z]+://)([^/?\#]*@)?([^/?\#]+).*#\1\3#' /boot/firmware/kiosk_url.txt 2>/dev/null | head -n1)"
else
  echo "$(m "サイト" "Site" "사이트" "网站" "網站"): $(m "microSD の public_html" "public_html on the microSD" "microSD의 public_html" "microSD 中的 public_html" "microSD 中的 public_html") (http://localhost:8080/)"
fi
echo "$(m "ブラウザ" "Browser" "브라우저" "浏览器" "瀏覽器"): $(pgrep -f -- '--remote-debugging-pipe' >/dev/null && m "動いています" "running" "실행 중" "正在运行" "正在執行" || m "動いていません" "not running" "실행 중이 아님" "未运行" "未執行")"
# 起動してから、読み取りが間に合わずに捨てた UDP の数。通話の後に増えていたら、受け皿が足りていない
dropped=$(cat /proc/net/snmp /proc/net/snmp6 2>/dev/null | awk '
  $1 == "Udp:" && !n { for (i = 2; i <= NF; i++) if ($i == "RcvbufErrors") n = i; next }
  $1 == "Udp:" { sum += $n }
  $1 == "Udp6RcvbufErrors" { sum += $2 }
  END { print sum + 0 }')
m "取りこぼした UDP: $dropped 個 (起動してから)" "Dropped UDP packets: $dropped (since start)" "놓친 UDP 패킷: $dropped개 (시작한 후)" "丢失的 UDP 数据包：$dropped 个（启动后）" "遺失的 UDP 封包：$dropped 個（啟動後）"
m "映像出力:" "Video outputs:" "영상 출력:" "视频输出：" "視訊輸出："
for c in /sys/class/drm/card*-HDMI-A-*; do
  [ -e "$c/status" ] && echo "  ${c##*card?-}: $(cat "$c/status")"
done
/usr/local/lib/kiosk/screen | sed 's/^/  /'
m "カメラ:" "Cameras:" "카메라:" "摄像头：" "攝影機："
for c in /sys/class/video4linux/video*; do
  [[ $(readlink -f "$c/device" 2>/dev/null) == */usb* ]] && cat "$c/name"
done | sort -u | sed 's/^/  /' | grep . || m "  USB カメラが見つかりません。ケーブルと差し込み口を確かめてください" "  No USB camera found. Check the cable and the port" "  USB 카메라를 찾을 수 없습니다. 케이블과 단자를 확인하세요" "  找不到 USB 摄像头。请检查线缆和接口" "  找不到 USB 攝影機。請檢查線材和連接埠"
m "最近の記録:" "Recent log:" "최근 기록:" "最近的记录：" "最近的記錄："
journalctl -b -t kiosk -t kiosk-tv -n 15 --no-pager -o short 2>/dev/null | sed 's/^/  /'
EOF
}

# 電源ボタンを押したときの動き。ページが固まっていても使えるよう、確認はブラウザとは別に出す
write_power() {
  put 755 "$LIB/power" <<'EOF'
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
from importlib.machinery import SourceFileLoader

sys.dont_write_bytecode = True
words = SourceFileLoader("words", "/usr/local/lib/kiosk/words").load_module()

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
LOOK = """--width=22 --layer=overlay --line-height=80
--horizontal-pad=60 --vertical-pad=40 --inner-pad=24
--background-color=1c1c1eff --text-color=d0d0d0ff --prompt-color=ffffffff --input-color=ffffffff
--selection-color=ffffffff --selection-text-color=000000ff
--border-color=ffffffff --border-width=3 --border-radius=24""".split()
# 幅はどの言語でも同じにする。漢字の形は言語に合わせる
LOOK += [f"--font=DejaVu Sans:size=32,sans-serif:lang={words.FONT[words.lang()]}:size=32"]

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
        ["fuzzel", "--dmenu", "--index", f"--config=/proc/self/fd/{config}", f"--prompt={words.t(prompt)}", f"--lines={len(choices)}", *LOOK],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, pass_fds=[config],
        env={**os.environ, "LC_ALL": "C.UTF-8"},  # 日本語の設定がない端末でも、文字を出せるように
    )
    menu.stdin.write("\n".join(map(words.t, choices)))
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

menu = show("電源を切りますか？", "やめる（10 秒で閉じます）", "電源を切る（ボタン長押しでも切れます）")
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
  put 755 "$LIB/maintenance" <<'EOF'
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
  put 755 "$LIB/url" <<'EOF'
#!/bin/bash
# kiosk url              今の URL を見て、新しい URL を入れる
# kiosk url "https://…"  すぐに変える
# kiosk url -            空にして、microSD の public_html の中のページを開く
# kiosk url back         1 つ前の URL に戻す。kiosk url back 2 なら 2 つ前

. /usr/local/lib/kiosk/say
FILE=/boot/firmware/kiosk_url.txt
HISTORY=/var/lib/kiosk/urls # 前に開いていた URL。新しい順に 5 件
BROWSER='^/usr/lib/chromium/chromium .*--user-data-dir=[^ ]*/kiosk-chromium ' # 設定ページのものは閉じない

die() { echo "$(m "変えませんでした: " "Not changed: " "변경하지 않았습니다: " "未更改：" "未變更：")$*" >&2; exit 1; }

now=$(head -n 1 "$FILE" 2>/dev/null)
if [[ $* =~ ^back( [1-5])?$ ]]; then
  url=$*
elif [ $# -gt 1 ]; then
  die "$(m "URL に空白が入っています。kiosk url だけを実行して、後から貼り付けてください" "the URL contains a space. Run kiosk url alone, then paste the URL" "URL에 공백이 있습니다. kiosk url만 실행한 다음 붙여 넣으세요" "URL 中有空格。请只运行 kiosk url，然后再粘贴" "URL 中有空格。請只執行 kiosk url，然後再貼上")"
elif [ $# -eq 1 ]; then
  url=$1
else
  read -r -p "$(m "表示する URL (- = microSD の public_html に置いたページ / back = 前の URL)" "URL to show (- = pages in public_html on the microSD / back = the URL before this one)" "표시할 URL (- = microSD의 public_html 페이지 / back = 이전 URL)" "要显示的 URL（- = microSD 中 public_html 的页面 / back = 以前的 URL）" "要顯示的 URL（- = microSD 中 public_html 的頁面 / back = 以前的 URL）") [${now:--}]: " url
fi
[ $# -eq 0 ] || [ -n "$url" ] || url=-

# 前後の空白と、一緒に貼り付けた引用符を取る
url=$(printf '%s' "$url" | sed -E "s/^[[:space:]\"']+//; s/[[:space:]\"']+\$//")
if [ -z "$url" ]; then
  m "変えていません。" "Nothing was changed." "바꾸지 않았습니다." "没有更改。" "沒有變更。"
  exit 0
fi
if [ "$url" = - ]; then
  url=""
elif [[ $url =~ ^back( ([1-5]))?$ ]]; then
  url=$(sudo sed -n "${BASH_REMATCH[2]:-1}p" "$HISTORY" 2>/dev/null)
  [ -n "$url" ] || die "$(m "前の URL を覚えていません" "there is no earlier URL" "이전 URL이 없습니다" "没有以前的 URL" "沒有以前的 URL")"
else
  [[ $url != *[[:space:]]* ]] || die "$(m "URL に空白が入っています" "the URL contains a space" "URL에 공백이 있습니다" "URL 中有空格" "URL 中有空格")"
  if [[ $url =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}(:[0-9]+)?([/?#].*)?$ ]]; then
    url="https://$url"
  fi
  [[ $url =~ ^(https?://[^/?#]+|file:///.) ]] || die "$(m "https:// か http:// で始まる URL を入れてください" "enter a URL that starts with https:// or http://" "https:// 또는 http://로 시작하는 URL을 입력하세요" "请输入以 https:// 或 http:// 开头的 URL" "請輸入以 https:// 或 http:// 開頭的 URL")"
fi

if [ -n "$now" ] && [ "$now" != "$url" ]; then
  sudo mkdir -p -m 700 "${HISTORY%/*}"
  { echo "$now"; sudo cat "$HISTORY" 2>/dev/null; } | awk -v url="$url" 'BEGIN { seen[url] = 1 } !seen[$0]++ && n++ < 5' |
    sudo install -m 600 /dev/stdin "$HISTORY.new" && sudo mv "$HISTORY.new" "$HISTORY" || die "$(m "前の URL を覚えられませんでした" "could not save the earlier URL" "이전 URL을 저장하지 못했습니다" "无法保存以前的 URL" "無法儲存以前的 URL")"
fi
# 途中で電源が切れても空にならないよう、書き終えてから入れ替える
echo "$url" | sudo tee "$FILE.new" >/dev/null || die "$(m "保存できませんでした" "could not save" "저장하지 못했습니다" "无法保存" "無法儲存")"
sudo mv "$FILE.new" "$FILE" || die "$(m "保存できませんでした" "could not save" "저장하지 못했습니다" "无法保存" "無法儲存")"
sync
echo "$(m "変えました: " "Changed: " "변경했습니다: " "已更改：" "已變更：")${url:-$(m "microSD の public_html の中のページ" "pages in public_html on the microSD" "microSD의 public_html 페이지" "microSD 中 public_html 的页面" "microSD 中 public_html 的頁面")}"

# ブラウザを閉じると、見張りが新しい URL で開き直す
if sudo pkill -TERM -f -- "$BROWSER"; then
  m "画面は数秒で切り替わります。" "The screen changes in a few seconds." "몇 초 후 화면이 바뀝니다." "屏幕将在几秒后切换。" "螢幕將在幾秒後切換。"
elif pgrep -x sway >/dev/null; then
  m "まもなく画面に出ます。" "It will be on the screen shortly." "곧 화면에 나옵니다." "即将显示在屏幕上。" "即將顯示在螢幕上。"
else
  m "次の起動から表示します。今すぐ表示するには sudo reboot を実行してください。" "It is shown from the next start. To show it now, run sudo reboot." "다음 시작부터 표시됩니다. 지금 표시하려면 sudo reboot을 실행하세요." "将从下次启动开始显示。要立即显示，请运行 sudo reboot。" "將從下次啟動開始顯示。要立即顯示，請執行 sudo reboot。"
fi
EOF
}

# 画面の大きさに合わせて、表示の倍率を決めるコマンド
write_screen() {
  # 見えない 1 点。使い方は screen の keep_composing
  put 644 "$LIB/dot.ini" <<'EOF'
timeout = 10000
width = 1
height = 1
border_offset = 0
border_size = 0
bar_padding = 0
background_color = 00000000
border_color = 00000000
bar_color = 00000000
EOF
  put 755 "$LIB/screen" <<'EOF'
#!/usr/bin/python3 -I
"""画面の大きさに関わらず、ページからはいつも 1920x1080 (縦なら 1080x1920) に見えるようにする

kiosk screen        いまの画面の大きさと倍率を見る
kiosk screen fhd    フル HD で出す (標準)。出せない画面には、その画面の大きさに縮めて出す
kiosk screen 4k     4K の画面には 4K の細かさで出す。4K でない画面では fhd と同じ
"""

import ctypes
import fcntl
import glob
import json
import math
import os
import re
import struct
import subprocess
import sys
import threading
import time
from importlib.machinery import SourceFileLoader
from pathlib import Path

sys.dont_write_bytecode = True
m = SourceFileLoader("words", "/usr/local/lib/kiosk/words").load_module().m

CHOICE = Path.home() / ".config/kiosk-screen"
OUTPUTS = Path.home() / ".config/sway/outputs"  # Sway が起動するときに読む、画面ごとの大きさ
CMDLINE = Path("/boot/firmware/cmdline.txt")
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


def read_choice():
    """選んである細かさ。以前の版が後ろに書いた文字の大きさは、読み飛ばす"""
    try:
        return CHOICE.read_text().split()[0]
    except (OSError, IndexError):
        return "fhd"


def sway(*args):
    return subprocess.run(["swaymsg", *args], capture_output=True, text=True)


def outputs():
    try:
        return [o for o in json.loads(sway("-t", "get_outputs").stdout) if o.get("active") and o.get("current_mode")]
    except ValueError:
        return []


def remember(name, mode, scale, real):
    """次に起動するときは、初めからこの大きさで出す。起動中の文字の画面は、出せる画面ならフル HD のまま"""
    if not any(mode[:2] == r[:2] for r in real):
        return  # 画面の情報を読めなかった
    width, height, refresh = mode
    line = f"output {name} mode {width}x{height}@{refresh / 1000:.3f}Hz scale {scale:.7f}"
    old = OUTPUTS.read_text().splitlines() if OUTPUTS.exists() else []
    if line not in old:
        new = OUTPUTS.with_name("outputs.new")
        new.write_text("\n".join([o for o in old if not o.startswith(f"output {name} ")] + [line]) + "\n")
        new.replace(OUTPUTS)
    full = any(r[:2] == (WIDTH, HEIGHT) for r in real)
    boot = f"{WIDTH}x{HEIGHT}@60" if full else f"{width}x{height}@{round(refresh / 1000)}"
    found = re.search(rf"video={name}:(\d+x\d+@\d+)", CMDLINE.read_text())
    if found and found[1] != boot:
        subprocess.run(["sudo", "-n", "/usr/local/lib/kiosk/system", "size", name, boot], capture_output=True)


scaled = threading.Event()  # 倍率が 1 でない画面があるか


def keep_composing():
    """倍率が 1 でない間、見えない 1 点を重ねておく

    Sway は、画面が全画面の窓だけなら、合成せずにそのままテレビへ出す。このとき Raspberry Pi 版 wlroots 0.18.2 は
    置く大きさに倍率を掛け忘れ、4K では左上 4 分の 1 に縮む (0.19.1 で直っている)。何か重なっていれば合成する。
    Sway の設定で止めると、不具合のないフル HD まで重くなる
    """
    while True:
        scaled.wait()
        try:
            with subprocess.Popen(["wob", "--config", "/usr/local/lib/kiosk/dot.ini"], stdin=subprocess.PIPE, text=True) as wob:
                while scaled.is_set() and wob.poll() is None:
                    print(0, file=wob.stdin, flush=True)
                    time.sleep(5)  # wob は 10 秒で消すので、その前に出し直す
        except BrokenPipeError:
            pass
        time.sleep(1)


tried = {}


def adjust(keep=False):
    choice = read_choice()
    for output in outputs():
        name, now = output["name"], output["current_mode"]
        modes = [(m["width"], m["height"], m["refresh"]) for m in output["modes"]]
        real = real_modes(name)
        mode = pick(modes, real, choice)
        if mode is None:
            continue
        scale = scale_for(*mode[:2])
        if keep:
            remember(name, mode, scale, real)
        if (now["width"], now["height"], now["refresh"]) == mode and abs(output["scale"] - scale) < 0.001:
            tried.pop(name, None)
            continue
        want = (mode, tuple(modes))
        if tried.get(name) == want:
            continue  # 一度頼んでもだめだった。繰り返さない
        tried[name] = want
        width, height, refresh = mode
        print(m(f"{name}: {width}x{height} 倍率 {scale:.3g} にします", f"{name}: changing to {width}x{height}, scale {scale:.3g}", f"{name}: {width}x{height}, 배율 {scale:.3g}(으)로 바꿉니다", f"{name}：更改为 {width}x{height}，缩放 {scale:.3g}", f"{name}：變更為 {width}x{height}，縮放 {scale:.3g}"), flush=True)
        sway(f"output {name} mode {width}x{height}@{refresh / 1000:.3f}Hz scale {scale:.7f}")
    (scaled.set if any(abs(o["scale"] - 1) > 0.001 for o in outputs()) else scaled.clear)()


def show():
    found = outputs()
    for o in found:
        mode, page = o["current_mode"], o["rect"]
        print(f"{o['name']}: {mode['width']}x{mode['height']} {mode['refresh'] / 1000:.0f}Hz,",
              m("倍率", "scale", "배율", "缩放", "縮放"), f"{o['scale']:.3g},",
              m("ページの大きさ", "page size", "페이지 크기", "页面大小", "頁面大小"), f"{page['width']}x{page['height']}")
    if not found:
        print(m("画面が見つかりません", "No screen found", "화면을 찾을 수 없습니다", "找不到屏幕", "找不到螢幕"))


if "SWAYSOCK" not in os.environ:  # SSH から使うとき
    socks = sorted(glob.glob(f"/run/user/{os.getuid()}/sway-ipc.*.sock"), key=os.path.getmtime)
    if socks:
        os.environ["SWAYSOCK"] = socks[-1]

match sys.argv[1:]:
    case []:
        show()
    case ["4k" | "fhd" as choice]:
        CHOICE.write_text(f"{choice}\n")
        adjust()
        show()
    case ["watch"]:  # Sway から動かす。画面をつなぎ替えたら合わせ直す
        with subprocess.Popen(["swaymsg", "-t", "subscribe", "-m", '["output"]'], stdout=subprocess.PIPE, text=True) as events:
            threading.Thread(target=keep_composing, daemon=True).start()
            adjust(keep=True)
            for _ in events.stdout:
                adjust(keep=True)
    case _:
        sys.exit("\n".join(f"kiosk screen {command:10}{text}" for command, text in {
            "": m("いまの画面の大きさと倍率を見る", "Show the current resolution and scale", "현재 화면 크기와 배율 보기", "查看当前的分辨率和缩放", "查看目前的解析度和縮放"),
            "fhd": m("フル HD で出す (標準)", "Full HD (default)", "풀 HD로 출력 (기본)", "以全高清输出（默认）", "以 Full HD 輸出（預設）"),
            "4k": m("4K の画面には 4K で出す", "4K, if the screen supports it", "4K 화면이면 4K로 출력", "屏幕支持时以 4K 输出", "螢幕支援時以 4K 輸出"),
        }.items()))
EOF
}

# 音量キー
write_volume() {
  put 755 "$LIB/volume" <<'EOF'
#!/bin/bash
# volume up / down / mute    音量を変えて、いまの大きさを画面に出す
# volume show                画面に出す係。Sway から動かし続ける

. /usr/local/lib/kiosk/say
SINK=@DEFAULT_AUDIO_SINK@
PIPE=$XDG_RUNTIME_DIR/kiosk-volume

if [ "$1" = show ]; then
  rm -f "$PIPE"
  mkfifo -m 600 "$PIPE"
  exec wob --config <(
    echo "timeout = 1500"
    echo "anchor = bottom center"
    echo "margin = 80"
    echo "width = 640"
    echo "height = 56"
    echo "background_color = 000000CC"
    echo "border_color = FFFFFFFF"
    echo "bar_color = FFFFFFFF"
  ) 0<>"$PIPE"
fi

# 押し続けたときに、処理がたまらないようにする
exec 9>"$PIPE.lock"
flock -n 9 || exit 0

case "$1" in
  up) wpctl set-mute $SINK 0 && wpctl set-volume -l 1.0 $SINK 5%+ ;;
  down) wpctl set-mute $SINK 0 && wpctl set-volume $SINK 5%- ;;
  mute) wpctl set-mute $SINK toggle ;;
esac || { m "音の出力先が見つかりません" "No audio output found" "소리 출력 장치를 찾을 수 없습니다" "找不到音频输出" "找不到音訊輸出"; exit 1; }

# 例: Volume: 0.45 [MUTED]。消音中は灰色で出す
read -r _ level muted < <(wpctl get-volume $SINK)
[ -p "$PIPE" ] || exit 0
# 読む相手がいなくても止まらないように、読み書き両方で開く
LC_ALL=C awk -v level="$level" -v muted="$muted" 'BEGIN { printf "%d%s\n", level * 100 + 0.5, muted ? " 000000CC 777777FF 777777FF" : "" }' 1<>"$PIPE"
EOF
}

# URL も public_html の中も空のときに出る、使い方のページ。受け取った人がテレビで読むので、大きな字で 1 画面に収める
write_words() {
  put 644 "$LIB/words" <<'EOF'
"""画面に出す言葉。日本語で書いた元の文から、選んだ言語の文を引く"""

import os
import pwd
import sys
from pathlib import Path


def home():
    """kiosk を使っているユーザーのホーム。sudo で動いていても、元のユーザーのもの"""
    return Path(pwd.getpwuid(int(os.environ.get("SUDO_UID") or os.getuid())).pw_dir)


FILE = home() / ".config/kiosk-lang"  # ja / en / ko / zh-Hans / zh-Hant。なければ en
LANGS = ["en", "ko", "zh-Hans", "zh-Hant"]
# ページに伝える言語と、フォントを選ぶときの言語
ACCEPT = {"ja": "ja,en", "en": "en-US,en", "ko": "ko-KR,ko,en", "zh-Hans": "zh-CN,zh,en", "zh-Hant": "zh-TW,zh,en"}
FONT = {"ja": "ja", "en": "en", "ko": "ko", "zh-Hans": "zh-cn", "zh-Hant": "zh-tw"}


def lang():
    try:
        found = FILE.read_text().strip()
    except OSError:
        found = "en"
    return found if found in ACCEPT else "en"


def table(words):
    """いまの言語の対訳。日本語なら空"""
    now = lang()
    return {} if now == "ja" else {ja: others[LANGS.index(now)] for ja, others in words.items()}


def m(*texts):
    """端末や記録に出す文を、日本語、英語、韓国語、簡体字、繁体字から選ぶ"""
    # 本体の文字だけの画面は、日本語などの字を出せない
    plain = os.environ.get("TERM") == "linux" and sys.stderr.isatty()
    return texts[1 if plain else ["ja", *LANGS].index(lang())]


def t(text):
    return table(WORDS).get(text, text)


WORDS = {
    # 電源ボタン
    "電源を切ります。指を離してください": ["Turning off. Release the button", "전원을 끕니다. 손을 떼세요", "正在关机，请松开按钮", "正在關機，請放開按鈕"],
    "やめる（10 秒で閉じます）": ["Cancel (closes in 10 s)", "취소 (10초 후 닫힘)", "取消（10 秒后关闭）", "取消（10 秒後關閉）"],
    "電源を切る（ボタン長押しでも切れます）": ["Turn off (or hold button)", "전원 끄기 (길게 눌러도 꺼짐)", "关机（长按按钮也可关机）", "關機（長按按鈕也可關機）"],
    "電源を切りますか？": ["Turn off?", "전원을 끌까요?", "要关机吗？", "要關機嗎？"],
    # 設定ページの最初
    "設定": ["Settings", "설정", "设置", "設定"],
    "調べています…": ["Checking…", "확인 중…", "正在检查…", "正在檢查…"],
    "確かめています…": ["Checking…", "확인 중…", "正在确认…", "正在確認…"],
    "確かめられません": ["Could not check", "확인할 수 없음", "无法确认", "無法確認"],
    "← 閉じて元の画面に戻る": ["← Close", "← 닫고 돌아가기", "← 关闭并返回", "← 關閉並返回"],
    "← 戻る": ["← Back", "← 뒤로", "← 返回", "← 返回"],
    "選ぶ": ["Choose", "선택", "选择", "選擇"],
    "開くページ": ["Page to show", "표시할 페이지", "显示的页面", "顯示的頁面"],
    "音量": ["Volume", "음량", "音量", "音量"],
    "音の出力先": ["Sound output", "소리 출력", "声音输出", "聲音輸出"],
    "自動": ["Automatic", "자동", "自动", "自動"],
    "テレビ（HDMI）": ["TV (HDMI)", "TV (HDMI)", "电视（HDMI）", "電視（HDMI）"],
    "イヤホン端子": ["Headphone jack", "이어폰 단자", "耳机接口", "耳機插孔"],
    "いまは「{0}」から出ます。": ["Sound is coming from {0}.", "지금은 '{0}'에서 소리가 납니다.", "现在从“{0}”输出声音。", "現在從「{0}」輸出聲音。"],
    "選んだ機器がつながっていないので、いまは「{0}」から出ます。\nつなぐと、選んだ機器に戻ります。": [
        "The device you chose is not connected, so sound is coming from {0}.\nIt switches back when you connect the device.",
        "선택한 기기가 연결되어 있지 않아 지금은 '{0}'에서 소리가 납니다.\n기기를 연결하면 다시 그 기기로 바뀝니다.",
        "所选设备未连接，现在从“{0}”输出声音。\n连接后会切换回所选设备。", "所選裝置未連線，現在從「{0}」輸出聲音。\n連線後會切換回所選裝置。"],
    "音の出力先がありません": ["There is no audio output", "소리 출력 장치가 없습니다", "没有音频输出", "沒有音訊輸出"],
    "使えません": ["Not available", "사용할 수 없음", "不可用", "無法使用"],
    "◀ 消音中 {0}% ▶": ["◀ Muted {0}% ▶", "◀ 음소거 {0}% ▶", "◀ 静音 {0}% ▶", "◀ 靜音 {0}% ▶"],
    "画面": ["Display", "화면", "屏幕", "螢幕"],
    "{0}・{1}": ["{0}, {1}", "{0} · {1}", "{0}・{1}", "{0}・{1}"],
    "本体": ["System", "기기", "本机", "本機"],
    "更新・再起動・電源・データ": ["Update, power, data", "업데이트 · 전원 · 데이터", "更新・重启・电源・数据", "更新・重新啟動・電源・資料"],
    "言語 / Language": ["Language", "언어 / Language", "语言 / Language", "語言 / Language"],
    "矢印で選び、決定で開きます。「戻る」で 1 つ前に戻ります。": [
        "Use the arrows to move and OK to open. Back returns to the previous screen.", "화살표로 고르고 확인으로 엽니다. '뒤로'를 누르면 이전 화면으로 돌아갑니다.",
        "用方向键选择，按确定键打开。按返回键回到上一级。", "用方向鍵選擇，按確定鍵開啟。按返回鍵回到上一層。"],
    "言語を変えました。": ["Language changed.", "언어를 변경했습니다.", "已更改语言。", "已變更語言。"],
    "言語を変えました。表示しているサイトには、次に開いたときから伝わります。": [
        "Language changed. The website will be told the next time it is opened.", "언어를 변경했습니다. 표시 중인 사이트에는 다음에 열 때부터 적용됩니다.",
        "已更改语言。正在显示的网站将在下次打开时生效。", "已變更語言。正在顯示的網站將在下次開啟時生效。"],
    "名前": ["Name", "이름", "名称", "名稱"],
    "ネットワーク": ["Network", "네트워크", "网络", "網路"],
    "つながりの調子": ["Connection", "연결 상태", "连接状况", "連線狀況"],
    "測っています…": ["Measuring…", "측정 중…", "正在测量…", "正在測量…"],
    "良好": ["Good", "양호", "良好", "良好"],
    "Wi-Fi の電波が弱い": ["Weak Wi-Fi signal", "Wi-Fi 신호가 약함", "Wi-Fi 信号弱", "Wi-Fi 訊號弱"],
    "ルーターとの間が不安定": ["Unstable link to the router", "공유기와의 연결이 불안정함", "与路由器的连接不稳定", "與路由器的連線不穩定"],
    "この端末の通信で混んでいる": ["Busy with this device's own traffic", "이 기기의 통신으로 혼잡함", "本设备的通信量过大", "本裝置的通訊量過大"],
    "ルーターより先が不安定": ["Unstable beyond the router", "공유기 너머의 연결이 불안정함", "路由器以外的网络不稳定", "路由器以外的網路不穩定"],
    "{0}（電波 {1} dBm）": ["{0} (signal {1} dBm)", "{0} (신호 {1} dBm)", "{0}（信号 {1} dBm）", "{0}（訊號 {1} dBm）"],
    "ルーター {0} / 外 {1}": ["Router {0} / Internet {1}", "공유기 {0} / 인터넷 {1}", "路由器 {0} / 互联网 {1}", "路由器 {0} / 網際網路 {1}"],
    "{0} ms（最大 {1}）": ["{0} ms (max {1})", "{0} ms (최대 {1})", "{0} ms（最大 {1}）", "{0} ms（最大 {1}）"],
    "返事なし": ["no answer", "응답 없음", "无响应", "無回應"],
    "{0}（電波 {1}%）": ["{0} (signal {1}%)", "{0} (신호 {1}%)", "{0}（信号 {1}%）", "{0}（訊號 {1}%）"],
    "有線 LAN": ["Wired LAN", "유선 LAN", "有线网络", "有線網路"],
    "つながっていません": ["Not connected", "연결되지 않음", "未连接", "未連線"],
    "IP アドレス": ["IP address", "IP 주소", "IP 地址", "IP 位址"],
    "なし": ["None", "없음", "无", "無"],
    "microSD の空き": ["Free space on microSD", "microSD 여유 공간", "microSD 可用空间", "microSD 可用空間"],
    "PUBLIC_HTML の空き": ["Free space on PUBLIC_HTML", "PUBLIC_HTML 여유 공간", "PUBLIC_HTML 可用空间", "PUBLIC_HTML 可用空間"],
    "バージョン": ["Version", "버전", "版本", "版本"],
    "{0} に導入 / Chromium {1}": ["Installed {0} / Chromium {1}", "{0} 설치 / Chromium {1}", "{0} 安装 / Chromium {1}", "{0} 安裝 / Chromium {1}"],
    "更新": ["Update", "업데이트", "更新", "更新"],
    # 画面
    "横": ["Landscape", "가로", "横向", "橫向"],
    "縦": ["Portrait", "세로", "竖向", "直向"],
    "横（上下が逆）": ["Landscape (flipped)", "가로 (상하 반전)", "横向（倒置）", "橫向（倒置）"],
    "縦（上下が逆）": ["Portrait (flipped)", "세로 (상하 반전)", "竖向（倒置）", "直向（倒置）"],
    "フル HD": ["Full HD", "풀 HD", "全高清", "Full HD"],
    "フル HD（標準）": ["Full HD (default)", "풀 HD (기본)", "全高清（默认）", "Full HD（預設）"],
    "4K（対応する画面だけ）": ["4K (if the screen supports it)", "4K (지원하는 화면만)", "4K（仅限支持的屏幕）", "4K（僅限支援的螢幕）"],
    "いまここ": ["Current", "현재", "当前", "目前"],
    "向き": ["Orientation", "방향", "方向", "方向"],
    "画面の向き": ["Orientation", "화면 방향", "屏幕方向", "螢幕方向"],
    "解像度": ["Resolution", "해상도", "分辨率", "解析度"],
    "夜に画面を消す": ["Turn screen off at night", "밤에 화면 끄기", "夜间关闭屏幕", "夜間關閉螢幕"],
    "しない": ["Off", "안 함", "关闭", "關閉"],
    "{0} から {1} まで": ["{0} to {1}", "{0}부터 {1}까지", "{0} 至 {1}", "{0} 至 {1}"],
    "変えた後に映らなくなっても、15 秒で元に戻ります。": [
        "If the picture disappears after a change, it goes back in 15 seconds.", "변경 후 화면이 나오지 않아도 15초 후 원래대로 돌아갑니다.",
        "更改后即使没有画面，15 秒后也会恢复。", "變更後即使沒有畫面，15 秒後也會恢復。"],
    "見えていますか？": ["Can you see this?", "화면이 보이나요?", "能看到画面吗？", "看得到畫面嗎？"],
    "このままにする": ["Keep this", "이대로 유지", "保持现状", "維持現狀"],
    "元に戻す": ["Go back", "되돌리기", "恢复原状", "恢復原狀"],
    "{0} 秒で元に戻ります。": ["Going back in {0} seconds.", "{0}초 후 원래대로 돌아갑니다.", "{0} 秒后恢复原状。", "{0} 秒後恢復原狀。"],
    "時間が過ぎたので、元に戻しました": ["Time ran out, so it was changed back", "시간이 지나 원래대로 되돌렸습니다", "已超时，已恢复原状", "已逾時，已恢復原狀"],
    "消す時刻": ["Turn off at", "끄는 시각", "关闭时间", "關閉時間"],
    "つける時刻": ["Turn on at", "켜는 시각", "开启时间", "開啟時間"],
    "◀ する ▶": ["◀ On ▶", "◀ 사용 ▶", "◀ 开启 ▶", "◀ 開啟 ▶"],
    "◀ しない ▶": ["◀ Off ▶", "◀ 안 함 ▶", "◀ 关闭 ▶", "◀ 關閉 ▶"],
    "左右で変えます。いまの時刻は {0} です。\n消えている間も、キーを押すと 10 分つきます。": [
        "Change with left and right. It is now {0}.\nWhile the screen is off, any key turns it on for 10 minutes.", "좌우로 변경합니다. 현재 시각은 {0}입니다.\n꺼져 있을 때 키를 누르면 10분간 켜집니다.",
        "用左右键更改。当前时间是 {0}。\n屏幕关闭时，按任意键可开启 10 分钟。", "用左右鍵變更。目前時間是 {0}。\n螢幕關閉時，按任意鍵可開啟 10 分鐘。"],
    # 本体
    "最新版に更新する": ["Update to the latest version", "최신 버전으로 업데이트", "更新到最新版本", "更新到最新版本"],
    "最新版に更新しますか？": ["Update to the latest version?", "최신 버전으로 업데이트할까요?", "要更新到最新版本吗？", "要更新到最新版本嗎？"],
    "更新する": ["Update", "업데이트", "更新", "更新"],
    "キオスクと Chromium を新しくします。数分かかり、終わると自動で再起動します。URL や Wi-Fi はそのままです。": [
        "Updates the kiosk and Chromium. This takes a few minutes and restarts at the end. The URL and Wi-Fi are kept.", "키오스크와 Chromium을 업데이트합니다. 몇 분 걸리며, 끝나면 자동으로 다시 시작합니다. URL과 Wi-Fi는 그대로입니다.",
        "更新信息亭和 Chromium。需要几分钟，完成后自动重启。URL 和 Wi-Fi 保持不变。", "更新資訊站和 Chromium。需要幾分鐘，完成後自動重新啟動。URL 和 Wi-Fi 維持不變。"],
    "再起動する": ["Restart", "다시 시작", "重启", "重新啟動"],
    "再起動しますか？": ["Restart?", "다시 시작할까요?", "要重启吗？", "要重新啟動嗎？"],
    "再起動しています…": ["Restarting…", "다시 시작하는 중…", "正在重启…", "正在重新啟動…"],
    "電源を切る": ["Turn off", "전원 끄기", "关机", "關機"],
    "電源を切っています…": ["Turning off…", "전원을 끄는 중…", "正在关机…", "正在關機…"],
    "やめる": ["Cancel", "취소", "取消", "取消"],
    "ブラウザのデータを消す": ["Clear browser data", "브라우저 데이터 삭제", "清除浏览器数据", "清除瀏覽器資料"],
    "キャッシュだけ消す": ["Clear cache only", "캐시만 삭제", "仅清除缓存", "僅清除快取"],
    "サイトを選んで消す": ["Clear one site", "사이트를 골라 삭제", "选择网站清除", "選擇網站清除"],
    "大きさも見る": ["Shows sizes", "크기 표시", "显示大小", "顯示大小"],
    "データが残っているサイトはありません。": ["No site has any data.", "데이터가 남은 사이트가 없습니다.", "没有网站留有数据。", "沒有網站留有資料。"],
    "大きい順です。選ぶと、そのサイトのデータだけを消せます。\n画像などのキャッシュは、サイトごとに分けられないので入っていません。": [
        "Largest first. Choose a site to clear only its data.\nCached images and files are not included, because they cannot be split by site.",
        "큰 순서입니다. 고르면 그 사이트의 데이터만 삭제할 수 있습니다.\n이미지 등의 캐시는 사이트별로 나눌 수 없어 포함되지 않습니다.",
        "按大小排列。选择后可只清除该网站的数据。\n图片等缓存无法按网站区分，因此未计入。",
        "依大小排列。選擇後可只清除該網站的資料。\n圖片等快取無法依網站區分，因此未計入。"],
    "このサイトのデータを消しますか？": ["Clear this site's data?", "이 사이트의 데이터를 삭제할까요?", "要清除此网站的数据吗？", "要清除此網站的資料嗎？"],
    "このサイトのデータを消す": ["Clear this site's data", "이 사이트의 데이터 삭제", "清除此网站的数据", "清除此網站的資料"],
    "{0}（{1}）\n消えるもの: ログイン状態、Cookie、ページが端末に保存したデータ\n残るもの: ほかのサイトのデータ、microSD の public_html に入れたファイル\n消したものは、元に戻せません。いつものページを開き直します。": [
        "{0} ({1})\nRemoved: logins, cookies, data the site saved on this device\nKept: data of other sites, files in public_html on the microSD\nThis cannot be undone. The page is reopened.",
        "{0} ({1})\n삭제: 로그인 상태, 쿠키, 페이지가 기기에 저장한 데이터\n유지: 다른 사이트의 데이터, microSD의 public_html에 넣은 파일\n삭제한 내용은 되돌릴 수 없습니다. 페이지를 다시 엽니다.",
        "{0}（{1}）\n清除：登录状态、Cookie、网页保存在设备上的数据\n保留：其他网站的数据、microSD 中 public_html 的文件\n清除后无法恢复。会重新打开页面。",
        "{0}（{1}）\n清除：登入狀態、Cookie、網頁儲存在裝置上的資料\n保留：其他網站的資料、microSD 中 public_html 的檔案\n清除後無法復原。會重新開啟頁面。"],
    "消しました。": ["Cleared.", "삭제했습니다.", "已清除。", "已清除。"],
    "ログインは残る": ["Keeps logins", "로그인 유지", "保留登录", "保留登入"],
    "全部消す": ["Clear everything", "모두 삭제", "全部清除", "全部清除"],
    "ログインも消える": ["Removes logins too", "로그인도 삭제", "登录也会清除", "登入也會清除"],
    "ブラウザのデータを全部消しますか？": ["Clear all browser data?", "브라우저 데이터를 모두 삭제할까요?", "要清除所有浏览器数据吗？", "要清除所有瀏覽器資料嗎？"],
    "消えるもの: キャッシュ、Cookie、ログイン状態、ページが端末に保存したデータ\n残るもの: 開くページの URL、Wi-Fi、画面などの設定\n消したものは、元に戻せません。": [
        "Removed: cache, cookies, logins, data saved by pages\nKept: page URL, Wi-Fi, display and other settings\nThis cannot be undone.",
        "삭제: 캐시, 쿠키, 로그인 상태, 페이지가 저장한 데이터\n유지: 표시할 페이지의 URL, Wi-Fi, 화면 등의 설정\n삭제한 내용은 되돌릴 수 없습니다.",
        "清除：缓存、Cookie、登录状态、页面保存的数据\n保留：页面 URL、Wi-Fi、屏幕等设置\n清除后无法恢复。", "清除：快取、Cookie、登入狀態、頁面儲存的資料\n保留：頁面 URL、Wi-Fi、螢幕等設定\n清除後無法復原。"],
    "古い表示が直らないときは「キャッシュだけ消す」を選びます。消した後、ページを開き直します。": [
        "If an old page keeps showing, choose “Clear cache only”. The page is reopened afterwards.", "이전 화면이 계속 나오면 '캐시만 삭제'를 고르세요. 삭제 후 페이지를 다시 엽니다.",
        "如果一直显示旧页面，请选择“仅清除缓存”。清除后会重新打开页面。", "如果一直顯示舊頁面，請選擇「僅清除快取」。清除後會重新開啟頁面。"],
    "出荷時の状態に戻す": ["Factory reset", "공장 초기화", "恢复出厂设置", "恢復原廠設定"],
    "出荷時の状態に戻しますか？": ["Factory reset?", "공장 초기화할까요?", "要恢复出厂设置吗？", "要恢復原廠設定嗎？"],
    "消して再起動する": ["Erase and restart", "삭제하고 다시 시작", "清除并重启", "清除並重新啟動"],
    "消えるもの: 開くページの URL、登録した Wi-Fi、ページのログイン状態、解像度・夜の設定・音の設定\n残るもの: 名前、言語、画面の向き、public_html の中身\n消したものは、元に戻せません。": [
        "Removed: page URLs, saved Wi-Fi, logins, resolution, night setting, sound settings\nKept: name, language, orientation, files in public_html\nThis cannot be undone.",
        "삭제: 페이지 URL, 저장한 Wi-Fi, 로그인 상태, 해상도·야간 설정·소리 설정\n유지: 이름, 언어, 화면 방향, public_html의 내용\n삭제한 내용은 되돌릴 수 없습니다.",
        "清除：页面 URL、已保存的 Wi-Fi、登录状态、分辨率、夜间设置、声音设置\n保留：名称、语言、屏幕方向、public_html 的内容\n清除后无法恢复。",
        "清除：頁面 URL、已儲存的 Wi-Fi、登入狀態、解析度、夜間設定、聲音設定\n保留：名稱、語言、螢幕方向、public_html 的內容\n清除後無法復原。"],
    "消しています…": ["Erasing…", "삭제하는 중…", "正在清除…", "正在清除…"],
    "更新しています…": ["Updating…", "업데이트하는 중…", "正在更新…", "正在更新…"],
    "最新版を確かめています": ["Checking for the latest version", "최신 버전을 확인하는 중", "正在检查最新版本", "正在檢查最新版本"],
    "{0}\n電源を切らずにお待ちください。終わると再起動します。": [
        "{0}\nPlease do not turn off the power. It restarts at the end.", "{0}\n전원을 끄지 말고 기다려 주세요. 끝나면 다시 시작합니다.", "{0}\n请勿关闭电源。完成后会自动重启。", "{0}\n請勿關閉電源。完成後會自動重新啟動。"],
    "すでに最新です。": ["Already up to date.", "이미 최신 버전입니다.", "已经是最新版本。", "已經是最新版本。"],
    "更新できませんでした。ネットワークを確かめてください": ["Could not update. Check the network", "업데이트하지 못했습니다. 네트워크를 확인하세요", "无法更新，请检查网络", "無法更新，請檢查網路"],
    "変えられませんでした": ["Could not change it", "변경하지 못했습니다", "无法更改", "無法變更"],
    "できませんでした。電源ボタンを長押しすると切れます": ["That did not work. Hold the power button to turn off", "실패했습니다. 전원 버튼을 길게 누르면 꺼집니다", "操作失败。长按电源按钮可关机", "操作失敗。長按電源按鈕可關機"],
    "うまくいきませんでした": ["Something went wrong", "문제가 발생했습니다", "操作失败", "操作失敗"],
    # 開くページ
    "URL を入れる": ["Enter a URL", "URL 입력", "输入 URL", "輸入 URL"],
    "開くページの URL": ["URL of the page", "표시할 페이지의 URL", "要显示的页面 URL", "要顯示的頁面 URL"],
    "microSD の中のページ": ["Page on the microSD", "microSD의 페이지", "microSD 中的页面", "microSD 中的頁面"],
    "microSD の中のページを開く": ["Open the page on the microSD", "microSD의 페이지 열기", "打开 microSD 中的页面", "開啟 microSD 中的頁面"],
    "microSD の中のページは、public_html に置いたものです。": ["The page on the microSD is the one placed in public_html.", "microSD의 페이지는 public_html에 넣은 것입니다.", "microSD 中的页面是放在 public_html 里的内容。", "microSD 中的頁面是放在 public_html 裡的內容。"],
    "前に開いていたページも選べます。": ["You can also choose a page you used before.", "이전에 연 페이지도 고를 수 있습니다.", "也可以选择以前打开过的页面。", "也可以選擇以前開啟過的頁面。"],
    "このページを開く": ["Open this page", "이 페이지 열기", "打开此页面", "開啟此頁面"],
    "一覧から消す": ["Remove from the list", "목록에서 삭제", "从列表中删除", "從清單中刪除"],
    "開いたサイトに本体の情報と操作を許可": ["Let sites use device info and controls", "연 사이트에 기기 정보와 조작 허용", "允许打开的网站使用设备信息和控制", "允許開啟的網站使用裝置資訊和控制"],
    "する": ["On", "사용", "开启", "開啟"],
    "本体の情報と操作を、開いたサイトに許可しますか？": ["Let sites use device info and controls?", "연 사이트에 기기 정보와 조작을 허용할까요?", "要允许打开的网站使用设备信息和控制吗？", "要允許開啟的網站使用裝置資訊和控制嗎？"],
    "許可する": ["Allow", "허용", "允许", "允許"],
    "使えるのは、画面に開いているサイトです。URL を変えても、許可したままです。\n見られるもの: 機種、言語、温度、空き容量、つながり方と調子、サイトごとに違う端末の番号\n変えられるもの: 画面のオン・オフ、音量\n端末と Wi-Fi の名前、microSD に入れたファイルは見せません。許可すると、ページを開き直します。": [
        "Any site shown on the screen can use them, even after you change the URL.\nSites can see: model, language, temperature, free space, connection type and quality, an ID for this device that differs for each site\nSites can change: screen on/off, volume\nThe device name, Wi-Fi name and your files on the microSD are not shared. The page is reopened.",
        "화면에 열린 사이트가 쓸 수 있습니다. URL을 바꿔도 계속 허용됩니다.\n볼 수 있는 것: 기종, 언어, 온도, 여유 공간, 연결 방식과 상태, 사이트마다 다른 기기 번호\n바꿀 수 있는 것: 화면 켜기/끄기, 음량\n기기와 Wi-Fi의 이름, microSD에 넣은 파일은 알리지 않습니다. 허용하면 페이지를 다시 엽니다.",
        "屏幕上打开的网站都可以使用。更改 URL 后仍然允许。\n可以查看：型号、语言、温度、可用空间、连接方式和状况、每个网站各不相同的设备编号\n可以更改：屏幕开关、音量\n不会提供设备名称、Wi-Fi 名称和 microSD 中的文件。允许后会重新打开页面。",
        "螢幕上開啟的網站都可以使用。變更 URL 後仍然允許。\n可以查看：機型、語言、溫度、可用空間、連線方式和狀況、每個網站各不相同的裝置編號\n可以變更：螢幕開關、音量\n不會提供裝置名稱、Wi-Fi 名稱和 microSD 中的檔案。允許後會重新開啟頁面。"],
    "本体の情報と操作の許可をやめますか？": ["Stop letting sites use device info and controls?", "기기 정보와 조작 허용을 해제할까요?", "要停止允许使用设备信息和控制吗？", "要停止允許使用裝置資訊和控制嗎？"],
    "許可をやめる": ["Stop allowing", "허용 해제", "停止允许", "停止允許"],
    "いつものページを開き直します。": ["The page is reopened.", "페이지를 다시 엽니다.", "会重新打开页面。", "會重新開啟頁面。"],
    "変えています…": ["Changing…", "변경하는 중…", "正在更改…", "正在變更…"],
    # Wi-Fi
    "強": ["strong", "강함", "强", "強"],
    "中": ["medium", "보통", "中", "中"],
    "弱": ["weak", "약함", "弱", "弱"],
    "電波 {0}": ["Signal: {0}", "신호 {0}", "信号 {0}", "訊號 {0}"],
    "いまここ・電波 {0}": ["Connected, signal: {0}", "연결됨 · 신호 {0}", "已连接・信号 {0}", "已連線・訊號 {0}"],
    "登録済み・電波 {0}": ["Saved, signal: {0}", "저장됨 · 신호 {0}", "已保存・信号 {0}", "已儲存・訊號 {0}"],
    "探しています…": ["Searching…", "찾는 중…", "正在搜索…", "正在搜尋…"],
    "ここにない名前を入れる": ["Enter another name", "다른 이름 입력", "输入其他名称", "輸入其他名稱"],
    "もう一度探す": ["Search again", "다시 찾기", "重新搜索", "重新搜尋"],
    "つなぐ Wi-Fi を選んでください。": ["Choose a Wi-Fi network.", "연결할 Wi-Fi를 고르세요.", "请选择要连接的 Wi-Fi。", "請選擇要連線的 Wi-Fi。"],
    "Wi-Fi が見つかりません。": ["No Wi-Fi networks found.", "Wi-Fi를 찾을 수 없습니다.", "找不到 Wi-Fi。", "找不到 Wi-Fi。"],
    "ユーザー名を入れる Wi-Fi（会社や学校向け）には、ここではつなげません。": [
        "Wi-Fi that needs a user name (for offices or schools) cannot be used here.", "사용자 이름이 필요한 Wi-Fi(회사·학교용)는 여기서 연결할 수 없습니다.", "此处无法连接需要用户名的 Wi-Fi（公司或学校用）。", "此處無法連線需要使用者名稱的 Wi-Fi（公司或學校用）。"],
    "前のパスワードでつなぐ": ["Connect with the saved password", "저장된 비밀번호로 연결", "用已保存的密码连接", "用已儲存的密碼連線"],
    "パスワードを入れ直す": ["Enter the password again", "비밀번호 다시 입력", "重新输入密码", "重新輸入密碼"],
    "「{0}」のパスワード": ["Password for “{0}”", "'{0}'의 비밀번호", "“{0}”的密码", "「{0}」的密碼"],
    "長さが合いません（{0} 文字）。8 文字から 63 文字のはずです。": ["Wrong length ({0}). It should be 8 to 63 characters.", "길이가 맞지 않습니다({0}자). 8~63자여야 합니다.", "长度不对（{0} 个字符）。应为 8 到 63 个字符。", "長度不對（{0} 個字元）。應為 8 到 63 個字元。"],
    "パスワードがない Wi-Fi なら、空のまま「決定」を押します。": ["If it has no password, leave this empty and press OK.", "비밀번호가 없는 Wi-Fi라면 비워 두고 '확인'을 누르세요.", "如果没有密码，请留空并按“确定”。", "如果沒有密碼，請留空並按「確定」。"],
    "打ち間違いに気づけるように、そのまま表示します。": ["The password is shown as you type.", "잘못 입력하지 않도록 그대로 표시합니다.", "为避免输错，密码会直接显示。", "為避免輸錯，密碼會直接顯示。"],
    "Wi-Fi の名前": ["Wi-Fi name", "Wi-Fi 이름", "Wi-Fi 名称", "Wi-Fi 名稱"],
    "名前の長さが合いません。": ["The name is empty or too long.", "이름의 길이가 맞지 않습니다.", "名称长度不对。", "名稱長度不對。"],
    "「{0}」につないでいます…": ["Connecting to “{0}”…", "'{0}'에 연결하는 중…", "正在连接“{0}”…", "正在連線「{0}」…"],
    "数分かかることがあります。つながらなければ、元の Wi-Fi に戻します。": ["This may take a few minutes. If it fails, the previous Wi-Fi is used again.", "몇 분 걸릴 수 있습니다. 연결되지 않으면 이전 Wi-Fi로 돌아갑니다.", "可能需要几分钟。如果无法连接，会恢复原来的 Wi-Fi。", "可能需要幾分鐘。如果無法連線，會恢復原來的 Wi-Fi。"],
    "「{0}」につながりました。次からは自動でつながります。": ["Connected to “{0}”. It will connect automatically from now on.", "'{0}'에 연결되었습니다. 다음부터는 자동으로 연결됩니다.", "已连接到“{0}”。以后会自动连接。", "已連線到「{0}」。以後會自動連線。"],
    "もう一度つなぐ": ["Try again", "다시 연결", "重新连接", "重新連線"],
    "つながりませんでした": ["Could not connect", "연결하지 못했습니다", "无法连接", "無法連線"],
    "パスワードと電波を確かめてください。": ["Check the password and the signal.", "비밀번호와 신호를 확인하세요.", "请检查密码和信号。", "請檢查密碼和訊號。"],
    "パスワードと電波を確かめてください。元の Wi-Fi に戻しました。": ["Check the password and the signal. The previous Wi-Fi is in use again.", "비밀번호와 신호를 확인하세요. 이전 Wi-Fi로 돌아갔습니다.", "请检查密码和信号。已恢复原来的 Wi-Fi。", "請檢查密碼和訊號。已恢復原來的 Wi-Fi。"],
    "使えない文字が入っています": ["Some characters cannot be used", "사용할 수 없는 문자가 있습니다", "包含不能使用的字符", "包含不能使用的字元"],
    "いま、つなぎ替えている途中です。1 分ほど待ってからやり直してください": ["Wi-Fi is being changed now. Try again in about a minute", "지금 연결을 바꾸는 중입니다. 1분쯤 후 다시 하세요", "正在切换连接，请约 1 分钟后重试", "正在切換連線，請約 1 分鐘後重試"],
    "途中で止まりました。もう一度やり直してください": ["It stopped halfway. Please try again", "도중에 멈췄습니다. 다시 시도하세요", "中途停止了，请重试", "中途停止了，請重試"],
    "登録した Wi-Fi を消せませんでした": ["Could not remove the saved Wi-Fi", "저장한 Wi-Fi를 삭제하지 못했습니다", "无法删除已保存的 Wi-Fi", "無法刪除已儲存的 Wi-Fi"],
    "Wi-Fi の設定を動かせませんでした": ["Could not open the Wi-Fi settings", "Wi-Fi 설정을 실행하지 못했습니다", "无法运行 Wi-Fi 设置", "無法執行 Wi-Fi 設定"],
    # キーボード
    "決定": ["OK", "확인", "确定", "確定"],
    "大文字": ["ABC", "대문자", "大写", "大寫"],
    "小文字": ["abc", "소문자", "小写", "小寫"],
    "記号": ["#+=", "기호", "符号", "符號"],
    "英数字": ["abc123", "영문·숫자", "字母数字", "英數字"],
    "空白": ["Space", "공백", "空格", "空格"],
    "1 字消す": ["Delete", "지우기", "删除", "刪除"],
    "← やめる": ["← Cancel", "← 취소", "← 取消", "← 取消"],
}

# 使い方のページ (welcome.html)
WELCOME = {
    '<html lang="ja">': ['<html lang="en">', '<html lang="ko">', '<html lang="zh-Hans">', '<html lang="zh-Hant">'],
    "はじめに": ["Getting started", "시작하기", "入门", "開始使用"],
    "このラズパイの使い方": ["How to use this Raspberry Pi", "이 라즈베리 파이 사용법", "本树莓派的使用方法", "本樹莓派的使用方法"],
    "電源を入れると、決めたページを全画面で開きます。<br>まだ開くページがないので、この説明が出ています。": [
        "When turned on, it shows your page in full screen.<br>There is no page to show yet, so you see this guide.", "전원을 켜면 정해 둔 페이지를 전체 화면으로 엽니다.<br>아직 열 페이지가 없어서 이 안내가 나옵니다.",
        "通电后会全屏打开指定的页面。<br>目前还没有可打开的页面，因此显示本说明。", "接上電源後會以全螢幕開啟指定的頁面。<br>目前還沒有可開啟的頁面，因此顯示本說明。"],
    "くわしい説明<br>GitHub": ["Full guide<br>GitHub", "자세한 안내<br>GitHub", "详细说明<br>GitHub", "詳細說明<br>GitHub"],
    "自分のページを出す": ["Show your own page", "내 페이지 표시하기", "显示自己的页面", "顯示自己的頁面"],
    "Web サイトを開く": ["Show a website", "웹사이트 열기", "打开网站", "開啟網站"],
    "設定ページを開く": ["Open the settings", "설정 페이지 열기", "打开设置页面", "開啟設定頁面"],
    "リモコンと電源": ["Remote and power", "리모컨과 전원", "遥控器和电源", "遙控器和電源"],
    "電源を切り、microSD をパソコンに挿す": ["Turn off the power and put the microSD in a computer", "전원을 끄고 microSD를 컴퓨터에 꽂습니다", "关闭电源，把 microSD 插入电脑", "關閉電源，把 microSD 插入電腦"],
    "<code>bootfs</code> の <code>public_html</code> に、<code>index.html</code> と画像などを置く": [
        "Put <code>index.html</code>, images and so on in <code>public_html</code> on <code>bootfs</code>", "<code>bootfs</code>의 <code>public_html</code>에 <code>index.html</code>과 이미지 등을 넣습니다",
        "把 <code>index.html</code> 和图片等放入 <code>bootfs</code> 的 <code>public_html</code>", "把 <code>index.html</code> 和圖片等放入 <code>bootfs</code> 的 <code>public_html</code>"],
    "<code>PUBLIC_HTML</code> というドライブに、<code>index.html</code> と画像などを置く": [
        "Put <code>index.html</code>, images and so on on the drive named <code>PUBLIC_HTML</code>", "<code>PUBLIC_HTML</code> 드라이브에 <code>index.html</code>과 이미지 등을 넣습니다",
        "把 <code>index.html</code> 和图片等放入名为 <code>PUBLIC_HTML</code> 的磁盘", "把 <code>index.html</code> 和圖片等放入名為 <code>PUBLIC_HTML</code> 的磁碟"],
    "置けるのは約 400MB まで、名前は半角の英数字です。": [
        "Up to about 400MB, with plain English file names.", "약 400MB까지, 파일 이름은 영문자와 숫자만 씁니다.",
        "最多约 400MB，文件名只能用英文字母和数字。", "最多約 400MB，檔名只能用英文字母和數字。"],
    "動画などの大きいファイルも置けます。": ["Large files such as videos are fine too.", "동영상 같은 큰 파일도 넣을 수 있습니다.", "也可以放入视频等大文件。", "也可以放入影片等大檔案。"],
    "microSD を戻して、電源を入れる": ["Put the microSD back and turn on the power", "microSD를 다시 꽂고 전원을 켭니다", "把 microSD 插回，打开电源", "把 microSD 插回，打開電源"],
    "設定ページの「Wi-Fi」でつなぐ。有線 LAN は挿すだけ": [
        "Connect with “Wi-Fi” in the settings. For wired LAN, just plug it in", "설정 페이지의 'Wi-Fi'에서 연결합니다. 유선 LAN은 꽂기만 하면 됩니다",
        "在设置页面的“Wi-Fi”中连接。有线网络插上即可", "在設定頁面的「Wi-Fi」中連線。有線網路插上即可"],
    "「開くページ」で URL を入れる": ["Enter the URL in “Page to show”", "'표시할 페이지'에서 URL을 입력합니다", "在“显示的页面”中输入 URL", "在「顯示的頁面」中輸入 URL"],
    "前に開いた URL は、一覧から選べます。": ["URLs you opened before can be chosen from the list.", "전에 연 URL은 목록에서 고를 수 있습니다.", "以前打开过的 URL 可从列表中选择。", "以前開啟過的 URL 可從清單中選擇。"],
    "リモコンの「戻る」か、キーボードの <code>Esc</code> を、2 秒以内に 5&nbsp;回押す": [
        "Press Back on the remote or <code>Esc</code> on a keyboard 5 times within 2 seconds", "리모컨의 '뒤로'나 키보드의 <code>Esc</code>를 2초 안에 5번 누릅니다",
        "在 2 秒内按 5 次遥控器的返回键或键盘的 <code>Esc</code>", "在 2 秒內按 5 次遙控器的返回鍵或鍵盤的 <code>Esc</code>"],
    "矢印と決定で選ぶ": ["Choose with the arrows and OK", "화살표와 확인으로 고릅니다", "用方向键和确定键选择", "用方向鍵和確定鍵選擇"],
    "Wi-Fi、開くページ、音量、画面の向き、夜の消灯、更新、言語などを変えられます。": [
        "Change the Wi-Fi, page, volume, rotation, night screen-off, language and more.", "Wi-Fi, 표시할 페이지, 음량, 화면 방향, 야간 화면 끄기, 업데이트, 언어 등을 바꿀 수 있습니다.",
        "可更改 Wi-Fi、显示的页面、音量、屏幕方向、夜间熄屏、更新、语言等。", "可變更 Wi-Fi、顯示的頁面、音量、螢幕方向、夜間關閉螢幕、更新、語言等。"],
    "電源ボタンを短く押すと、切るかどうかを聞く": [
        "Press the power button briefly to be asked before turning off", "전원 버튼을 짧게 누르면 끌지 물어봅니다", "短按电源按钮，会询问是否关机", "短按電源按鈕，會詢問是否關機"],
    "1.5 秒押し続けると、聞かずに切れる": ["Hold it for 1.5 seconds to turn off without asking", "1.5초 동안 누르면 묻지 않고 꺼집니다", "按住 1.5 秒，直接关机", "按住 1.5 秒，直接關機"],
    "音量キーで、音の大きさが変わる": ["The volume keys change the volume", "음량 키로 소리 크기를 바꿉니다", "用音量键调节音量", "用音量鍵調整音量"],
}
EOF
}

write_welcome() {
  put 644 "$LIB/welcome.html" <<'EOF'
<!doctype html>
<html lang="ja">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width">
<title>はじめに</title>
<style>
  * { box-sizing: border-box; margin: 0 }
  body {
    min-height: 100vh; padding: 4vmin 6vmin; display: flex; flex-direction: column; justify-content: center; gap: 3vmin;
    background: #10151c; color: #e8ecf1; font: 2.6vmin/1.6 sans-serif; word-break: auto-phrase
  }
  header { display: flex; justify-content: space-between; align-items: center }
  h1 { font-size: 5vmin; line-height: 1.35 }
  header p { color: #a9b4c2; font-size: 2.9vmin; margin-top: .8vmin }
  main { display: grid; grid-template-columns: 1fr 1fr; gap: 3vmin }
  @media (orientation: portrait) { main { grid-template-columns: 1fr } }
  section { background: #1b232e; border-radius: 1.6vmin; padding: 2.6vmin 3.2vmin }
  :lang(ko) body { word-break: keep-all }
  section p { color: #a9b4c2; margin-top: .6vmin }
  h2 { font-size: 3.3vmin; margin-bottom: 1vmin; color: #ffd479 }
  ol, ul { padding-left: 1.4em }
  code { font: 1em monospace; color: #9fe0ff }
  figure { flex: none; text-align: center; color: #a9b4c2; font-size: 2.2vmin; line-height: 1.35 }
  .qr { display: block; width: 13vmin; margin: 0 auto .5vmin; border-radius: .8vmin }
  html:lang(ja) .en, html:not(:lang(ja)) .ja { display: none } /* 日本語なら、日本語の README を開く */
</style>

<header>
  <div>
    <h1>このラズパイの使い方</h1>
    <p>電源を入れると、決めたページを全画面で開きます。<br>まだ開くページがないので、この説明が出ています。</p>
  </div>
  <figure>
    <svg class="qr ja" viewBox="0 0 37 37" shape-rendering="crispEdges"><path fill="#fff" d="M0 0h37v37h-37z"/><path d="M2 2h7v1h-7zM11 2h3v1h-3zM15 2h1v1h-1zM19 2h2v1h-2zM24 2h1v1h-1zM28 2h7v1h-7zM2 3h1v1h-1zM8 3h1v1h-1zM10 3h3v1h-3zM14 3h1v1h-1zM16 3h1v1h-1zM18 3h1v1h-1zM24 3h1v1h-1zM28 3h1v1h-1zM34 3h1v1h-1zM2 4h1v1h-1zM4 4h3v1h-3zM8 4h1v1h-1zM10 4h1v1h-1zM14 4h1v1h-1zM17 4h1v1h-1zM20 4h2v1h-2zM23 4h2v1h-2zM28 4h1v1h-1zM30 4h3v1h-3zM34 4h1v1h-1zM2 5h1v1h-1zM4 5h3v1h-3zM8 5h1v1h-1zM10 5h1v1h-1zM16 5h1v1h-1zM18 5h1v1h-1zM21 5h3v1h-3zM26 5h1v1h-1zM28 5h1v1h-1zM30 5h3v1h-3zM34 5h1v1h-1zM2 6h1v1h-1zM4 6h3v1h-3zM8 6h1v1h-1zM11 6h3v1h-3zM18 6h3v1h-3zM22 6h2v1h-2zM25 6h1v1h-1zM28 6h1v1h-1zM30 6h3v1h-3zM34 6h1v1h-1zM2 7h1v1h-1zM8 7h1v1h-1zM14 7h2v1h-2zM18 7h1v1h-1zM22 7h2v1h-2zM28 7h1v1h-1zM34 7h1v1h-1zM2 8h7v1h-7zM10 8h1v1h-1zM12 8h1v1h-1zM14 8h1v1h-1zM16 8h1v1h-1zM18 8h1v1h-1zM20 8h1v1h-1zM22 8h1v1h-1zM24 8h1v1h-1zM26 8h1v1h-1zM28 8h7v1h-7zM10 9h1v1h-1zM12 9h1v1h-1zM16 9h1v1h-1zM18 9h1v1h-1zM25 9h1v1h-1zM2 10h1v1h-1zM8 10h1v1h-1zM10 10h1v1h-1zM15 10h2v1h-2zM19 10h1v1h-1zM25 10h1v1h-1zM27 10h2v1h-2zM31 10h3v1h-3zM3 11h1v1h-1zM5 11h3v1h-3zM9 11h1v1h-1zM11 11h3v1h-3zM17 11h1v1h-1zM19 11h1v1h-1zM21 11h1v1h-1zM24 11h2v1h-2zM30 11h3v1h-3zM2 12h1v1h-1zM4 12h2v1h-2zM8 12h1v1h-1zM10 12h3v1h-3zM17 12h1v1h-1zM22 12h2v1h-2zM26 12h3v1h-3zM30 12h1v1h-1zM32 12h2v1h-2zM2 13h2v1h-2zM5 13h2v1h-2zM12 13h1v1h-1zM14 13h1v1h-1zM17 13h1v1h-1zM24 13h1v1h-1zM26 13h8v1h-8zM2 14h1v1h-1zM4 14h8v1h-8zM13 14h7v1h-7zM22 14h1v1h-1zM26 14h1v1h-1zM28 14h2v1h-2zM4 15h1v1h-1zM7 15h1v1h-1zM11 15h3v1h-3zM15 15h1v1h-1zM17 15h2v1h-2zM20 15h1v1h-1zM22 15h2v1h-2zM25 15h2v1h-2zM28 15h1v1h-1zM33 15h2v1h-2zM3 16h6v1h-6zM10 16h1v1h-1zM17 16h1v1h-1zM22 16h1v1h-1zM24 16h1v1h-1zM26 16h3v1h-3zM30 16h2v1h-2zM33 16h1v1h-1zM3 17h2v1h-2zM6 17h2v1h-2zM10 17h2v1h-2zM16 17h2v1h-2zM20 17h1v1h-1zM24 17h4v1h-4zM31 17h2v1h-2zM34 17h1v1h-1zM6 18h1v1h-1zM8 18h7v1h-7zM18 18h2v1h-2zM22 18h1v1h-1zM24 18h1v1h-1zM26 18h2v1h-2zM29 18h2v1h-2zM34 18h1v1h-1zM2 19h2v1h-2zM5 19h1v1h-1zM7 19h1v1h-1zM9 19h1v1h-1zM11 19h3v1h-3zM15 19h1v1h-1zM17 19h2v1h-2zM20 19h4v1h-4zM25 19h1v1h-1zM28 19h1v1h-1zM31 19h2v1h-2zM34 19h1v1h-1zM2 20h1v1h-1zM4 20h5v1h-5zM10 20h1v1h-1zM14 20h2v1h-2zM17 20h1v1h-1zM19 20h1v1h-1zM21 20h1v1h-1zM23 20h7v1h-7zM31 20h4v1h-4zM3 21h2v1h-2zM6 21h1v1h-1zM9 21h2v1h-2zM13 21h1v1h-1zM16 21h3v1h-3zM21 21h2v1h-2zM24 21h1v1h-1zM28 21h1v1h-1zM30 21h4v1h-4zM2 22h3v1h-3zM6 22h1v1h-1zM8 22h1v1h-1zM11 22h1v1h-1zM13 22h2v1h-2zM16 22h1v1h-1zM19 22h3v1h-3zM24 22h1v1h-1zM26 22h2v1h-2zM29 22h3v1h-3zM34 22h1v1h-1zM2 23h1v1h-1zM7 23h1v1h-1zM9 23h2v1h-2zM14 23h1v1h-1zM16 23h5v1h-5zM24 23h2v1h-2zM29 23h2v1h-2zM2 24h1v1h-1zM4 24h1v1h-1zM6 24h9v1h-9zM16 24h3v1h-3zM27 24h1v1h-1zM30 24h4v1h-4zM2 25h1v1h-1zM4 25h1v1h-1zM7 25h1v1h-1zM10 25h1v1h-1zM13 25h1v1h-1zM16 25h1v1h-1zM21 25h1v1h-1zM24 25h2v1h-2zM27 25h2v1h-2zM31 25h3v1h-3zM2 26h3v1h-3zM8 26h1v1h-1zM10 26h1v1h-1zM12 26h1v1h-1zM17 26h2v1h-2zM21 26h2v1h-2zM26 26h6v1h-6zM10 27h3v1h-3zM14 27h4v1h-4zM19 27h1v1h-1zM21 27h1v1h-1zM23 27h1v1h-1zM25 27h2v1h-2zM30 27h1v1h-1zM32 27h1v1h-1zM34 27h1v1h-1zM2 28h7v1h-7zM17 28h3v1h-3zM22 28h1v1h-1zM24 28h3v1h-3zM28 28h1v1h-1zM30 28h1v1h-1zM32 28h2v1h-2zM2 29h1v1h-1zM8 29h1v1h-1zM13 29h1v1h-1zM15 29h1v1h-1zM17 29h2v1h-2zM20 29h1v1h-1zM24 29h3v1h-3zM30 29h3v1h-3zM34 29h1v1h-1zM2 30h1v1h-1zM4 30h3v1h-3zM8 30h1v1h-1zM11 30h2v1h-2zM14 30h1v1h-1zM19 30h1v1h-1zM21 30h2v1h-2zM26 30h6v1h-6zM2 31h1v1h-1zM4 31h3v1h-3zM8 31h1v1h-1zM11 31h1v1h-1zM14 31h1v1h-1zM16 31h3v1h-3zM20 31h1v1h-1zM22 31h2v1h-2zM25 31h3v1h-3zM29 31h3v1h-3zM33 31h2v1h-2zM2 32h1v1h-1zM4 32h3v1h-3zM8 32h1v1h-1zM11 32h2v1h-2zM14 32h1v1h-1zM17 32h3v1h-3zM21 32h1v1h-1zM25 32h1v1h-1zM27 32h1v1h-1zM29 32h2v1h-2zM33 32h2v1h-2zM2 33h1v1h-1zM8 33h1v1h-1zM14 33h4v1h-4zM20 33h3v1h-3zM24 33h1v1h-1zM27 33h6v1h-6zM2 34h7v1h-7zM10 34h2v1h-2zM13 34h3v1h-3zM19 34h1v1h-1zM21 34h1v1h-1zM24 34h3v1h-3zM29 34h1v1h-1zM31 34h1v1h-1zM33 34h1v1h-1z"/></svg>
    <svg class="qr en" viewBox="0 0 33 33" shape-rendering="crispEdges"><path fill="#fff" d="M0 0h33v33h-33z"/><path d="M2 2h7v1h-7zM10 2h3v1h-3zM15 2h1v1h-1zM19 2h1v1h-1zM24 2h7v1h-7zM2 3h1v1h-1zM8 3h1v1h-1zM11 3h1v1h-1zM14 3h2v1h-2zM18 3h1v1h-1zM20 3h1v1h-1zM22 3h1v1h-1zM24 3h1v1h-1zM30 3h1v1h-1zM2 4h1v1h-1zM4 4h3v1h-3zM8 4h1v1h-1zM10 4h2v1h-2zM13 4h1v1h-1zM15 4h1v1h-1zM19 4h3v1h-3zM24 4h1v1h-1zM26 4h3v1h-3zM30 4h1v1h-1zM2 5h1v1h-1zM4 5h3v1h-3zM8 5h1v1h-1zM14 5h4v1h-4zM19 5h3v1h-3zM24 5h1v1h-1zM26 5h3v1h-3zM30 5h1v1h-1zM2 6h1v1h-1zM4 6h3v1h-3zM8 6h1v1h-1zM11 6h2v1h-2zM16 6h1v1h-1zM20 6h1v1h-1zM24 6h1v1h-1zM26 6h3v1h-3zM30 6h1v1h-1zM2 7h1v1h-1zM8 7h1v1h-1zM10 7h6v1h-6zM18 7h1v1h-1zM20 7h1v1h-1zM24 7h1v1h-1zM30 7h1v1h-1zM2 8h7v1h-7zM10 8h1v1h-1zM12 8h1v1h-1zM14 8h1v1h-1zM16 8h1v1h-1zM18 8h1v1h-1zM20 8h1v1h-1zM22 8h1v1h-1zM24 8h7v1h-7zM12 9h1v1h-1zM14 9h1v1h-1zM16 9h1v1h-1zM20 9h2v1h-2zM2 10h1v1h-1zM4 10h1v1h-1zM8 10h2v1h-2zM12 10h1v1h-1zM14 10h3v1h-3zM18 10h1v1h-1zM22 10h1v1h-1zM25 10h1v1h-1zM28 10h1v1h-1zM30 10h1v1h-1zM3 11h1v1h-1zM7 11h1v1h-1zM10 11h3v1h-3zM14 11h1v1h-1zM17 11h2v1h-2zM20 11h6v1h-6zM29 11h2v1h-2zM4 12h1v1h-1zM6 12h3v1h-3zM11 12h1v1h-1zM13 12h5v1h-5zM19 12h1v1h-1zM21 12h1v1h-1zM24 12h5v1h-5zM30 12h1v1h-1zM2 13h4v1h-4zM10 13h3v1h-3zM14 13h1v1h-1zM17 13h1v1h-1zM23 13h1v1h-1zM26 13h2v1h-2zM2 14h1v1h-1zM4 14h6v1h-6zM15 14h2v1h-2zM18 14h1v1h-1zM24 14h2v1h-2zM30 14h1v1h-1zM4 15h2v1h-2zM7 15h1v1h-1zM9 15h3v1h-3zM14 15h2v1h-2zM17 15h3v1h-3zM21 15h2v1h-2zM24 15h2v1h-2zM29 15h2v1h-2zM2 16h3v1h-3zM6 16h3v1h-3zM10 16h1v1h-1zM12 16h2v1h-2zM17 16h1v1h-1zM20 16h2v1h-2zM23 16h4v1h-4zM30 16h1v1h-1zM2 17h3v1h-3zM7 17h1v1h-1zM9 17h4v1h-4zM15 17h1v1h-1zM18 17h1v1h-1zM20 17h3v1h-3zM24 17h2v1h-2zM4 18h1v1h-1zM8 18h4v1h-4zM13 18h1v1h-1zM15 18h1v1h-1zM18 18h1v1h-1zM20 18h1v1h-1zM22 18h3v1h-3zM30 18h1v1h-1zM4 19h1v1h-1zM7 19h1v1h-1zM10 19h1v1h-1zM12 19h1v1h-1zM17 19h1v1h-1zM19 19h1v1h-1zM21 19h1v1h-1zM24 19h2v1h-2zM28 19h3v1h-3zM2 20h3v1h-3zM7 20h3v1h-3zM11 20h1v1h-1zM13 20h5v1h-5zM21 20h1v1h-1zM26 20h2v1h-2zM30 20h1v1h-1zM4 21h3v1h-3zM13 21h1v1h-1zM16 21h1v1h-1zM20 21h1v1h-1zM22 21h1v1h-1zM24 21h1v1h-1zM26 21h1v1h-1zM2 22h3v1h-3zM8 22h5v1h-5zM14 22h3v1h-3zM18 22h1v1h-1zM22 22h6v1h-6zM29 22h1v1h-1zM10 23h3v1h-3zM15 23h4v1h-4zM20 23h1v1h-1zM22 23h1v1h-1zM26 23h3v1h-3zM30 23h1v1h-1zM2 24h7v1h-7zM10 24h1v1h-1zM13 24h1v1h-1zM17 24h2v1h-2zM20 24h1v1h-1zM22 24h1v1h-1zM24 24h1v1h-1zM26 24h1v1h-1zM30 24h1v1h-1zM2 25h1v1h-1zM8 25h1v1h-1zM11 25h3v1h-3zM15 25h1v1h-1zM21 25h2v1h-2zM26 25h1v1h-1zM30 25h1v1h-1zM2 26h1v1h-1zM4 26h3v1h-3zM8 26h1v1h-1zM13 26h3v1h-3zM17 26h1v1h-1zM21 26h7v1h-7zM30 26h1v1h-1zM2 27h1v1h-1zM4 27h3v1h-3zM8 27h1v1h-1zM11 27h2v1h-2zM14 27h1v1h-1zM17 27h2v1h-2zM21 27h3v1h-3zM26 27h3v1h-3zM30 27h1v1h-1zM2 28h1v1h-1zM4 28h3v1h-3zM8 28h1v1h-1zM10 28h1v1h-1zM14 28h1v1h-1zM17 28h1v1h-1zM19 28h2v1h-2zM23 28h1v1h-1zM26 28h1v1h-1zM29 28h2v1h-2zM2 29h1v1h-1zM8 29h1v1h-1zM11 29h2v1h-2zM15 29h3v1h-3zM20 29h1v1h-1zM22 29h1v1h-1zM25 29h3v1h-3zM2 30h7v1h-7zM10 30h2v1h-2zM15 30h3v1h-3zM22 30h1v1h-1zM26 30h2v1h-2zM30 30h1v1h-1z"/></svg>
    <figcaption>くわしい説明<br>GitHub</figcaption>
  </figure>
</header>

<main>
  <section>
    <h2>設定ページを開く</h2>
    <ol>
      <li>リモコンの「戻る」か、キーボードの <code>Esc</code> を、2 秒以内に 5&nbsp;回押す
      <li>矢印と決定で選ぶ
    </ol>
    <p>Wi-Fi、開くページ、音量、画面の向き、夜の消灯、更新、言語などを変えられます。</p>
  </section>
  <section>
    <h2>Web サイトを開く</h2>
    <ol>
      <li>設定ページの「Wi-Fi」でつなぐ。有線 LAN は挿すだけ
      <li>「開くページ」で URL を入れる
    </ol>
    <p>前に開いた URL は、一覧から選べます。</p>
  </section>
  <section>
    <h2>自分のページを出す</h2>
    <ol>
      <li>電源を切り、microSD をパソコンに挿す
      <li><code>bootfs</code> の <code>public_html</code> に、<code>index.html</code> と画像などを置く
      <li>microSD を戻して、電源を入れる
    </ol>
    <p>置けるのは約 400MB まで、名前は半角の英数字です。</p>
  </section>
  <section>
    <h2>リモコンと電源</h2>
    <ul>
      <li>電源ボタンを短く押すと、切るかどうかを聞く
      <li>1.5 秒押し続けると、聞かずに切れる
      <li>音量キーで、音の大きさが変わる
    </ul>
  </section>
</main>
EOF
}

# Wi-Fi につなぐ
write_wifi() {
  put 755 "$LIB/wifi" <<'EOF'
#!/usr/bin/python3 -I
"""Wi-Fi を番号で選んでつなぐ。つながらなければ、元の Wi-Fi に戻す

つなぎ替えると SSH が切れることがあるので、つなぐところは裏で最後まで続ける (wifi apply)
設定ページ (settings) からは wifi list、wifi join、wifi forget で使い、JSON でやり取りする
"""

import json
import os
import re
import signal
import socket
import subprocess
import sys
import time
import uuid
from importlib.machinery import SourceFileLoader
from pathlib import Path

sys.dont_write_bytecode = True
words = SourceFileLoader("words", "/usr/local/lib/kiosk/words").load_module()
m = words.m

RUN = Path("/run/kiosk-wifi")
REQUEST, RESULT = RUN / "request", RUN / "result"
SAVED = Path("/etc/NetworkManager/system-connections")
TRIAL = Path("/run/NetworkManager/system-connections")  # 再起動で消える。つながるまではここに置く

def nmcli(*args, wait=30):
    return subprocess.run(["nmcli", "--wait", str(wait), *args], capture_output=True, text=True,
                          env={"PATH": os.environ["PATH"], "LC_ALL": "C.UTF-8"})


def table(*args):
    """nmcli -t の出力を、: で区切った表として読む"""
    rows = nmcli("-t", *args).stdout.splitlines()
    return [[re.sub(r"\\(.)", r"\1", cell) for cell in re.findall(r"((?:\\.|[^:\\])*):", row + ":")]
            for row in rows]


def device():
    for name, kind in table("-f", "DEVICE,TYPE", "device"):
        if kind == "wifi":
            return name
    sys.exit(m("Wi-Fi の機器が見つかりません", "No Wi-Fi device found", "Wi-Fi 장치를 찾을 수 없습니다", "找不到 Wi-Fi 设备", "找不到 Wi-Fi 裝置"))


def scan(dev):
    """見つかった Wi-Fi {名前: (強さ, 暗号の種類, いまつながっているか)}。強い順"""
    found = {}
    for used, ssid, signal, security in table(
            "-f", "IN-USE,SSID,SIGNAL,SECURITY", "device", "wifi", "list", "ifname", dev, "--rescan", "yes"):
        if ssid:
            old = found.get(ssid, (0, "", False))
            found[ssid] = (max(old[0], int(signal or 0)), max(old[1], security), old[2] or used == "*")
    return dict(sorted(found.items(), key=lambda item: -item[1][0]))


def saved():
    """登録してある Wi-Fi {名前: [設定の番号]}"""
    found = {}
    for number, kind in table("-f", "UUID,TYPE", "connection", "show"):
        if kind == "802-11-wireless":
            ssid = nmcli("-g", "802-11-wireless.ssid", "--escape", "no", "connection", "show", number).stdout.rstrip("\n")
            found.setdefault(ssid, []).append(number)
    return found


def cancel():
    print(m("何も変えていません。", "Nothing was changed.", "아무것도 바꾸지 않았습니다.", "没有做任何更改。", "沒有做任何變更。"))
    sys.exit()


def ask(question):
    try:
        return input(question)
    except (EOFError, KeyboardInterrupt):
        print()
        cancel()


def ask_password(known, security):
    print(m("パスワードは、打ち間違いに気づけるように、そのまま表示します。", "The password is shown as you type.", "비밀번호는 잘못 입력한 것을 알 수 있도록 그대로 표시됩니다.", "密码会直接显示，以便发现输入错误。", "密碼會直接顯示，以便發現輸入錯誤。"))
    while True:
        password = ask(m("パスワード", "Password", "비밀번호", "密码", "密碼")
                       + (m(" [前と同じ]", " [same as before]", " [이전과 같음]", " [与之前相同]", " [與之前相同]") if known else "") + ": ")
        if not password and known:
            return None
        if re.search(r"[^ -~]", password):
            print(m("全角の文字など、使えない文字が入っています。", "Some characters cannot be used.", "사용할 수 없는 문자가 있습니다.", "包含无法使用的字符。", "包含無法使用的字元。"))
        elif security != "sae" and not (8 <= len(password) <= 63 or re.fullmatch(r"[0-9A-Fa-f]{64}", password)):
            print(m(f"長さが合いません ({len(password)} 文字)。8 文字から 63 文字のはずです。",
                    f"Wrong length ({len(password)}). It must be 8 to 63 characters.",
                    f"길이가 맞지 않습니다 ({len(password)}자). 8~63자여야 합니다.",
                    f"长度不对（{len(password)} 个字符）。应为 8 到 63 个字符。",
                    f"長度不對（{len(password)} 個字元）。應為 8 到 63 個字元。"))
        elif password:
            return password


def profile(name, ssid, security, password, hidden):
    """NetworkManager の設定ファイル。コマンドの引数にするとパスワードがほかから見えるので、ファイルで渡す"""
    def quote(value):
        return value.replace("\\", "\\\\").replace(" ", "\\s")

    text = f"""[connection]
id={quote(re.sub(r"[\x00-\x1f]", "?", ssid))}
uuid={name}
type=wifi

[wifi]
ssid={"".join(f"{byte};" for byte in ssid.encode())}
hidden={"true" if hidden else "false"}
"""
    if security:
        text += f"\n[wifi-security]\nkey-mgmt={security}\npsk={quote(password)}\n"
    return text


def load(folder, name, text):
    folder.mkdir(parents=True, exist_ok=True)
    file = folder / f"{name}.nmconnection"
    new = folder / f".{name}.new"  # 名前が . で始まるものは NetworkManager が読まない
    new.touch(mode=0o600)
    new.write_text(text)
    with new.open() as opened:
        os.fsync(opened)
    new.replace(file)
    return nmcli("connection", "load", str(file)).returncode == 0


def register(name, ssid, text):
    """次からも自動でつながるように残し、同じ名前の古い設定を消す"""
    old = [i for i in saved().get(ssid, []) if i != name]
    if not load(SAVED, name, text):
        return False
    (TRIAL / f"{name}.nmconnection").unlink(missing_ok=True)
    for i in old:
        nmcli("connection", "delete", "uuid", i)
    os.sync()
    return True


def apply():
    """裏で動く。つないでみて、だめなら元に戻す"""
    want = json.loads(REQUEST.read_text())
    REQUEST.unlink()
    dev, name, text = want["device"], want["uuid"], want["profile"]
    before = nmcli("-g", "GENERAL.CON-UUID", "device", "show", dev).stdout.strip()
    if text:
        load(TRIAL, name, text)
    ok = False
    for _ in range(2):  # 正しくても、1 回目はつながらないことがある
        if nmcli("connection", "up", "uuid", name, "ifname", dev, wait=40).returncode == 0:
            ok = True
            break
    if ok and text:
        ok = register(name, want["ssid"], text)
    if not ok:
        if text:
            nmcli("connection", "delete", "uuid", name)
        for _ in range(3):
            if not before or nmcli("connection", "up", "uuid", before, "ifname", dev, wait=40).returncode == 0:
                break
            time.sleep(5)
    new = RESULT.with_suffix(".new")
    new.write_text(json.dumps({"ok": ok, "ssid": want["ssid"], "back": bool(before)}))
    new.replace(RESULT)


def report():
    result = json.loads(RESULT.read_text())
    ssid = result["ssid"]
    if result["ok"]:
        print(m(f"「{ssid}」につながりました。次からは自動でつながります。", f"Connected to {ssid}. It will connect automatically from now on.",
                f"'{ssid}'에 연결되었습니다. 다음부터는 자동으로 연결됩니다.", f"已连接到“{ssid}”。以后会自动连接。", f"已連線到「{ssid}」。以後會自動連線。"))
    else:
        print(m(f"「{ssid}」につながりませんでした。パスワードと電波を確かめてください。", f"Could not connect to {ssid}. Check the password and the signal.",
                f"'{ssid}'에 연결하지 못했습니다. 비밀번호와 신호를 확인하세요.", f"无法连接到“{ssid}”。请检查密码和信号。", f"無法連線到「{ssid}」。請檢查密碼和訊號。"))
        if result["back"]:
            print(m("元の Wi-Fi に戻しました。", "Went back to the previous Wi-Fi.", "이전 Wi-Fi로 돌아갔습니다.", "已恢复原来的 Wi-Fi。", "已恢復原來的 Wi-Fi。"))
    sys.stdout.flush()  # SSH が切れていれば、ここで失敗して結果が残り、次に使ったときに出る
    RESULT.unlink()
    return result["ok"]


def choose(found, known):
    for number, (ssid, (signal, _, used)) in enumerate(found.items(), 1):
        level = m("強", "strong", "강함", "强", "強") if signal >= 70 else m("中", "medium", "보통", "中", "中") if signal >= 40 else m("弱", "weak", "약함", "弱", "弱")
        note = m("  ← いまここ", "  <- connected", "  ← 연결됨", "  ← 已连接", "  ← 已連線") if used else m("  登録済み", "  saved", "  저장됨", "  已保存", "  已儲存") if ssid in known else ""
        print(f"{number:3}) {ssid}  {m('電波', 'signal', '신호', '信号', '訊號')} {level}{note}")
    if not found:
        print(m("Wi-Fi が見つかりません。", "No Wi-Fi networks found.", "Wi-Fi를 찾을 수 없습니다.", "找不到 Wi-Fi。", "找不到 Wi-Fi。"))
    print(m("  0) ここにない名前を入れる (名前を隠した Wi-Fi、行き先の Wi-Fi など)", "  0) Type another name (hidden, or for another place)", "  0) 다른 이름 입력 (숨긴 Wi-Fi, 다른 장소의 Wi-Fi 등)", "  0) 输入其他名称（隐藏的 Wi-Fi、其他地点的 Wi-Fi 等）", "  0) 輸入其他名稱（隱藏的 Wi-Fi、其他地點的 Wi-Fi 等）"))
    while True:
        answer = ask(m("番号 [やめる]: ", "Number [cancel]: ", "번호 [취소]: ", "编号 [取消]: ", "編號 [取消]: ")).strip()
        if not answer:
            cancel()
        if answer == "0":
            ssid = ask(m("Wi-Fi の名前: ", "Wi-Fi name: ", "Wi-Fi 이름: ", "Wi-Fi 名称: ", "Wi-Fi 名稱: "))
            if 1 <= len(ssid.encode()) <= 32:
                return ssid
            print(m("名前の長さが合いません。", "The name is empty or too long.", "이름의 길이가 맞지 않습니다.", "名称长度不对。", "名稱長度不對。"))
        elif answer.isdecimal() and int(answer) <= len(found):
            return list(found)[int(answer) - 1]


def busy():
    return subprocess.run(["systemctl", "is-active", "-q", "kiosk-wifi"]).returncode == 0


def country_is_set():
    return subprocess.run(["raspi-config", "nonint", "get_wifi_country"], capture_output=True).returncode == 0


def usual_country():
    """使う国を聞くときの最初の値。言語の国か、OS の地域"""
    # Raspberry Pi OS の地域は、変えなければ誰でもイギリスなので、国が決まる言語ならそちらを使う
    place = re.search(r"_([A-Z]{2})", f"{os.environ.get('LC_ALL')} {os.environ.get('LANG')}")
    return {"ja": "JP", "ko": "KR", "zh-Hans": "CN", "zh-Hant": "TW"}.get(words.lang()) or (place[1] if place else "GB")


def set_country(country):
    subprocess.run(["raspi-config", "nonint", "do_wifi_country", country], capture_output=True)


def security_of(kinds):
    """nmcli が出す暗号の種類 (例: WPA2 WPA3) から、つなぎ方を決める"""
    return "eap" if "802.1X" in kinds else "" if not kinds else "sae" if kinds == ["WPA3"] else "wpa-psk"


def start(dev, name, ssid, text):
    """裏でつなぎ始める"""
    REQUEST.touch(mode=0o600)
    REQUEST.write_text(json.dumps({"device": dev, "uuid": name, "ssid": ssid, "profile": text}))
    subprocess.run(["systemd-run", "--quiet", "--collect", "--unit=kiosk-wifi", os.path.realpath(__file__), "apply"], check=True)


def finished():
    """終わるまで待つ。結果を残さずに止まったら False"""
    while not RESULT.exists():
        if not busy() and not RESULT.exists():
            return False
        time.sleep(0.5)
    return True


def page_list():
    if not country_is_set():
        set_country(usual_country())
    nmcli("radio", "wifi", "on")
    known = saved()
    names = {"": "open", "wpa-psk": "psk", "sae": "sae", "eap": "eap"}
    return {"networks": [{"ssid": ssid, "signal": signal, "used": used, "saved": ssid in known, "kind": names[security_of(kinds.split())]}
                         for ssid, (signal, kinds, used) in scan(device()).items()]}


def page_join(want):
    ssid, password = want["ssid"], want["password"]
    security = {"open": "", "psk": "wpa-psk", "sae": "sae"}[want["kind"]]
    if not 1 <= len(ssid.encode()) <= 32 or re.search(r"[^ -~]", password or ""):
        return {"error": "使えない文字が入っています"}
    if busy():
        return {"error": "いま、つなぎ替えている途中です。1 分ほど待ってからやり直してください"}
    RUN.mkdir(exist_ok=True)
    RESULT.unlink(missing_ok=True)
    if password is None:
        name, text = saved()[ssid][0], ""
    else:
        name = str(uuid.uuid4())
        text = profile(name, ssid, security, password, want["hidden"])
    start(device(), name, ssid, text)
    if not finished():
        return {"error": "途中で止まりました。もう一度やり直してください"}
    result = json.loads(RESULT.read_text())
    RESULT.unlink()
    return result


def main():
    if busy():
        sys.exit(m("いま、つなぎ替えている途中です。1 分ほど待ってからやり直してください。", "Already connecting. Try again in a minute.", "지금 연결을 바꾸는 중입니다. 1분쯤 후 다시 하세요.", "正在切换连接，请等待约 1 分钟后重试。", "正在切換連線，請等待約 1 分鐘後重試。"))
    RUN.mkdir(exist_ok=True)
    if RESULT.exists():  # 前回、途中で SSH が切れて見られなかった結果
        print(m("前回の結果: ", "Last time: ", "지난번 결과: ", "上次的结果: ", "上次的結果: "), end="")
        report()
    if not country_is_set():
        question = m("Wi-Fi を使う国 (JP、US などの 2 文字)", "Country where you use the Wi-Fi (two letters, such as US or JP)", "Wi-Fi를 사용할 국가 (KR, US 등 두 글자)",
                     "使用 Wi-Fi 的国家或地区（CN、US 等两个字母）", "使用 Wi-Fi 的國家或地區（TW、US 等兩個字母）")
        set_country(ask(f"{question} [{usual_country()}]: ").strip().upper() or usual_country())
    nmcli("radio", "wifi", "on")
    dev = device()
    print(m("Wi-Fi を探しています...", "Looking for Wi-Fi...", "Wi-Fi를 찾는 중...", "正在搜索 Wi-Fi...", "正在搜尋 Wi-Fi..."))
    found = scan(dev)
    known = saved()
    ssid = choose(found, known)

    far = ssid not in found
    security = security_of(found.get(ssid, (0, "WPA2", False))[1].split())
    if security == "eap":
        sys.exit(m("会社や学校向けの Wi-Fi (ユーザー名を入れるもの) には、ここではつなげません。sudo nmtui を使ってください。",
                   "This Wi-Fi needs a user name. Use sudo nmtui instead.",
                   "사용자 이름이 필요한 Wi-Fi입니다. sudo nmtui를 사용하세요.",
                   "此 Wi-Fi 需要用户名。请使用 sudo nmtui。", "此 Wi-Fi 需要使用者名稱。請使用 sudo nmtui。"))
    known = known.get(ssid)
    password = ask_password(known, security) if security else ""
    if password is None:
        name, text = known[0], ""
    else:
        name = str(uuid.uuid4())
        text = profile(name, ssid, security, password, far)

    if far:
        print(m("この名前の Wi-Fi は、いま見つかりません。", "This Wi-Fi is not visible now.", "이 이름의 Wi-Fi는 지금 보이지 않습니다.", "目前找不到这个名称的 Wi-Fi。", "目前找不到這個名稱的 Wi-Fi。"))
        print(m("  1) 登録だけしておく。電波が届く場所で、自動でつながります", "  1) Save only. It will connect automatically when in range", "  1) 저장만 하기. 신호가 닿는 곳에서 자동으로 연결됩니다", "  1) 仅保存。在信号范围内会自动连接", "  1) 僅儲存。在訊號範圍內會自動連線"))
        print(m("  2) 名前を隠した Wi-Fi として、いまつなぐ", "  2) Connect now, as a hidden Wi-Fi", "  2) 숨긴 Wi-Fi로 지금 연결", "  2) 作为隐藏的 Wi-Fi 立即连接", "  2) 作為隱藏的 Wi-Fi 立即連線"))
        while (answer := ask(m("番号: ", "Number: ", "번호: ", "编号: ", "編號: ")).strip()) not in ("1", "2"):
            pass
        if answer == "1":
            if text and not register(name, ssid, text):
                sys.exit(m("登録できませんでした。", "Could not save it.", "저장하지 못했습니다.", "无法保存。", "無法儲存。"))
            print(m(f"「{ssid}」を登録しました。", f"Saved {ssid}.", f"'{ssid}'을(를) 저장했습니다.", f"已保存“{ssid}”。", f"已儲存「{ssid}」。"))
            return

    signal.signal(signal.SIGHUP, signal.SIG_IGN)  # ここで SSH が切れても、裏の仕事は必ず始める
    try:
        print(m(f"「{ssid}」につないでいます (最長で数分)...", f"Connecting to {ssid} (up to a few minutes)...",
                f"'{ssid}'에 연결하는 중 (최대 몇 분)...", f"正在连接“{ssid}”（最多几分钟）...", f"正在連線「{ssid}」（最多幾分鐘）..."))
        me = f"{socket.gethostname()}.local"
        if os.environ.get("TERM") != "linux":
            print(m(f"SSH が切れても、続きは裏で動きます。だめなら元の Wi-Fi に戻します。1〜2 分待って {me} に入り直してください。",
                    f"If SSH disconnects, it goes on in the background, and goes back to the previous Wi-Fi if it fails. Log in to {me} again in 1 or 2 minutes.",
                    f"SSH가 끊겨도 뒤에서 계속됩니다. 실패하면 이전 Wi-Fi로 돌아갑니다. 1~2분 후 {me}에 다시 접속하세요.",
                    f"即使 SSH 断开，也会在后台继续。如果失败，会恢复原来的 Wi-Fi。请等待 1 到 2 分钟后重新登录 {me}。",
                    f"即使 SSH 斷線，也會在背景繼續。如果失敗，會恢復原來的 Wi-Fi。請等待 1 到 2 分鐘後重新登入 {me}。"))
        sys.stdout.flush()
    except OSError:
        pass
    start(dev, name, ssid, text)
    signal.signal(signal.SIGHUP, signal.SIG_DFL)
    if not finished():
        sys.exit(m("途中で止まりました。もう一度やり直してください。", "It stopped unexpectedly. Please try again.", "도중에 멈췄습니다. 다시 시도하세요.", "中途停止了，请重试。", "中途停止了，請重試。"))
    if not report():
        sys.exit(1)


if os.geteuid() != 0:
    os.execvp("sudo", ["sudo", os.path.realpath(__file__), *sys.argv[1:]])
if sys.argv[1:] == ["apply"]:
    apply()
elif sys.argv[1:] == ["list"]:
    print(json.dumps(page_list()))
elif sys.argv[1:] == ["join"]:
    print(json.dumps(page_join(json.load(sys.stdin))))
elif sys.argv[1:] == ["forget"]:
    for numbers in saved().values():
        for number in numbers:
            nmcli("connection", "delete", "uuid", number)
    print(json.dumps({"error": "登録した Wi-Fi を消せませんでした"} if saved() else {}))
elif sys.argv[1:]:
    sys.exit(m("kiosk wifi だけで使います", "Use kiosk wifi alone", "kiosk wifi만 입력하세요", "请只输入 kiosk wifi", "請只輸入 kiosk wifi"))
else:
    main()
EOF
}

# テレビの画面で使う設定ページ。「戻る」を 5 回続けて押すと開く
write_settings() {
  put 755 "$LIB/settings" <<'EOF'
#!/usr/bin/python3 -I
"""テレビの画面で使う設定ページ。リモコンの矢印と決定だけで操作できる

settings open     開いて、閉じられるまで動く (Ctrl+Alt+S)
settings watch    キーを見張り、「戻る」か Esc が 2 秒以内に 5 回押されたら開く。
                  決めた時刻に画面を消すのも、ここで行う。Sway から動かし続ける

設定を変える窓口はネットワークに出さない。このページを開いた Chromium とだけ、パイプで直接やり取りするので、
ほかの機器からも、キオスクで表示しているページからも使えない
"""

import contextlib
import fcntl
import glob
import json
import os
import queue
import re
import select
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import threading
import time
from importlib.machinery import SourceFileLoader
from pathlib import Path
from urllib.parse import urlsplit

LIB = "/usr/local/lib/kiosk"
PAGE = f"file://{LIB}/settings.html"
RUN = Path(os.environ["XDG_RUNTIME_DIR"])
LOCK = RUN / "kiosk-settings.lock"
UPDATE = RUN / "kiosk-update.log"
ASKED = RUN / "kiosk-screen-asked"  # ページが API で頼んだ、画面の on / off
SWAY = Path.home() / ".config/sway/config"
NIGHT = Path.home() / ".config/kiosk-night"  # 画面を消す時刻とつける時刻。例: 22:00 07:00
CLEAR = Path.home() / ".config/kiosk-clear"  # browser が次にページを開く前に、ここに書いたものを消す

PRESSES, WITHIN = 5, 2  # 「戻る」を押す回数と、その間の長さ (秒)
BACK = (1, 158)  # KEY_ESC と KEY_BACK
EV_KEY = 1
EVENT = struct.Struct("llHHi")
KEEP_WITHIN = 15  # 画面を変えた後、この秒数のうちに選ばれなければ元に戻す
AWAKE = 600  # 画面を消す時間でも、キーを押したらこの秒数はつけておく


def run(*args, text=None, wait=60):
    return subprocess.run(args, input=text, capture_output=True, text=True, timeout=wait,
                          env={**os.environ, "LC_ALL": "C.UTF-8"})


def wifi(command, want=None, wait=60):
    done = run("sudo", "-n", f"{LIB}/wifi", command, text=json.dumps(want), wait=wait)
    try:
        return json.loads(done.stdout)
    except ValueError:
        return {"error": "Wi-Fi の設定を動かせませんでした"}


def volume(way=""):
    if way in ("up", "down"):
        run(f"{LIB}/volume", way)
    words = run("wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@").stdout.split()  # 例: Volume: 0.45 [MUTED]
    return {"level": round(float(words[1]) * 100) if len(words) > 1 else None, "muted": len(words) > 2}


CHOSEN = "default.configured.audio.sink"  # 選んだ出力先。WirePlumber が microSD に書き残し、つながっていれば必ず使う


def sound():
    """音の出力先の一覧と、選んだもの (自動なら None)、いま音が出るもの"""
    try:
        things = json.loads(run("pw-dump").stdout)
    except ValueError:  # 音の仕組みが動いていない
        things = []
    devices = {thing["id"]: thing["info"]["props"] for thing in things if thing["type"].endswith(":Device")}
    outputs, chosen = {}, {}
    for thing in things:
        if thing["type"].endswith(":Metadata") and thing["props"].get("metadata.name") == "default":
            chosen = {one["key"]: one["value"].get("name") for one in thing["metadata"] if one["key"].endswith("audio.sink")}
        props = (thing.get("info") or {}).get("props") or {}
        name = props.get("node.name")
        # auto_null は、1 つもないときに WirePlumber が置く、鳴らない出力先
        if not thing["type"].endswith(":Node") or props.get("media.class") != "Audio/Sink" or name == "auto_null":
            continue
        if "hdmi" in name and "usb" not in name:
            label = "テレビ（HDMI）"
        elif "bcm2835" in name or "mailbox" in name:
            label = "イヤホン端子"  # Pi 4 まで
        else:
            label = devices.get(props.get("device.id"), {}).get("device.description") or props.get("node.description") or name
        outputs[name] = {"id": thing["id"], "name": name, "label": label}
    found = [outputs[name] for name in sorted(outputs)]
    labels = [one["label"] for one in found]
    for i, one in enumerate(found):  # 同じ名前が並ぶときは、番号で見分ける
        if labels.count(labels[i]) > 1:
            one["label"] = ["{0} {1}", labels[i], labels[:i + 1].count(labels[i])]
    return {"outputs": found, "chosen": chosen.get(CHOSEN), "now": outputs.get(chosen.get("default.audio.sink"))}


def set_sound(name):
    """音の出力先を選ぶ。空なら自動に戻す"""
    # 前に選んだものも WirePlumber は覚えていて、次の候補にする。外れている間は自動になるように、先に忘れさせる
    run("pw-metadata", "-d", "0", CHOSEN)
    if name:
        run("pw-metadata", "0", CHOSEN, json.dumps({"name": name}), "Spa:String:JSON")
    for _ in range(10):  # 切り替わるのを待つ
        time.sleep(0.2)
        now = sound()
        if now["now"] and now["chosen"] == (name or None) and name in ("", now["now"]["name"]):
            run("wpctl", "set-mute", str(now["now"]["id"]), "0")  # 前に消音したままの機器でも、選べば聞こえる
            return now
    return {"error": "変えられませんでした"}


def network():
    """いまのつながり方"""
    for row in run("nmcli", "-t", "-e", "no", "-f", "IN-USE,SIGNAL,SSID", "device", "wifi", "list", "--rescan", "no").stdout.splitlines():
        used, signal_, ssid = (row.split(":", 2) + ["", ""])[:3]
        if used == "*":
            return ["{0}（電波 {1}%）", ssid, signal_]
    kinds = run("nmcli", "-t", "-f", "TYPE,STATE", "device").stdout.splitlines()
    return "有線 LAN" if "ethernet:connected" in kinds else "つながっていません"


def night():
    """画面を消す時刻とつける時刻。使わないなら None"""
    try:
        off, on = re.fullmatch(r"(\d\d:\d\d) (\d\d:\d\d)", NIGHT.read_text().strip()).groups()
        return [off, on]
    except (OSError, AttributeError):
        return None


def set_night(times):
    if times:
        NIGHT.write_text(" ".join(times) + "\n")
    else:
        NIGHT.unlink(missing_ok=True)
    return {}


def rotation():
    found = re.search(r"^output \* .* transform (\d+)", SWAY.read_text(), re.M)
    return found[1] if found else "0"


def screen_choice():
    try:
        return (Path.home() / ".config/kiosk-screen").read_text().split()[0]
    except (OSError, IndexError):
        return "fhd"


def status():
    url = browser.read_url()
    disk = shutil.disk_usage("/")
    pages = shutil.disk_usage("/srv/public_html") if os.path.ismount("/srv/public_html") else None
    installed = time.localtime(os.path.getmtime(f"{LIB}/setup.sh"))
    chromium = run("dpkg-query", "-W", "-f", "${source:Upstream-Version}", "chromium").stdout
    return {
        # 招待リンクのような秘密を含むことがあるので、サイトの名前だけを出す
        "site": "microSD の中のページ" if url == browser.LOCAL else urlsplit(url).hostname or "file",
        "api": browser.allowed(),
        "urls": run("sudo", "-n", f"{LIB}/system", "urls").stdout.splitlines(),
        "volume": volume(),
        "sound": sound(),
        "rotate": rotation(),
        "size": screen_choice(),
        "night": night(),
        "info": [
            ["名前", f"{os.uname().nodename}.local"],
            ["ネットワーク", network()],
            ["IP アドレス", browser.local_ip() or "なし"],
            ["microSD の空き", f"{disk.free / 1e9:.0f} GB / {disk.total / 1e9:.0f} GB"],
            *([["PUBLIC_HTML の空き", f"{pages.free / 1e9:.1f} GB / {pages.total / 1e9:.0f} GB"]] if pages else []),
            ["バージョン", ["{0} に導入 / Chromium {1}", time.strftime("%Y-%m-%d", installed), chromium]],
        ],
    }


def set_url(url):
    # 引数にすると記録に残るので、キーボードから入れるときと同じ道で渡す
    done = run("sudo", "-n", f"{LIB}/url", text=url + "\n")
    if done.returncode == 0:
        return {}
    reason = done.stderr.strip().rpartition("\n")[2]
    return {"error": reason if reason and not reason.startswith("sudo:") else "変えられませんでした"}


revert = None  # 画面を試しに変えている間の、元に戻す手順
trying = threading.RLock()


def put_screen(kind, value):
    if kind == "rotate":
        run("swaymsg", f"output * transform {value}")
    else:
        run(f"{LIB}/screen", value)


def try_screen(kind, value):
    """画面を変えてみる。映らなくなっても、放っておけば元に戻る"""
    global revert
    undo_screen()
    revert = threading.Timer(KEEP_WITHIN, undo_screen)
    revert.kind, revert.value = kind, value
    revert.old = {"rotate": rotation(), "size": screen_choice()}[kind]
    revert.daemon = True
    put_screen(kind, value)
    revert.start()
    return {"seconds": KEEP_WITHIN}


def undo_screen():
    global revert
    with trying:  # 戻し終わるまで、ほかの頼みごとを待たせる
        change, revert = revert, None
        if change:
            change.cancel()
            put_screen(change.kind, change.old)
    return {}


def keep_screen():
    global revert
    with trying:
        change, revert = revert, None
    if not change:
        return {"error": "時間が過ぎたので、元に戻しました"}
    change.cancel()
    if change.kind == "rotate":
        text = re.sub(r"^(output \* mode \S+ scale 1).*$", r"\1" + ("" if change.value == "0" else f" transform {change.value}"),
                      SWAY.read_text(), flags=re.M)
        new = SWAY.with_name("config.new")
        new.write_text(text)
        new.replace(SWAY)
        system("rotate", change.value)  # 起動中とメンテナンスモードの、文字の画面
        os.sync()
    return {}


def system(*args):
    return {} if run("sudo", "-n", f"{LIB}/system", *args).returncode == 0 else {"error": "変えられませんでした"}


def update():
    """最新版に更新する。設定ページを閉じても続き、終わると再起動する"""
    with open(UPDATE, "w") as log:
        done = subprocess.run(["kiosk", "update"], stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)
    text = UPDATE.read_text()
    if done.returncode:
        reason = re.search(r"^== [^\[\n]+\[.*\n[^:]+: (.*)", text, re.M)  # setup.sh の「失敗しました」の次の行
        return {"error": reason[1] if reason else "更新できませんでした。ネットワークを確かめてください"}
    return {"latest": "\n== [" not in text}  # 1 つも進めずに終わったなら、もう最新


def latest():
    """新しい版があるか。開くのを待たせないよう、ページが後から聞く"""
    done = run("kiosk", "update", "check")
    return {"text": "確かめられません" if done.returncode else done.stdout.strip()}


def update_step():
    steps = re.findall(r"^== (\[\S+\]) (.*)", UPDATE.read_text() if UPDATE.exists() else "", re.M)
    return {"step": ["{0} {1}", *steps[-1]] if steps else ""}


def speak():
    """いまの言語と、その対訳"""
    return {"lang": browser.words.lang(), "words": browser.words.table(browser.words.WORDS)}


def set_lang(lang):
    browser.words.FILE.write_text(lang + "\n")
    here = browser.read_url() == browser.LOCAL
    if here:  # 使い方のページを、選んだ言語で開き直す
        reopen()
    return {"here": here, **speak()}


def reopen():
    """いつものページのブラウザを閉じる。見張りがすぐに開き直す"""
    run("pkill", "-TERM", "-f", "--", "--user-data-dir=[^ ]*/kiosk-chromium ")


def set_api(on):
    """開いたサイトに、API を使わせるか"""
    if on:
        browser.API.write_text("all\n")
    else:
        browser.API.unlink(missing_ok=True)
    reopen()
    return {}


def clear(what):
    """いつものページのブラウザのデータを、開き直すときに消す"""
    CLEAR.write_text(what)
    reopen()
    return {}


def site_data(clear=None):
    """サイトごとの、ブラウザに残っているデータ。調べるのも消すのも、いつものページのブラウザを動かしている browser に頼む"""
    number = time.monotonic_ns()
    new = browser.DATA_ASKED.with_suffix(".new")
    new.write_text(json.dumps({"id": number, "clear": clear, "urls": run("sudo", "-n", f"{LIB}/system", "urls").stdout.split()}))
    new.replace(browser.DATA_ASKED)
    for _ in range(300):
        time.sleep(0.1)
        with contextlib.suppress(OSError, ValueError):
            answer = json.loads(browser.DATA_ANSWER.read_text())
            if answer.pop("id") == number:
                return answer
    browser.DATA_ASKED.unlink(missing_ok=True)
    return {"error": "確かめられません"}


def reset():
    """受け取った人が最初から使えるように、入れたものを消す。名前、言語、向き、public_html の中身は変えない"""
    CLEAR.write_text("all")  # この後 URL を変えるとブラウザが開き直すので、その前に置く
    for step in (lambda: set_url("-"), lambda: system("urls", "forget"), lambda: wifi("forget")):
        if "error" in (result := step()):
            return result
    for path in (NIGHT, Path.home() / ".config/kiosk-screen", browser.API):
        path.unlink(missing_ok=True)
    set_sound("")
    run("wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", "1.0")
    time.sleep(2)  # WirePlumber が音量を書き残すのを待つ
    os.sync()
    return power("reboot")


def power(command):
    done = run("systemctl", command)
    return {} if done.returncode == 0 else {"error": "できませんでした。電源ボタンを長押しすると切れます"}


ACTIONS = {
    "speak": speak,
    "lang": set_lang,
    "status": status,
    "volume": volume,
    "sound": set_sound,
    "networks": lambda: wifi("list"),
    "join": lambda want: wifi("join", want, 400),
    "url": set_url,
    "forget": lambda number: system("urls", "forget", str(number)),
    "try": try_screen,
    "keep": keep_screen,
    "back": undo_screen,
    "night": set_night,
    "update": update,
    "step": update_step,
    "latest": latest,
    "connection": lambda: browser.line.read(),
    "api": set_api,
    "clear": clear,
    "data": site_data,
    "reset": reset,
    "reboot": lambda: power("reboot"),
    "poweroff": lambda: power("poweroff"),
}


def answer(request, answers):
    try:
        result = ACTIONS[request["do"]](*request["with"])
    except Exception as e:
        print(browser.words.m(f"設定ページ: {request['do']} に失敗しました ({type(e).__name__})", f"Settings page: {request['do']} failed ({type(e).__name__})", f"설정 페이지: {request['do']} 실패 ({type(e).__name__})", f"设置页面：{request['do']} 失败（{type(e).__name__}）", f"設定頁面：{request['do']} 失敗（{type(e).__name__}）"), flush=True)  # 中身は秘密を含みうる
        result = {"error": "うまくいきませんでした"}
    answers.put((request["id"], result))


def serve(page):
    """ページからの頼みごとを、閉じられるまで引き受ける"""
    deadline = time.monotonic() + 30
    while page.look() is None:
        if page.crashed or time.monotonic() > deadline:
            return
        page.rest(0.1)
    page.send("Runtime.enable", session=page.session)
    page.send("Runtime.addBinding", {"name": "kiosk"}, page.session)
    answers = queue.Queue()
    while not page.crashed and page.session:
        message = page.receive(0.05)
        if message and message.get("method") == "Runtime.bindingCalled":
            request = json.loads(message["params"]["payload"])
            if request["do"] == "close":
                return
            threading.Thread(target=answer, args=(request, answers), daemon=True).start()
        while not answers.empty():
            number, result = answers.get()
            page.send("Runtime.evaluate", {"expression": f"answer({number}, {json.dumps(result)})"}, page.session)


def show():
    lock = open(LOCK, "a+")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return  # もう開いている
    lock.truncate(0)
    lock.write(str(os.getpid()))
    lock.flush()
    signal.signal(signal.SIGTERM, lambda *_: sys.exit())

    # 元のページは閉じずに、別の画面 (ワークスペース) に出す
    run("swaymsg", "workspace settings")
    # 打ったパスワードなどが microSD に残らないよう、メモリの上だけで動かす
    profile = tempfile.mkdtemp(prefix="kiosk-settings-", dir=RUN)
    page = None
    try:
        page = browser.Browser(PAGE, profile)
        serve(page)
    except browser.Gone:
        pass
    finally:
        undo_screen()
        run("swaymsg", "workspace 1")
        if page:
            page.stop()
        shutil.rmtree(profile, ignore_errors=True)


def opened():
    """開いていれば、その番号"""
    with open(LOCK, "a+") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return None
        except BlockingIOError:
            lock.seek(0)
            return int(lock.read() or 0)


def sleeping(touched):
    """いま画面を消しておくか"""
    times = night()
    # 時計が合っていないと、昼に消してしまう。インターネットで合わせるまでは何もしない
    if not times or times[0] == times[1] or time.monotonic() - touched < AWAKE or not Path("/run/systemd/timesync/synchronized").exists():
        return False
    off, on = times
    now = time.strftime("%H:%M")
    return off <= now < on if off < on else now >= off or now < on


def watch():
    signal.signal(signal.SIGCHLD, signal.SIG_DFL)
    inputs, presses, before = {}, [], None
    dark, touched = False, -AWAKE
    while True:
        asked = ASKED.read_text() if ASKED.exists() else ""
        if asked == "on":
            ASKED.unlink(missing_ok=True)
            touched = time.monotonic()
        if (sleeping(touched) or asked == "off") != dark:
            dark = not dark
            run("swaymsg", f"output * power {'off' if dark else 'on'}")
            if not dark:  # 映像が切れている間に、テレビが自分で電源を切っていることがある
                subprocess.Popen(["setsid", "-f", f"{LIB}/tv"], stdout=subprocess.DEVNULL).wait()
        for path in glob.glob("/dev/input/event*"):  # 後からつないだものも見る
            if path not in inputs:
                try:
                    inputs[path] = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC)
                except OSError:
                    pass
        ready = select.select(list(inputs.values()), [], [], 5)[0]
        for path, fd in list(inputs.items()):
            if fd not in ready:
                continue
            try:
                data = os.read(fd, EVENT.size * 64)
            except OSError:  # 抜かれた
                data = b""
            if not data:
                os.close(inputs.pop(path))
                continue
            for seconds, micro, kind, key, value in EVENT.iter_unpack(data):
                if kind != EV_KEY or value != 1:  # 押し続けたときのくり返しは数えない
                    continue
                touched = time.monotonic()
                if ASKED.exists():  # API で消した画面も、キーを押したらつける
                    ASKED.unlink(missing_ok=True)
                    dark = True
                now = seconds + micro / 1e6
                presses = [t for t in presses if 0 <= now - t <= WITHIN] + [now] if key in BACK else []
                if len(presses) == 1:
                    before = opened()
                if len(presses) < PRESSES:
                    continue
                presses = []
                pid = opened()
                if pid is None and before is None:
                    subprocess.Popen(["setsid", "-f", os.path.realpath(__file__), "open"]).wait()
                elif pid and pid == before:  # 5 回戻っても閉じないのは、固まっているとき
                    os.kill(pid, signal.SIGTERM)


if __name__ == "__main__":
    if sys.argv[1:] == ["watch"]:
        watch()
    elif sys.argv[1:] == ["open"]:
        sys.dont_write_bytecode = True
        browser = SourceFileLoader("browser", f"{LIB}/browser").load_module()
        show()
    else:
        sys.exit(__doc__.strip())
EOF

  put 644 "$LIB/settings.html" <<'EOF'
<!doctype html>
<html lang="ja">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width">
<title>設定</title>
<style>
  * { box-sizing: border-box; margin: 0 }
  body { height: 100vh; padding: 5vmin 6vmin; display: flex; flex-direction: column; gap: 3vmin; background: #10151c; color: #e8ecf1; font: 2.9vmin/1.5 sans-serif; overflow: hidden }
  h1 { font-size: 4.6vmin; line-height: 1.3; overflow-wrap: anywhere }
  #note { color: #a9b4c2; min-height: 1.5em; white-space: pre-line }
  #note.bad { color: #ff9d8a }
  main { flex: 1; min-height: 0; display: flex; gap: 4vmin }
  @media (orientation: portrait) { main { flex-direction: column } }
  .list { flex: 1.2; min-height: 0; overflow: hidden; display: flex; flex-direction: column; gap: 1.4vmin; padding: .6vmin }
  button { font: inherit; color: inherit; background: #1b232e; border: 0; border-radius: 1.2vmin; padding: 1.5vmin 2.6vmin; outline: none }
  button:focus { background: #fff; color: #000 }
  .list button { flex: none; display: flex; justify-content: space-between; gap: 3vmin; text-align: left }
  .list span { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: pre }
  .list span + span { color: #9fe0ff; flex: none; max-width: 72% }
  .list button:focus span + span { color: #24506b }
  dl { flex: 1; align-self: flex-start; background: #1b232e; border-radius: 1.6vmin; padding: 2vmin 3.2vmin; min-width: 0; font-size: 2.7vmin; line-height: 1.4 }
  @media (orientation: portrait) { dl { flex: none; align-self: stretch } }
  dt { color: #ffd479; font-size: 2.2vmin }
  dd { margin-bottom: .8vmin; overflow-wrap: anywhere }
  dd:has(+ dd) { margin-bottom: 0 }
  .type { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 1.2vmin }
  output { display: block; background: #000; border-radius: 1vmin; padding: 1.4vmin 2vmin; margin-bottom: 1vmin; font: 3.6vmin/1.4 monospace; min-height: 1.4em; overflow-wrap: anywhere; white-space: pre-wrap }
  output::after { content: "|"; color: #ffd479 }
  .row { display: flex; gap: 1.2vmin }
  .row button { flex: 1 1 0; min-width: 0; padding: 1.3vmin 0; text-align: center; white-space: nowrap }
</style>
<h1></h1>
<p id="note"></p>
<main></main>
<script>
const $ = q => document.querySelector(q);
const waiting = new Map();
let number = 0, back, typed, newest, words = {};

// 頼みごとはパイプを通して settings に届き、返事は answer で戻る
const ask = (what, ...args) => new Promise(done => {
  waiting.set(++number, done);
  kiosk(JSON.stringify({ id: number, do: what, with: args }));
});
const answer = (id, result) => { waiting.get(id)?.(result); waiting.delete(id); };
const close = () => ask("close");

// 日本語の文から、いまの言語の文を引く。["{0} 秒で…", 5] のように、入れるものを続けてもよい
const t = text => Array.isArray(text) ? t(text[0]).replace(/\{(\d)\}/g, (_, i) => t(text[+i + 1])) : words[text] || String(text);
const speak = r => { words = r.words; document.documentElement.lang = r.lang; };

const el = (tag, text, more) => Object.assign(document.createElement(tag), { textContent: t(text) }, more);
const note = (text = "", bad) => { $("#note").textContent = t(text); $("#note").className = bad ? "bad" : ""; };

function screen(title, goBack, ...parts) {
  $("h1").textContent = t(title);
  note();
  back = goBack;
  typed = null;
  $("main").replaceChildren(...parts);
}

// items: [左の文字, 右の文字, 決定したとき, 左右で変えるとき]。null は飛ばす
function list(items) {
  const box = el("div", "", { className: "list" });
  for (const item of items.filter(Boolean)) {
    const [name, value, act, change] = item;
    const button = el("button", "", { onclick: act || null });
    button.append(el("span", name), el("span", value || ""));
    button.change = change;
    box.append(button);
  }
  return box;
}

const level = v => v.level === null ? "使えません" : v.muted ? ["◀ 消音中 {0}% ▶", v.level] : `◀ ${v.level}% ▶`;

const TURNS = { 0: "横", 90: "縦", 180: "横（上下が逆）", 270: "縦（上下が逆）" };
const SIZES = { fhd: "フル HD", "4k": "4K" };

async function home(message = "", bad, focus = 1) {
  screen("設定", close, el("p", "調べています…"));
  const mine = $("main").firstChild;
  const s = await ask("status");
  if (!mine.isConnected) return;
  const info = el("dl", "");
  for (const [name, value] of s.info || []) info.append(el("dt", name), el("dd", value));
  const version = el("dd", newest || "確かめています…");
  info.append(el("dt", "更新"), version);
  const health = el("dd", "測っています…"), speed = el("dd", "");
  info.children[3]?.after(el("dt", "つながりの調子"), health, speed); // ネットワークの次
  watch(health, speed);
  newest || ask("latest").then(r => version.textContent = t(newest = r.text || r.error));
  const change = async way => {
    const v = await ask("volume", way);
    if (button.isConnected) button.lastChild.textContent = t(level(v));
  };
  const menu = list([
    ["← 閉じて元の画面に戻る", "", close],
    ["Wi-Fi", "選ぶ", networks],
    ["開くページ", s.site, () => site(s)],
    ["音量", s.volume ? level(s.volume) : "", null, change],
    ["音の出力先", output(s.sound), () => outputs(s.sound)],
    ["画面", ["{0}・{1}", TURNS[s.rotate], SIZES[s.size]], () => display(s)],
    ["本体", "更新・再起動・電源・データ", () => machine(s)],
    ["言語 / Language", LANGS[document.documentElement.lang], languages],
  ]);
  if (s.error) return screen("設定", close, menu), note(s.error, true), menu.firstChild.focus();
  const button = menu.children[3];
  screen("設定", close, menu, info);
  note(message || "矢印で選び、決定で開きます。「戻る」で 1 つ前に戻ります。", bad);
  menu.children[focus].focus();
}

const output = s => !s?.now ? "使えません" : s.now.name === s.chosen ? s.now.label : ["{0}・{1}", "自動", s.now.label];

// 音の出力先。マイクのイヤホン端子のような、聞こえないものが自動で選ばれたときに変える
function outputs(s, error) {
  const up = () => home("", false, 4);
  const choose = name => async () => {
    const r = await ask("sound", name);
    if (r.error) outputs((await ask("status")).sound, r.error); else outputs(r);
  };
  const rows = [{ name: null, label: "自動" }, ...(s?.outputs || [])];
  const menu = list([["← 戻る", "", up], ...rows.map(o => [o.label, o.name === s?.chosen ? "いまここ" : "", choose(o.name || "")])]);
  screen("音の出力先", up, menu);
  const lost = s?.chosen && !rows.some(o => o.name === s.chosen);
  note(error || (!s?.now ? "音の出力先がありません" : lost ? ["選んだ機器がつながっていないので、いまは「{0}」から出ます。\nつなぐと、選んだ機器に戻ります。", s.now.label]
    : ["いまは「{0}」から出ます。", s.now.label]), !!error);
  menu.children[1 + Math.max(0, rows.findIndex(o => o.name === s?.chosen))].focus();
}

const STATES = { good: "良好", weak: "Wi-Fi の電波が弱い", unstable: "ルーターとの間が不安定", busy: "この端末の通信で混んでいる",
  internet: "ルーターより先が不安定", offline: "つながっていません", measuring: "測っています…" };

// つながりの調子。この画面を出している間だけ、測り続ける
async function watch(health, speed) {
  const trip = r => r && r.latency !== null ? ["{0} ms（最大 {1}）", Math.round(r.latency), Math.round(r.worst)] : "返事なし";
  do {
    const r = await ask("connection");
    if (r.error) return health.textContent = t(r.error);
    health.textContent = t(r.wifi ? ["{0}（電波 {1} dBm）", STATES[r.state], r.wifi.strength] : STATES[r.state]);
    speed.textContent = r.router || r.internet ? t(["ルーター {0} / 外 {1}", trip(r.router), trip(r.internet)]) : "";
    await new Promise(done => setTimeout(done, 2000));
  } while (health.isConnected);
}

const LANGS = { ja: "日本語", en: "English", ko: "한국어", "zh-Hans": "简体中文", "zh-Hant": "繁體中文" };

function languages() {
  const up = () => home("", false, 7);
  const now = document.documentElement.lang;
  const menu = list([["← 戻る", "", up], ...Object.entries(LANGS).map(([lang, name]) => [name, lang === now ? "いまここ" : "", async () => {
    const r = await ask("lang", lang);
    if (r.error) return note(r.error, true);
    speak(r);
    home(r.here ? "言語を変えました。" : "言語を変えました。表示しているサイトには、次に開いたときから伝わります。", false, 7);
  }])]);
  screen("言語 / Language", up, menu);
  menu.children[1 + Object.keys(LANGS).indexOf(now)].focus();
}

// 画面の設定。変えた後は、見えているかを聞く
function display(s, focus = 1) {
  const up = () => home("", false, 5);
  const again = async at => display(await ask("status"), at);
  const choose = (title, kind, choices, at) => () => {
    const from = () => display(s, at);
    const menu = list([["← 戻る", "", from], ...Object.entries(choices).map(([value, name]) =>
      [name, value === s[kind] ? "いまここ" : "", async () => { if (value === s[kind]) from(); else { await ask("try", kind, value); check(() => again(at)); } }])]);
    screen(title, from, menu);
    menu.children[1 + Math.max(0, [...menu.children].slice(1).findIndex(b => b.lastChild.textContent))].focus();
  };
  const menu = list([
    ["← 戻る", "", up],
    ["向き", TURNS[s.rotate], choose("画面の向き", "rotate", TURNS, 1)],
    ["解像度", SIZES[s.size], choose("解像度", "size", { fhd: "フル HD（標準）", "4k": "4K（対応する画面だけ）" }, 2)],
    ["夜に画面を消す", s.night ? ["{0} から {1} まで", ...s.night] : "しない", () => dark(s.night, () => again(3))],
  ]);
  screen("画面", up, menu);
  note("変えた後に映らなくなっても、15 秒で元に戻ります。");
  menu.children[focus].focus();
}

function check(next) {
  let left = 15;
  const stop = what => async () => { clearInterval(timer); const r = await ask(what); await next(); if (r.error) note(r.error, true); };
  const menu = list([["このままにする", "", stop("keep")], ["元に戻す", "", stop("back")]]);
  screen("見えていますか？", stop("back"), menu);
  const count = () => note(["{0} 秒で元に戻ります。", left]);
  const timer = setInterval(() => { if (--left > 0) count(); else stop("back")(); }, 1000);
  count();
  menu.firstChild.focus();
}

function dark(times, up) {
  let on = !!times;
  times = times ? [...times] : ["22:00", "07:00"];
  const save = () => { ask("night", on ? times : null); draw(); };
  const shift = i => way => {
    const [h, m] = times[i].split(":").map(Number), t = (h * 60 + m + (way === "up" ? 15 : 1425)) % 1440;
    times[i] = `${String(Math.floor(t / 60)).padStart(2, "0")}:${String(t % 60).padStart(2, "0")}`;
    save();
  };
  const toggle = () => { on = !on; save(); };
  const menu = list([["← 戻る", "", up], ["夜に画面を消す", " ", toggle, toggle], ["消す時刻", " ", null, shift(0)], ["つける時刻", " ", null, shift(1)]]);
  const draw = () => {
    menu.children[1].lastChild.textContent = t(on ? "◀ する ▶" : "◀ しない ▶");
    times.forEach((t, i) => { menu.children[2 + i].lastChild.textContent = `◀ ${t} ▶`; menu.children[2 + i].hidden = !on; });
  };
  draw();
  screen("夜に画面を消す", up, menu);
  note(["左右で変えます。いまの時刻は {0} です。\n消えている間も、キーを押すと 10 分つきます。", new Date().toTimeString().slice(0, 5)]);
  menu.children[1].focus();
}

function machine(s, focus = 1) {
  const up = () => home("", false, 6);
  const here = at => () => machine(s, at);
  const menu = list([
    ["← 戻る", "", up],
    ["最新版に更新する", newest || "", () => sure("最新版に更新しますか？", "更新する", "キオスクと Chromium を新しくします。数分かかり、終わると自動で再起動します。URL や Wi-Fi はそのままです。", here(1), update)],
    ["再起動する", "", () => sure("再起動しますか？", "再起動する", "", here(2), () => power("reboot", "再起動しています…", here(2)))],
    ["電源を切る", "", () => sure("電源を切りますか？", "電源を切る", "", here(3), () => power("poweroff", "電源を切っています…", here(3)))],
    ["ブラウザのデータを消す", "", () => data(here(4))],
    ["出荷時の状態に戻す", "", () => sure("出荷時の状態に戻しますか？", "消して再起動する",
      "消えるもの: 開くページの URL、登録した Wi-Fi、ページのログイン状態、解像度・夜の設定・音の設定\n残るもの: 名前、言語、画面の向き、public_html の中身\n消したものは、元に戻せません。", here(5),
      () => power("reset", "消しています…", here(5)))],
  ]);
  screen("本体", up, menu);
  menu.children[focus].focus();
}

// ページの表示がおかしいときや、ログインをやり直したいとき
function data(up) {
  const back = () => data(up);
  const clear = what => async () => { await ask("clear", what); close(); };
  const menu = list([
    ["← 戻る", "", up],
    ["キャッシュだけ消す", "ログインは残る", clear("cache")],
    ["サイトを選んで消す", "大きさも見る", () => sites(back)],
    ["全部消す", "ログインも消える", () => sure("ブラウザのデータを全部消しますか？", "全部消す",
      "消えるもの: キャッシュ、Cookie、ログイン状態、ページが端末に保存したデータ\n残るもの: 開くページの URL、Wi-Fi、画面などの設定\n消したものは、元に戻せません。", back, clear("all"))],
  ]);
  screen("ブラウザのデータを消す", up, menu);
  note("古い表示が直らないときは「キャッシュだけ消す」を選びます。消した後、ページを開き直します。");
  menu.children[1].focus();
}

const bytes = n => n < 1e3 ? `${n} B` : n < 1e6 ? `${Math.round(n / 1e3)} KB` : n < 1e9 ? `${(n / 1e6).toFixed(1)} MB` : `${(n / 1e9).toFixed(1)} GB`;

// ブラウザにデータが残っているサイトの一覧
async function sites(up, clear) {
  screen("サイトを選んで消す", up, list([["← 戻る", "", up]]));
  const mine = $("main").firstChild;
  note(clear ? "消しています…" : "調べています…");
  mine.firstChild.focus();
  const r = await ask("data", ...(clear ? [clear] : []));
  if (!mine.isConnected) return;
  if (r.error) return note(r.error, true);
  const name = site => site === "http://localhost:8080" ? "microSD の中のページ" : site.replace("https://", "");
  const again = () => sites(up);
  for (const [site, size] of r.sites) mine.append(...list([[name(site), bytes(size), () => sure("このサイトのデータを消しますか？", "このサイトのデータを消す",
    ["{0}（{1}）\n消えるもの: ログイン状態、Cookie、ページが端末に保存したデータ\n残るもの: ほかのサイトのデータ、microSD の public_html に入れたファイル\n消したものは、元に戻せません。いつものページを開き直します。", name(site), bytes(size)],
    again, () => sites(up, site))]]).children);
  note(clear ? "消しました。" : r.sites.length ? "大きい順です。選ぶと、そのサイトのデータだけを消せます。\n画像などのキャッシュは、サイトごとに分けられないので入っていません。" : "データが残っているサイトはありません。");
  (mine.children[1] || mine.firstChild).focus();
}

async function power(what, title, up) {
  screen(title, () => {});
  const r = await ask(what);
  if (r.error) { up(); note(r.error, true); }
}

async function update() {
  screen("更新しています…", () => {});
  note("最新版を確かめています");
  const poll = setInterval(async () => { const r = await ask("step"); last = performance.now(); if (r.step) note(["{0}\n電源を切らずにお待ちください。終わると再起動します。", r.step]); }, 2000);
  const r = await ask("update");
  clearInterval(poll);
  if (r.error || r.latest) home(r.error || "すでに最新です。", !!r.error, 6); else screen("再起動しています…", () => {});
}

function sure(title, yes, text, no, act) {
  const menu = list([["やめる", "", no], [yes, "", act]]);
  screen(title, no, menu);
  note(text);
  menu.firstChild.focus();
}

function site(s) {
  const up = () => home("", false, 2);
  const save = async url => {
    note("変えています…");
    const r = await ask("url", url);
    if (r.error) note(r.error, true); else close();
  };
  const menu = list([
    ["← 戻る", "", up],
    ["URL を入れる", "", () => keyboard("開くページの URL", "https://", () => site(s), save, ["www.", ".com", ".jp", "https://"])],
    ["microSD の中のページを開く", "", () => save("-")],
    ["開いたサイトに本体の情報と操作を許可", s.api ? "する" : "しない", api],
    ...s.urls.map((url, i) => [url, "", () => old(url, i + 1)]),
  ]);
  screen("開くページ", up, menu);
  note(s.urls.length ? "前に開いていたページも選べます。" : "microSD の中のページは、public_html に置いたものです。");
  menu.children[1].focus();

  function api() {
    const set = on => async () => { await ask("api", on); close(); };
    if (s.api) sure("本体の情報と操作の許可をやめますか？", "許可をやめる", "いつものページを開き直します。", () => site(s), set(false));
    else sure("本体の情報と操作を、開いたサイトに許可しますか？", "許可する", "使えるのは、画面に開いているサイトです。URL を変えても、許可したままです。\n見られるもの: 機種、言語、温度、空き容量、つながり方と調子、サイトごとに違う端末の番号\n変えられるもの: 画面のオン・オフ、音量\n端末と Wi-Fi の名前、microSD に入れたファイルは見せません。許可すると、ページを開き直します。", () => site(s), set(true));
  }

  function old(url, number) {
    const choices = list([
      ["← 戻る", "", () => site(s)],
      ["このページを開く", "", () => save(`back ${number}`)],
      ["一覧から消す", "", async () => { await ask("forget", number); site(await ask("status")); }],
    ]);
    screen(url, () => site(s), choices);
    choices.children[1].focus();
  }
}

const strength = n => n >= 70 ? "強" : n >= 40 ? "中" : "弱";

async function networks() {
  const up = () => home();
  screen("Wi-Fi", up);
  note("探しています…");
  const mine = back;
  const r = await ask("networks");
  if (back !== mine) return;
  if (r.error) return home(r.error, true);
  const menu = list([
    ["← 戻る", "", up],
    ...r.networks.map(n => [n.ssid, [n.used ? "いまここ・電波 {0}" : n.saved ? "登録済み・電波 {0}" : "電波 {0}", strength(n.signal)], () => pick(n)]),
    ["ここにない名前を入れる", "", other],
    ["もう一度探す", "", networks],
  ]);
  screen("Wi-Fi", up, menu);
  note(r.networks.length ? "つなぐ Wi-Fi を選んでください。" : "Wi-Fi が見つかりません。");
  menu.children[1].focus();
}

function pick(n) {
  if (n.kind === "eap") return note("ユーザー名を入れる Wi-Fi（会社や学校向け）には、ここではつなげません。", true);
  if (n.kind === "open" || !n.saved) return n.kind === "open" ? join({ ...n, password: "" }) : password(n);
  const menu = list([
    ["← 戻る", "", networks],
    ["前のパスワードでつなぐ", "", () => join({ ...n, password: null })],
    ["パスワードを入れ直す", "", () => password(n)],
  ]);
  screen(n.ssid, networks, menu);
  menu.children[1].focus();
}

function password(n) {
  keyboard(["「{0}」のパスワード", n.ssid], "", networks, text => {
    if (n.hidden && !text) return join({ ...n, kind: "open", password: "" });
    if (n.kind === "sae" ? !text : !(text.length >= 8 && text.length <= 63 || /^[0-9a-f]{64}$/i.test(text)))
      return note(["長さが合いません（{0} 文字）。8 文字から 63 文字のはずです。", text.length], true);
    join({ ...n, password: text });
  });
  note(n.hidden ? "パスワードがない Wi-Fi なら、空のまま「決定」を押します。" : "打ち間違いに気づけるように、そのまま表示します。");
}

function other() {
  keyboard("Wi-Fi の名前", "", networks, text => {
    if (!text || text.length > 32) return note("名前の長さが合いません。", true);
    password({ ssid: text, kind: "psk", hidden: true });
  });
}

async function join(n) {
  screen(["「{0}」につないでいます…", n.ssid], () => {});
  note("数分かかることがあります。つながらなければ、元の Wi-Fi に戻します。");
  const r = await ask("join", { ssid: n.ssid, kind: n.kind, password: n.password, hidden: !!n.hidden });
  if (r.ok) return home(["「{0}」につながりました。次からは自動でつながります。", n.ssid], false, 0);
  const menu = list([
    ["← 戻る", "", networks],
    n.kind !== "open" && ["パスワードを入れ直す", "", () => password(n)],
    ["もう一度つなぐ", "", () => join(n)],
  ]);
  screen("つながりませんでした", networks, menu);
  note(r.error || (r.back ? "パスワードと電波を確かめてください。元の Wi-Fi に戻しました。" : "パスワードと電波を確かめてください。"), true);
  menu.children[1].focus();
}

const LETTERS = ["1234567890", "qwertyuiop", "asdfghjkl-", "zxcvbnm._/"];
const SYMBOLS = ["!\"#$%&'()*", "+,-./:;<=>", "?@[\\]^_`{|", "}~"];

function keyboard(title, text, goBack, done, extra = []) {
  const box = el("div", "", { className: "type" });
  const show = el("output", text);
  const keys = el("div", "", { className: "type" });
  let shift = false, symbols = false, ok;
  const set = value => { show.textContent = value; note(); };
  const draw = focus => {
    const row = (...buttons) => { const r = el("div", "", { className: "row" }); r.append(...buttons); return r; };
    const key = (label, act) => el("button", label, { onclick: act });
    const add = label => key(label, () => set(show.textContent + label));
    ok = key("決定", () => done(show.textContent));
    keys.replaceChildren(
      ...(symbols ? SYMBOLS : LETTERS).map(line => row(...[...(shift && !symbols ? line.toUpperCase() : line)].map(add))),
      ...(extra.length ? [row(...extra.map(add))] : []),
      row(
        key(shift ? "小文字" : "大文字", () => { shift = !shift; symbols = false; draw("大小"); }),
        key(symbols ? "英数字" : "記号", () => { symbols = !symbols; draw("記号"); }),
        key("空白", () => set(show.textContent + " ")),
        key("1 字消す", () => set(show.textContent.slice(0, -1))),
        ok,
      ),
      row(key("← やめる", goBack)),
    );
    const last = keys.children[keys.children.length - 2];
    (focus === "大小" ? last.children[0] : focus === "記号" ? last.children[1] : keys.querySelector("button")).focus();
  };
  box.append(show, keys);
  screen(title, goBack, box);
  // つないだキーボードでも打てる。打ったら「決定」に移るので、Enter で済む
  typed = key => {
    set(key === "Backspace" ? show.textContent.slice(0, -1) : show.textContent + key);
    ok.focus();
  };
  draw();
}

function move(key) {
  const now = document.activeElement, all = [...document.querySelectorAll("button")];
  if (!all.includes(now)) return all[0]?.focus();
  const middle = b => { const r = b.getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2, r.height / 2]; };
  const [x, y, half] = middle(now), sideways = key === "ArrowLeft" || key === "ArrowRight";
  const sign = key === "ArrowLeft" || key === "ArrowUp" ? -1 : 1;
  let best, least = Infinity;
  for (const b of all) {
    const [bx, by] = middle(b), dx = bx - x, dy = by - y;
    if (sideways ? Math.abs(dy) > half || dx * sign <= 1 : dy * sign <= half) continue;
    const far = sideways ? Math.abs(dx) : Math.abs(dy) * 100 + Math.abs(dx);
    if (far < least) [best, least] = [b, far];
  }
  best?.focus();
  best?.scrollIntoView({ block: "nearest" });
}

const opened = performance.now();
let last = opened;
addEventListener("keydown", e => {
  last = performance.now();
  if (["Escape", "BrowserBack", "GoBack"].includes(e.key)) {
    e.preventDefault();
    // 開くために連打した「戻る」の残りで、すぐ閉じないようにする
    if (!e.repeat && last - opened > 1500) back?.();
  } else if (e.key.startsWith("Arrow")) {
    e.preventDefault();
    const change = document.activeElement?.change, way = { ArrowLeft: "down", ArrowRight: "up" }[e.key];
    if (change && way) change(way); else move(e.key);
  } else if (e.key === "Enter") {
    if (e.repeat) e.preventDefault(); // 長押しで続けて決定しない
  } else if (typed && !e.ctrlKey && !e.altKey && !e.metaKey && (e.key === "Backspace" || /^[ -~]$/.test(e.key))) {
    e.preventDefault();
    typed(e.key);
  }
});
addEventListener("pointerdown", () => last = performance.now());

// 5 分さわらなければ、元の画面に戻る
setInterval(() => { if (performance.now() - last > 300000) close(); }, 5000);
const ready = setInterval(() => { if (window.kiosk) { clearInterval(ready); ask("speak").then(r => { if (!r.error) speak(r); home(); }); } }, 50);
</script>
EOF

  # 設定ページから、管理者の権限で変えるもの
  put 755 "$LIB/system" <<'EOF'
#!/bin/bash
# system rotate 90       起動中の文字の画面の向きを変える
# system size HDMI-A-1 1280x720@60   起動中の画面の大きさを変える
# system urls            前に開いていた URL を出す
# system urls forget 2   2 番目の URL を忘れる。番号がなければ全部
set -e

# 起動のときに読まれる 1 行を変える。途中で電源が切れても起動できなくならないよう、書き終えてから入れ替える
cmdline() {
  local file=/boot/firmware/cmdline.txt
  grep -q root= "$file"
  sed -E "1s/$1/g" "$file" >"$file.kiosk-new"
  sync
  mv "$file.kiosk-new" "$file"
  sync
}

case "$1 $2" in
  "urls ") cat /var/lib/kiosk/urls 2>/dev/null || true ;;
  "urls forget")
    if [[ ${3:-} =~ ^[1-5]$ ]]; then sed -i "$3d" /var/lib/kiosk/urls; else rm -f /var/lib/kiosk/urls; fi
    ;;
  "rotate 0" | "rotate 90" | "rotate 180" | "rotate 270")
    turn=$(((360 - $2) % 360)) # カーネルは Sway と回る向きが逆
    [ "$turn" = 0 ] && turn="" || turn=",rotate=$turn"
    cmdline "(video=HDMI-A-[12]:[0-9]+x[0-9]+@[0-9]+)(,rotate=[0-9]+)?/\1$turn"
    ;;
  "size HDMI-A-1" | "size HDMI-A-2")
    [[ ${3:-} =~ ^[0-9]{3,4}x[0-9]{3,4}@[0-9]{2,3}$ ]]
    cmdline "(video=$2:)[0-9]+x[0-9]+@[0-9]+/\1$3"
    ;;
  *) exit 1 ;;
esac
EOF

  # sudo にパスワードが要る端末でも、設定ページから変えられるように。使えるのは、ここに書いた呼び方だけ
  put 440 /etc/sudoers.d/kiosk <<EOF
$(id -un) ALL=(root) NOPASSWD: $LIB/url "", $LIB/wifi list, $LIB/wifi join, $LIB/wifi forget, $LIB/system
EOF
}

# microSD を複製しても、端末ごとに違う名前と鍵にする
write_identity() {
  put 755 "$LIB/identity" <<'EOF'
#!/bin/bash
# 起動のたびに動く。microSD を複製したり挿し替えたりして、前と違うラズパイで起動したら、
# 名前、SSH の鍵、端末の識別番号を新しくして、1 回だけ再起動する

. /usr/local/lib/kiosk/say
SEEN=/var/lib/kiosk/serial # 前に起動したラズパイの番号
umask 077

me=$(tr -d '\0' 2>/dev/null </proc/device-tree/serial-number)
[[ $me =~ ^[0-9a-f]{8,}$ ]] || { m "本体の番号を読めないので、何も変えません" "Could not read the serial number. Nothing was changed" "본체 번호를 읽을 수 없어 아무것도 바꾸지 않습니다" "无法读取本机编号，未做任何更改" "無法讀取本機編號，未做任何變更"; exit 0; }
before=$(cat $SEEN 2>/dev/null)
[ "$before" != "$me" ] || exit 0

if [ -n "$before" ]; then # 空なら、導入して最初の起動。番号を控えるだけでよい
  case "$(cat /etc/hostname)" in
    # 自分で付けた名前は変えない。途中で電源が切れてやり直すときは、もう新しい名前になっている
    raspberrypi | "kiosk-${before: -6}" | "kiosk-${me: -6}")
      echo "kiosk-${me: -6}" >/etc/hostname
      sed -i "s/^127\.0\.1\.1.*/127.0.1.1\tkiosk-${me: -6}/" /etc/hosts
      ;;
  esac
  rm -f /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub /var/lib/NetworkManager/secret_key
  ssh-keygen -A || exit 1
  tr -d - </proc/sys/kernel/random/uuid >/etc/machine-id
  sync
fi

# 全部済んでから控える。途中で電源が切れたら、次の起動でやり直す
mkdir -p "${SEEN%/*}"
echo "$me" >$SEEN.new
sync
mv $SEEN.new $SEEN
sync
[ "$(cat $SEEN)" = "$me" ] || exit 1 # 書けていないのに再起動を繰り返さないように

if [ -n "$before" ]; then
  m "前と違うラズパイなので、名前と鍵を新しくしました: $(cat /etc/hostname)" "This is a different Raspberry Pi, so it has a new name and new keys: $(cat /etc/hostname)" "이전과 다른 라즈베리 파이이므로 이름과 키를 새로 만들었습니다: $(cat /etc/hostname)" "这是另一台树莓派，已更新名称和密钥：$(cat /etc/hostname)" "這是另一台樹莓派，已更新名稱和金鑰：$(cat /etc/hostname)"
  systemctl --no-block reboot
  sleep 60 # 再起動が始まるまで、ほかのサービスを始めさせない
fi
EOF
  # 名前と鍵を使うものより先に動かす
  put 644 /etc/systemd/system/kiosk-identity.service <<'EOF'
[Unit]
Description=Give this Raspberry Pi its own name and keys
Wants=network-pre.target
Before=network-pre.target NetworkManager.service avahi-daemon.service ssh.service

[Service]
Type=oneshot
ExecStart=/usr/local/lib/kiosk/identity

[Install]
WantedBy=multi-user.target
EOF
}

write_user_files() {
  local transform=""
  [ "$1" = 0 ] || transform=" transform $1"

  mkdir -p ~/.config/sway ~/.config/wireplumber/wireplumber.conf.d

  touch ~/.config/sway/outputs
  cat >~/.config/sway/config <<EOF
seat seat0 hide_cursor 3000

# 初めての画面はフル HD。出せないなら、screen がその画面に合わせて直し、次の起動のために outputs に書いておく
output * mode 1920x1080 scale 1$transform
include ~/.config/sway/outputs
exec systemd-cat -t kiosk /usr/local/lib/kiosk/screen watch

# Ctrl+Alt+F2 などで、文字の画面に切り替わらないようにする
input type:keyboard xkb_options srvrkeys:none

# 電源ボタン。ページがキーを独り占めしていても効くようにする
bindsym --inhibited --no-repeat XF86PowerOff exec /usr/local/lib/kiosk/power

# 音量キー。押し続けると続けて変わる
bindsym --inhibited XF86AudioRaiseVolume exec systemd-cat -t kiosk /usr/local/lib/kiosk/volume up
bindsym --inhibited XF86AudioLowerVolume exec systemd-cat -t kiosk /usr/local/lib/kiosk/volume down
bindsym --inhibited --no-repeat XF86AudioMute exec systemd-cat -t kiosk /usr/local/lib/kiosk/volume mute
exec systemd-cat -t kiosk /usr/local/lib/kiosk/volume show

# 設定ページは別の画面に出し、いつものページは裏で開いたままにする
assign [app_id="kiosk_settings"] workspace settings
assign [app_id="^chrome-(?!.*kiosk_settings)"] workspace 1
bindsym --inhibited --no-repeat Ctrl+Mod1+s exec systemd-cat -t kiosk /usr/local/lib/kiosk/settings open
exec systemd-cat -t kiosk /usr/local/lib/kiosk/settings watch

exec systemd-cat -t kiosk /usr/local/lib/kiosk/browser
EOF

  # はじめてつないだスピーカーやテレビは、最大の音量から始める。変えた後の音量は WirePlumber が覚える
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
  (/usr/local/lib/kiosk/maintenance &)

  while [ ! -e "$XDG_RUNTIME_DIR/kiosk-maintenance" ]; do
    systemd-cat -t kiosk-sway sway
    sleep 1
  done
  echo "Maintenance mode. Type 'kiosk wifi' to set up Wi-Fi, 'exit' to go back to the kiosk."
  while read -r -s -t 0.5 -n 1; do :; done # 押し続けた Esc を読み捨てる
  stty echo
fi
EOF
}

write_system_files() {
  # 専用の領域 (exFAT) には持ち主の区別がなく、そのままでは root しか書けない。中のページが API で書けるように、この利用者のものにする
  sudo sed -i -E "s|^(\S+\s+/srv/public_html\s+exfat\s+defaults,nofail,noatime)(\s)|\1,uid=$(id -u),gid=$(id -g)\2|" /etc/fstab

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

  # 英数字は Liberation Sans にする。標準の DejaVu Sans には白黒の顔文字が入っていて、カラーの絵文字より先に使われる
  local generic font tag region
  {
    echo '<?xml version="1.0"?>'
    echo '<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">'
    echo '<fontconfig>'
    echo '<alias><family>sans-serif</family><prefer><family>Liberation Sans</family></prefer></alias>'
    # 同じ漢字でも、言語ごとの字の形で出す
    while read -r generic font; do
      while read -r tag region; do
        echo "<match target=\"pattern\"><test name=\"lang\"><string>$tag</string></test><test name=\"family\"><string>$generic</string></test><edit name=\"family\" mode=\"prepend\" binding=\"strong\"><string>$font $region</string></edit></match>"
      done < <(printf '%s\n' "ja JP" "ko KR" "zh-cn SC" "zh-tw TC" "zh-hk HK")
    done < <(printf '%s\n' "sans-serif Noto Sans CJK" "serif Noto Serif CJK")
    echo '</fontconfig>'
  } | put 644 /etc/fonts/conf.d/50-kiosk.conf
  sudo fc-cache

  # Wi-Fi の省電力は、通信の遅れと途切れのもとになる
  put 644 /etc/NetworkManager/conf.d/50-kiosk-wifi.conf <<'EOF'
[connection]
wifi.powersave = 2
EOF

  # 電源キーですぐに切れないようにする (代わりに $LIB/power が確認し、1.5 秒の長押しで切る)。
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
}

# cmdline.txt のうち、この設定が扱う単語
OURS='^(video=HDMI-A-[12]:.*|fbcon=rotate:.*|quiet|loglevel=.*|consoleblank=.*)$'

# cmdline.txt は 1 行だけのファイル。自分が扱う単語を取り除いてから、引数の単語を足す
# 起動中の画面の大きさ。フル HD を出せない画面では screen が書き換えるので、それを引き継ぐ
boot_size() {
  local size
  size=$(sed -nE "1s/.*video=$1:([0-9]+x[0-9]+@[0-9]+).*/\1/p" "$CMDLINE")
  echo "${size:-1920x1080@60}"
}

set_cmdline() {
  local line word words kept=()
  line=$(head -n1 "$CMDLINE")
  [[ $line == *root=* ]] || die "$(m "$CMDLINE の中身が想定と違います" "$CMDLINE is not in the expected form" "$CMDLINE 내용이 예상과 다릅니다" "$CMDLINE 的内容与预期不符" "$CMDLINE 的內容與預期不符")"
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
