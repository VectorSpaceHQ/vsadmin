#!/bin/bash
LDAP_USER=ltester2
# Prusa Slicer
echo "copying PrusaSlicer profiles"
cp -r /vsfs01/home/aspontarelli/.config/PrusaSlicer/ /vsfs01/home/$LDAP_USER/.config/
grep -rl aspontarelli /vsfs01/home/$LDAP_USER/.config/PrusaSlicer/ | xargs sed -i "s/aspontarelli.*/$LDAP_USER/g"
chown -R $LDAP_USER:members /vsfs01/home/$LDAP_USER/.config/PrusaSlicer/
