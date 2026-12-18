#!/usr/bin/env python3
"""Offline tests for mailfilter.do_triage using a stub IMAP server and a stub model."""
import importlib.util, json, os, sys, tempfile, imaplib, email.message

spec = importlib.util.spec_from_file_location("mf", sys.argv[1])
mf = importlib.util.module_from_spec(spec); spec.loader.exec_module(mf)
import logging; logging.basicConfig(level=logging.WARNING)
mf.log.setLevel(logging.CRITICAL)

def mk(frm, subj, body="hello", reply=False, html=False, auth=None):
    m = email.message.EmailMessage(); m["From"] = frm; m["Subject"] = subj; m["To"] = "info@vector-space.org"
    if reply: m["In-Reply-To"] = "<x@y>"
    for a in ([auth] if isinstance(auth, str) else (auth or [])): m["Authentication-Results"] = a
    m.set_content(body, subtype="html" if html else "plain"); return m.as_bytes()

class Stub:
    capabilities = ("IMAP4REV1", "MOVE", "UIDPLUS")
    def __init__(self, inbox, sent_to=(), folders=("INBOX", "Sent", "Review-Pitch", "Marketing", "Review-Scam"), move_ok=True):
        self.inbox = dict(inbox); self.sent_to = set(sent_to); self.folders = set(folders); self.cur = None
        self.moves = []; self.move_ok = move_ok; self.ro = None; self.writes = []
    def capability(self): return "OK", [b"IMAP4REV1 UIDPLUS" + (b" MOVE" if self.has_move else b"")]
    has_move = True
    def select(self, f, readonly=False):
        f = f.strip('"')
        if f not in self.folders: return "NO", []
        self.cur, self.ro = f, readonly; return "OK", [b"1"]
    def response(self, code): return code, [b"7"]
    def uid(self, cmd, *a):
        if cmd == "SEARCH":
            if a[1] == "ALL" or a[1] == "SINCE": return "OK", [" ".join(str(u) for u in sorted(self.inbox)).encode()]
            if a[1] == "TO": return "OK", [b"1" if a[2].strip('"') in self.sent_to else b""]
        if cmd == "FETCH":
            u = int(a[0]);
            if u not in self.inbox: return "NO", [None]
            return "OK", [(b"x", self.inbox[u])]
        if cmd == "MOVE":
            if self.ro: raise AssertionError("MOVE on read-only selection")
            if not self.move_ok: return "NO", [b"nope"]
            self.moves.append((int(a[0]), a[1].strip('"'))); self.inbox.pop(int(a[0])); return "OK", [b"ok"]
        raise AssertionError("unexpected command %s" % cmd)
    def append(self, *a): raise AssertionError("triage must not APPEND")
    def expunge(self): raise AssertionError("triage must not expunge")

def run(stub, answers, *, dry=False, tcfg=None, state=None, prompt=True, vendors=None):
    d = tempfile.mkdtemp(); pf = os.path.join(d, "p.txt"); open(pf, "w").write("PROMPT")
    if vendors is not None: open(os.path.join(d, "vendors.txt"), "w").write(vendors)
    cfg = {"inbox": "INBOX", "state_file": os.path.join(d, "state.json" + (".dryrun" if dry else "")),
           "triage": dict({"enabled": True, "live": True, "prompt_file": pf if prompt else d + "/missing", "trusted_domains": ["vector-space.org"], "known_vendors_file": os.path.join(d, "vendors.txt")}, **(tcfg or {}))}
    st = state or {"uidvalidity": {"INBOX": "7"}, "checked": {"INBOX": sorted(stub.inbox)}, "learned": {}, "triaged": {}, "triage_fail": {}}
    mf.DRY_RUN = dry
    calls = []
    def fake(t, p, text):
        calls.append(text); a = answers.pop(0)
        if isinstance(a, Exception): raise a
        return a
    mf.llm_classify = fake
    rc = mf.do_triage(stub, cfg, st)
    audit = os.path.join(d, "triage-dryrun.jsonl" if dry else "triage-moves.jsonl")
    recs = [json.loads(l) for l in open(audit)] if os.path.exists(audit) else []
    return rc, st, recs, calls

ok = lambda cond, msg: (print(("PASS " if cond else "FAIL ") + msg), cond)[1]
res = []
inbox = {11: mk("Cold <a@vendor.com>", "Quick question"), 12: mk("Ramp <c@ramp.com>", "Set up your account"),
         13: mk("Real Person <p@gmail.com>", "Class?"), 14: mk("Old Friend <f@x.org>", "Hi"),
         15: mk("Elise <elise@vector-space.org>", "Re: stuff", reply=True), 16: mk("Fake <s@evil.ru>", "Geek Squad invoice")}
# triage runs newest first and skips trusted (15) and known (14) senders: asked in order 16, 13, 12, 11
ans = [("scam", .9, "fake"), ("personal", .9, "q"), ("marketing", .9, "bulk"), ("pitch", .9, "sales")]
# 1. live run: sorting, exemptions, MOVE only
s = Stub(inbox, sent_to={"f@x.org"}); rc, st, recs, calls = run(s, list(ans))
# newest first: 16 scam, 13 personal, 12 marketing, 11 pitch (15 trusted, 14 known)
res += [ok(rc == 0, "live: rc 0"), ok(sorted(s.moves) == [(11, "Review-Pitch"), (12, "Marketing"), (16, "Review-Scam")], "live: pitch/marketing/scam moved to the right folders: %s" % sorted(s.moves)),
        ok(13 in s.inbox and 14 in s.inbox and 15 in s.inbox, "live: personal, known correspondent and trusted domain stay"),
        ok(len(calls) == 4, "live: model asked 4 times (exempt senders skipped): %d" % len(calls)),
        ok(set(st["triaged"]["INBOX"]) == {11, 12, 13, 14, 15, 16}, "live: every handled UID is recorded as triaged: %s" % st["triaged"]["INBOX"]),
        ok(all(r["moved"] for r in recs if r["dest"]), "live: audit records every move")]
rc2, st2b, recs2, calls2 = run(s, [], state=st)   # second run on the same mailbox: moved UIDs are gone
res += [ok(rc2 == 0 and not calls2 and set(st2b["triaged"]["INBOX"]) == {13, 14, 15}, "second run: model not called again, moved UIDs pruned from state: %s" % st2b["triaged"]["INBOX"])]
# 2. model down -> nothing moves, rc 1, nothing marked
s = Stub(inbox, sent_to={"f@x.org"}); rc, st, recs, _ = run(s, [mf.TriageDown("refused")])
res += [ok(rc == 1 and not s.moves and not st["triaged"].get("INBOX"), "model down: rc 1, nothing moved, nothing marked triaged")]
# 3. bad answers 3x -> given up, stays in inbox
st0 = {"uidvalidity": {"INBOX": "7"}, "checked": {"INBOX": [11]}, "learned": {}, "triaged": {}, "triage_fail": {}}
for i in range(3):
    s = Stub({11: inbox[11]}); rc, st0, _, _ = run(s, [mf.TriageBad("junk")], state=st0)
res += [ok(not s.moves and 11 in st0["triaged"]["INBOX"], "bad answer x3: message left in inbox and given up on")]
# 4. MOVE refused -> stays, retried then given up
st1 = {"uidvalidity": {"INBOX": "7"}, "checked": {"INBOX": [11]}, "learned": {}, "triaged": {}, "triage_fail": {}}
for i in range(3):
    s = Stub({11: inbox[11]}, move_ok=False); rc, st1, _, _ = run(s, [("pitch", .9, "x")], state=st1)
res += [ok(11 in s.inbox and 11 in st1["triaged"]["INBOX"] and st1["triage_fail"]["INBOX"]["11"] == 3, "failed MOVE x3: message stays, given up on after 3")]
# 5. missing destination folder -> live stops before touching anything
s = Stub(inbox, folders=("INBOX", "Sent", "Review-Pitch")); rc, st, recs, calls = run(s, list(ans))
res += [ok(rc == 1 and not s.moves and not calls, "missing folder: live run stops, model never called")]
# 6. dry run: read-only, no moves, audit written, folders missing only warns
s = Stub(inbox, sent_to={"f@x.org"}, folders=("INBOX", "Sent")); rc, st, recs, calls = run(s, list(ans), dry=True)
res += [ok(rc == 0 and not s.moves and s.ro is True, "dry run: no MOVE, inbox opened read-only"), ok(len(recs) == 6 and any(r["dest"] == "Review-Pitch" and not r["moved"] for r in recs), "dry run: audit lists would-be destinations, moved=False")]
# 7. dry-run guard refuses to write the live state file
mf.DRY_RUN = True
try: mf.save_json("/tmp/x/state.json", {}); res += [ok(False, "dry-run guard")]
except RuntimeError: res += [ok(True, "dry-run guard: refuses to write a non-.dryrun path")]
mf.DRY_RUN = False
# 8. message vanished between search and fetch
s = Stub(inbox, sent_to={"f@x.org"});
orig = s.uid
def vanish(cmd, *a):
    if cmd == "FETCH" and int(a[0]) == 16: return "NO", [None]
    return orig(cmd, *a)
s.uid = vanish; rc, st, recs, calls = run(s, [("pitch", .9, "a"), ("marketing", .9, "b"), ("personal", .9, "c")])
res += [ok(rc == 0 and 16 in s.inbox, "vanished message: skipped without error")]
# 9. disabled / prompt missing
s = Stub(inbox); rc, *_ = run(s, [], tcfg={"enabled": False}); res += [ok(rc == 0 and not s.moves, "disabled: does nothing")]
s = Stub(inbox); rc, st, recs, calls = run(s, [], prompt=False); res += [ok(rc == 1 and not s.moves, "prompt missing: stops, nothing touched")]
# 10. only SpamAssassin-checked mail is triaged
s = Stub(inbox, sent_to={"f@x.org"}); st2 = {"uidvalidity": {"INBOX": "7"}, "checked": {"INBOX": [11]}, "learned": {}, "triaged": {}, "triage_fail": {}}
rc, st, recs, calls = run(s, [("pitch", .9, "x")], state=st2)
res += [ok(len(calls) == 1 and list(s.inbox).count(12) == 1, "unchecked mail is not triaged (only UID 11 was)")]
# 10b. live=false: a real run does nothing, a dry run still reports
s = Stub(inbox, sent_to={"f@x.org"}); rc, st, recs, calls = run(s, list(ans), tcfg={"live": False})
res += [ok(rc == 0 and not s.moves and not calls, "live=false: real run neither calls the model nor moves anything")]
s = Stub(inbox, sent_to={"f@x.org"}); rc, st, recs, calls = run(s, list(ans), dry=True, tcfg={"live": False})
res += [ok(rc == 0 and len(recs) == 6 and not s.moves, "live=false: dry run still reports would-be moves")]
# 10c. server without MOVE after login: refuse, never fall back to copy+delete
s = Stub(inbox, sent_to={"f@x.org"}); s.has_move = False; rc, st, recs, calls = run(s, list(ans))
res += [ok(rc == 1 and not s.moves, "no MOVE capability: live run stops, nothing moved")]
# 10d. known vendors: keep/vendor levels, authentication required, topmost Zoho header decides
A_ANTH = "mx.zohomail.com; dkim=pass; spf=pass (zohomail.com: domain of em1.mail.anthropic.com designates 1.2.3.4 as permitted sender) smtp.mailfrom=x@em1.mail.anthropic.com; dmarc=pass(p=reject dis=none) header.from=mail.anthropic.com"
A_OM = "mx.zohomail.com; spf=pass (zohomail.com: domain of omtech.com designates 1.2.3.4 as permitted sender) smtp.mailfrom=info@omtech.com"
A_STEP = "mx.zohomail.com; spf=pass (zohomail.com: domain of omc-stepperonline.com designates 1.2.3.4 as permitted sender) smtp.mailfrom=order@omc-stepperonline.com"
A_FAIL = "mx.zohomail.com; dkim=fail; spf=fail (zohomail.com: domain of mail.anthropic.com does not designate 1.2.3.4 as permitted sender); dmarc=fail(p=reject dis=none) header.from=mail.anthropic.com"
vend = "anthropic.com keep   # named by user\nomtech.com\nomc-stepperonline.com   # comment\n"
vin = {21: mk("Anthropic <no-reply@mail.anthropic.com>", "Your secure link", auth=A_ANTH),
       22: mk("Anthropic <no-reply@mail.anthropic.com>", "Fake secure link"),
       23: mk("StepperOnline <order@omc-stepperonline.com>", "Back in stock", auth=A_STEP),
       24: mk("OMTech <info@omtech.com>", "Re: Abandoned Call", reply=True, auth=A_OM),
       25: mk("Evil <x@evil.ru>", "Hi", auth=A_ANTH),
       26: mk("Anthropic <no-reply@mail.anthropic.com>", "Forged pass below Zoho's fail", auth=[A_FAIL, A_ANTH])}
s = Stub(vin)   # asked newest first: 26, 25, 24, 23, 22 (21 is a keep vendor: never asked)
rc, st, recs, calls = run(s, [("scam", .9, "a"), ("pitch", .9, "b"), ("pitch", .9, "c"), ("marketing", .9, "d"), ("scam", .9, "e")], vendors=vend)
res += [ok(sorted(s.moves) == [(22, "Review-Scam"), (23, "Marketing"), (25, "Review-Pitch"), (26, "Review-Scam")], "vendors: unauthenticated, mismatched and forged-below-Zoho senders are NOT exempt: %s" % sorted(s.moves)),
        ok(21 in s.inbox and 24 in s.inbox, "vendors: keep vendor and vendor-called-pitch both stay in the inbox"),
        ok(len(calls) == 5, "vendors: keep vendor never sent to the model (%d calls)" % len(calls)),
        ok(any(r["uid"] == 24 and r.get("model_category") == "pitch" and r["category"] == "personal" for r in recs), "vendors: override recorded in the audit with the model's original verdict")]
s = Stub({21: vin[21]}); rc, st, recs, calls = run(s, [("scam", .9, "x")])
res += [ok(rc == 0 and s.moves == [(21, "Review-Scam")], "no vendors file: nothing exempt, no crash")]
import email as _e0, email.policy as _p0
res += [ok(mf.authenticated_sender_domain(_e0.message_from_bytes(vin[21], policy=_p0.default)) == "anthropic.com" and mf.authenticated_sender_domain(_e0.message_from_bytes(vin[22], policy=_p0.default)) is None, "authenticated_sender_domain: DMARC pass -> domain, no header -> None"),
        ok(mf.reg_domain("a.b.example.co.uk") == "example.co.uk" and mf.reg_domain("mail.anthropic.com") == "anthropic.com", "reg_domain handles subdomains and co.uk")]
# 11. real parser on a few bodies
raw = mk("A <a@b.com>", "Subj", "<html><style>p{}</style><body><p>Hello&amp;&nbsp;world</p></body></html>", html=True)
import email as _e, email.policy as _p
txt = mf.message_text(_e.message_from_bytes(raw, policy=_p.default), 100)
res += [ok("<" not in txt and "p{}" not in txt and "Hello&" in txt, "html body is stripped to text: %r" % txt)]
print("ALL PASS" if all(res) else "FAILURES: %d" % (len(res) - sum(res)))
sys.exit(0 if all(res) else 1)
