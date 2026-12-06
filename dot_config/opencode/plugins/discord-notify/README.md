# OpenCode の Discord 完了通知

回答の完了時に所要時間に関わらず指定ユーザーをメンションして通知し、
既定では 600 秒後にその通知を削除する。
所要時間には tool 実行や承認待ちも含む。

OpenCode の V2 plugin として動き、`~/.config/opencode/plugins/` から自動で読み込まれる。
追加のパッケージは不要。

このディレクトリの `config.json` は Codex の完了通知とも共用する唯一の設定で、
Codex は `~/.codex/discord-notify/config.json` を読まない。

## 設定する

chezmoi でコードと `config.example.json` を配置した後、各マシンで設定する。
Bot には対象チャンネルの閲覧・送信権限が必要。

初回は設定例をコピーして編集する。既存の `config.json` がある場合はコピーせず、
そのファイルを編集する。

```sh
install -m600 "$HOME/.config/opencode/plugins/discord-notify/config.example.json" \
  "$HOME/.config/opencode/plugins/discord-notify/config.json"
$EDITOR "$HOME/.config/opencode/plugins/discord-notify/config.json"
```

`config.json` に次を設定する。

- `bot_token`: 投稿する Bot のトークン。
- `channel_id`: 投稿先チャンネル ID。
- `mention_user_id`: メンションするユーザー ID。
- `delete_after_seconds`: 通知を投稿してから削除するまでの秒数。初期値は 600 秒。

Bot トークンを含む `config.json` は暗号化しても chezmoi の管理対象に加えない。
`.chezmoiignore` で除外している。トークンは各マシンで設定するか、
既存の設定ファイルを安全な方法でコピーする。
設定は通知のたびに読み直すため、変更に OpenCode の再起動は要らない。

## 動作と検証

`session.execution.started` でセッションごとに開始時刻を記録し、
`session.execution.succeeded` でイベントの時刻から経過時間を求めて Discord REST API に投稿する。
投稿後、`delete_after_seconds` 秒のタイマーで同じメッセージを削除する。
タイマーは OpenCode のプロセス内にだけあるため、削除前に OpenCode を終了すると通知は残る。
サブエージェントの子セッションは完了イベントを出すが、親セッションの回答に含まれるため通知しない。
グローバルプラグインは location（プロジェクト）ごとに読み込まれ、どのインスタンスも全イベントを受け取る。
そのため、セッションの location が自分のインスタンスの location と一致する場合だけ通知し、同じ回答で複数回投稿しない。
失敗と中断では開始時刻を捨て、通知しない。
設定前から実行中だった回答は、開始時刻がないため通知しない。

通知には `ユーザー@ホスト:作業ディレクトリ`・セッション名・所要時間・直前のプロンプトを載せる。
プロンプトはセッションの最後の user メッセージをコードブロックに入れ、通知全体が Discord の 2,000 文字制限に収まるよう末尾を省略する。
メンションは `mention_user_id` のユーザーだけ許可する。

投稿と削除は 1 回だけ試み、失敗は OpenCode のログへ記録する。
自動再送はしない。送信失敗で回答処理を止めない。
送信タイムアウトは 10 秒。

`config.json` がない場合は起動時に一度だけログへ記録し、通知しない。

実際の Discord へ送らずに、本文・投稿・削除・設定を検証する（node は mise で導入）。
イベントから通知までのつなぎは、`delete_after_seconds` を短くして回答を 1 回実行し、実際の投稿と削除で確認する。

```sh
node --test "$HOME/.config/opencode/plugins/discord-notify/"
```

仕様: [OpenCode plugins](https://opencode.ai/v2/docs/build/plugins)、
[Discord messages](https://docs.discord.com/developers/resources/message#create-message)。
