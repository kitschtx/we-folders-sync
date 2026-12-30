@echo off
chcp 65001 >nul
title We Folder Sync
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0we-folder-sync.ps1" %*
if errorlevel 1 pause
