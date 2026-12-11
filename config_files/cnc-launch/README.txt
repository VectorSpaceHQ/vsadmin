cnc-launch: desktop launcher for the shared LinuxCNC routers.
Installed (by hand, not by a playbook yet) as /usr/local/bin/cnc-launch, root:root 755:
  cnc-launch.axyz    -> axyzrouter (10.0.0.132)
  cnc-launch.phoenix -> phoenixrouter (10.0.0.131)
If LinuxCNC is already running it asks before stopping it (sudo linuxcnc-reset),
warns that this can take up to 1 minute, and shows pulsing "please wait" windows
while stopping the other session and while starting its own.
