@echo off
rem Windows runs downloaded PowerShell scripts only with this bypass; double-click this, not install.ps1.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
pause
