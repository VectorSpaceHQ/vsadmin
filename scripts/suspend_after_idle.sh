#!/bin/bash
# script to suspend the system if there has been
# no activity on any terminal for the time in minutes
# specified in the first command-line argument $1
#
# Example for 5 minute idle time:
#
# /path_to/suspend_after_idle 5
#

idle_time=$(w -sh | tr -s ' ' | cut -d ' ' -f 4 | tee >(grep -q [0-9]s && echo 0) | (grep -v [a-z] | cut -d ':' -f 1) |  sort -n | head -n 1)
if [ "$idle_time" -ge "$1" ]
then
    (sleep 5; /usr/sbin/pm-suspend) &
fi
