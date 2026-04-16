# raspi-kiosk

Raspberry Pi をキオスクモードにセットアップするスクリプト集です。

## 対象環境

- Raspberry Pi OS Lite (Debian Trixie / 64-bit)
- Kernel 6.12 / Debian 13

## スクリプト一覧

| スクリプト | 内容 | 回転方式 | WebRTCチューニング | リモコン電源キー無効化 | Chromium起動モード |
|---|---|---|---|---|---|
| `v001.sh` | Chromium全画面キオスク (横画面) | - | - | - | `--kiosk` |
| `v001-90.sh` | Chromium全画面キオスク (縦画面90度) | Sway transform | - | - | `--kiosk` |
| `v002.sh` | Chromium全画面キオスク (横画面) | - | あり | - | `--kiosk` |
| `v002-90.sh` | Chromium全画面キオスク (縦画面90度) | カーネル rotate + Sway transform | あり | - | `--kiosk` |
| `v003.sh` | Chromium全画面キオスク (横画面) | - | あり | あり | `--kiosk --app` |
| `v003-90.sh` | Chromium全画面キオスク (縦画面90度) | カーネル rotate + Sway transform | あり | あり | `--kiosk --app` |

## 使い方

### 1. Raspberry Pi OS Lite をSDカードに書き込む

Raspberry Pi Imager 等を使用してください。

### 2. スクリプトを取得・実行

```bash
# 横画面の場合
curl -LO https://raw.githubusercontent.com/yjmtmtk/raspi/main/v003.sh
bash v003.sh

# 縦画面(90度回転)の場合
curl -LO https://raw.githubusercontent.com/yjmtmtk/raspi/main/v003-90.sh
bash v003-90.sh
```

初回実行時に表示URLの入力を求められます。未入力の場合は `https://example.com` が設定されます。

URLを後から変更する場合:

```bash
echo "https://example.com/signage" | sudo tee /boot/firmware/kiosk_url.txt
sudo reboot
```

### 3. 再起動

スクリプト完了後、自動的に再起動します。

## メンテナンスモード

キーボードが接続されている場合、起動時に3秒間 **ESCキー** を押すと通常のシェルに入れます。

## 備考

- SSH接続時はキオスクモードに入りません（通常のシェルになります）
- HDMI出力は `1920x1080@60Hz` に固定されます
- 音量はデフォルトで最大に設定されます
- `v002` 系以降はWebRTC通信向けにUDPバッファサイズを拡張します (`/etc/sysctl.d/99-webrtc-tuning.conf`)
- `-90` 付きスクリプトはカーネル rotate と Sway transform を併用します（カーネルのみだとSway側が回転しないため両方必須）
- `v003` 系は以下を追加しています:
  - USB無線リモコン（VendorID `1915` / ProductID `1025`）の電源キーで勝手にシャットダウンしないよう、udevルール (`/etc/udev/rules.d/99-disable-remote-power.rules`) で `power-switch` タグを外します
  - Chromium起動時に `--app` を併用し、キーボードのホームキー等によるナビゲーション誤動作を抑制します
