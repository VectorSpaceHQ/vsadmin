#!/bin/bash
username='jswales'
ls /vsfs01/home/$username/.cache/sessions/*
ls /vsfs01/home/$username/.cache/xfce4/*
rm -r /vsfs01/home/$username/.config/xfce4/*
cp -r /vsfs01/home/aspontarelli/.config/xfce4 /vsfs01/home/$username/.config/
chown -R $username:members /vsfs01/home/$username/.config/xfce4
