#!/bin/bash
# Add all LDAP users to local groups

echo "Adding members to local groups"

for LDAP_USER in $(ls /vsfs01/home)
do
    if [ -n "`getent passwd $LDAP_USER`" ]; then
        echo $LDAP_USER
        USER_GROUPS=`groups $LDAP_USER`
        if [[ $USER_GROUPS = *"members"* ]]; then
            echo "Adding $LDAP_USER to groups"
            usermod -a -G uucp,lock,lp,video,optical,network,storage,audio $LDAP_USER
            usermod -a -G dialout $LDAP_USER
            usermod -a -G plugdev $LDAP_USER
            usermod -a -G cdrom $LDAP_USER
            usermod -a -G lp $LDAP_USER
        fi

        # Admins used to get sys,sudo,lp here. Removed: sudo comes from the %admins rule in
        # /etc/sudoers.d/90-admins and polkit admin auth from /etc/polkit-1/rules.d/48-vs-admins.rules,
        # both resolved from LDAP at use time. This script only ever added groups, so a
        # demotion in LDAP never took the local copies away.
    fi
done
