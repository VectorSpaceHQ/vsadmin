Installed by hand on axyzrouter only:
  /usr/local/bin/axyz-desktop-shortcut          (root:root 755)
  /etc/systemd/user/axyz-desktop-shortcut.service, enabled with `systemctl --global enable`
At login it creates ~/Desktop/axyz-cnc.desktop ("Launch AXYZ") for LDAP users (not in /etc/passwd);
at logout it removes it. LDAP homes are NFS-shared by all lab machines, hence not left in place.
