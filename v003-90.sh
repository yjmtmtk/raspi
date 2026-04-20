#!/bin/bash

if [ ! -f /boot/firmware/kiosk_url.txt ]; then
  echo ""
  echo "kiosk_url.txt 作成"
  read -p "表示するURLを入力してください: " KIOSK_URL
  [ -z "$KIOSK_URL" ] && KIOSK_URL="https://example.com"
  echo "$KIOSK_URL" | sudo tee /boot/firmware/kiosk_url.txt > /dev/null
fi

echo ""
echo "パッケージ更新"

sudo apt-get update

echo ""
echo "必要パッケージインストール"

sudo apt-get install -y --no-install-recommends \
sway \
chromium \
pipewire \
pipewire-pulse \
wireplumber \
libgl1-mesa-dri \
libegl1 \
fonts-ipafont-gothic \
fonts-ipafont-mincho \
cec-utils

echo ""
echo "自動ログイン設定 (Console)"

sudo raspi-config nonint do_boot_behaviour B2 || true

echo ""
echo "Sway 起動スクリプト作成"

mkdir -p ~/.config/sway

cat <<'EOF' > ~/.config/sway/config
seat seat0 hide_cursor 3000

output * mode 1920x1080 scale 1 transform 90

# HDMI音量
exec_always wpctl set-volume @DEFAULT_AUDIO_SINK@ 1.0
exec_always wpctl set-mute @DEFAULT_AUDIO_SINK@ 0

exec bash -c '\
  until ping -c1 1.1.1.1 >/dev/null 2>&1; do sleep 1; done; \
  URL=$(tr -d "\r\n" < /boot/firmware/kiosk_url.txt 2>/dev/null | sed "s/^[[:space:]]*//;s/[[:space:]]*$//"); \
  [ -z "$URL" ] && URL="https://example.com"; \
  IP=""; \
  until [ -n "$IP" ]; do \
    IP=$(ip -4 addr show scope global | grep -oE "inet [0-9.]+" | cut -d" " -f2 | head -n1); \
    sleep 1; \
  done; \
  case "$URL" in *\?*) URL="${URL}&ip=${IP}" ;; *) URL="${URL}?ip=${IP}" ;; esac; \
  while pgrep -x sway >/dev/null; do \
    /usr/bin/chromium \
      --ozone-platform=wayland \
      --disable-features=WebRTCPipeWireCapturer,WebRtcPipeWireCamera \
      --kiosk \
      --no-first-run \
      --no-default-browser-check \
      --disable-session-crashed-bubble \
      --autoplay-policy=no-user-gesture-required \
      --use-fake-ui-for-media-stream \
      --disable-pinch \
      --overscroll-history-navigation=0 \
      --enable-gpu \
      --enable-zero-copy \
      --app="$URL"; \
    sleep 1; \
  done'
EOF

echo ""
echo "自動起動設定 (.bash_profile)"

cat <<'EOF' > ~/.bash_profile
if [ -n "$SSH_CONNECTION" ]; then
  return
fi

KEYBOARD_PRESENT=$(ls /dev/input/by-id/*-kbd 2>/dev/null | wc -l)

if [ "$KEYBOARD_PRESENT" -gt 0 ]; then
    echo "Press ESC within 3 seconds for maintenance mode..."

    read -t 3 -n 1 key

    if [[ $key == $'\e' ]]; then
        echo "Maintenance mode"
        exec bash
    fi
fi

if [[ -z "$WAYLAND_DISPLAY" && "$(tty)" == "/dev/tty1" ]]; then
    
    echo "on 0" | cec-client -s -d 1 >/dev/null 2>&1
    sleep 1
    echo "as" | cec-client -s -d 1 >/dev/null 2>&1
    
    while true
    do
        sway
        sleep 1
    done
fi
EOF

echo ""
echo "WebRTC向けカーネルパラメータ設定"
cat <<'EOF' | sudo tee /etc/sysctl.d/99-webrtc-tuning.conf
net.core.rmem_max = 1048576
net.core.wmem_max = 1048576
net.core.rmem_default = 262144
net.core.wmem_default = 262144
EOF

echo ""
echo "スクリーン消灯防止"

grep -q consoleblank /boot/firmware/cmdline.txt || \
sudo sed -i '1 s/$/ consoleblank=0/' /boot/firmware/cmdline.txt

echo ""
echo "起動画面非表示"

grep -q " quiet" /boot/firmware/cmdline.txt || \
sudo sed -i '1 s/$/ quiet/' /boot/firmware/cmdline.txt

grep -q " loglevel=0" /boot/firmware/cmdline.txt || \
sudo sed -i '1 s/$/ loglevel=0/' /boot/firmware/cmdline.txt

echo ""
echo "USB無線リモコンの電源オフ機能を無効化"
cat <<'EOF' | sudo tee /etc/udev/rules.d/99-disable-remote-power.rules
ACTION=="add", SUBSYSTEM=="input", ATTRS{idVendor}=="1915", ATTRS{idProduct}=="1025", TAG-="power-switch"
EOF

echo ""
echo "HDMI縦画面設定 (カーネルレベル回転)"

grep -q "video=HDMI-A-1:1920x1080@60,rotate=270" /boot/firmware/cmdline.txt || \
sudo sed -i '1 s|video=HDMI-A-1:1920x1080@60[^ ]*||;1 s/$/ video=HDMI-A-1:1920x1080@60,rotate=270/' /boot/firmware/cmdline.txt

echo ""
echo "インストール完了。5秒後に再起動します..."

sleep 5
sudo reboot
