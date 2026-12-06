#!/usr/bin/env -S uv run --quiet --script
# /// script
# requires-python = ">=3.11"
# ///
"""Notify Discord after each Codex turn and delete the message later, using only the standard library."""

import argparse
import hashlib
import json
import os
import pwd
import re
import socket
import subprocess
import sys
import time
from collections.abc import Mapping
from dataclasses import dataclass, field
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parent
# Shared with the OpenCode notifier, which owns the only copy of the settings.
CONFIG_PATH = Path(
    "~/.config/opencode/plugins/discord-notify/config.json"
).expanduser()


@dataclass(frozen=True, slots=True)
class Settings:
    bot_token: str = field(repr=False)
    channel_id: str
    mention_user_id: str
    delete_after_seconds: int


def required_string(data: Mapping[str, object], key: str) -> str:
    value = data.get(key)
    if not isinstance(value, str) or not value.strip():
        raise ValueError(f"{key} must be a nonempty string")
    return value


def load_settings() -> Settings:
    data = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValueError("config.json must contain an object")
    token = required_string(data, "bot_token")
    if any(char.isspace() for char in token):
        raise ValueError("bot_token must not contain whitespace")
    for key in ("channel_id", "mention_user_id"):
        value = required_string(data, key)
        if not value.isascii() or not value.isdecimal() or not 0 < int(value) < 2**64:
            raise ValueError(f"{key} must be a Discord snowflake ID")
    delete_after = data.get("delete_after_seconds", 600)
    if type(delete_after) is not int or delete_after <= 0:
        raise ValueError("delete_after_seconds must be a positive integer")
    return Settings(token, data["channel_id"], data["mention_user_id"], delete_after)


def state_path(root: Path, session_id: str, turn_id: str) -> Path:
    key = json.dumps([session_id, turn_id]).encode()
    return root / "state" / hashlib.sha256(key).hexdigest()


def session_name(session_id: str) -> str:
    codex_dir = Path(os.environ.get("CODEX_HOME", "~/.codex")).expanduser()
    name = session_id
    # ponytail: read Codex's local name cache; use thread/read if its format changes.
    try:
        with (codex_dir / "session_index.jsonl").open(encoding="utf-8") as stream:
            for line in stream:
                try:
                    entry = json.loads(line)
                except ValueError:
                    continue
                if isinstance(entry, dict) and entry.get("id") == session_id:
                    value = entry.get("thread_name")
                    name = (
                        value
                        if isinstance(value, str) and value.strip()
                        else session_id
                    )
    except (OSError, UnicodeError):
        pass
    return name


def truncate(text: str, limit: int) -> str:
    encoded = text.encode("utf-16-le")
    if len(encoded) <= limit * 2:
        return text
    return encoded[: (limit - 1) * 2].decode("utf-16-le", errors="ignore") + "…"


def discord_request(
    settings: Settings, path: str, method: str, payload: object = None
) -> Request:
    return Request(
        f"https://discord.com/api/v10/channels/{settings.channel_id}/messages{path}",
        data=None
        if payload is None
        else json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        headers={
            "Authorization": f"Bot {settings.bot_token}",
            "Content-Type": "application/json; charset=utf-8",
            "User-Agent": "CodexDiscordNotify/1.0",
        },
        method=method,
    )


def send_notification(
    settings: Settings, cwd: str, elapsed: float, name: str, prompt: str
) -> str:
    minutes, seconds = divmod(int(elapsed), 60)
    header = (
        f"<@{settings.mention_user_id}> Codex の回答が完了した。\n"
        f"{truncate(f'{pwd.getpwuid(os.getuid()).pw_name}@{socket.gethostname()}:{cwd}', 400)}\n"
        f"セッション: {truncate(name, 160)}\n"
        f"所要時間: {minutes} 分 {seconds} 秒\n\n"
        "直前のプロンプト:"
    )
    # A fence longer than any backtick run in the prompt cannot be closed by the prompt itself.
    longest_run = max((len(run) for run in re.findall(r"`+", prompt)), default=0)
    fence = "`" * max(3, longest_run + 1)
    # Truncate the prompt, not the whole message, so the closing fence survives
    # Discord's 2,000-character limit.
    budget = 2000 - len(header.encode("utf-16-le")) // 2 - 2 * (len(fence) + 1) - 1
    content = "\n".join((header, fence, truncate(prompt, budget), fence))
    payload = {
        "content": content,
        "allowed_mentions": {"parse": [], "users": [settings.mention_user_id]},
    }
    with urlopen(discord_request(settings, "", "POST", payload), timeout=10) as response:
        message = json.loads(response.read())
    if not isinstance(message, dict) or not isinstance(message.get("id"), str):
        raise ValueError("Discord response has no message id")
    return message["id"]


def schedule_deletion(message_id: str) -> None:
    # Codex waits for notify to exit, so the wait runs in a detached process. Its
    # output goes nowhere: an inherited pipe would keep Codex waiting until deletion.
    subprocess.Popen(
        [sys.executable, str(Path(__file__).resolve()), "delete", message_id],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


def delete_notification(message_id: str) -> None:
    if not message_id.isascii() or not message_id.isdecimal():
        raise ValueError("message id must be a Discord snowflake ID")
    settings = load_settings()
    time.sleep(settings.delete_after_seconds)
    try:
        with urlopen(
            discord_request(settings, f"/{message_id}", "DELETE"), timeout=10
        ) as response:
            response.read()
    except HTTPError as error:
        # 404 means the user already deleted it by hand.
        if error.code != 404:
            raise


def handle(mode: str, event: Mapping[str, object], root: Path = ROOT) -> None:
    complete = mode == "complete"
    if complete and event.get("type") != "agent-turn-complete":
        return
    session_id = required_string(event, "thread-id" if complete else "session_id")
    turn_id = required_string(event, "turn-id" if complete else "turn_id")
    path = state_path(root, session_id, turn_id)
    if mode == "start":
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        try:
            descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        except FileExistsError:
            return
        with os.fdopen(descriptor, "w") as stream:
            stream.write(str(time.monotonic_ns()))
        return
    if mode == "interrupt":
        path.unlink(missing_ok=True)
        return
    try:
        started = int(path.read_text())
        path.unlink()
    except FileNotFoundError:
        return
    elapsed = (time.monotonic_ns() - started) / 1_000_000_000
    messages = event.get("input-messages")
    prompt = messages[-1] if isinstance(messages, list) and messages else None
    if not isinstance(prompt, str) or not prompt.strip():
        prompt = "テキストなし"
    # ponytail: one delivery attempt; add an outbox if retries become necessary.
    message_id = send_notification(
        load_settings(),
        required_string(event, "cwd"),
        elapsed,
        session_name(session_id),
        prompt,
    )
    schedule_deletion(message_id)


def main(argv: list[str] | None = None, root: Path = ROOT) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("start", "complete", "interrupt", "delete"))
    parser.add_argument("event", nargs="?", help="event JSON, or the message id for delete")
    args = parser.parse_args(argv)
    try:
        if args.mode == "delete":
            delete_notification(args.event or "")
            return 0
        event = json.loads(args.event if args.event is not None else sys.stdin.read())
        if not isinstance(event, dict):
            raise ValueError("event must be a JSON object")
        handle(args.mode, event, root)
    except (OSError, ValueError) as error:
        print(f"Codex Discord notification failed: {error}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
