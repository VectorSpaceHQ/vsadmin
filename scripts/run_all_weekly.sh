#!/bin/bash
# Run the full run_all.yml play, reboot every host and verify it comes back,
# then email a results report to adam@vector-space.org.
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

REBOOT_RC=0
if [ -f "$REPO/playbooks/reboot_after_run_all.yml" ]; then
  {
    echo ""
    echo "=== POST-BUILD REBOOT VERIFICATION ==="
  } >> "$LOG"
  ANSIBLE_HOST_KEY_CHECKING=False /usr/bin/ansible-playbook -i hosts \
    playbooks/reboot_after_run_all.yml -u root -e ansible_become=false >> "$LOG" 2>&1
  REBOOT_RC=$?
fi
if [ "$RC" -eq 0 ] && [ "$REBOOT_RC" -ne 0 ]; then
  RC=$REBOOT_RC
fi
ln -sfn "$LOG" "$LOGDIR/run_all_latest.log"

echo "[$(date '+%F %T')] run_all.yml finished rc=$RC reboot_rc=$REBOOT_RC log=$LOG"
/usr/bin/python3 "$SCRIPT_DIR/run_all_report.py" "$LOG" "$RC" "$STAMP" "$REBOOT_RC"
exit $RC
