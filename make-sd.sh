#!/bin/bash
#
# microSD を、ラズパイに挿して電源を入れるだけでキオスクになるようにする (Mac で実行する)
# Prepares a microSD that turns a Raspberry Pi into a kiosk (run on a Mac)
#
#   microSD を Mac に挿して、これを実行する
#
#      curl -fsSL https://raw.githubusercontent.com/yjmtmtk/raspi-kiosk/main/make-sd.sh | bash
#
# OS が入っていない microSD には、最新の Raspberry Pi OS Lite (64-bit) を先に書く。
# Raspberry Pi Imager で書いてあれば、それを使う。
# そこに足すのは、答えた内容と、ラズパイの最初の起動で最新の setup.sh を取ってきて実行する
# 指示だけ。何を入れてどう設定するかは、すべて setup.sh にある。
# macOS に入っている古い bash (3.2) でも動くように書く。
#
# 質問の決まり: Enter だけなら、いつも [ ] に出ている値になる。
# [ ] に出すのは、このパソコンの設定から分かる値、前回の答え、標準の値の順で、先に見つかったもの。

set -eu
umask 077

OS_LIST=https://downloads.raspberrypi.com/os_list_imagingutility_v4.json # Raspberry Pi Imager と同じ一覧
OS_NAME="Raspberry Pi OS Lite (64-bit)"
CACHE=$HOME/Library/Caches/raspi-kiosk # 取ってきた OS を、次の 1 枚のために残す場所
TESTED=trixie # 動くことを確かめてある OS の世代 (Debian の名前)
SAVED=${XDG_CONFIG_HOME:-$HOME/.config}/raspi-kiosk/settings
MARK="# raspi-kiosk make-sd.sh"
LANGS=(ja en ko zh-Hans zh-Hant)
NAMES=(日本語 English 한국어 简体中文 繁體中文)
L=1 # いまの言語。LANGS の何番目か
tmp="" awake="" early=""

# m 日本語 英語 韓国語 簡体字 繁体字: いまの言語の文を出す
m() { shift "$L"; printf '%s\n' "$1"; }

die() { printf '\n%s: %s\n' "$(m エラー Error 오류 错误 錯誤)" "$*" >&2; exit 1; }

# ask 変数名 質問 Enter だけのときの値 [その値の見せ方]
ask() {
  local answer show=${4:-$3}
  read -r -p "$2${show:+ [$show]}: " answer </dev/tty || true
  printf -v "$1" '%s' "${answer:-$3}"
}

# yes 質問 y か n: はいなら成功
yes() {
  local typed
  while :; do
    ask typed "$1 (y/n)" "$2"
    case "$typed" in
      y | Y | yes) return 0 ;;
      n | N | no) return 1 ;;
    esac
    m "y か n を入れてください。" "Please type y or n." "y 또는 n을 입력하세요." "请输入 y 或 n。" "請輸入 y 或 n。"
  done
}

# YAML の "" の中に書ける形にする
quote() { printf '"%s"' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"; }

main() {
  URL="" ROTATE=0 SSID="" WIFI_PASSWORD="" COUNTRY="" SSH=y PAGES=""
  local card="" disk="" about="" age="" url="" bytes="" sum="" size pages=0 whole="" drive="" place max="" new="" custom="" key="" pub zone

  tmp=$(mktemp -d)
  trap 'finish' EXIT

  choose_language
  find_card # card (OS が入っている microSD の場所) か、disk (これから OS を書くもの) を決める
  if [ -n "$disk" ]; then
    choose_os
    # 質問に答えてもらっている間に、OS を用意しておく。止めるときに中の命令も一緒に止められるように、組を分ける
    set -m
    prepare_os </dev/null >/dev/null 2>&1 &
    early=$!
    set +m
  fi
  size=$(card_size "${disk:-$card}")
  # まだ一度も起動していないか。起動した後では、Linux がもうカードの全体に広がっている
  if [ -n "$disk" ] || unused; then new=1; fi
  # 専用の領域の大きさの上限。Linux は、導入した後の更新の余裕も見て 8GB は要る。空なら分けられない
  if [ -n "$new" ] && [ "${size:-0}" -ge 14 ]; then max=$((size - 8)); fi
  echo
  echo "microSD: ${card:-$disk}${size:+ (${size}GB)}"
  if [ -z "$disk" ]; then
    whole=$(whole_disk "$card")
    # もう専用の領域があれば、大きさは変えられないので聞かない
    if has_drive && [ -n "$new" ]; then pages=$(($(disk_bytes "${whole}s3") / 1000000000)) max=""; fi
  fi
  # Imager の設定画面で決めたものがあれば、それを使う
  if [ -z "$disk" ] && grep -qE '^(users|user):' "$card/user-data" && ! grep -qF "$MARK" "$card/user-data"; then
    custom=1
    m "ユーザー、Wi-Fi、SSH は、Raspberry Pi Imager で決めた設定を使います。" \
      "The user, Wi-Fi and SSH settings from Raspberry Pi Imager will be used." \
      "사용자, Wi-Fi, SSH는 Raspberry Pi Imager에서 정한 설정을 사용합니다." \
      "用户、Wi-Fi 和 SSH 将使用在 Raspberry Pi Imager 中的设置。" \
      "使用者、Wi-Fi 和 SSH 將使用在 Raspberry Pi Imager 中的設定。"
  fi

  if load && same_again; then
    # 前回の大きさがこのカードに入らないときだけ、聞き直す
    pages_fit || choose_pages
  else
    questions
  fi
  [ -z "$max" ] || pages=$PAGES
  check
  # Imager で決めた Wi-Fi などは聞いていないので、前回の答えがなければ残さない
  if [ -z "$custom" ] || [ -f "$SAVED" ]; then save; fi
  [ -z "$disk" ] || write_os

  if [ -z "$custom" ]; then
    [ "$SSH" = n ] || find_key
    zone=$(readlink /etc/localtime 2>/dev/null | sed -n 's#.*/zoneinfo/##p')
    write_user_data "${zone:-Etc/UTC}" >"$tmp/user-data"
    write_network >"$tmp/network-config"
    printf 'dsmode: local\ninstance-id: kiosk-%s\n' "$(date +%s)" >"$tmp/meta-data"
  fi
  write_vendor >"$tmp/vendor-data"
  write_firstboot >"$tmp/firstboot.sh"
  printf '%s\n' "$ROTATE" "$URL" "$([ -n "$custom" ] && echo - || echo "$COUNTRY")" "$pages" "${LANGS[L]}" >"$tmp/settings"

  echo
  m "microSD に書いています..." "Writing to the microSD..." "microSD에 쓰는 중..." "正在写入 microSD..." "正在寫入 microSD..."
  if has_drive; then
    [ -n "$(mounted_at "${whole}s3")" ] || diskutil mount "${whole}s3" >/dev/null 2>&1 || true
    drive=$(mounted_at "${whole}s3")
  fi
  mkdir -p "$card/kiosk-setup"
  [ -n "$drive" ] || mkdir -p "$card/public_html"
  put "$tmp/firstboot.sh" "$card/kiosk-setup/firstboot.sh"
  put "$tmp/settings" "$card/kiosk-setup/settings"
  rm -f "$card/kiosk-log.txt"
  if [ -z "$custom" ]; then
    put "$tmp/user-data" "$card/user-data"
    put "$tmp/network-config" "$card/network-config"
    put "$tmp/meta-data" "$card/meta-data"
  fi
  # 導入中の文字の画面も、選んだ向きで出す。導入が終わると、setup.sh が自分の指定に置き換える
  sed -E "s/ fbcon=rotate:[0-3]//g; 1s/\$/ fbcon=rotate:$((ROTATE / 90))/" "$card/cmdline.txt" >"$tmp/cmdline.txt"
  if [ -n "$new" ]; then
    # resize があると、Linux がカードの全体に広がる。分けるときは外し、代わりに firstboot.sh が広げる
    sed -E "s/ resize( |\$)/\\1/; $([ "$pages" -gt 0 ] || echo '1s/$/ resize/')" "$tmp/cmdline.txt" >"$tmp/cmdline.new"
    mv "$tmp/cmdline.new" "$tmp/cmdline.txt"
  fi
  put "$tmp/cmdline.txt" "$card/cmdline.txt"
  # これがあると導入が始まるので、最後に書く
  put "$tmp/vendor-data" "$card/vendor-data"
  sync

  # microSD の中のページを開くなら、ファイルを入れ終わるまで待ってから取り出す
  if [ -z "$URL" ]; then
    place=PUBLIC_HTML
    [ -n "$drive" ] || place=$(m "bootfs の public_html" "public_html in bootfs" "bootfs의 public_html" "bootfs 中的 public_html" "bootfs 中的 public_html")
    m "書き終わりました。${place} に、ページや動画などのファイルを入れてください。" \
      "Done. Put your files, such as pages and videos, in ${place}." \
      "완료했습니다. ${place}에 페이지나 동영상 등의 파일을 넣으세요." \
      "写入完成。请把页面、视频等文件放入 ${place}。" \
      "寫入完成。請把頁面、影片等檔案放入 ${place}。"
    m "最初に開くのは index.html です。なければ、使い方のページが出ます。" "The kiosk opens index.html. Without it, a how-to page is shown." "처음에 여는 것은 index.html입니다. 없으면 사용법 페이지가 표시됩니다." \
      "首先打开的是 index.html。如果没有，将显示使用说明页面。" "首先開啟的是 index.html。如果沒有，將顯示使用說明頁面。"
    [ "$pages" -eq 0 ] || [ -n "$drive" ] ||
      m "入りきらない大きいファイルは、導入が終わってから、PUBLIC_HTML というドライブに置いてください。" \
        "If large files do not fit, put them on the drive called PUBLIC_HTML after the setup." \
        "들어가지 않는 큰 파일은 설치가 끝난 후 PUBLIC_HTML 드라이브에 넣으세요." \
        "放不下的大文件，请在安装完成后放入名为 PUBLIC_HTML 的驱动器。" \
        "放不下的大檔案，請在安裝完成後放入名為 PUBLIC_HTML 的磁碟。"
  fi
  if [ "$(uname)" = Darwin ]; then
    if [ -z "$URL" ]; then
      open "${drive:-$card/public_html}" || true
      wait_enter
    fi
    # コピーの途中などで取り出せなければ、待ってからやり直せるようにする
    until diskutil eject "${whole:-$card}" >/dev/null 2>&1; do
      m "取り出せませんでした。ファイルのコピーが終わるのを待ち、microSD の中のファイルを開いていれば閉じてください。" \
        "Could not eject the microSD. Wait until the files are copied, and close any files on the microSD." \
        "추출하지 못했습니다. 파일 복사가 끝날 때까지 기다리고, microSD의 파일을 열어 두었다면 닫으세요." \
        "无法推出。请等待文件复制完成，并关闭 microSD 中已打开的文件。" \
        "無法退出。請等待檔案複製完成，並關閉 microSD 中已開啟的檔案。"
      wait_enter
    done
    m "取り出しました。microSD を抜いて大丈夫です。" "Done. You can remove the microSD now." "추출했습니다. 이제 microSD를 빼도 됩니다." \
      "已推出，现在可以拔出 microSD。" "已退出，現在可以拔出 microSD。"
  else
    m "書き終わりました。取り出してから抜いてください。" "Done. Eject the microSD before you remove it." "완료했습니다. microSD를 추출한 다음 빼세요." \
      "写入完成。请先推出 microSD 再拔出。" "寫入完成。請先退出 microSD 再拔出。"
  fi

  echo
  m "ラズパイに挿して、テレビにつないで、電源を入れてください。" \
    "Put it in the Raspberry Pi, connect the TV, and turn on the power." \
    "라즈베리 파이에 넣고 TV를 연결한 다음 전원을 켜세요." \
    "请将其插入树莓派，连接电视，然后接通电源。" \
    "請將其插入樹莓派，連接電視，然後接上電源。"
  m "初回は 10 分ほどで、ひとりでにキオスクになります。進み具合はテレビに出ます。" \
    "The first time, it becomes a kiosk by itself in about 10 minutes. The TV shows the progress." \
    "처음에는 약 10분 후 자동으로 키오스크가 됩니다. 진행 상황은 TV에 표시됩니다." \
    "首次启动时，大约 10 分钟后会自动变成信息亭。进度会显示在电视上。" \
    "首次啟動時，大約 10 分鐘後會自動變成資訊站。進度會顯示在電視上。"
  m "2 回目からは、20〜30 秒で立ち上がるように最適化しています (Pi 5 で測定)。" \
    "After that, it is optimized to start in 20 to 30 seconds (measured on a Pi 5)." \
    "두 번째부터는 20~30초 만에 켜지도록 최적화했습니다 (Pi 5에서 측정)." \
    "从第二次起，已优化为20 至 30 秒即可启动（在 Pi 5 上测得）。" \
    "從第二次起，已最佳化為20 至 30 秒即可啟動（在 Pi 5 上測得）。"
  [ -n "$custom" ] || [ "$SSH" = n ] ||
    m "中に入るためのコマンドは、導入中のテレビに出ます。" "The TV shows the command to log in during the setup." "로그인 명령은 설치 중 TV에 표시됩니다." \
      "登录所需的命令会在安装时显示在电视上。" "登入所需的指令會在安裝時顯示在電視上。"
}

wait_enter() {
  local typed
  read -r -p "$(m "終わったら Enter を押してください。microSD を取り出します" "Press Enter when you are finished. The microSD will be ejected" "끝나면 Enter를 누르세요. microSD를 추출합니다" \
    "完成后请按 Enter。将推出 microSD" "完成後請按 Enter。將退出 microSD"): " typed </dev/tty || exit 1
}

finish() {
  exec 2>/dev/null # 止めたことの知らせを、画面に出さない
  [ -z "$awake" ] || kill "$awake" 2>/dev/null || true
  if [ -n "$early" ]; then
    kill -- "-$early" 2>/dev/null || true
    wait "$early" 2>/dev/null || true
  fi
  rm -rf "$tmp"
}

unused() { grep -qE ' resize( |$)' "$card/cmdline.txt" || [ -f "$card/kiosk-setup/settings" ]; }

find_card() {
  local dir found last="" waited=""
  while :; do
    for dir in ${KIOSK_CARD:+"$KIOSK_CARD"} /Volumes/bootfs* "/media/${USER:-}"/bootfs* "/run/media/${USER:-}"/bootfs*; do
      [ -f "$dir/cmdline.txt" ] || continue
      [ -z "$card" ] || too_many
      card=$dir
    done
    [ -z "$card" ] || break
    # 挿した直後は bootfs がまだ出ないので、続けて 2 回見えてから、OS が入っていないと決める
    found=$(removable_disks)
    case "$found" in *" "*) too_many ;; esac
    # bootfs があるのに開いていないものは、出てくるか、挿し直すのを待つ
    [ -z "$found" ] || ! diskutil info "${found}s1" 2>/dev/null | grep -qE '^ *Volume Name: +bootfs' || found=""
    if [ -n "$found" ] && [ "$found" = "$last" ]; then
      m "この microSD には Raspberry Pi OS が入っていません。" "This microSD has no Raspberry Pi OS." "이 microSD에는 Raspberry Pi OS가 없습니다." \
        "此 microSD 中没有 Raspberry Pi OS。" "此 microSD 中沒有 Raspberry Pi OS。"
      may_erase "$found" || stopped
      return
    fi
    last=$found
    if [ -z "$waited$found" ]; then
      m "microSD を挿してください (挿してあるなら、一度抜いて挿し直す)..." \
        "Insert the microSD (if it is already in, take it out and insert it again)..." \
        "microSD를 넣으세요 (이미 넣었다면 뺐다가 다시 넣으세요)..." \
        "请插入 microSD（如果已插入，请拔出后重新插入）..." \
        "請插入 microSD（如果已插入，請拔出後重新插入）..."
      waited=1
    fi
    sleep 2
  done
  if [[ -f $card/user-data && -f $card/meta-data && -f $card/kernel8.img ]]; then
    whole=$(whole_disk "$card")
    # 専用の領域まで作ってあるものは、もうページが入っているかもしれない
    if ! unused || has_drive; then used_card; fi
    [ -z "$disk" ] || return 0
  else
    m "この microSD の OS には対応していません。「${OS_NAME}」の新しいものが要ります。" \
      "The OS on this microSD is not supported. It needs the latest $OS_NAME." \
      "이 microSD의 OS는 지원하지 않습니다. 최신 ${OS_NAME}가 필요합니다." \
      "不支持此 microSD 中的系统。需要最新的 ${OS_NAME}。" \
      "不支援此 microSD 中的系統。需要最新的 ${OS_NAME}。"
    found=$(removable_disks "$card")
    if [ -n "$found" ] && may_erase "$found"; then return; fi
    die "$(m "この microSD は使えません" "This microSD cannot be used" "이 microSD는 사용할 수 없습니다" "无法使用此 microSD" "無法使用此 microSD")"
  fi
  [ -w "$card" ] ||
    die "$(m "microSD に書き込めません。書き込み禁止のつまみを確かめてください" "Cannot write to the microSD. Check the lock switch on the adapter" "microSD에 쓸 수 없습니다. 쓰기 금지 스위치를 확인하세요" \
      "无法写入 microSD。请检查写保护开关" "無法寫入 microSD。請檢查防寫開關")"
}

# もう使われている microSD。別のことに使っているものかもしれないので、選ぶまで何もしない
used_card() {
  local typed first=2
  m "この microSD は、もう使われています。" "This microSD has already been used." "이미 사용한 microSD입니다." "此 microSD 已经使用过。" "此 microSD 已經使用過。"
  found=$(removable_disks "$card")
  if [ -n "$found" ]; then
    first=1
    show_disk "$found"
    echo "  1  $(m "全部消して、OS から作り直す" "Erase everything and start over with the OS" "모두 지우고 OS부터 다시 만들기" "全部清除，从系统开始重新制作" "全部清除，從系統開始重新製作")"
  fi
  echo "  2  $(m "いまの OS のまま、キオスクの設定だけを書く" "Keep the OS and write only the kiosk settings" "지금의 OS에 키오스크 설정만 쓰기" "保留现有系统，只写入信息亭设置" "保留現有系統，只寫入資訊站設定")"
  echo "  3  $(m "やめる" "Stop" "중지" "停止" "停止")"
  while :; do
    ask typed "$first-3" 3
    [[ ! $typed =~ ^[$first-3]$ ]] || break
  done
  case "$typed" in
    1) disk=$found card="" whole="" ;;
    3) stopped ;;
  esac
}

# 消すディスクを見せる。about は、書く直前にもう一度比べる
show_disk() {
  about=$(describe "$1")
  echo
  echo "  $about"
  m "USB メモリも候補に出ます。名前と大きさが、使う microSD のものか確かめてください。" \
    "USB sticks are offered too. Check that the name and size are those of your microSD." \
    "USB 메모리도 후보에 나옵니다. 이름과 크기가 사용할 microSD의 것인지 확인하세요." \
    "U 盘也会出现在候选中。请确认名称和大小是要使用的 microSD。" \
    "隨身碟也會出現在候選中。請確認名稱和大小是要使用的 microSD。"
}

stopped() {
  die "$(m "やめました。何も消していません" "Stopped. Nothing was erased" "중지했습니다. 아무것도 지우지 않았습니다" "已停止，没有删除任何内容" "已停止，沒有刪除任何內容")"
}

too_many() {
  die "$(m "microSD や USB メモリが 2 つ以上あります。使う microSD だけを挿してください" "Found more than one microSD or USB stick. Insert only the microSD to use" "microSD나 USB 메모리가 2개 이상 있습니다. 사용할 microSD만 넣으세요" \
    "找到多张 microSD 或 U 盘。请只插入要使用的 microSD" "找到多張 microSD 或隨身碟。請只插入要使用的 microSD")"
}

# OS を書いてよいディスク (disk4 など)。消してはいけないものを選ばないように、抜き差しできるカードだけにする。
# Mac の中のディスク、外付けの HDD や SSD、ディスクイメージ、書き込み禁止のものは出さない。
# 場所を渡すと、そのディスクだけを調べる。OS を書けるのは Mac だけなので、ほかでは何も出さない
removable_disks() {
  local one info all ok="" size
  [ "$(uname)" = Darwin ] || return 0
  if [ -n "${1:-}" ]; then
    all=$(diskutil info "$1" 2>/dev/null | sed -n 's/^ *Part of Whole: *//p')
  else
    all=$(diskutil list | sed -n 's#^/dev/\(disk[0-9]*\) .*#\1#p')
  fi
  for one in $all; do
    info=$(diskutil info "$one" 2>/dev/null) || continue
    printf '%s\n' "$info" | grep -qE '^ *Removable Media: +Removable' || continue
    ! printf '%s\n' "$info" | grep -qE '^ *(Virtual: +Yes|Protocol: +Disk Image|Media Read-Only: +Yes|Internal: +Fixed)' || continue
    size=$(card_size "$one")
    # カードの入っていない読み取り機や、OS と更新が入らない小さいものは外す
    [ "${size:-0}" -ge 7 ] || continue
    ok="$ok${ok:+ }$one"
  done
  printf '%s' "$ok"
}

# 確認で見せる、ディスクの説明。書く直前に、差し替えられていないかを確かめるのにも使う
describe() {
  printf '%s' "$1: $(diskutil info "$1" | sed -n 's/^ *Device \/ Media Name: *//p'), $(card_size "$1")GB"
  mount | sed -n "s#^/dev/$1s*[0-9]* on \(.*\) (.*#, \1#p" | tr -d '\n'
  echo
}

may_erase() {
  show_disk "$1"
  yes "$(m "中身を全部消して、$OS_NAME を書きますか?" "Erase everything on it and write $OS_NAME?" "내용을 모두 지우고 ${OS_NAME}를 쓸까요?" \
    "清除全部内容并写入 $OS_NAME 吗？" "清除全部內容並寫入 $OS_NAME 嗎？")" n || return 1
  disk=$1 card=""
}

# 書く OS を決める (age、url、bytes、sum)。確かめてある世代の最新のものしかなければ、何も聞かない。
# 新しい世代が出たときと、前に取ってきたものより新しい版が出たときは、どれにするかを聞く
choose_os() {
  local latest="" tested="" saved="" all one n=0 typed new old
  if curl -fsSL "$OS_LIST" -o "$tmp/list"; then
    latest=$(list_os | sed -n 's/^latest //p' | head -n 1)
    tested=$(list_os | sed 's/^[a-z]* //' | grep "^$TESTED " | head -n 1) || true
  fi
  # 前に取ってきて、Mac に残してあるもの
  saved=$(for one in "$CACHE"/*.info; do
    [ ! -f "${one%.info}" ] || cat "$one"
  done)
  # 選べるもの。同じものは 1 つにする。先頭が Enter だけのとき
  all=$(printf '%s\n' "$tested" "$(grep "^$TESTED " <<<"$saved")" "$latest" "$saved" | awk 'NF == 4 && !seen[$2]++')
  [ -n "$all" ] || no_download

  if [ "$all" != "$tested" ]; then
    echo
    new=$(capital "${latest%% *}") old=$(capital "$TESTED")
    if [ -z "$latest" ]; then
      m "公式の一覧を取ってこられませんでした。前に取ってきた OS なら書けます。" "Could not get the official list. You can still write the OS you downloaded before." "공식 목록을 가져오지 못했습니다. 전에 다운로드한 OS는 쓸 수 있습니다." \
        "无法获取官方列表。仍可写入以前下载的系统。" "無法取得官方清單。仍可寫入以前下載的系統。"
    elif [ "${latest%% *}" != "$TESTED" ]; then
      m "Raspberry Pi OS が、新しい世代の $new になっています。動くことを確かめてあるのは $old です。$new では、うまく動かないかもしれません。" \
        "Raspberry Pi OS has moved to a new generation, $new. This kiosk was tested with $old and may not work well with $new." \
        "Raspberry Pi OS가 새 세대인 ${new}로 바뀌었습니다. 동작을 확인한 것은 ${old}입니다. ${new}에서는 제대로 동작하지 않을 수 있습니다." \
        "Raspberry Pi OS 已更新到新一代 ${new}。已确认可用的是 ${old}。在 $new 上可能无法正常工作。" \
        "Raspberry Pi OS 已更新到新一代 ${new}。已確認可用的是 ${old}。在 $new 上可能無法正常運作。"
    else
      m "新しい版の OS が出ています。" "A newer version of the OS is available." "새 버전의 OS가 나왔습니다." "有新版本的系统。" "有新版本的系統。"
    fi
    while read -r one; do
      n=$((n + 1))
      echo "  $n  $(os_label "$one")"
    done <<<"$all"
    # 確かめてある世代のものがなければ、Enter だけでは書かない
    typed=1
    if [ "${all%% *}" != "$TESTED" ]; then
      typed=-
      echo "  -  $(m "やめる" "Stop" "중지" "停止" "停止")"
    fi
    old=$typed
    while :; do
      ask typed "$(m "書く OS" "OS to write" "쓸 OS" "要写入的系统" "要寫入的系統")" "$old"
      [ "$typed" != - ] || stopped
      if [[ $typed =~ ^[1-9]$ ]] && [ "$typed" -le "$n" ]; then break; fi
    done
    all=$(sed -n "${typed}p" <<<"$all")
  fi
  read -r age url bytes sum <<<"$all"
}

# 選ぶときに見せる名前。Trixie 2026-12-24 のような形
os_label() {
  local name=${1#* }
  name=${name%% *} name=${name##*/}
  printf '%s %s' "$(capital "${1%% *}")" "${name:0:10}"
  ! grep -qxF "$1" <<<"$saved" || printf ' (%s)' "$(m "取ってきてあるもの" "already downloaded" "이미 다운로드함" "已下载" "已下載")"
  echo
}

# 一覧の中の 64-bit の Lite を、「latest か other、世代、url、展開後の大きさ、SHA-256」の形で出す
list_os() {
  awk -v name="$OS_NAME" -F '"' '
    $2 == "name" { split("", v); kind = $4 == name ? "latest" : "other" }
    $2 ~ /^(url|extract_size|extract_sha256)$/ { v[$2] = $3 $4; gsub(/[^A-Za-z0-9:\/._-]/, "", v[$2]); sub(/^:/, "", v[$2]) }
    /^ *}/ && v["extract_size"] ~ /^[1-9][0-9]*$/ && v["extract_sha256"] ~ /^[0-9a-f]+$/ &&
      v["url"] ~ /^https:\/\/downloads\.raspberrypi\.com\/.*-raspios-[a-z]+-arm64-lite\.img\.xz$/ {
      age = v["url"]; sub(/.*-raspios-/, "", age); sub(/-.*/, "", age)
      print kind, age, v["url"], v["extract_size"], v["extract_sha256"]
      split("", v)
    }' "$tmp/list"
}

capital() { printf '%s%s' "$(printf '%s' "${1:0:1}" | tr '[:lower:]' '[:upper:]')" "${1:1}"; }

# 最新の OS を取ってきて、disk に書く。終わったら card に bootfs の場所を入れる
write_os() {
  local file=$CACHE/${url##*/} mb i at=0 shown=""
  # 同じターミナルで少し前に打っていれば、聞かれない
  if ! sudo -n -v 2>/dev/null; then
    echo
    m "OS を書くために、この Mac のパスワードを入れてください。打った文字は表示されません。" \
      "Type the password of this Mac to write the OS. The characters are not shown." \
      "OS를 쓰기 위해 이 Mac의 암호를 입력하세요. 입력한 글자는 표시되지 않습니다." \
      "写入系统需要这台 Mac 的密码。输入的字符不会显示。" \
      "寫入系統需要這台 Mac 的密碼。輸入的字元不會顯示。"
    sudo -v || die "$(m "この Mac の管理者のパスワードが要ります" "The administrator password of this Mac is required" "이 Mac의 관리자 암호가 필요합니다" "需要这台 Mac 的管理员密码" "需要這台 Mac 的管理者密碼")"
  fi
  # 書き終わるまで、パスワードを聞き直さず、Mac も眠らせない
  while sleep 50; do sudo -n -v; done >/dev/null 2>&1 &
  awake=$!
  caffeinate -i -w $$ >/dev/null 2>&1 &

  while [ ! -f "$tmp/got" ]; do
    [ ! -f "$tmp/bad" ] || no_download
    printf '\r%s... %s' "$(m "OS を取ってきています" "Downloading the OS" "OS를 다운로드하는 중" "正在下载系统" "正在下載系統")" "$(tr '\r' '\n' 2>/dev/null <"$tmp/progress" | grep -o '[0-9.]*%$' | tail -n 1)"
    shown=1
    sleep 1
  done
  [ -z "$shown" ] || echo
  if [ -s "$tmp/got" ]; then
    mb=$(($(cat "$tmp/got") / 1000000))
    m "取ってきた OS (${mb}MB) は、2 枚目で使えるように ~/Library/Caches/raspi-kiosk に残します。消してもかまいません。" \
      "The downloaded OS (${mb}MB) stays in ~/Library/Caches/raspi-kiosk for your next card. You can delete it." \
      "다운로드한 OS(${mb}MB)는 다음 카드에 쓸 수 있도록 ~/Library/Caches/raspi-kiosk에 남겨 둡니다. 삭제해도 됩니다." \
      "下载的系统（${mb}MB）会保留在 ~/Library/Caches/raspi-kiosk 中，供下一张卡使用。可以删除。" \
      "下載的系統（${mb}MB）會保留在 ~/Library/Caches/raspi-kiosk 中，供下一張卡使用。可以刪除。"
  fi
  # 先頭の 4MB だけ待つ。残りは、展開が進むのに合わせて書く
  until [ -f "$tmp/os.img" ] && [ "$(wc -c <"$tmp/os.img")" -ge 4194304 ]; do
    [ ! -f "$tmp/bad" ] || not_unpacked
    sleep 1
  done
  dd if="$tmp/os.img" of="$tmp/head" bs=4194304 count=1 2>/dev/null
  [ "$pages" -eq 0 ] || add_drive

  # 待っている間に差し替えられていたら、書かない
  [ -n "$(removable_disks "$disk")" ] && [ "$(describe "$disk")" = "$about" ] ||
    die "$(m "microSD が抜かれたか、別のものに変わりました。何も消していません" "The microSD was removed or replaced. Nothing was erased" "microSD가 빠졌거나 바뀌었습니다. 아무것도 지우지 않았습니다" \
      "microSD 已被拔出或更换。没有删除任何内容" "microSD 已被拔出或更換。沒有刪除任何內容")"
  diskutil unmountDisk "$disk" >/dev/null || not_written
  burn "$(m "OS を書いています" "Writing the OS" "OS를 쓰는 중" "正在写入系统" "正在寫入系統")" \
    "$(m "正しく書けたか確かめています (s で飛ばす)" "Checking what was written (s to skip)" "제대로 썼는지 확인하는 중 (s: 건너뛰기)" "正在检查写入的内容（按 s 跳过）" "正在檢查寫入的內容（按 s 跳過）")" \
    "$(m "残りの確認を飛ばしました。" "Skipped the rest of the check." "나머지 확인을 건너뛰었습니다." "已跳过剩余的检查。" "已跳過剩餘的檢查。")" || not_written $?
  rm -f "$tmp/os.img"

  diskutil mountDisk "$disk" >/dev/null 2>&1 || true
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    card=$(mounted_at "${disk}s1")
    if [ -f "$card/cmdline.txt" ]; then
      whole=$disk
      # 作れなければ、ラズパイの最初の起動で作る
      [ "$at" = 0 ] || sudo -n diskutil eraseVolume ExFAT PUBLIC_HTML "${disk}s3" >/dev/null 2>&1 || true
      return 0
    fi
    sleep 2
  done
  die "$(m "OS は書けましたが、bootfs が出ません。microSD を挿し直して、もう一度実行してください" "The OS was written, but bootfs did not appear. Insert the microSD again and run this again" \
    "OS는 썼지만 bootfs가 나타나지 않습니다. microSD를 다시 넣고 다시 실행하세요" "系统已写入，但没有出现 bootfs。请重新插入 microSD 并再次运行" "系統已寫入，但沒有出現 bootfs。請重新插入 microSD 並再次執行")"
}

# 裏で、OS を取ってきて展開する。終わったところまでを、$tmp の got (取ってきた)、ok (展開した)、bad (失敗) で知らせる。
# 前に取ってきたものがあれば、それを使う。古い版は、新しい版を取り終わってから、同じ世代のものだけ消す
prepare_os() {
  local file=$CACHE/${url##*/} i
  trap '[ -f "$tmp/ok" ] || touch "$tmp/bad" 2>/dev/null' EXIT
  mkdir -p "$CACHE"
  if [ -f "$file" ]; then
    touch "$tmp/got"
  else
    curl -fL -C - --progress-bar -o "$file.part" "$url" 2>"$tmp/progress"
    mv "$file.part" "$file"
    echo "$age $url $bytes $sum" >"$file.info"
    for i in "$CACHE"/*"-raspios-$age-"*; do
      case "$i" in "$file" | "$file.info") ;; *) rm -f "$i" ;; esac
    done
    wc -c <"$file" >"$tmp/size"
    mv "$tmp/size" "$tmp/got"
  fi
  if ! expand "$file" "$bytes" 2>"$tmp/error" || [ "$(shasum -a 256 "$tmp/os.img" | cut -d ' ' -f 1)" != "$sum" ]; then
    rm -f "$file" "$file.info"
    exit 1
  fi
  touch "$tmp/ok"
}

not_unpacked() {
  cat "$tmp/error" >&2 || true
  die "$(m "OS を展開できませんでした。Mac の空きが 4GB 以上あるか確かめて、もう一度実行してください" "Could not unpack the OS. Check that this Mac has at least 4GB free, and run this again" \
    "OS 압축을 풀지 못했습니다. Mac에 4GB 이상의 여유 공간이 있는지 확인하고 다시 실행하세요" "无法解压系统。请确认这台 Mac 有 4GB 以上的可用空间，然后重新运行" "無法解壓縮系統。請確認這台 Mac 有 4GB 以上的可用空間，然後重新執行")"
}

no_download() {
  die "$(m "OS を取ってこられませんでした。ネットワークを確かめて、もう一度実行してください" "Could not download the OS. Check the network and run this again" "OS를 다운로드하지 못했습니다. 네트워크를 확인하고 다시 실행하세요" \
    "无法下载系统。请检查网络，然后重新运行" "無法下載系統。請檢查網路，然後重新執行")"
}

# 3 は、書けたが、読み直すと違っていたとき。4 は、書いている間に、展開の方が失敗したとき
not_written() {
  [ "${1:-}" != 4 ] || not_unpacked
  [ "${1:-}" != 3 ] ||
    die "$(m "書いたものを読み直すと、元の OS と違っていました。microSD が傷んでいるかもしれません。別の microSD で試してください" \
      "What was read back differs from the OS that was written. The microSD may be damaged. Try another microSD" \
      "쓴 내용을 다시 읽어 보니 원래 OS와 다릅니다. microSD가 손상되었을 수 있습니다. 다른 microSD로 시도하세요" \
      "重新读取的内容与原系统不同。microSD 可能已损坏。请换一张 microSD" \
      "重新讀取的內容與原系統不同。microSD 可能已損壞。請換一張 microSD")"
  die "$(m "microSD に書けませんでした。書き込み禁止のつまみと、システム設定の「プライバシーとセキュリティ」でターミナルに「フルディスクアクセス」があるかを確かめてください。それでもだめなら、別の microSD で試してください" \
    "Could not write to the microSD. Check the lock switch, and that Terminal has Full Disk Access in System Settings > Privacy & Security. If it still fails, try another microSD" \
    "microSD에 쓰지 못했습니다. 쓰기 금지 스위치와, 시스템 설정의 '개인정보 보호 및 보안'에서 터미널에 '전체 디스크 접근 권한'이 있는지 확인하세요. 그래도 안 되면 다른 microSD로 시도하세요" \
    "无法写入 microSD。请检查写保护开关，并确认系统设置的「隐私与安全性」中终端拥有「完全磁盘访问权限」。如果仍然失败，请换一张 microSD" \
    "無法寫入 microSD。請檢查防寫開關，並確認系統設定的「隱私權與安全性」中終端機擁有「完全取用磁碟」權限。如果仍然失敗，請換一張 microSD")"
}

# expand 圧縮したもの 展開後の大きさ: $tmp/os.img に展開する。
# macOS には xz の命令がないが、tar は xz の入った tar を読める。そこで、中身の大きさを書いた tar の見出しを
# 前につなぎ、OS を 1 つのファイルとして入れた tar に見せる
expand() {
  (
    set -o pipefail
    cd "$tmp"
    mkfile -n "$2" blank
    { COPYFILE_DISABLE=1 tar --format ustar --uid 0 --gid 0 -cf - blank 2>/dev/null || true; } | head -c 512 >first
    rm -f blank
    COPYFILE_DISABLE=1 tar --format raw -cJf first.xz first
    cat first.xz "$1" | tar -xOf - >os.img
  )
}

# $tmp/os.img を disk に書いて、読み直して比べる。展開の途中なら、できた所まで書いて待つ。
# 先頭 (区画の表。$tmp/head) は、展開したものが正しく、残りも書けてから、最後に書く。
# 途中で macOS が中を見に来ないように、終わるまで開いたままにする。
# 確認は s で飛ばせる。飛ばしても、先頭は必ず書いて確かめる
burn() {
  sudo -n bash -c '
    set -eu -o pipefail
    from=$1/os.img head=$1/head done=$1/ok bad=$1/bad to=$2 all=$3 block=4194304 step=32
    copy() { dd if="$from" of="$to" bs=$block skip="$1" seek="$1" count="$2" conv=notrunc 2>/dev/null; }
    # 書く分の展開が終わるまで待つ
    ready() {
      until [ -f "$done" ]; do
        [ ! -f "$bad" ] || { echo; exit 4; }
        [ "$1" -ge "$all" ] || [ "$(wc -c <"$from")" -lt "$1" ] || return 0
        sleep 1
      done
    }
    # 読めなければ短くなり、比べたときに分かる
    part() { { dd if="$1" bs=$block skip="$2" count="$3" 2>/dev/null || true; } | head -c "$4"; }
    show() { printf "\r%s... %d%%" "$1" $(($2 * 100 / count)); }
    count=$(((all + block - 1) / block))
    exec 3<>"$to"
    dd if=/dev/zero of="$to" bs=$block count=1 conv=notrunc 2>/dev/null
    # 専用の領域になる所の先頭も消す。前の中身が残っていると、そのまま開けてしまう
    [ "$7" = 0 ] || dd if=/dev/zero of="$to" bs=$block seek="$7" count=1 conv=notrunc 2>/dev/null
    for ((at = 1; at < count; at += step)); do
      show "$4" "$at"
      ready $(((at + step) * block))
      copy "$at" "$step"
    done
    show "$4" "$count"; echo
    # 待たずにキーを見る。それまでに押されていたものは捨てる
    key() { dd bs="$1" count=1 2>/dev/null </dev/tty || true; }
    # macOS では、端末の設定が途中で切られて失敗することがある (EINTR)。やり直してもだめなら、飛ばせないだけにして続ける
    terminal() {
      for try in 1 2 3 4 5; do
        if stty "$@" </dev/tty 2>/dev/null; then return 0; fi
        sleep 0.2
      done
      return 1
    }
    keys=""
    if tty=$(terminal -g); then
      trap "terminal $tty || true" EXIT
      if terminal -icanon -echo min 0 time 0; then keys=1; key 1000 >/dev/null; fi
    fi
    skip=""
    for ((at = 1; at < count; at += step)); do
      show "$5" "$at"
      if [ -n "$keys" ]; then
        case "$(key 100)" in *[sS]*) skip=1; break ;; esac
      fi
      left=$((all - at * block)) most=$((step * block))
      [ "$left" -lt "$most" ] || left=$most
      part "$to" "$at" "$step" "$left" | cmp -s - <(part "$from" "$at" "$step" "$left") || exit 3
    done
    dd if="$head" of="$to" bs=$block count=1 conv=notrunc 2>/dev/null
    part "$to" 0 1 "$block" | cmp -s - "$head" || exit 3
    if [ -n "$skip" ]; then printf "\n%s\n" "$6"; else show "$5" "$count"; echo; fi
  ' burn "$tmp" "/dev/r$disk" "$bytes" "$1" "$2" "$3" "$at" </dev/null
}

# これから書く区画の表 ($tmp/head) に、専用の領域 (カードの最後の pages GB) を足す。at は、始まりが 4MB の何個目か
add_drive() {
  local all start i line=""
  all=$(($(disk_bytes "$disk") / 512))
  start=$(((all - pages * 1000000000 / 512) / 8192 * 8192))
  # 3 つ目がもう使われている OS なら、何もしない
  [ -z "$(dd if="$tmp/head" bs=1 skip=478 count=16 2>/dev/null | tr -d '\0' | od -An -tx1)" ] || return 0
  for i in 0x0 0xfe 0xff 0xff 0x7 0xfe 0xff 0xff $((start)) $((start >> 8)) $((start >> 16)) $((start >> 24)) \
    $((all - start)) $(((all - start) >> 8)) $(((all - start) >> 16)) $(((all - start) >> 24)); do
    line=$line$(printf '\\%03o' $((i & 255)))
  done
  printf "$line" | dd of="$tmp/head" bs=1 seek=478 conv=notrunc 2>/dev/null
  at=$((start / 8192))
}

# カードの大きさ (GB)。分からなければ何も出さない
card_size() {
  local disk bytes=""
  disk=$(whole_disk "$1")
  [ -z "$disk" ] || bytes=$(disk_bytes "$disk")
  [ -z "$bytes" ] || echo $((bytes / 1000000000))
}

# 場所か区画の名前から、それが入っているディスク (disk4 など) を調べる
whole_disk() {
  if [ "$(uname)" = Darwin ]; then
    diskutil info "$1" 2>/dev/null | sed -n 's/^ *Part of Whole: *//p'
  else
    lsblk -no PKNAME "$(findmnt -no SOURCE "$1")" 2>/dev/null || true
  fi
}

disk_bytes() {
  if [ "$(uname)" = Darwin ]; then
    diskutil info "$1" | sed -n 's/^ *Disk Size:.*(\([0-9]*\) Bytes).*/\1/p'
  else
    lsblk -bdno SIZE "/dev/$1"
  fi
}

mounted_at() { diskutil info "$1" 2>/dev/null | sed -n 's/^ *Mount Point: *//p'; }

# 専用の領域 (PUBLIC_HTML) が、もう microSD (whole) にあるか
has_drive() {
  [ "$(uname)" = Darwin ] && [ -n "$whole" ] &&
    diskutil info "${whole}s3" 2>/dev/null | grep -qE '^ *Volume Name: +PUBLIC_HTML *$'
}

# このパソコンの言語と地域。ja-JP、zh-Hant-TW、en_US のような形
system_language() {
  if [ "$(uname)" = Darwin ]; then
    defaults read -g AppleLanguages 2>/dev/null | sed -n 's/^ *"\{0,1\}\([A-Za-z][A-Za-z0-9_-]*\).*/\1/p' | head -n 1
  else
    echo "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}"
  fi
}

system_country() {
  local locale
  if [ "$(uname)" = Darwin ]; then
    locale=$(defaults read -g AppleLocale 2>/dev/null) || true
  else
    locale=${LC_ALL:-${LANG:-}}
  fi
  # 言語と違う地域を選んでいると、en_US@rg=gbzzzz のように後ろに付く
  case "$locale" in
    *rg=[a-zA-Z][a-zA-Z]zzzz*) locale=${locale##*rg=} ;;
    *_[A-Z][A-Z] | *_[A-Z][A-Z][.@]*) locale=${locale#*_} locale=${locale##*_} ;;
    *) return 0 ;;
  esac
  printf '%s\n' "${locale:0:2}" | tr '[:lower:]' '[:upper:]'
}

# これからの質問と、ラズパイの画面の言語。画面の言語は、後から設定ページで変えられる。
# このパソコンの言語が 5 つになければ英語にする
choose_language() {
  local typed i line=""
  case "$(system_language)" in
    ja*) L=0 ;;
    ko*) L=2 ;;
    zh-Hant* | zh[-_]TW* | zh[-_]HK* | zh[-_]MO*) L=4 ;;
    zh*) L=3 ;;
    *) L=1 ;;
  esac
  for i in 0 1 2 3 4; do line="$line  $((i + 1)) ${NAMES[i]}"; done
  echo "Language:$line"
  while :; do
    ask typed "1-5" $((L + 1)) "$((L + 1)) ${NAMES[L]}"
    [[ ! $typed =~ ^[1-5]$ ]] || break
  done
  L=$((typed - 1))
}

# 前回の答えを見せて、そのまま使うかを聞く
same_again() {
  local wifi=""
  echo
  m "前回の設定:" "Last settings:" "지난번 설정:" "上次的设置：" "上次的設定："
  if [ -n "$URL" ]; then
    # 招待リンクのような秘密を含むことがあるので、サイトの名前だけを出す
    echo "  URL: $(printf '%s' "$URL" | sed -E 's#^([a-z]+://[^/?#]*).*#\1/...#')"
  else
    echo "  URL: $(m "なし (microSD の public_html の中のページ)" "none (pages in public_html on the microSD)" "없음 (microSD의 public_html 페이지)" \
      "无（microSD 中 public_html 的页面）" "無（microSD 中 public_html 的頁面）")"
  fi
  if [ -n "$max" ] && pages_fit; then echo "  PUBLIC_HTML: ${PAGES}GB"; fi
  echo "  $(m 向き Rotation 방향 方向 方向): $ROTATE"
  if [ -z "$custom" ]; then
    wifi=$(m "使わない (有線 LAN)" "not used (Ethernet)" "사용 안 함 (유선 LAN)" "不使用（有线网络）" "不使用（有線網路）")
    [ -z "$SSID" ] || wifi="$SSID${COUNTRY:+ ($COUNTRY)}"
    echo "  Wi-Fi: $wifi"
    echo "  SSH: $SSH"
  fi
  yes "$(m "この設定で書きますか?" "Use these settings?" "이 설정으로 쓸까요?" "使用这些设置吗？" "使用這些設定嗎？")" y
}

questions() {
  local before=${URL:--}
  echo
  ask URL "$(m "表示する URL (- = microSD の public_html か、専用の領域 PUBLIC_HTML に置いたページ)" \
    "URL to show (- = your pages on the microSD, in public_html or the PUBLIC_HTML drive)" \
    "표시할 URL (- = microSD의 public_html 또는 전용 영역 PUBLIC_HTML에 넣은 페이지)" \
    "要显示的 URL（- = 放在 microSD 的 public_html 或专用区域 PUBLIC_HTML 中的页面）" \
    "要顯示的 URL（- = 放在 microSD 的 public_html 或專用區域 PUBLIC_HTML 中的頁面）")" "$before"
  # URL を開くか、置いたページを開くかが前回と変わったら、前回の大きさは勧めない
  case "$before:$URL" in
    -:-) ;;
    -:* | *:-) PAGES="" ;;
  esac
  [ "$URL" != - ] || URL=""
  choose_pages
  while :; do
    ask ROTATE "$(m "画面の向き (0 = 横 / 90 = 縦 / 270 = 縦で上下が逆)" "Rotation (0 = landscape / 90 = portrait / 270 = portrait upside down)" "화면 방향 (0 = 가로 / 90 = 세로 / 270 = 세로 상하 반전)" \
      "屏幕方向（0 = 横向 / 90 = 纵向 / 270 = 纵向倒置）" "螢幕方向（0 = 橫向 / 90 = 直向 / 270 = 直向倒置）")" "$ROTATE"
    case "$ROTATE" in 0 | 90 | 180 | 270) break ;; esac
    ROTATE=0
    m "0、90、180、270 のどれかを入れてください。" "Please type 0, 90, 180 or 270." "0, 90, 180, 270 중 하나를 입력하세요." "请输入 0、90、180 或 270。" "請輸入 0、90、180 或 270。"
  done
  [ -z "$custom" ] || return 0
  choose_wifi
  echo
  m "あとから、この Mac の SSH で中に入って、直したり調べたりできるようにしますか? 人に渡しきる端末なら n にします。" \
    "Do you want to log in from this Mac over SSH later, to fix or check things? Type n if you are giving the device away." \
    "나중에 이 Mac에서 SSH로 접속해 고치거나 확인하시겠습니까? 다른 사람에게 줄 기기라면 n을 입력하세요." \
    "以后要从这台 Mac 通过 SSH 登录，进行修复或检查吗？如果要把设备送给别人，请输入 n。" \
    "以後要從這台 Mac 透過 SSH 登入，進行修復或檢查嗎？如果要把裝置送給別人，請輸入 n。"
  if yes SSH "$SSH"; then SSH=y; else SSH=n; fi
}

choose_wifi() {
  local before=$SSID near="" typed problem
  [ "$(uname)" != Darwin ] || near=$(mac_wifi)
  near=${near:-$SSID}
  ask SSID "$(m "Wi-Fi の名前 (- = 有線 LAN)" "Wi-Fi name (- = Ethernet)" "Wi-Fi 이름 (- = 유선 LAN)" "Wi-Fi 名称（- = 有线网络）" "Wi-Fi 名稱（- = 有線網路）")" "${near:--}"
  typed=$(system_country)
  COUNTRY=${typed:-$COUNTRY}
  if [ "$SSID" = - ]; then
    SSID="" WIFI_PASSWORD=""
    return
  fi
  [ "$SSID" = "$before" ] || WIFI_PASSWORD=""

  m "Wi-Fi のパスワードは、打ち間違いに気づけるように、そのまま表示します。" \
    "The Wi-Fi password is shown as you type, so that you can spot mistakes." \
    "Wi-Fi 비밀번호는 잘못 입력한 것을 알 수 있도록 그대로 표시됩니다." \
    "Wi-Fi 密码会直接显示，以便发现输入错误。" \
    "Wi-Fi 密碼會直接顯示，以便發現輸入錯誤。"
  while :; do
    before=$(m "なし" "none" "없음" "无" "無")
    [ -z "$WIFI_PASSWORD" ] || before=$(m "前回と同じ" "same as last time" "지난번과 같음" "与上次相同" "與上次相同")
    ask typed "$(m "Wi-Fi のパスワード" "Wi-Fi password" "Wi-Fi 비밀번호" "Wi-Fi 密码" "Wi-Fi 密碼")" "$WIFI_PASSWORD" "$before"
    problem=$(password_problem "$typed")
    [ -n "$problem" ] || break
    echo "$problem"
  done
  WIFI_PASSWORD=$typed

  # 使える電波が国ごとに違う。違う国にすると、つながらないことがある
  while :; do
    ask typed "$(m "Wi-Fi を使う国 (JP、US などの 2 文字)" "Country where you use the Wi-Fi (two letters, such as US or JP)" "Wi-Fi를 사용할 국가 (KR, US 등 두 글자)" \
      "使用 Wi-Fi 的国家或地区（CN、US 等两个字母）" "使用 Wi-Fi 的國家或地區（TW、US 等兩個字母）")" "$COUNTRY"
    typed=$(printf '%s' "$typed" | tr '[:lower:]' '[:upper:]')
    ! known_country "$typed" || break
    m "国の 2 文字の記号を入れてください。日本は JP、イギリスは GB です。" "Please type a two-letter country code. The United Kingdom is GB." "두 글자 국가 코드를 입력하세요. 한국은 KR입니다." \
      "请输入两个字母的国家或地区代码。中国大陆是 CN。" "請輸入兩個字母的國家或地區代碼。台灣是 TW。"
  done
  COUNTRY=$typed
}

known_country() {
  local list=/usr/share/zoneinfo/iso3166.tab
  [[ $1 =~ ^[A-Z][A-Z]$ ]] || return 1
  [ ! -f "$list" ] || grep -q "^$1[[:space:]]" "$list"
}

# Wi-Fi のパスワードとしてありえない形なら、理由を出す。合っているかどうかは、つないでみるまで分からない
password_problem() {
  if printf '%s' "$1" | LC_ALL=C grep -q '[^ -~]'; then
    m "全角の文字など、使えない文字が入っています。もう一度入れてください。" "It contains characters that cannot be used. Please try again." "사용할 수 없는 문자가 있습니다. 다시 입력하세요." \
      "包含无法使用的字符。请重新输入。" "包含無法使用的字元。請重新輸入。"
  elif [ "${#1}" -gt 0 ] && [ "${#1}" -lt 8 ]; then
    m "短すぎます (${#1} 文字)。8 文字以上のはずです。もう一度入れてください。" "Too short (${#1} characters). It should have at least 8. Please try again." "너무 짧습니다 (${#1}자). 8자 이상이어야 합니다. 다시 입력하세요." \
      "太短（${#1} 个字符），应至少 8 个。请重新输入。" "太短（${#1} 個字元），應至少 8 個。請重新輸入。"
  elif [ "${#1}" -gt 63 ] && ! printf '%s' "$1" | grep -qE '^[0-9A-Fa-f]{64}$'; then
    m "長すぎます (${#1} 文字)。63 文字までのはずです。もう一度入れてください。" "Too long (${#1} characters). It should have at most 63. Please try again." "너무 깁니다 (${#1}자). 63자까지입니다. 다시 입력하세요." \
      "太长（${#1} 个字符），最多 63 个。请重新输入。" "太長（${#1} 個字元），最多 63 個。請重新輸入。"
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

# 大きさを聞かなくてよいか。前回の大きさがこのカードに入るときと、分けられないカードのとき
pages_fit() { [ -z "$max" ] || { [ -n "$PAGES" ] && [ "$PAGES" -le "$max" ]; }; }

# パソコンから見える専用の領域 (PUBLIC_HTML) の大きさを決める。残りを Linux が使う
choose_pages() {
  local typed
  [ -n "$max" ] || return 0
  if [ -z "$PAGES" ] || [ "$PAGES" -gt "$max" ]; then
    # URL を開くなら要らない。Linux には 16GB あれば足りる。小さいカードでは、分けないのを標準にする
    PAGES=0
    if [ -z "$URL" ] && [ "$size" -ge 28 ]; then PAGES=$((size - 16)); fi
  fi
  echo
  m "microSD の一部を、パソコンからページや動画を入れられる専用の領域 (PUBLIC_HTML) にできます。残りは Linux が使います。大きさは後から変えられません。" \
    "Part of the microSD can be a drive for your own pages and videos (PUBLIC_HTML), which you can open on a computer. Linux uses the rest. You cannot change the size later." \
    "microSD의 일부를 컴퓨터에서 페이지나 동영상을 넣을 수 있는 전용 영역(PUBLIC_HTML)으로 만들 수 있습니다. 나머지는 Linux가 사용합니다. 크기는 나중에 바꿀 수 없습니다." \
    "可以把 microSD 的一部分作为专用区域（PUBLIC_HTML），在电脑上放入页面和视频。其余部分由 Linux 使用。大小以后无法更改。" \
    "可以把 microSD 的一部分作為專用區域（PUBLIC_HTML），在電腦上放入頁面和影片。其餘部分由 Linux 使用。大小以後無法更改。"
  m "0 なら、専用の領域は作りません。それでも、microSD の public_html に約 400MB までページを置けます。" \
    "With 0, no drive is made. You can still put up to about 400MB of pages in public_html on the microSD." \
    "0이면 전용 영역을 만들지 않습니다. 그래도 microSD의 public_html에 약 400MB까지 페이지를 넣을 수 있습니다." \
    "输入 0 则不创建专用区域。仍可在 microSD 的 public_html 中放入约 400MB 以内的页面。" \
    "輸入 0 則不建立專用區域。仍可在 microSD 的 public_html 中放入約 400MB 以內的頁面。"
  while :; do
    ask typed "$(m "PUBLIC_HTML の大きさ (0 から $max GB)" "Size of PUBLIC_HTML (0 to $max GB)" "PUBLIC_HTML 크기 (0~$max GB)" "PUBLIC_HTML 的大小（0 到 $max GB）" "PUBLIC_HTML 的大小（0 到 $max GB）")" "$PAGES"
    if [[ $typed =~ ^[0-9]{1,5}$ ]] && [ "$((10#$typed))" -le "$max" ]; then
      PAGES=$((10#$typed))
      break
    fi
    m "0 から $max までの数字を入れてください。" "Please type a number from 0 to $max." "0에서 $max 사이의 숫자를 입력하세요." "请输入 0 到 $max 的数字。" "請輸入 0 到 $max 的數字。"
  done
  if [ "$PAGES" -gt 0 ]; then
    m "PUBLIC_HTML に ${PAGES}GB、Linux に $((size - PAGES))GB を使います。" "${PAGES}GB for PUBLIC_HTML, $((size - PAGES))GB for Linux." "PUBLIC_HTML에 ${PAGES}GB, Linux에 $((size - PAGES))GB를 사용합니다." \
      "PUBLIC_HTML 使用 ${PAGES}GB，Linux 使用 $((size - PAGES))GB。" "PUBLIC_HTML 使用 ${PAGES}GB，Linux 使用 $((size - PAGES))GB。"
  else
    m "分けずに、全部を Linux が使います。" "Linux uses the whole card." "나누지 않고 전부 Linux가 사용합니다." "不分区，全部由 Linux 使用。" "不分割，全部由 Linux 使用。"
  fi
  echo
}

check() {
  case "$URL$SSID$WIFI_PASSWORD" in
    *[[:cntrl:]]*)
      die "$(m "URL か Wi-Fi の設定に、使えない文字が入っています" "The URL or Wi-Fi settings contain characters that cannot be used" "URL 또는 Wi-Fi 설정에 사용할 수 없는 문자가 있습니다" \
        "URL 或 Wi-Fi 设置中包含无法使用的字符" "URL 或 Wi-Fi 設定中包含無法使用的字元")"
      ;;
  esac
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
      SSH) SSH=$value ;;
      PAGES) PAGES=$value ;;
    esac
  done <"$SAVED"
}

# 本人だけが読めるファイルに覚える (umask 077)
save() {
  mkdir -p "$(dirname "$SAVED")"
  printf '%s\n' "URL=$URL" "ROTATE=$ROTATE" "SSID=$SSID" "WIFI_PASSWORD=$WIFI_PASSWORD" "COUNTRY=$COUNTRY" "SSH=$SSH" "PAGES=$PAGES" >"$SAVED"
}

# SSH はパスワードを使わず、この Mac の鍵で入る
find_key() {
  for pub in ~/.ssh/id_ed25519.pub ~/.ssh/id_ecdsa.pub ~/.ssh/id_rsa.pub; do
    if [ -f "$pub" ]; then
      key=$(head -n 1 "$pub")
      return
    fi
  done
  m "この Mac に SSH の鍵がないので作ります: ~/.ssh/id_ed25519" "This Mac has no SSH key, so one is created: ~/.ssh/id_ed25519" "이 Mac에 SSH 키가 없어서 만듭니다: ~/.ssh/id_ed25519" \
    "这台 Mac 没有 SSH 密钥，正在创建：~/.ssh/id_ed25519" "這台 Mac 沒有 SSH 金鑰，正在建立：~/.ssh/id_ed25519"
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
manage_etc_hosts: true
timezone: $1
enable_ssh: $([ "$SSH" = n ] && echo false || echo true)
ssh_pwauth: false
users:
- name: pi
  shell: /bin/bash
  lock_passwd: true
  groups: [adm, dialout, cdrom, audio, users, sudo, video, games, plugdev, input, gpio, spi, i2c, netdev, render]
  sudo: "ALL=(ALL) NOPASSWD:ALL"
EOF
  [ "$SSH" = n ] || printf '  ssh_authorized_keys:\n  - %s\n' "$(quote "$key")"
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

SETUP=https://raw.githubusercontent.com/yjmtmtk/raspi-kiosk/main/setup.sh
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
  printf '\033[2J\033[H'
  printf '%s\n' "" "Kiosk setup" "-----------" "" "$@" "" "$(where)" | fold -s -w $((cols - 4)) | sed 's/^/  /'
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
  first=$(cat "/sys/class/block/${root##*/}/start")
  if [ ! -b "$part" ]; then
    start=$((($(blockdev --getsz "$disk") - pages * 1000000000 / 512) / 8192 * 8192))
    # Erase what an earlier use of the card left here, so that only our own drive is kept below
    dd if=/dev/zero of="$disk" bs=512 seek=$start count=8192 conv=notrunc,fsync
    echo "$start,+,7" | sfdisk -q --no-reread --append "$disk"
    partx -a --nr 3 "$disk"
    udevadm settle
  fi
  if [ -b "$part" ]; then
    start=$(cat "/sys/class/block/${part##*/}/start")
    echo ",$((start - first))" | sfdisk -q --no-reread -N 2 "$disk"
  else # Without the partition, use the whole card for Linux
    echo ",+" | sfdisk -q --no-reread -N 2 "$disk"
  fi
  partx -u --nr 2 "$disk"
  resize2fs "$root" || return 1
  [ -b "$part" ] || return 1
  # The Mac may have made the drive already, with pages in it
  if [ "$(blkid -p -s TYPE -o value "$part")" != exfat ]; then mkfs.exfat -q -L PUBLIC_HTML "$part" || return 1; fi
  mkdir -p $PUBLIC && mount -t exfat "$part" $PUBLIC || return 1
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
      printf '\r\033[K  %s' "${line:0:cols - 4}"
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
  cols=$(stty size 2>/dev/null | cut -d ' ' -f 2) # portrait has fewer columns
  [ "${cols:-0}" -ge 20 ] || cols=80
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
  mapfile -t last < <(LC_ALL=C grep -av '[^ -~]' /run/kiosk-setup.out | grep -v '^$' | tail -n 6)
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
