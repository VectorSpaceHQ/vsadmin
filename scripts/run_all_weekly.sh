#!/bin/bash
# Run the full run_all.yml play and email a results report to adam@vector-space.org.
# Invoked weekly by adam's crontab on 10.0.0.204 (hermes).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/.." && pwd)"
LOGDIR=/tmp/ansible-logs
mkdir -p "$LOGDIR"

STAMP="$(date +%Y%m%d_%H%M%S)"
LOG="$LOGDIR/run_all_${STAMP}.log"

cd "$REPO" || exit 1
ANSIBLE_HOST_KEY_CHECKING=False /usr/bin/ansible-playbook -i hosts playbooks/run_all.yml \
  -u root -e ansible_become=false > "$LOG" 2>&1
RC=$?
ln -sfn "$LOG" "$LOGDIR/run_all_latest.log"

echo "[$(date '+%F %T')] run_all.yml finished rc=$RC log=$LOG"
/usr/bin/python3 "$SCRIPT_DIR/run_all_report.py" "$LOG" "$RC" "$STAMP"
exit $RC
