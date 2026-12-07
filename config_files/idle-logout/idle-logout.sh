#!/usr/bin/env bash
# idle-logout.sh — log out sessions that have sat unattended for longer
# than IDLE_LIMIT_HOURS. A session counts as unattended when it is either
# non-active (switched away via KDE fast user switching) or has its screen
# locked (LockedHint=yes). A locked session that is still the active one
# used to be skipped, so a locked-and-abandoned desktop never timed out.
#
# logind's IdleHint/IdleSinceHint and KDE's screensaver D-Bus idle call
# both turned out to be unreliable on this Wayland setup, so this
# tracks each session's State (active vs online) across runs instead,
# persisting a per-session "first seen non-active at" timestamp in
# STATE_FILE. Only "user"-class sessions are touched — each user also
# has a paired "manager"-class session (their systemd --user instance)
# that must never be terminated directly.
#
# Run this more often than IDLE_LIMIT_HOURS so the threshold isn't
# missed by more than one timer interval (see idle-logout.timer).

set -euo pipefail

IDLE_LIMIT_HOURS="${IDLE_LIMIT_HOURS:-12}"
IDLE_LIMIT_SECS=$(( IDLE_LIMIT_HOURS * 3600 ))
STATE_FILE="${STATE_FILE:-/var/lib/idle-logout/state}"
NOW=$(date +%s)

mkdir -p "$(dirname "$STATE_FILE")"
touch "$STATE_FILE"

exec 9>"${STATE_FILE}.lock"
flock 9

declare -A first_inactive
while read -r sess ts; do
    [[ -n "$sess" ]] || continue
    first_inactive["$sess"]="$ts"
done < "$STATE_FILE"

new_state=""

for session_id in $(loginctl list-sessions --no-legend | awk '{print $1}'); do
    class=$(loginctl show-session "$session_id" -p Class --value 2>/dev/null || echo "")
    [[ "$class" == "user" ]] || continue

    state=$(loginctl show-session "$session_id" -p State --value 2>/dev/null || echo unknown)
    locked=$(loginctl show-session "$session_id" -p LockedHint --value 2>/dev/null || echo no)

    if [[ "$state" == "active" && "$locked" != "yes" ]]; then
        # switched in and unlocked — no inactivity timer to carry forward
        continue
    fi

    started="${first_inactive[$session_id]:-$NOW}"
    new_state+="${session_id} ${started}"$'\n'

    idle_secs=$(( NOW - started ))
    if (( idle_secs > IDLE_LIMIT_SECS )); then
        user=$(loginctl show-session "$session_id" -p Name --value 2>/dev/null || echo unknown)
        idle_h=$(( idle_secs / 3600 ))
        logger -t idle-logout "terminating session ${session_id} (user=${user}, non-active ${idle_h}h)"
        loginctl terminate-session "$session_id"
    fi
done

# Sessions no longer present, or now active and unlocked, are dropped simply by not
# being re-written here — no separate cleanup pass needed.
printf '%s' "$new_state" > "$STATE_FILE"
