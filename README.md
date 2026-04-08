# raspi-kiosk

Raspberry Pi をキオスクモードにセットアップするスクリプト集です。

## スクリプト一覧

| スクリプト | 内容 |
|---|---|
| `v001.sh` | Chromium全画面キオスク (1920x1080 横画面) |
| `v001-90.sh` | Chromium全画面キオスク (1920x1080 縦画面90度回転) |

## 使い方

### 1. Raspberry Pi OS Lite をSDカードに書き込む

Raspberry Pi Imager 等を使用してください。

### 2. スクリプトを取得・実行

```bash
# 横画面の場合
curl -LO https://raw.githubusercontent.com/yjmtmtk/raspi/main/v001.sh
bash v001.sh

# 縦画面(90度回転)の場合
curl -LO https://raw.githubusercontent.com/yjmtmtk/raspi/main/v001-90.sh
bash v001-90.sh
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
