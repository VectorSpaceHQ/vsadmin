#!/usr/bin/env bash
# Scenario tests for idle-logout.sh against PATH-stubbed loginctl/busctl/runuser/chvt/fgconsole/ps/logger.
# Usage: test_idle_logout.sh /path/to/idle-logout.sh
# Nothing here touches a real session: every external command is a stub reading/writing $FAKE.
set -uo pipefail
SCRIPT=$(readlink -f "$1")
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/idle-test.XXXXXX")
trap 'rm -rf "$ROOT"' EXIT
pass=0; fail=0

mkstubs() {
    local b=$ROOT/bin; mkdir -p "$b"
    cat >"$b/loginctl" <<'EOF'
#!/usr/bin/env bash
F=$FAKE
case "$1" in
  list-sessions)
    for d in "$F"/sessions/*/; do [[ -d "$d" ]] || continue; id=$(basename "$d")
      echo "$id $(<"$d/User") $(<"$d/Name") $(<"$d/Seat") 1234 $(<"$d/Class") - no -"; done ;;
  show-session)
    id=$2; d=$F/sessions/$id; [[ -d "$d" ]] || exit 1
    prop=$4; cat "$d/$prop" ;;
  show-seat) cat "$F/active_session" ;;
  terminate-session)
    echo "terminate-session $2" >>"$F/calls"
    if [[ -e "$F/terminate_works" ]]; then rm -rf "$F/sessions/$2"; cp "$F/after_active" "$F/active_session"; cp "$F/after_fg" "$F/fg"; fi ;;
esac
EOF
    cat >"$b/runuser" <<'EOF'
#!/usr/bin/env bash
echo "runuser $2" >>"$FAKE/calls"
shift 3; exec "$@"
EOF
    cat >"$b/busctl" <<'EOF'
#!/usr/bin/env bash
echo "busctl $*" >>"$FAKE/calls"
echo "env XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR DBUS=$DBUS_SESSION_BUS_ADDRESS" >>"$FAKE/calls"
# find which session belongs to this call: only one candidate (id in $FAKE/target)
id=$(<"$FAKE/target")
case "$(<"$FAKE/clean_mode")" in
  works) rm -rf "$FAKE/sessions/$id"; cp "$FAKE/after_active" "$FAKE/active_session"; cp "$FAKE/after_fg" "$FAKE/fg"; exit 0 ;;
  returns_ok_but_stays) exit 0 ;;
  fails) exit 1 ;;
esac
EOF
    cat >"$b/chvt" <<'EOF'
#!/usr/bin/env bash
echo "chvt $1" >>"$FAKE/calls"; echo "$1" >"$FAKE/fg"
if [[ -e "$FAKE/chvt_fixes" ]]; then mkdir -p "$FAKE/sessions/c1"; cd "$FAKE/sessions/c1" || exit 1
  echo greeter >Class; echo seat0 >Seat; echo active >State; echo 114 >User; echo lightdm >Name; echo no >LockedHint; echo x11 >Type
  echo c1 >"$FAKE/active_session"; fi
EOF
    cat >"$b/fgconsole" <<'EOF'
#!/usr/bin/env bash
cat "$FAKE/fg"
EOF
    cat >"$b/ps" <<'EOF'
#!/usr/bin/env bash
cat "$FAKE/ps.txt"
EOF
    cat >"$b/logger" <<'EOF'
#!/usr/bin/env bash
shift 2; echo "$*" >>"$FAKE/log"
EOF
    chmod +x "$b"/*
}

# newcase NAME ; sets FAKE and resets everything
newcase() {
    CASE=$1; FAKE=$ROOT/$1; export FAKE
    rm -rf "$FAKE"; mkdir -p "$FAKE/sessions"; : >"$FAKE/calls"; : >"$FAKE/log"
    echo works >"$FAKE/clean_mode"; echo 7 >"$FAKE/after_fg"; echo c1 >"$FAKE/after_active"
    echo "/usr/bin/X :0 -seat seat0 -auth /var/run/lightdm/root/:0 -nolisten tcp vt7 -novtswitch" >"$FAKE/ps.txt"
    echo 8 >"$FAKE/fg"; echo "" >"$FAKE/active_session"
    touch "$FAKE/terminate_works"
    # greeter session c1 pre-exists as "not yet up": created by after_active hook via mk_greeter
}
mk_session() { # id user uid seat type class state locked
    local d=$FAKE/sessions/$1; mkdir -p "$d"
    echo "$2" >"$d/Name"; echo "$3" >"$d/User"; echo "$4" >"$d/Seat"; echo "$5" >"$d/Type"
    echo "$6" >"$d/Class"; echo "$7" >"$d/State"; echo "$8" >"$d/LockedHint"
}
mk_greeter() { mk_session c1 lightdm 114 seat0 x11 greeter active no; }
seed_old() { echo "$1 $(( $(date +%s) - 100000 ))" >"$FAKE/state"; } # idle ~27h > 12h
run() {
    PATH="$ROOT/bin:$PATH" STATE_FILE="$FAKE/state" RUNTIME_DIR_BASE="$FAKE/run" \
    CLEAN_LOGOUT_WAIT_SECS=2 CLEAN_FAIL_GRACE_SECS=1 TERMINATE_WAIT_SECS=2 GREETER_WAIT_SECS=2 \
    bash "$SCRIPT" "$@" >"$FAKE/stdout" 2>"$FAKE/stderr"; echo $? >"$FAKE/rc"
}
check() { # description, condition (eval)
    if eval "$2"; then pass=$((pass+1)); echo "  ok   $1"; else fail=$((fail+1)); echo "  FAIL $1"; fi
}
calls_has() { grep -q -- "$1" "$FAKE/calls"; }
calls_lacks() { ! grep -q -- "$1" "$FAKE/calls"; }
log_has() { grep -q -- "$1" "$FAKE/log"; }
show() { echo "    calls: $(tr '\n' '|' <"$FAKE/calls")"; echo "    log:   $(tr '\n' '|' <"$FAKE/log")"; [[ -s "$FAKE/stderr" ]] && echo "    stderr: $(head -3 "$FAKE/stderr")"; }

mkstubs

echo "== A: locked active Wayland session >12h, clean logout works, greeter comes up on its own"
newcase A; mk_session 258 bguzek 10297 seat0 wayland user active yes; echo 258 >"$FAKE/active_session"; echo 258 >"$FAKE/target"
mk_greeter; seed_old 258; echo "" >"$FAKE/sessions/c1/Class"; echo greeter >"$FAKE/sessions/c1/Class"
run; show
check "exit 0" '[[ $(<"$FAKE/rc") == 0 ]]'
check "session removed" '[[ ! -d "$FAKE/sessions/258" ]]'
check "busctl called as the user" 'calls_has "runuser bguzek" && calls_has "org.kde.Shutdown /Shutdown org.kde.Shutdown logout"'
check "uses the user's own runtime dir and bus socket" 'calls_has "XDG_RUNTIME_DIR=$FAKE/run/10297 DBUS=unix:path=$FAKE/run/10297/bus"'
check "no terminate-session needed" 'calls_lacks terminate-session'
check "no chvt (greeter already up on VT7)" 'calls_lacks chvt'
check "logged clean logout" 'log_has "logged out cleanly"'
check "state file no longer tracks 258" '[[ ! -s "$FAKE/state" ]]'

echo "== B: clean logout fails -> terminate-session fallback -> greeter hung (the boss-laser bug) -> chvt 7 repairs"
newcase B; mk_session 258 bguzek 10297 seat0 wayland user active yes; echo 258 >"$FAKE/active_session"; echo 258 >"$FAKE/target"
echo fails >"$FAKE/clean_mode"; echo "" >"$FAKE/after_active"; echo 8 >"$FAKE/after_fg"; touch "$FAKE/chvt_fixes"; seed_old 258
run; show
check "exit 0" '[[ $(<"$FAKE/rc") == 0 ]]'
check "clean logout tried first" 'calls_has "busctl"'
check "fell back to terminate-session" 'calls_has "terminate-session 258"'
check "chvt 7 issued exactly once" '[[ $(grep -c "^chvt 7$" "$FAKE/calls") == 1 ]]'
check "logged the switch and the success" 'log_has "switching to VT 7" && log_has "login screen is up after switching"'

echo "== B2: same, but greeter never comes up even after chvt -> reports it, still exits 0"
newcase B2; mk_session 258 bguzek 10297 seat0 wayland user active yes; echo 258 >"$FAKE/active_session"; echo 258 >"$FAKE/target"
echo fails >"$FAKE/clean_mode"; echo "" >"$FAKE/after_active"; echo 8 >"$FAKE/after_fg"; seed_old 258
run; show
check "exit 0" '[[ $(<"$FAKE/rc") == 0 ]]'
check "logged 'still not up'" 'log_has "still not up"'

echo "== C: busctl returns 0 but session stays (app blocks logout) -> terminate after wait"
newcase C; mk_session 258 bguzek 10297 seat0 wayland user active yes; echo 258 >"$FAKE/active_session"; echo 258 >"$FAKE/target"
echo returns_ok_but_stays >"$FAKE/clean_mode"; seed_old 258; echo "" >"$FAKE/after_active"; mk_greeter; echo greeter >"$FAKE/sessions/c1/Class"; echo c1 >"$FAKE/after_active"
run; show
check "terminate-session after clean logout stalled" 'calls_has "terminate-session 258"'
check "logged the fallback" 'log_has "clean logout did not finish"'

echo "== D: ssh/tty session (no seat) over limit -> terminate directly, no D-Bus, no VT work"
newcase D; mk_session 77 root 0 "" tty user online no; echo "" >"$FAKE/active_session"; echo 77 >"$FAKE/target"; seed_old 77
run; show
check "terminate-session called" 'calls_has "terminate-session 77"'
check "no busctl/runuser" 'calls_lacks busctl && calls_lacks runuser'
check "no chvt" 'calls_lacks chvt'

echo "== E: session under the limit / first sighting -> only tracked"
newcase E; mk_session 258 bguzek 10297 seat0 wayland user active yes; echo 258 >"$FAKE/active_session"; echo 258 >"$FAKE/target"
run; show
check "nothing ended" 'calls_lacks terminate-session && calls_lacks busctl && calls_lacks chvt'
check "tracked in state" 'grep -q "^258 " "$FAKE/state"'
newcase E2; mk_session 258 bguzek 10297 seat0 wayland user active no; echo 258 >"$FAKE/active_session"; seed_old 258
run
check "active+unlocked session is never ended and untracked" 'calls_lacks busctl && calls_lacks terminate-session && [[ ! -s "$FAKE/state" ]]'

echo "== F: idle session ended while ANOTHER user's session owns the seat -> no VT switch"
newcase F; mk_session 10 vectorspace 1000 seat0 wayland user online yes; mk_session 91 other 1001 seat0 wayland user active no
echo 91 >"$FAKE/active_session"; echo 10 >"$FAKE/target"; echo 91 >"$FAKE/after_active"; echo 9 >"$FAKE/after_fg"; seed_old 10
run; show
check "idle session logged out" 'calls_has "runuser vectorspace" && [[ ! -d "$FAKE/sessions/10" ]]'
check "active user session untouched" '[[ -d "$FAKE/sessions/91" ]]'
check "no chvt (seat busy with a user session)" 'calls_lacks chvt'

echo "== G: greeter VT parsing"
newcase G; mk_session 258 bguzek 10297 seat0 wayland user active yes; echo 258 >"$FAKE/active_session"; echo 258 >"$FAKE/target"
echo fails >"$FAKE/clean_mode"; echo "" >"$FAKE/after_active"; echo 8 >"$FAKE/after_fg"; touch "$FAKE/chvt_fixes"; seed_old 258
echo "/usr/lib/xorg/Xorg :0 -seat seat0 -auth /var/run/lightdm/root/:0 -nolisten tcp vt9 -novtswitch" >"$FAKE/ps.txt"
run; show
check "uses greeter's own VT (9) from the X command line" 'calls_has "chvt 9"'
newcase G2; mk_session 258 bguzek 10297 seat0 wayland user active yes; echo 258 >"$FAKE/active_session"; echo 258 >"$FAKE/target"
echo fails >"$FAKE/clean_mode"; echo "" >"$FAKE/after_active"; echo 8 >"$FAKE/after_fg"; touch "$FAKE/chvt_fixes"; seed_old 258; : >"$FAKE/ps.txt"
run
check "defaults to VT 7 when no greeter X process is visible" 'calls_has "chvt 7"'

echo "== I: session survives terminate-session -> stays tracked for the next run, reported"
newcase I; mk_session 258 bguzek 10297 seat0 wayland user active yes; echo 258 >"$FAKE/active_session"; echo 258 >"$FAKE/target"
echo fails >"$FAKE/clean_mode"; rm -f "$FAKE/terminate_works"; seed_old 258
run; show
check "exit 0" '[[ $(<"$FAKE/rc") == 0 ]]'
check "still tracked (keeps its original first-seen time)" 'grep -q "^258 " "$FAKE/state"'
check "logged that it is still present" 'log_has "still present"'
check "never switched VT away from a live session" 'calls_lacks "chvt"'

echo "== K: same user has two graphical sessions (shared user bus) -> never use the clean logout"
newcase K; mk_session 10 vectorspace 1000 seat0 wayland user online yes; mk_session 91 vectorspace 1000 seat0 wayland user active no
echo 91 >"$FAKE/active_session"; echo 10 >"$FAKE/target"; seed_old 10
run; show
check "idle session ended with terminate-session" 'calls_has "terminate-session 10"'
check "no D-Bus logout call (could end the in-use session)" 'calls_lacks busctl && calls_lacks runuser'
check "in-use session of the same user untouched" '[[ -d "$FAKE/sessions/91" ]] && calls_lacks "terminate-session 91"'
check "logged why" 'log_has "share its D-Bus session bus"'
check "no chvt (seat has an active user session)" 'calls_lacks chvt'

echo "== H: --fix-vt on a seat with no active session"
newcase H; echo "" >"$FAKE/active_session"; echo 8 >"$FAKE/fg"; touch "$FAKE/chvt_fixes"
run --fix-vt; show
check "chvt 7 issued" 'calls_has "chvt 7"'
newcase H2; mk_greeter; echo c1 >"$FAKE/active_session"; echo 7 >"$FAKE/fg"
run --fix-vt
check "no-op when greeter is already on screen" 'calls_lacks chvt'

echo
echo "RESULT: $pass passed, $fail failed"
[[ $fail -eq 0 ]]
