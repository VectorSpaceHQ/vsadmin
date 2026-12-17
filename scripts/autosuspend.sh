#!/bin/bash
# copy to /etc/profile.d/
pidof -s xautolock >& /dev/null
if [ $? -ne 0 ]; then
    xautolock -time 1 -locker "systemctl suspend" &
fi
