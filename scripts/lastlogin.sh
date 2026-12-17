#!/bin/bash

HOME_ROOT="/vsfs01/home"
DAYS=730

cutoff=$(date -d "$DAYS days ago" +%s)

find "$HOME_ROOT" -mindepth 1 -maxdepth 1 -type d -print0 |
while IFS= read -r -d '' home; do

    username=$(basename "$home")

    newest_epoch=$(
        find "$home" -maxdepth 5 -printf '%A@\n' 2>/dev/null |
        awk 'BEGIN { max=0 } $1 > max { max=$1 } END { print max }'
    )

    [ -z "$newest_epoch" ] && continue

    newest_epoch=${newest_epoch%.*}

    if (( newest_epoch < cutoff )); then

        last_access=$(date -d "@$newest_epoch" '+%Y-%m-%d %H:%M:%S')

        printf '\n%-40s %s\n' "$home" "$last_access"
        read -r -p "Delete home directory and LDAP account for '$username'? [y/N] " answer

        if [[ "$answer" =~ ^[Yy]$ ]]; then

            # Find LDAP DN
            dn=$(ldapsearch -x -LLL "(uid=$username)" dn 2>/dev/null |
                 awk -F': ' '$1 == "dn" {print $2; exit}')

            if [[ -z "$dn" ]]; then
                echo "ERROR: Could not find LDAP account for '$username'."
                echo "Home directory NOT deleted."
                continue
            fi

            echo "LDAP DN: $dn"

            # Delete LDAP account first
            if ldapdelete -x "$dn"; then
                echo "LDAP account deleted."

                # Only delete home if LDAP deletion succeeded
                if rm -rf -- "$home"; then
                    echo "Home directory deleted: $home"
                else
                    echo "ERROR: LDAP account deleted, but home directory could not be removed."
                fi
            else
                echo "ERROR: LDAP account deletion failed."
                echo "Home directory NOT deleted."
            fi
        else
            echo "Skipped."
        fi
    fi

done
