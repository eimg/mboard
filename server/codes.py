"""Operator CLI. Read invitation codes only from standard input."""

import sqlite3
import sys

from enrollment import digest
from settings import CONFIG


def update(db, action, code, replacement=None):
    with db:
        db.execute("BEGIN IMMEDIATE")
        if action == "issue":
            db.execute("INSERT INTO codes(hash,state) VALUES(?,'active')", (code,))
            return
        if action == "rotate":
            if (
                not replacement
                or not db.execute(
                    """INSERT INTO codes(hash,state,expires,capacity)
                SELECT ?,state,expires,capacity FROM codes WHERE hash=? AND state='active'""",
                    (replacement, code),
                ).rowcount
            ):
                raise ValueError("Missing active invitation")
            db.execute("UPDATE devices SET code=? WHERE code=?", (replacement, code))
            action = "revoke"
        state = {"pause": "paused", "resume": "active", "revoke": "revoked"}[action]
        if not db.execute(
            "UPDATE codes SET state=? WHERE hash=? AND state!='revoked'", (state, code)
        ).rowcount:
            raise ValueError("Unknown or revoked invitation")
        if action == "revoke":
            db.execute("DELETE FROM devices WHERE code=?", (code,))


if __name__ == "__main__":
    action = sys.argv[1]
    code = digest(sys.stdin.readline())
    replacement = digest(sys.stdin.readline()) if action == "rotate" else None
    with sqlite3.connect(
        CONFIG.require_deployment().database.as_uri() + "?mode=rw", uri=True
    ) as db:
        update(db, action, code, replacement)
    print("Updated")
