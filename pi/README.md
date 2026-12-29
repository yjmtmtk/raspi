# pi.yjm.app

長いアドレスを打たずに導入するための、短い入口です。Cloudflare Workers で動きます。

```bash
curl -L https://pi.yjm.app | bash          # 横画面
curl -L https://pi.yjm.app | bash -s 90    # 縦画面
```

- `install.sh` が返ります。`install.sh` は GitHub の main から `latest` に書いた版を取り、ファイルに保存してから実行します
- 取れなかったときや途中で切れたときは、何も変えずに止まります
- ブラウザで開くと、このリポジトリの説明に移ります

## 直すとき

- キオスクのスクリプトを直したとき: main に入れるだけです（GitHub 側の都合で、反映に 5 分ほどかかることがあります）
- 新しい版（`v005.sh` など）に切り替えるとき: `latest` を書き換えて main に入れます
- `install.sh` か `worker.ts` を直したとき: `npm ci && npx cf auth login && npm run deploy`
