#!/usr/bin/env python3
"""Email a summary report for a run_all.yml log file to adam@vector-space.org."""
import gzip
import json
import os
import re
import smtplib
import sys
from datetime import datetime
from email.message import EmailMessage
from pathlib import Path

RECAP_RE = re.compile(
    r'^(?P<host>\S+)\s*:\s*ok=(?P<ok>\d+)\s+changed=(?P<changed>\d+)'
    r'\s+unreachable=(?P<unreachable>\d+)\s+failed=(?P<failed>\d+)'
    r'\s+skipped=(?P<skipped>\d+)\s+rescued=(?P<rescued>\d+)'
    r'\s+ignored=(?P<ignored>\d+)'
)
FATAL_RE = re.compile(
    r'^fatal: \[(?P<host>[^\]]+)\]: (?P<kind>UNREACHABLE!|FAILED!)\s*=>\s*(?P<rest>.*)$'
)
TASK_RE = re.compile(r'^TASK \[(.*?)\]')
REBOOT_RE = re.compile(r'REBOOT_RESULT\|([^"\r\n]+)')
REBOOT_MARKER = '=== POST-BUILD REBOOT VERIFICATION ==='


def parse_log(text):
    recaps = []
    issues = []
    current_task = ''
    in_recap = False
    last_issue = None
    for line in text.splitlines():
        m = TASK_RE.match(line)
        if m:
            current_task = m.group(1)
        if line.startswith('PLAY RECAP'):
            in_recap = True
            continue
        if in_recap:
            m = RECAP_RE.match(line.strip())
            if m:
                recaps.append(m.groupdict())
                continue
            if not line.strip():
                in_recap = False
        if line.strip() == '...ignoring' and last_issue is not None:
            last_issue['ignored'] = True
            last_issue = None
            continue
        m = FATAL_RE.match(line)
        if m:
            rest = m.group('rest').strip()
            msg = ''
            try:
                data = json.loads(rest)
                msg = data.get('msg', '')
            except Exception:
                msg = rest[:400]
            msg = ' '.join(str(msg).split())
            if len(msg) > 500:
                msg = msg[:500] + '...'
            last_issue = {
                'host': m.group('host'),
                'kind': 'unreachable' if m.group('kind') == 'UNREACHABLE!' else 'failed',
                'task': current_task,
                'msg': msg,
                'ignored': False,
            }
            issues.append(last_issue)
    return recaps, issues


def parse_reboots(text):
    results = []
    seen = set()
    for m in REBOOT_RE.finditer(text):
        parts = m.group(1).split('|', 6)
        if len(parts) < 6:
            continue
        host, reachable, booted, elapsed, boot_time = parts[:5]
        error = parts[5] if len(parts) > 5 else ''
        if host in seen:
            continue
        seen.add(host)
        results.append({
            'host': host.strip(),
            'reachable': reachable.strip().lower() == 'yes',
            'booted': booted.strip().lower() == 'yes',
            'elapsed': elapsed.strip(),
            'boot_time': boot_time.strip(),
            'error': error.strip(),
        })
    return results


def build_report(log_path, rc, stamp, reboot_rc=None):
    full_text = log_path.read_text(errors='replace')
    if REBOOT_MARKER in full_text:
        main_text, reboot_text = full_text.split(REBOOT_MARKER, 1)
    else:
        main_text, reboot_text = full_text, ''
    recaps, issues = parse_log(main_text)
    reboot_results = parse_reboots(reboot_text)
    reboot_issues = parse_log(reboot_text)[1] if reboot_text else []
    failed = [r for r in recaps if int(r['failed']) > 0]
    unreachable = [r for r in recaps if int(r['unreachable']) > 0]
    ok = [r for r in recaps if int(r['failed']) == 0 and int(r['unreachable']) == 0]
    changed = [r for r in recaps if int(r['changed']) > 0]
    ignored_hosts = [r['host'] for r in recaps if int(r['ignored']) > 0]
    date = f"{stamp[0:4]}-{stamp[4:6]}-{stamp[6:8]}"
    subject = (
        f"run_all.yml weekly report {date}: {len(ok)} ok, "
        f"{len(failed)} failed, {len(unreachable)} unreachable"
    )
    reboot_ok = [r for r in reboot_results if r['reachable'] and r['booted']]
    reboot_bad = [r for r in reboot_results if not (r['reachable'] and r['booted'])]
    if reboot_results:
        subject += f"; reboot {len(reboot_ok)}/{len(reboot_results)} ok"

    rc_line = f"run_all.yml finished at {datetime.now().strftime('%Y-%m-%d %H:%M:%S %Z')} (exit code {rc})."
    if reboot_rc is not None:
        rc_line += f" Reboot verification exit code: {reboot_rc}."
    lines = [
        rc_line,
        f"Log: {log_path} (attached).",
        f"Hosts: {len(ok)} ok, {len(failed)} failed, {len(unreachable)} unreachable; "
        f"{len(changed)} with changes.",
        "",
        "PLAY RECAP",
        "----------",
    ]
    if recaps:
        lines.append(
            f"{'host':<16} {'ok':>4} {'changed':>7} {'unreachable':>11} {'failed':>6} "
            f"{'skipped':>7} {'ignored':>7}"
        )
        for r in sorted(recaps, key=lambda x: x['host']):
            lines.append(
                f"{r['host']:<16} {r['ok']:>4} {r['changed']:>7} {r['unreachable']:>11} "
                f"{r['failed']:>6} {r['skipped']:>7} {r['ignored']:>7}"
            )
    else:
        lines.append("No PLAY RECAP found in the log (the play may have failed to start).")
        lines.extend(["", "Last 40 lines of log:", "----"])
        lines.extend(main_text.splitlines()[-40:])
        lines.append("----")

    lines.extend(["", "ISSUES"])
    lines.append("------")
    reported = False
    for issue in issues:
        if issue['ignored']:
            continue
        reported = True
        task = f" [{issue['task']}]" if issue['task'] else ""
        lines.append(f"- {issue['host']} {issue['kind']}{task}: {issue['msg']}")
    for r in failed:
        if not any(i['host'] == r['host'] and not i['ignored'] for i in issues):
            reported = True
            lines.append(f"- {r['host']} failed (see log)")
    for r in unreachable:
        if not any(i['host'] == r['host'] and not i['ignored'] for i in issues):
            reported = True
            lines.append(f"- {r['host']} unreachable (no route to host / connection failed)")
    if not reported:
        lines.append("No failed or unreachable hosts.")

    ignored_issues = [i for i in issues if i['ignored']]
    if ignored_issues or ignored_hosts:
        lines.extend(["", "IGNORED FAILURES (play continued)"])
        lines.append("----------------------------------")
        for issue in ignored_issues:
            task = f" [{issue['task']}]" if issue['task'] else ""
            lines.append(f"- {issue['host']}{task}: {issue['msg']}")
        for host in ignored_hosts:
            if not any(i['host'] == host for i in ignored_issues):
                lines.append(f"- {host}: ignored failure(s) (see log)")

    lines.extend(["", "REBOOT VERIFICATION"])
    lines.append("-------------------")
    if reboot_results:
        lines.append(
            f"Rebooted, booted and reachable: {len(reboot_ok)}/{len(reboot_results)} hosts"
            + (f"; problems: {', '.join(r['host'] for r in reboot_bad)}" if reboot_bad else ".")
        )
        lines.append("")
        lines.append(
            f"{'host':<16} {'reachable':<10} {'booted':<7} {'elapsed':<9} "
            f"{'boot time':<20} notes"
        )
        for r in sorted(reboot_results, key=lambda x: x['host']):
            lines.append(
                f"{r['host']:<16} {('yes' if r['reachable'] else 'NO'):<10} "
                f"{('yes' if r['booted'] else 'NO'):<7} {r['elapsed']:<9} "
                f"{r['boot_time']:<20} {r['error']}"
            )
        if reboot_bad:
            lines.extend(["", "REBOOT ISSUES"])
            lines.append("-------------")
            for r in sorted(reboot_bad, key=lambda x: x['host']):
                detail = r['error'] or f"reachable={r['reachable']} booted={r['booted']}"
                lines.append(f"- {r['host']}: {detail}")
        if reboot_issues:
            for issue in reboot_issues:
                if issue['ignored'] or issue['host'] in {r['host'] for r in reboot_bad}:
                    continue
                lines.append(f"- {issue['host']} [reboot]: {issue['msg']}")
    else:
        lines.append("No reboot verification results found in the log.")

    lines.extend(["", "Full log attached; also saved on 10.0.0.204 at " + str(log_path)])
    return subject, '\n'.join(lines) + '\n'


def main():
    if len(sys.argv) < 3:
        print("usage: run_all_report.py LOG RC [STAMP] [REBOOT_RC]", file=sys.stderr)
        return 2
    log_path = Path(sys.argv[1])
    rc = int(sys.argv[2])
    stamp = sys.argv[3] if len(sys.argv) > 3 else datetime.now().strftime('%Y%m%d_%H%M%S')
    reboot_rc = int(sys.argv[4]) if len(sys.argv) > 4 and sys.argv[4] != '' else None
    subject, body = build_report(log_path, rc, stamp, reboot_rc)
    if os.environ.get('RUN_ALL_REPORT_DRY_RUN') == '1':
        print('Subject:', subject)
        print(body)
        return 0
    msg = EmailMessage()
    msg['From'] = 'adam@vector-space.org'
    msg['To'] = 'adam@vector-space.org'
    msg['Subject'] = subject
    msg.set_content(body)
    data = log_path.read_bytes()
    if len(data) <= 20 * 1024 * 1024:
        msg.add_attachment(data, maintype='text', subtype='plain', filename=log_path.name)
    else:
        msg.add_attachment(gzip.compress(data), maintype='application', subtype='gzip',
                           filename=log_path.name + '.gz')
    with smtplib.SMTP('127.0.0.1', 25, timeout=30) as smtp:
        smtp.send_message(msg)
    print(f"Report emailed to adam@vector-space.org: {subject}")
    return 0


if __name__ == '__main__':
    sys.exit(main())
