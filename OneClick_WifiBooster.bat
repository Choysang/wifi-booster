@echo off
chcp 65001 >nul
title wifi-booster v2.3 - One-Click All-in-One Optimizer
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\wifi_booster_all_in_one.ps1" %*
