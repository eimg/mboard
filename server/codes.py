"""Operator CLI. Read ordinary codes on stdin. Generate recovery codes privately."""

import secrets
import sqlite3
import sys
import time

from enrollment import RECOVERY_SEATS, digest
from settings import CONFIG


def update(db, action, code, replacement=None):
    with db:
        db.execute("BEGIN IMMEDIATE")
        if action == "recovery":
            now = int(time.time())
            # Reserve a pilot seat at issue time, including paused invitations.
            # Expired/revoked unused codes release seats. Redemptions are final.
            taken = db.execute(
                """SELECT count(*) FROM recovery JOIN codes ON code=hash
                WHERE redeemed IS NOT NULL OR (state!='revoked' AND expires>?)""",
                (now,),
            ).fetchone()[0]
            if taken >= RECOVERY_SEATS:
                raise ValueError("Recovery pilot is full")
            db.execute(
                "INSERT INTO codes(hash,state,expires,capacity) VALUES(?,'active',?,1)",
                (code, now + 86400),
            )
            db.execute("INSERT INTO recovery(code) VALUES(?)", (code,))
            return
        if action == "issue":
            db.execute("INSERT INTO codes(hash,state) VALUES(?,'active')", (code,))
            return
        if action == "rotate":
            if db.execute("SELECT 1 FROM recovery WHERE code=?", (code,)).fetchone():
                raise ValueError("Recovery codes cannot be transferred")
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
    if action == "recovery":
        if sys.stdout.isatty():
            sys.exit("Redirect the recovery invitation to a new protected file")
        invitation = "-".join(secrets.token_hex(4).upper() for _ in range(4))
        code = digest(invitation)
    else:
        code = digest(sys.stdin.readline())
    replacement = digest(sys.stdin.readline()) if action == "rotate" else None
    with sqlite3.connect(
        CONFIG.require_deployment().database.as_uri() + "?mode=rw", uri=True
    ) as db:
        update(db, action, code, replacement)
    print(invitation if action == "recovery" else "Updated")
