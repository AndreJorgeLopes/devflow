#!/usr/bin/env python3
"""Reserve one local handoff and allow its owner to claim dispatch once."""

import hashlib
import hmac
import os
import re
import secrets
import stat
import sys


def directory(parent, name, create=False):
    if create:
        try:
            os.mkdir(name, 0o700, dir_fd=parent)
        except FileExistsError:
            pass
        os.fsync(parent)
    return os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)


def new_file(parent, name, value):
    fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=parent)
    with os.fdopen(fd, "w", encoding="utf-8") as stream:
        stream.write(value)
        stream.flush()
        os.fsync(stream.fileno())


def main():
    if len(sys.argv) not in (6, 7):
        raise ValueError("usage: handoff-state.py ACTION ROOT SLUG PHASE NEXT [EVENT]")
    action, root, slug, phase, next_phase = sys.argv[1:6]
    if not os.path.isabs(root) or slug in {".", ".."} or not re.fullmatch(r"[A-Za-z0-9_.-]+", slug):
        raise ValueError("invalid worktree path or branch slug")
    if (phase, next_phase) not in {("spec", "plan"), ("plan", "lock-tests"), ("lock-tests", "impl")}:
        raise ValueError("invalid phase transition")
    if action not in {"reserve", "claim", "freeze", "event"} or (action == "event") != (len(sys.argv) == 7):
        raise ValueError("invalid action")

    root_fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    parent = root_fd
    for part in (".devflow", "state", slug):
        parent = directory(parent, part, create=action == "reserve")
    name = f"handoff-{phase}-to-{next_phase}"
    if action == "reserve":
        os.mkdir(name, 0o700, dir_fd=parent)
        record = directory(parent, name)
        token = secrets.token_hex(32)
        new_file(record, "owner.sha256", hashlib.sha256(token.encode()).hexdigest())
        new_file(record, "events", f"reserved: {phase} -> {next_phase}\n")
        os.fsync(record)
        os.fsync(parent)
        print(token)
        return

    record = directory(parent, name)
    token = os.environ.get("HANDOFF_OWNER_TOKEN", "")
    fd = os.open("owner.sha256", os.O_RDONLY | os.O_NOFOLLOW, dir_fd=record)
    with os.fdopen(fd, encoding="utf-8") as stream:
        expected = stream.read()
    actual = hashlib.sha256(token.encode()).hexdigest()
    if not token or not hmac.compare_digest(actual, expected):
        raise ValueError("not the handoff owner")
    if action == "claim":
        new_file(record, "dispatch-claimed", "claimed\n")
        os.fsync(record)
    elif action == "freeze":
        new_file(record, "frozen.md", sys.stdin.read())
        os.fsync(record)
    else:
        message = sys.argv[6]
        if "\n" in message or "\r" in message:
            raise ValueError("invalid event")
        fd = os.open("events", os.O_WRONLY | os.O_APPEND | os.O_NOFOLLOW, dir_fd=record)
        with os.fdopen(fd, "a", encoding="utf-8") as stream:
            info = os.fstat(stream.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
                raise ValueError("invalid event file")
            stream.write(message + "\n")
            stream.flush()
            os.fsync(stream.fileno())


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as exc:
        print(f"handoff state blocked: {exc}", file=sys.stderr)
        sys.exit(1)
