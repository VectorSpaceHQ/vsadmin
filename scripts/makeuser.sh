#!/bin/bash
# Create new user home space
# Make the ldap user first, then execute
# usage: sudo ./makeuser.sh username

user=$1
echo Creating user: $user
mkdir -p /vsfs01/home/$user
cp -r /home/vectorspace/.config /vsfs01/home/$user
cp /home/vectorspace/.* /vsfs01/home/$user
mkdir -p /vsfs01/home/$user/Downloads
mkdir -p /vsfs01/home/$user/Documents
mkdir -p /vsfs01/home/$user/Desktop
mkdir -p /vsfs01/home/$user/Pictures
mkdir -p /vsfs01/home/$user/Video
mkdir -p /vsfs01/home/$user/.local/share/fonts

# Desktop icons
ln -s  /vsfs01/share /vsfs01/home/$user/Desktop/share
ln -s /vsfs01/home/$user/.local/share/fonts /vsfs01/home/$user/Desktop/fonts
cp /vsfs01/home/aspontarelli/ansible/config_files/passwd.desktop /vsfs01/home/$user/Desktop
cp /vsfs01/home/aspontarelli/ansible/config_files/LuBan.desktop /vsfs01/home/$user/Desktop

chmod 555 /vsfs01/home/$user/Desktop
chown -R $user:members /vsfs01/home/$user
