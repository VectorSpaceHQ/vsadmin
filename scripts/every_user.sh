#!/bin/bash
# This script is used to make changes to every user directory on the file server
# as opposed to the ansible scripts making changes to local files on every computer
#

for LDAP_USER in $(ls /vsfs01/home)
do
    if [ -n "`getent passwd $LDAP_USER`" ]; then
        echo "\nConfiguring $LDAP_USER"
        LDAP_UID=`id -u $LDAP_USER`

        # Groups
        # usermod -a -G dialout,members $LDAP_USER

        # Add /vsfs01/share shortcut to sidepane
        # sed -i 's/file:\/\/\/vsfs01\/share//g' $LDAP_USER/.config/gtk-3.0/bookmarks

	# Disable annoying xfdisplay popup
	#xfconf-query -c displays -p /Notify -t int -s 0
	# sed -i 's/<property name="Notify" type="int" value="1"\/>/<property name="Notify" type="int" value="0"\/>/' /vsfs01/home/$LDAP_USER/.config/xfce4/xfconf/xfce-perchannel-xml/displays.xml



        # DESKTOP SETUP
        # -- Lightburn ---------------------------------------------------------------------
        echo "Modifying LightBurn files"
        mkdir -p /vsfs01/home/$LDAP_USER/.config/LightBurn
        # mkdir -p /vsfs01/home/$LDAP_USER/.local/share/applications/
        # cp /vsfs01/home/aspontarelli/ansible/config_files/LightBurn.desktop /vsfs01/home/$LDAP_USER/Desktop
        # cp /vsfs01/home/aspontarelli/ansible/config_files/LightBurn.desktop /vsfs01/home/$LDAP_USER/.local/share/applications/
        # cp /vsfs01/home/aspontarelli/.config/LightBurn/prefs.ini /vsfs01/home/$LDAP_USER/.config/LightBurn/prefs.ini
        sed -i 's/\/vsfs01.*\"/"/g' /vsfs01/home/$LDAP_USER/.config/LightBurn/prefs.ini
        find /vsfs01/home/$LDAP_USER/.config/LightBurn -type f -exec sed -i "s/aspontarelli/$LDAP_USER/g" {} +

        # Fiber laser
        # Enable warning light
        sed -i -E 's/"BusyPortBit": -?[0-9]/"BusyPortBit": 4/g' /vsfs01/home/$LDAP_USER/.config/LightBurn/prefs.ini
        #-------------------------------------------------------------------------------------


        # Prusa Slicer
        echo "Modifying PrusaSlicer profiles"
        cp -r /vsfs01/home/aspontarelli/.config/PrusaSlicer/ /vsfs01/home/$LDAP_USER/.config/
        grep -rl aspontarelli /vsfs01/home/$LDAP_USER/.config/PrusaSlicer/ | xargs sed -i "s/aspontarelli.*/$LDAP_USER/g"
        chown -R $LDAP_USER:members /vsfs01/home/$LDAP_USER/.config/PrusaSlicer/


        # Fix xfce theme bug that causes sheetcam to look like crap
        # sed -i "s/<property name=\"ThemeName\" type=\"string\" value=.*/<property name=\"ThemeName\" type=\"string\" value=\"Xfce\"\/>/g" /vsfs01/home/$LDAP_USER/.config/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml
        # sed -i "s/<property name=\"IconThemeName\" type=\"string\" value=.*/<property name=\"IconThemeName\" type=\"string\" value=\"Tango\"\/>/g" /vsfs01/home/$LDAP_USER/.config/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml


        # Setup inkcut printers
        cp -r /vsfs01/home/aspontarelli/.config/inkcut /vsfs01/home/$LDAP_USER/.config/
        chown -R $LDAP_USER:members /vsfs01/home/$LDAP_USER/.config/inkcut


        # Install SheetCAM license for every user
        # cp /vsfs01/home/aspontarelli/ansible/config_files/VectorSpace.camlic /vsfs01/home/$LDAP_USER/.SheetCamTNG-dev/license.camlic
    fi
done
