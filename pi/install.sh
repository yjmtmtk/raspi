#!/bin/bash
#
# Raspberry Pi を全画面のキオスクにする (https://github.com/yjmtmtk/raspi)
#
#   curl -L https://pi.yjm.app | bash             横画面
#   curl -L https://pi.yjm.app | bash -s 90       縦画面 (上下が逆になるときは 270)
#   curl -L https://pi.yjm.app | bash -s undo     入れる前の状態に戻す
#
# GitHub から新しい版のスクリプトを取り、ファイルにしてから実行する。

# 途中までしか届かなかったときに半端に動かないよう、全体を関数に入れる
main() {
  set -euo pipefail
  local base=${KIOSK_BASE:-https://raw.githubusercontent.com/yjmtmtk/raspi/main} name file

  name=$(get "$base/pi/latest") || fail
  [[ $name =~ ^v[0-9]+\.sh$ ]] || fail
  dir=$(mktemp -d) # 終わるときの片付けでも使うので local にしない
  trap 'rm -rf -- "$dir"' EXIT
  file=$dir/$name
  get "$base/$name" >"$file" || fail
  { head -n1 "$file" | grep -q '^#!/bin/bash' && bash -n "$file"; } || fail

  # 標準入力はこのスクリプト自身が流れてくる管なので、キーボードにつなぎ直す
  if { : </dev/tty; } 2>/dev/null; then
    bash "$file" "$@" </dev/tty
  else
    bash "$file" "$@" </dev/null
  fi
}

get() { curl -fsSL --retry 3 --connect-timeout 15 "$1"; }

fail() {
  echo "GitHub からスクリプトを取れませんでした。設定は何も変えていません。ネットワークを確かめて、もう一度実行してください。" >&2
  exit 1
}

main "$@"
