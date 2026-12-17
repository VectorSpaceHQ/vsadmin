#!/bin/bash
# Delete anything older than 180 days from share directory
#find /vsfs01/share -maxdepth 1 -mtime +180 -type f
find /vsfs01/share -maxdepth 1 -mtime +180 -type f -delete

find /vsfs01/share -maxdepth 2 -mtime +365 -type d
