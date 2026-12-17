#!/bin/bash
IDLE_LIMIT=5400000 # 90 minutes in milliseconds
while true; do
    IDLE_TIME=$(xprintidle)
    if [ "$IDLE_TIME" -gt "$IDLE_LIMIT" ]; then
        xfce4-session-logout --logout --fast
    fi
    sleep 300
done
