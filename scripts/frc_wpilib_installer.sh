#!/bin/bash
# install wpilib normally using gui installer
# tar the installed files nad desktop files
# loop through every user
# extract for each user
# replace instances of aspontarelli with username
# change ownership to new user

#find ~/.local/share/applications/ -name \*.desktop -exec sed -i 's/aspontarelli/ierway/g' {} \;
#find . -name \*.json -exec sed -i 's/aspontarelli/ierway/g' {} \;

tar -zcvf wpilib.tar.gz wpilib/2026/ .local/share/applications/*_2026.desktop

USER=username

sudo cp ./wpilib.tar.gz /vsfs01/home/$USER

