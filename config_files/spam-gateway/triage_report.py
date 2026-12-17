#!/usr/bin/env python3
"""Summarise the triage dry run: what the filter WOULD have moved.

Usage (on the VM):  sudo python3 -I /usr/local/bin/triage_report.py [--all]
Reads /var/lib/mailfilter/triage-dryrun.jsonl (and, if readable, the journal
for would-be SpamAssassin spam moves). Changes nothing.
"""
import collections
import json
import subprocess
import sys

PATH = "/var/lib/mailfilter/triage-dryrun.jsonl"


def main():
    recs = {}
    try:
        for line in open(PATH):
            r = json.loads(line)
            recs[r["uid"]] = r          # latest record per UID wins
    except FileNotFoundError:
        print("no dry-run results yet:", PATH)
        return 1
    rows = sorted(recs.values(), key=lambda r: r["ts"])
    print("window: %s .. %s | %d messages classified or exempted" % (rows[0]["ts"], rows[-1]["ts"], len(rows)))
    exempt = [r for r in rows if r.get("exempt")]
    cats = collections.Counter(r.get("category", "?") for r in rows if not r.get("exempt"))
    print("exempt (never sent to the model): %d  %s" % (len(exempt), dict(collections.Counter(r["exempt"] for r in exempt))))
    print("model categories:", dict(cats))
    secs = [r["secs"] for r in rows if not r.get("exempt") and r.get("secs")]
    if secs:
        print("model time per message: avg %.1fs max %.1fs" % (sum(secs) / len(secs), max(secs)))
    for cat in ("pitch", "marketing", "scam"):
        sel = [r for r in rows if r.get("category") == cat and not r.get("exempt")]
        print("\n== would go to %s (%d)" % (sel[0]["dest"] if sel else cat, len(sel)))
        for r in sel:
            print("  %s UID %-6d %s%s\n      %s | %s" % (r["ts"][5:16], r["uid"], "[reply-header] " if r.get("reply_header") else "",
                                                     r["reason"][:60], r["from"][:50], r["subject"][:70]))
    if "--all" in sys.argv:
        print("\n== stays in inbox (personal)")
        for r in rows:
            if r.get("category") == "personal":
                print("  UID %-6d %-12s %s | %s" % (r["uid"], "(exempt)" if r.get("exempt") else "", r["from"][:40], r["subject"][:60]))
    try:
        j = subprocess.run(["journalctl", "-u", "mailfilter-dryrun.service", "--no-pager", "-o", "cat"], capture_output=True, text=True, timeout=60).stdout
        sa = [l for l in j.splitlines() if "DRY-RUN would move UID" in l and "Spam" in l]
        errs = [l for l in j.splitlines() if l.startswith("ERROR")]
        print("\n== SpamAssassin would-be spam moves in the journal: %d" % len(set(sa)))
        for l in sorted(set(sa))[:40]:
            print("  ", l[:150])
        print("== errors in the journal: %d" % len(errs))
        for l in errs[-5:]:
            print("  ", l[:150])
    except Exception as e:
        print("\n(journal not readable: %s)" % e)
    return 0


if __name__ == "__main__":
    sys.exit(main())
