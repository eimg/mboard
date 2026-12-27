"""Local operator controls. No public admin routes, content or IP addresses."""

import argparse
import re
import sqlite3
import time
from datetime import UTC, datetime

from settings import CONFIG


def change(db, action, prefix, hours=None):
    if action not in ("suspend", "resume") or not re.fullmatch("[0-9a-f]{16,64}", prefix):
        raise ValueError("Use an installation ID from clients list")
    if hours is not None and (action != "suspend" or not 1 <= hours <= 8760):
        raise ValueError("Use 1 to 8760 hours, or omit for indefinite suspension")
    with db:
        db.execute("BEGIN IMMEDIATE")
        matches = db.execute(
            "SELECT kid FROM (SELECT kid FROM devices UNION SELECT kid FROM personal) WHERE kid GLOB ? LIMIT 2", (prefix + "*",)
        ).fetchall()
        if len(matches) != 1:
            raise ValueError("Unknown or ambiguous installation")
        kid = matches[0][0]
        if action == "suspend":
            until = int(time.time()) + hours * 3600 if hours else None
            db.execute("INSERT OR REPLACE INTO suspensions VALUES(?,?)", (kid, until))
        elif not db.execute("DELETE FROM suspensions WHERE kid=?", (kid,)).rowcount:
            raise ValueError("No suspension for this installation")


def listing(db, limit):
    now = int(time.time())
    day = datetime.fromtimestamp(now, UTC).date().isoformat()
    return db.execute(
        """SELECT substr(d.kid,1,16),coalesce(c.n,0),coalesce(b.amount,0),
         CASE WHEN s.kid IS NULL THEN '-' WHEN s.until IS NULL THEN 'indefinite'
              ELSE datetime(s.until,'unixepoch') END
        FROM (SELECT kid FROM devices UNION SELECT kid FROM personal) d
        LEFT JOIN counts c ON d.kid=c.key AND c.day=?
        LEFT JOIN client_budget b ON d.kid=b.kid AND b.day=?
        LEFT JOIN suspensions s ON d.kid=s.kid AND (s.until IS NULL OR s.until>?)
        ORDER BY s.kid IS NOT NULL DESC,3 DESC,2 DESC,1 LIMIT ?""",
        (day, day, now, limit),
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    subs = parser.add_subparsers(dest="action", required=True)
    subs.add_parser("list").add_argument("--limit", type=int, default=30)
    for action in ("suspend", "resume"):
        cmd = subs.add_parser(action)
        cmd.add_argument("prefix")
        if action == "suspend":
            cmd.add_argument("--hours", type=int)
    args = parser.parse_args()
    with sqlite3.connect(
        CONFIG.require_deployment().database.as_uri() + "?mode=rw", uri=True
    ) as db:
        if args.action == "list":
            if not 1 <= args.limit <= 10000:
                parser.error("Choose a limit between 1 and 10000")
            print("Installation     Requests  USD incl. holds  Suspended until (UTC)")
            for kid, n, amount, until in listing(db, args.limit):
                print(f"{kid} {n:8d} {amount / 1e6:16.6f}  {until}")
        else:
            try:
                change(db, args.action, args.prefix, getattr(args, "hours", None))
            except ValueError as error:
                parser.error(str(error))
            print("Suspended" if args.action == "suspend" else "Resumed")
