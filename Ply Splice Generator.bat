@echo off
rem Double-click this file to open the Ply Splice Generator window.
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%~dp0PlySpliceGUI.ps1"
