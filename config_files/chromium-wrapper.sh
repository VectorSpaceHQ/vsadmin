#!/bin/bash

# Run chromium and capture stderr
ERR=$(chromium %U 2>&1 >/dev/null)

# Check for profile lock error
if echo "$ERR" | grep -qi "profile appears to be in use"; then
    echo "Chromium profile lock detected."

    echo "Unlocking..."
    rm -fr ~/.config/chromium/Singleton*

    echo "Retrying Chromium..."
    chromium %U --password-store=basic &
    exit 0
fi

# If no error, start normally
chromium %U --password-store=basic &
