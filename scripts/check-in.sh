#!/bin/bash
if ping -c 1 -W 1 10.0.0.90; then
  echo "$hostname_or_ip_address is alive"
else
  echo "$hostname_or_ip_address is pining for the fjords"
fi
