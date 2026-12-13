@echo off
rem Launches the EC Fan Control tray app elevated (the EC device is admin-only).
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File','%~dp0EcFanControl.ps1'"
