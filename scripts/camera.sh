#!/bin/bash
CAMPORT=`gphoto2 --auto-detect | grep 'EOS M50' | cut -c 36- | sed 's/ //g'`
thunar "gphoto2://[usb:$CAMPORT]/"
gvfs-mount --unmount-scheme gphoto2
