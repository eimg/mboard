"""Private service totals. No event table, installation keys or free-form labels."""

import argparse
import json
import math
import sqlite3
from collections import Counter
from datetime import UTC, datetime, timedelta

import httpx

from settings import CONFIG


BOUNDS = (100, 250, 500, 1000, 2000, 4000, 8000, 16000, 32000, 45000, 60000, 120000)
PROVIDERS = {
    "Google Gemini": "gemini", "OpenAI": "openai", "OpenRouter": "openrouter",
    "Hugging Face": "hugging_face",
}


def failure(error):
    # Exception messages, HTTP bodies, URLs and model names can contain user data.
    if isinstance(error, (TimeoutError, httpx.TimeoutException)):
        return "timeout"
    if isinstance(error, httpx.HTTPStatusError):
        code = error.response.status_code
        if code == 429:
            return "rate_limit"
        return "upstream_5xx" if code >= 500 else "upstream_rejected"
    if isinstance(error, httpx.RequestError):
        return "network"
    if isinstance(error, (ValueError, KeyError, IndexError, TypeError)):
        return "invalid_output"
    if isinstance(error, InterruptedError):
        return "paused"
    return "internal"


def duration(values, group, elapsed):
    ms = max(0, round(elapsed * 1000))
    bound = next((str(n) for n in BOUNDS if ms <= n), "over")
    values[group + ".ms"] += ms
    values[group + ".bucket." + bound] += 1


class Observation:
    """A request's temporary contribution to counters. Only internal categories enter here."""

    def __init__(self):
        self.values = Counter()
        self.feature = None
        self.mode = "managed"
        self.reason = None
        self.running = self.queued = 0

    def provider(self, audio):
        return "provider." + self.mode + (".speech" if audio else ".writing")

    def finish(self, route, status, elapsed):
        duration(self.values, route, elapsed)
        if self.reason:
            self.values[f"outcome.{status}.{self.reason}"] += 1
        if self.feature:
            group = "feature." + self.feature
            self.values[group + ".requests"] += 1
            if status == 200 and not self.reason:
                self.values[group + ".success"] += 1
                self.values["success." + ("managed" if self.mode == "managed" else "byok")] += 1
            elif status != 200:
                self.values[group + ".failed"] += 1
            else:
                self.values[group + ".no_speech"] += 1


def path_for(database):
    return database.with_name(database.name + ".stats.sqlite3")


ADD = """INSERT INTO totals VALUES(?,?,?)
    ON CONFLICT(period,metric) DO UPDATE SET value=value+excluded.value"""
PEAK = """INSERT INTO totals VALUES(?,?,?)
    ON CONFLICT(period,metric) DO UPDATE SET value=max(value,excluded.value)"""
SET = "INSERT OR REPLACE INTO totals VALUES(?,?,?)"


class History:
    def __init__(self, path):
        # The operator reads short snapshots. Bound contention independently of quota writes.
        self.db = sqlite3.connect(path, timeout=0.05)
        self.db.execute("PRAGMA secure_delete=ON")
        self.db.execute("""CREATE TABLE IF NOT EXISTS totals(
            period TEXT NOT NULL, metric TEXT NOT NULL, value INTEGER NOT NULL,
            PRIMARY KEY(period,metric)) WITHOUT ROWID""")
        self.previous = Counter()
        self.day = self.hour = None

    def record(self, state, observation, now):
        # Include existing fixed-label counters without resetting the loopback view.
        current = Counter({"http." + k: v for k, v in state.inflight.metrics.items()
                           if "_seconds_" not in k})
        current.update({"proof." + k: v for k, v in state.access.android_proofs.items()})
        current.update({"recovery." + k: v for k, v in state.access.recovery_events.items()})
        current.update(state.access.enrollments)
        totals = current - self.previous
        totals.update(observation.values)
        hour = now.isoformat(timespec="hours")[:13]
        periods = (hour, hour[:10], hour[:7])
        with self.db as db:
            db.executemany(ADD, ((p, k, n) for p in periods for k, n in totals.items()))
            db.executemany(PEAK, ((p, k, n) for p in periods for k, n in (
                ("peak.running", observation.running), ("peak.waiting", observation.queued))))
        self.previous = current

    def sync(self, ledger, now):
        """Copy totals only, before quota expiry. Refresh late provider settlements by date."""
        day = now.date().isoformat()
        hour = now.isoformat(timespec="hours")[:13]
        month = day[:7]
        quota = ledger.db
        activity = quota.execute("""
            SELECT day, count(DISTINCT replace(key,'personal:','')),
                sum(CASE WHEN key LIKE 'personal:%' THEN 0 ELSE n END),
                sum(CASE WHEN key LIKE 'personal:%' THEN n ELSE 0 END)
            FROM counts WHERE n>0 GROUP BY day""").fetchall()
        registrations = dict(zip(("registered.managed", "registered.byok",
                                   "registered.unlocked", "registered.recovery"), quota.execute("""
            SELECT (SELECT count(*) FROM devices), (SELECT count(*) FROM personal),
                   (SELECT count(*) FROM devices WHERE paired=2),
                   (SELECT count(*) FROM devices WHERE paired=3)""").fetchone()))
        amounts = quota.execute("SELECT day,amount FROM budget").fetchall()
        with self.db as db:
            for date, active, managed, personal in activity:
                # Current-day counts are monotonic. Do not overwrite a completed day
                # with a partial snapshot while keys roll over to the next date.
                db.executemany(PEAK, ((date, k, n) for k, n in (
                    ("active_devices", active), ("starts.managed", managed), ("starts.byok", personal))))
            db.executemany(SET, ((p, k, n) for p in (day, month) for k, n in registrations.items()))
            db.executemany(SET, ((date, "budget_micros", amount) for date, amount in amounts))
            # BYOK-only months have starts but no managed budget row. Include
            # their final minute even when the next sync runs after midnight.
            months = {date[:7] for date, *_ in activity} | {date[:7] for date, _ in amounts}
            for m in months | {month}:
                db.execute("""INSERT OR REPLACE INTO totals
                    SELECT ?,metric,sum(value) FROM totals
                    WHERE period GLOB ? AND metric IN ('budget_micros','starts.managed','starts.byok')
                    GROUP BY metric""", (m, m + "-??"))
            if self.day != day:
                # Keep the current calendar month and its eleven predecessors.
                index = now.year * 12 + now.month - 1 - 11
                oldest = f"{index // 12:04d}-{index % 12 + 1:02d}-01"
                db.execute("DELETE FROM totals WHERE length(period)=10 AND period<?", (oldest,))
            if self.hour != hour:
                oldest = (now - timedelta(hours=719)).isoformat(timespec="hours")[:13]
                db.execute("DELETE FROM totals WHERE length(period)=13 AND period<?", (oldest,))
        self.day, self.hour = day, hour


def summarize(values):
    result = {k: v for k, v in values.items() if ".bucket." not in k and not k.endswith(".ms")}
    for metric, total in values.items():
        if not metric.endswith(".ms"):
            continue
        group = metric[:-3]
        buckets = [(n, values.get(f"{group}.bucket.{n}", 0)) for n in (*BOUNDS, "over")]
        count = sum(n for _, n in buckets)
        if count:
            result[group + ".avg_ms"] = round(total / count, 1)
            threshold = math.ceil(0.95 * count)
            for bound, n in buckets:
                threshold -= n
                if threshold <= 0:
                    result[group + ".p95_ms_upper"] = bound
                    break
    for k, v in values.items():
        if k.endswith("_micros"):
            result[k[:-7] + "_usd"] = result.pop(k) / 1e6
    successes = values.get("success.managed", 0)
    if successes:
        result["managed_usd_per_success"] = round(values.get("reported_micros", 0) / 1e6 / successes, 7)
    return result


def report(db, interval, limit):
    size = {"hour": 13, "day": 10, "month": 7}[interval]
    rows = db.execute("""SELECT period,metric,value FROM totals WHERE period IN (
        SELECT DISTINCT period FROM totals WHERE length(period)=? ORDER BY period DESC LIMIT ?)
        ORDER BY period DESC,metric""", (size, limit))
    periods = {}
    for period, metric, value in rows:
        periods.setdefault(period, {})[metric] = value
    return {p: summarize(totals) for p, totals in periods.items()}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="MBoard aggregate statistics in UTC")
    parser.add_argument("interval", choices=("hour", "day", "month"), default="day", nargs="?")
    parser.add_argument("--limit", type=int, default=1)
    args = parser.parse_args()
    if not 1 <= args.limit <= 1000:
        parser.error("Choose 1 to 1000 periods")
    path = path_for(CONFIG.require_deployment().database)
    with sqlite3.connect(path.as_uri() + "?mode=ro", uri=True) as database:
        print(json.dumps(report(database, args.interval, args.limit), indent=2))
