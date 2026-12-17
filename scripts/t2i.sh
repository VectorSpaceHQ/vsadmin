#!/bin/bash
# Copy all files to /tmp/t2i when Canon T2i is plugged in. This requires
# A udev rule to detect the plugin. Then rsync the files to /vsfs01/t2i.
# This method is chosen so that the time spent transferring from the camera
# is shorter.

# moving to tmp first doesn't work because /tmp space is limited
# mkdir -p /tmp/t2i
# cd /tmp/t2i
# find /tmp/t2i -size 0 -delete
# echo `date` > /vsfs01/t2i/log
# gphoto2 --get-all-files --skip-existing > log
# echo "Moving files to /vsfs01/t2i"
# rsync -z * /vsfs01/t2i
# echo "Done!"
cd /vsfs01/t2i
echo `date` > /vsfs01/t2i/log
gphoto2 --get-all-files --skip-existing > log
echo "Done!"
