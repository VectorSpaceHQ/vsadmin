#!/bin/bash
# Loop over all ldap users


for LDAP_USER in $(ls /vsfs01/home)
do
    if [ -n "`getent passwd $LDAP_USER`" ]; then
        echo "Configuring $LDAP_USER"

        # Groups
        # usermod -a -G dialout,members $LDAP_USER

        # Add sambashare shortcut to sidepane
        # sed -i 's/file:\/\/\/vsfs01\/share//g' $LDAP_USER/.config/gtk-3.0/bookmarks
        

        # DESKTOP SETUP
        LDAP_UID=`id -u $LDAP_USER`
        
        mkdir -p /vsfs01/home/$LDAP_USER/Desktop
        chown $LDAP_USER:members /vsfs01/home/$LDAP_USER/Desktop

        if [ ! -L /vsfs01/home/$LDAP_USER/Desktop/share ]; then
            ln -s  /vsfs01/share /vsfs01/home/$LDAP_USER/Desktop/share
        fi

        if [ ! -L /vsfs01/home/$LDAP_USER/Desktop/fonts ]; then
            ln -s /vsfs01/home/$LDAP_USER/.local/share/fonts /vsfs01/home/$LDAP_USER/Desktop/fonts
        fi

        if [ ! -d /vsfs01/home/$LDAP_USER/.config/LightBurn ]; then
            cp -r /vsfs01/home/aspontarelli/ansible/config_files/LightBurn /vsfs01/home/$LDAP_USER/.config
        fi
        chown -R $LDAP_USER:members /vsfs01/home/$LDAP_USER/.config/LightBurn
        
        cp /vsfs01/home/aspontarelli/ansible/config_files/passwd.desktop /vsfs01/home/$LDAP_USER/Desktop
        cp /vsfs01/home/aspontarelli/ansible/config_files/LuBan.desktop /vsfs01/home/$LDAP_USER/Desktop
        cp /vsfs01/home/aspontarelli/ansible/config_files/LightBurn.desktop /vsfs01/home/$LDAP_USER/Desktop

        echo "locking desktop of $LDAP_USER"
        chmod 555 /vsfs01/home/$LDAP_USER/Desktop/
        chown $LDAP_USER:members /vsfs01/home/$LDAP_USER/Desktop/*.desktop
        echo "DONE"
        # END DESKTOP SETUP


        
        # CONFIG FILES

        if [ ! -d "/vsfs01/home/$LDAP_USER/.config/LightBurn" ]; then
            echo "lightburn not found, setting up for $LDAP_USER"
            sudo cp -r /vsfs01/home/aspontarelli/ansible/config_files/LightBurn /vsfs01/home/$LDAP_USER/.config
            sed -i "s/aspontarelli/$LDAP_USER/g" /vsfs01/home/$LDAP_USER/.config/LightBurn/prefs.ini
            sudo chown -R $LDAP_USER:members /vsfs01/home/$LDAP_USER/.config/LightBurn
        fi

        # window rollup is the dumbest feature I've ever heard of
        sed -i "s/\"mousewheel_rollup\" type\=\"bool\" value\=\"true\"/\"mousewheel_rollup\" type\=\"bool\" value\=\"false\"/g" /vsfs01/home/$LDAP_USER/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml
        sed -i "s/\"mousewheel_rollup\" type\=\"bool\" value\=\"true\"/\"mousewheel_rollup\" type\=\"bool\" value\=\"false\"/g" /home/vectorspace/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml

        # Copy SheetCAM config if doesn't exist
        if [ ! -d "/vsfs01/home/$LDAP_USER/.SheetCamTNG-dev" ]; then
            sudo cp -r /vsfs01/home/aspontarelli/.SheetCamTNG-dev /vsfs01/home/$LDAP_USER/
        fi
        if [ ! -f "/vsfs01/home/$LDAP_USER/.local/share/applications/sheetcam.desktop" ]; then
            sudo cp /vsfs01/home/aspontarelli/.local/share/applications/sheetcam.desktop /vsfs01/home/$LDAP_USER/.local/share/applications/sheetcam.desktop
        fi

        # Setup XFCE defaults if they don't yet exist
        #...
        
        # END CONFIG FILES
        
        
    fi
done
