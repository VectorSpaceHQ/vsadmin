# SpamAssassin IMAP filter VM for the Zoho mailbox

Mail delivery does NOT depend on this VM. Zoho's MX records are unchanged; the
VM logs in to the mailbox over IMAP every 5 minutes, scores new messages with
SpamAssassin (spamd on 127.0.0.1:783) and moves spam to the Spam folder.
If the VM is off or broken, mail still arrives at Zoho as usual and anything
not yet scanned is filtered when the VM comes back.

## Files
- `mailfilter.py` -> /usr/local/bin/mailfilter: the poller (run/scan/learn).
- `local.cf.j2` -> /etc/spamassassin/local.cf: required_score, Bayes path, DNS.
- `spamd.default` -> /etc/default/spamd: loopback-only spamd, --allow-tell.
- `unbound-mailfilter.conf` -> /etc/unbound/unbound.conf.d/: DNS cache on 5353.
- `mailfilter.service` + `.timer`: oneshot run every 5 minutes as `mailfilter`.

## Zoho quirks (learned the hard way)
- Zoho's IMAP UID COPY behaves as MOVE: the source folder loses the message.
  Never seed or back up by COPYing into another folder - a later delete there
  destroys the only copy (expunge bypasses Trash). The poller never uses COPY:
  it APPENDs the annotated spam to Spam and then expunges the inbox original,
  and returns ham from LearnHam to INBOX with MOVE.
- Zoho runs its own spam check asynchronously after APPEND and can move a
  message into Spam on its own within seconds.
- Test any new move/delete logic on one sacrificial message before bulk runs.

## Zoho setup (one time, in Zoho Mail web UI)
1. Have three folders in the mailbox: `Spam` (Zoho's default), `LearnSpam`
   (missed spam - deleted after learning) and `LearnHam` (false positives -
   moved back to INBOX after learning).
2. Enable IMAP: Settings > Mail Accounts > IMAP, or use a specific data-center
   host (imap.zoho.eu, imap.zoho.in, ...).
3. With 2FA, create an application-specific password for the VM.
4. Drag missed spam into LearnSpam (it is learned then deleted) and false
   positives into LearnHam (learned then returned to INBOX). Bayes starts
   scoring after roughly 200 spam + 200 ham messages; without spam samples the
   Bayes filter stays inactive.

## Provision
The VM is 10.0.0.206 (spamblocker), listed in `hosts` as
`ansible_user=vectorspace ansible_become=true`. From copernicus:
    ansible-playbook -i hosts playbooks/spamassassin_vm.yml --limit 10.0.0.206 \
        -e zoho_user=adam@vector-space.org
The play stops until the app password is in /etc/mailfilter/imap.pass on the
VM; run the printed ssh command once, then re-run the play.
Trigger a scan: `ssh vectorspace@10.0.0.206 'sudo systemctl start mailfilter.service'`.

## Failure behaviour (verified on a test VM with Dovecot + spamd)
- spamd stopped: run exits 1, NO message in INBOX is marked, moved or deleted,
  log says which UID had no verdict; everything is retried after recovery.
  (spamc is called with -x so it cannot silently pass mail through unscored.)
- Spam folder missing: run exits 1 before touching any message.
- Append to Spam fails: original stays in INBOX (append happens before MOVE).
- A single unparseable message (spamc exit 65) is skipped, not fatal.
- VM down: only filtering pauses; Zoho keeps receiving and storing mail.

## LLM triage (pitch / marketing / scam) - deployed by hand, play not extended
After SpamAssassin passes a message, a local model (Ollama + qwen2.5:7b, CPU,
about 25 s per message) sorts recent inbox mail into `pitch` (cold sales and
partnership outreach), `marketing` (newsletters, onboarding, invitations, real
billing/inactivity notices), `scam` (phishing, fake invoices) or `personal`.
Anything not `personal` is MOVEd (never deleted, never COPY) to a folder:
`Review-Pitch`, `Marketing`, `Review-Scam` (the three folders must be created
in Zoho before going live; the model over-calls scam, so it never goes
straight to Spam). The prompt is `triage_prompt.txt`.
- Safeguards: only mail from the last `max_age_days` (3) that SpamAssassin has
  already passed; senders you have ever written to (Sent folder) and
  `trusted_domains` are never touched; model down or unusable answer = the
  message stays and is retried (given up after 3); all destination folders
  must exist before a real run moves anything; refuses to run without the IMAP
  MOVE capability; every decision is appended to
  `/var/lib/mailfilter/triage-dryrun.jsonl` (dry run) or `triage-moves.jsonl`.
- Config (`/etc/mailfilter/config.json`): `"triage": {"enabled": true, "live":
  false, "trusted_domains": ["vector-space.org"]}`. `live` must be flipped to
  true on purpose; `--dry-run` never moves anything whatever `live` says.
- Dry run: `mailfilter-dryrun.timer` runs `mailfilter run --dry-run` every 5
  minutes (mailbox opened read-only; its own state file `state.json.dryrun`).
  Read the result with `sudo python3 -I /usr/local/bin/triage_report.py`.
  Do not enable `mailfilter.timer` and `mailfilter-dryrun.timer` together.
- Model server: `ollama.service` (127.0.0.1 only), installed with
  `install_ollama.sh` (checksum-verified download into /opt/ollama), then
  `sudo -u ollama env HOME=/var/lib/ollama /opt/ollama/bin/ollama pull qwen2.5:7b`.
  Needs 4 vCPU, about 10 GB RAM and CPU type `host` (AVX2) in Proxmox.
- The playbook does not install any of this and no longer enables the live
  timer by default (`-e enable_live_timer=true` does).

## Tuning
- Threshold: `-e required_score=6.0` (default). Check journal lines
  "spam UID n moved ... (score x.y)" to tune.
- Bayes DB lives in /var/lib/spamassassin/.spamassassin (bayes_path is pinned
  in local.cf; without it spamd tried to write Bayes data under the calling
  user's home and learning failed with permission errors).
