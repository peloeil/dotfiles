# Codex の Discord 完了通知

回答の完了時に所要時間に関わらず指定ユーザーをメンションして通知し、
既定では 600 秒後にその通知を削除する。
所要時間にはコマンド実行や承認待ちも含む。

uv（mise で導入）と、`UserPromptSubmit` / `Interrupt` / `notify` に対応した
Codex CLI が必要。Python 本体は uv が用意し、追加の Python パッケージは不要。

## 設定する

通知の設定は OpenCode 側の
`~/.config/opencode/plugins/discord-notify/config.json` に1か所だけ置き、
Codex も同じファイルを読む。Codex 側に `config.json` は置かない。
設定項目と作成手順、共通の通知仕様（削除までの時間・送信制限・タイムアウト等）は
[OpenCode の通知 README](../../dot_config/opencode/plugins/discord-notify/README.md)
（配布先: `~/.config/opencode/plugins/discord-notify/README.md`）を参照する。

設定後、インストーラーで Codex に登録する。

```sh
uv run --script "$HOME/.codex/discord-notify/install.py"
```

登録後は Codex を再起動し、`/hooks` でこのディレクトリの `notify.py` を
呼ぶ `UserPromptSubmit` と `Interrupt` をレビューして信頼済みにする。
Codex は新しいフックを信頼済みにするまで実行しない。

## 登録と更新

インストーラーは `$CODEX_HOME`（既定は `~/.codex`）の `config.toml` と
`hooks.json` に登録する。通知ディレクトリの権限は 700、`config.json` は 600 に設定する。
既存の設定を保ち、再実行しても同じフックを重複登録しない。
別の `notify` コマンドやインラインのフック定義がある場合は上書きせず停止する。
変更前のファイルは初回だけ `*.before-discord-notify` に保存する。

chezmoi の after script は `run_onchange` で、初回または前回成功時から
スクリプトの展開内容が変わったときに実行される。`notify.py` と `install.py` の
ハッシュを含むため、これらのコード更新時も再登録する。
`~/.local/bin/codex` が実行できないか、共有の `config.json` がなければスキップする。
スキップ後に不足分を用意した場合は、上の `install.py` を直接実行する。

## 動作と検証

`UserPromptSubmit` で会話 ID とターン ID ごとに開始時刻を記録し、
`notify` の `agent-turn-complete` で経過時間を求めて Discord REST API に投稿する。
投稿後、Codex から切り離したプロセスが `delete_after_seconds` 秒待って同じメッセージを削除する。
削除前にマシンを止めると通知は残る。削除の失敗はどこにも記録しない。
同じターンへの追加入力で開始時刻をリセットしない。
中断時は記録を削除し、完了イベントの重複でも再通知しない。
設定前から実行中だった回答は、開始時刻がないため通知しない。
プロセス間で共通の単調増加時計を使うため、システム時刻の変更に影響されない。

直前のプロンプトは完了イベントの `input-messages` の最後の項目を使う。
セッション名は `$CODEX_HOME/session_index.jsonl`（既定は `~/.codex/session_index.jsonl`）から読み、取得できない場合はセッション ID を表示する。
送信失敗時は標準エラーへ記録し、Codex の処理は止めない。
強制終了で残った `state/` 内のファイルは、実行中の回答がないときに削除できる。

実際の Discord へ送らずに検証する:

```sh
uv run --no-project python -m unittest discover -s "$HOME/.codex/discord-notify" -p 'test_*.py' -v
```

仕様: [Codex hooks](https://developers.openai.com/ja-JP/docs/hooks)、
[Codex notify](https://developers.openai.com/ja-JP/docs/config-file/config-advanced#通知)、
[Discord messages](https://docs.discord.com/developers/resources/message#create-message)。
