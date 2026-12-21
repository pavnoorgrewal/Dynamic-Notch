#!/usr/bin/env python3
"""Convert a CLI hook event to a local Dynamic Notch status entry."""
import datetime
import fcntl
import json
import os
from pathlib import Path
import sys
import tempfile

DEFAULT_FEED = Path.home() / "Library/Application Support/Dynamic Notch/agent-status.json"
PROVIDERS = {
    "codex": ("Codex", {"SessionStart": "Ready", "UserPromptSubmit": "Working",
                        "PermissionRequest": "Approval requested", "Stop": "Turn complete"}),
    "claude": ("Claude Code", {"SessionStart": "Ready", "UserPromptSubmit": "Working",
                               "PermissionRequest": "Approval requested", "Stop": "Turn complete",
                               "StopFailure": "Failed", "SessionEnd": "Session ended"}),
    "gemini": ("Gemini CLI", {"SessionStart": "Ready", "BeforeAgent": "Working",
                              "AfterAgent": "Turn complete", "SessionEnd": "Session ended"}),
}


def record(provider, payload, feed):
    name, events = PROVIDERS[provider]
    session = payload.get("session_id")
    event = payload.get("hook_event_name")
    if not isinstance(session, str) or not 1 <= len(session) <= 160 or not isinstance(event, str):
        return
    status = events.get(event)
    if event == "Notification":
        kind = payload.get("notification_type")
        if kind == "permission_prompt":
            status = "Approval requested"
        elif kind in ("idle_prompt", "elicitation_dialog"):
            status = "Waiting for input"
        else:
            status = "Attention requested"
    if status is None:
        return

    identifier = f"{provider}:{session}"
    now = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")
    feed.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    lock_path = feed.with_suffix(".lock")
    fd = os.open(lock_path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "r+") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            if feed.is_symlink() or (feed.exists() and feed.stat().st_size > 131_072):
                return
            entries = json.loads(feed.read_text(encoding="utf-8")) if feed.exists() else []
        except (OSError, ValueError):
            return
        if not isinstance(entries, list):
            return
        entries = [entry for entry in entries if isinstance(entry, dict)]
        old = next((entry for entry in entries if entry.get("id") == identifier), {})
        updated = {
            "id": identifier, "agent": name, "task": "Local CLI session",
            "status": status, "startedAt": old.get("startedAt", now),
        }
        rows = [updated] + [entry for entry in entries if entry.get("id") != identifier][:31]
        temp = None
        try:
            with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=feed.parent, delete=False) as file:
                temp = Path(file.name)
                json.dump(rows, file)
            os.replace(temp, feed)
        finally:
            if temp is not None:
                temp.unlink(missing_ok=True)


def main():
    if len(sys.argv) not in (2, 3) or sys.argv[1] not in PROVIDERS:
        return
    raw = sys.stdin.buffer.read(1_048_577)
    if len(raw) > 1_048_576:
        return
    payload = json.loads(raw)
    if isinstance(payload, dict):
        record(sys.argv[1], payload, Path(sys.argv[2]).expanduser() if len(sys.argv) == 3 else DEFAULT_FEED)


if __name__ == "__main__":
    try:
        main()
    except (OSError, UnicodeError, ValueError):
        # Status collection must never block or change the agent's decision.
        pass
