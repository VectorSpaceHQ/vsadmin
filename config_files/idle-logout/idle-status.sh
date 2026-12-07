#!/usr/bin/env bash
# idle-status.sh — read-only check of what idle-logout.sh is currently
# tracking. Does not modify state or terminate anything.

NOW=$(date +%s)
STATE_FILE="${STATE_FILE:-/var/lib/idle-logout/state}"

declare -A first_inactive
if [[ -f "$STATE_FILE" ]]; then
    while read -r sess ts; do
        [[ -n "$sess" ]] || continue
        first_inactive["$sess"]="$ts"
    done < "$STATE_FILE"
fi

for session_id in $(loginctl list-sessions --no-legend | awk '{print $1}'); do
    class=$(loginctl show-session "$session_id" -p Class --value 2>/dev/null || echo "")
    [[ "$class" == "user" ]] || continue

    name=$(loginctl show-session "$session_id" -p Name --value)
    state=$(loginctl show-session "$session_id" -p State --value)
    locked=$(loginctl show-session "$session_id" -p LockedHint --value 2>/dev/null || echo no)
    [[ "$locked" == "yes" ]] && state="$state,locked"

    if [[ "$state" == "active" ]]; then
        echo "$session_id  $name  $state  (no timer running)"
    else
        started="${first_inactive[$session_id]:-}"
        if [[ -n "$started" ]]; then
            idle_secs=$(( NOW - started ))
            idle_h=$(( idle_secs / 3600 ))
            idle_m=$(( (idle_secs % 3600) / 60 ))
            echo "$session_id  $name  $state  idle ${idle_h}h ${idle_m}m"
        else
            echo "$session_id  $name  $state  (not yet tracked, script has not run since this went non-active or locked)"
        fi
    fi
done
