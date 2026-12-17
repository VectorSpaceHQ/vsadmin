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
# How a session is ended (graphical sessions on a seat):
#   1. Ask Plasma to log out cleanly (org.kde.Shutdown.logout on the user's
#      session bus) and wait up to CLEAN_LOGOUT_WAIT_SECS.
#   2. If the session is still there (an app blocking logout, no bus, ...),
#      fall back to `loginctl terminate-session`, as this script always did.
#   3. Make sure the login screen actually came up (recover_greeter_vt).
# Sessions without a seat or graphics (ssh, text console) go straight to
# terminate-session.
#
# Why step 3 exists: when a Wayland session is killed, LightDM starts the
# greeter's X server on VT7 with -novtswitch and that server waits for VT7
# to become active. If logind is still tearing down the dead session's VT
# (VT8) when that happens, the switch request is lost, X never finishes
# starting, and the screen stays black with a blinking cursor until someone
# presses Ctrl+Alt+F7 (boss-laser, 2026-12-17, 06:57 -> 10:25). Step 3 does
# the same VT switch from here when the greeter has not appeared.
#
# Run this more often than IDLE_LIMIT_HOURS so the threshold isn't
# missed by more than one timer interval (see idle-logout.timer).
#
# Usage:
#   idle-logout.sh            normal run (from idle-logout.timer)
#   idle-logout.sh --fix-vt   only run the greeter/VT repair, then exit

set -euo pipefail

IDLE_LIMIT_HOURS="${IDLE_LIMIT_HOURS:-12}"
IDLE_LIMIT_SECS=$(( IDLE_LIMIT_HOURS * 3600 ))
STATE_FILE="${STATE_FILE:-/var/lib/idle-logout/state}"
SEAT="${SEAT:-seat0}"
RUNTIME_DIR_BASE="${RUNTIME_DIR_BASE:-/run/user}"
CLEAN_LOGOUT_WAIT_SECS="${CLEAN_LOGOUT_WAIT_SECS:-60}"
CLEAN_FAIL_GRACE_SECS="${CLEAN_FAIL_GRACE_SECS:-10}"
TERMINATE_WAIT_SECS="${TERMINATE_WAIT_SECS:-15}"
GREETER_WAIT_SECS="${GREETER_WAIT_SECS:-20}"
NOW=$(date +%s)

log() { logger -t idle-logout -- "$*"; }

session_prop() { loginctl show-session "$1" -p "$2" --value 2>/dev/null || true; }

# True when the session no longer exists (or is already closing).
session_gone() {
    local state
    state=$(loginctl show-session "$1" -p State --value 2>/dev/null) || return 0
    [[ "$state" == "closing" ]]
}

wait_session_gone() {
    local id=$1 secs=$2 i
    for (( i = 0; i < secs; i++ )); do
        if session_gone "$id"; then return 0; fi
        sleep 1
    done
    session_gone "$id"
}

# Ask Plasma to log the user out, as that user, over their session bus.
clean_logout() {
    local id=$1 user=$2 uid=$3 rt wait_secs=$CLEAN_LOGOUT_WAIT_SECS
    rt="$RUNTIME_DIR_BASE/$uid"
    if ! timeout 20 runuser -u "$user" -- env \
        XDG_RUNTIME_DIR="$rt" DBUS_SESSION_BUS_ADDRESS="unix:path=$rt/bus" \
        busctl --user --timeout=15 call org.kde.Shutdown /Shutdown org.kde.Shutdown logout \
        >/dev/null 2>&1; then
        # The call may have failed (no bus, no Plasma) or merely timed out
        # while the logout was already under way; give it a short grace
        # period before falling back so a logout in progress isn't killed.
        wait_secs=$CLEAN_FAIL_GRACE_SECS
    fi
    wait_session_gone "$id" "$wait_secs"
}

# Number of OTHER seat-attached user sessions belonging to the same uid.
# They share one user D-Bus session bus, so a Plasma logout request aimed at
# this session could end whichever of them is in use.
other_graphical_sessions_of() {
    local id=$1 uid=$2 s n=0
    for s in $(loginctl list-sessions --no-legend | awk '{print $1}'); do
        if [[ "$s" == "$id" ]]; then continue; fi
        if [[ "$(session_prop "$s" Class)" != user ]]; then continue; fi
        if [[ "$(session_prop "$s" User)" != "$uid" ]]; then continue; fi
        if [[ -z "$(session_prop "$s" Seat)" ]]; then continue; fi
        n=$(( n + 1 ))
    done
    echo "$n"
}

end_session() {
    local id=$1 user=$2 uid=$3 graphical=$4 others
    if [[ "$graphical" == yes ]]; then
        others=$(other_graphical_sessions_of "$id" "$uid")
        if (( others > 0 )); then
            log "session ${id} (user=${user}): ${others} other graphical session(s) of this user share its D-Bus session bus, so no clean logout; using terminate-session"
            graphical=no_clean
        fi
    fi
    if [[ "$graphical" == yes ]]; then
        if clean_logout "$id" "$user" "$uid"; then
            log "session ${id} (user=${user}) logged out cleanly"
            return 0
        fi
        log "session ${id} (user=${user}): clean logout did not finish within ${CLEAN_LOGOUT_WAIT_SECS}s, using terminate-session"
    fi
    loginctl terminate-session "$id" || true
    if ! wait_session_gone "$id" "$TERMINATE_WAIT_SECS"; then
        log "session ${id} (user=${user}) still present ${TERMINATE_WAIT_SECS}s after terminate-session"
    fi
}

# VT that LightDM's greeter X server was started on (it runs with "vtN").
greeter_vt() {
    local vt
    vt=$(ps -eo args= 2>/dev/null \
        | sed -n 's|.* -auth /var/run/lightdm/.* vt\([0-9][0-9]*\)\( .*\)\?$|\1|p' \
        | head -n 1) || true
    echo "${vt:-7}"
}

# Is the login screen on screen? Returns 0 when it is, or when someone else
# (a user session, a text-console login) owns the seat and there is nothing
# to repair; 1 when the seat has no usable greeter.
greeter_ok_or_seat_busy() {
    local vt=$1 active class state
    active=$(loginctl show-seat "$SEAT" -p ActiveSession --value 2>/dev/null || true)
    if [[ -n "$active" ]]; then
        # A session that is still closing is the one we just ended, not
        # someone else using the seat.
        state=$(session_prop "$active" State)
        if [[ "$state" == closing ]]; then return 1; fi
        class=$(session_prop "$active" Class)
        if [[ "$class" != greeter ]]; then return 0; fi
        [[ "$(fgconsole 2>/dev/null || true)" == "$vt" ]]
        return
    fi
    return 1
}

# After a graphical session ended: if the greeter has not come up, switch to
# its VT ourselves (what Ctrl+Alt+F7 does). Never switches away from a seat
# that has an active user session.
recover_greeter_vt() {
    local vt i cur
    vt=$(greeter_vt)
    for (( i = 0; i < GREETER_WAIT_SECS; i++ )); do
        if greeter_ok_or_seat_busy "$vt"; then return 0; fi
        sleep 1
    done
    cur=$(fgconsole 2>/dev/null || echo unknown)
    log "login screen not up ${GREETER_WAIT_SECS}s after logout (foreground VT ${cur}, greeter VT ${vt}); switching to VT ${vt}"
    chvt "$vt" || { log "chvt ${vt} failed"; return 0; }
    for (( i = 0; i < GREETER_WAIT_SECS; i++ )); do
        if greeter_ok_or_seat_busy "$vt"; then
            log "login screen is up after switching to VT ${vt}"
            return 0
        fi
        sleep 1
    done
    log "login screen still not up ${GREETER_WAIT_SECS}s after switching to VT ${vt}; needs a look (lightdm / Xorg log)"
}

if [[ "${1:-}" == "--fix-vt" ]]; then
    recover_greeter_vt
    exit 0
fi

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
ended_graphical=no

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
    entry="${session_id} ${started}"$'\n'
    new_state+="$entry"

    idle_secs=$(( NOW - started ))
    if (( idle_secs > IDLE_LIMIT_SECS )); then
        user=$(loginctl show-session "$session_id" -p Name --value 2>/dev/null || echo unknown)
        uid=$(session_prop "$session_id" User)
        type=$(session_prop "$session_id" Type)
        seat=$(session_prop "$session_id" Seat)
        idle_h=$(( idle_secs / 3600 ))
        log "terminating session ${session_id} (user=${user}, non-active ${idle_h}h)"

        graphical=no
        if [[ -n "$seat" && -n "$uid" && ( "$type" == wayland || "$type" == x11 ) ]]; then
            graphical=yes
        fi
        end_session "$session_id" "$user" "$uid" "$graphical"
        if [[ "$graphical" == yes ]]; then ended_graphical=yes; fi
        # Ended: stop tracking it. If it somehow survived, keep the entry so
        # the next run tries again.
        if session_gone "$session_id"; then new_state=${new_state%"$entry"}; fi
    fi
done

# Sessions no longer present, or now active and unlocked, are dropped simply by not
# being re-written here — no separate cleanup pass needed.
printf '%s' "$new_state" > "$STATE_FILE"

if [[ "$ended_graphical" == yes ]]; then
    recover_greeter_vt
fi
