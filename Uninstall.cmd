@echo off
rem Minecraft Server Panel - uninstall. Double-click to run (it lives in the install folder).
rem Worlds and backups (the bedrock folder) are kept unless you pass -RemoveWorlds and confirm it.
rem Options are passed to app\uninstall.ps1 unchanged. Example: Uninstall.cmd -RemoveWorlds
setlocal
title Minecraft Server Panel - Kaldir / Uninstall
if not exist "%~dp0app\uninstall.ps1" goto missing
rem Run from %TEMP%, so that this window does not keep the install folder in use.
cd /d "%TEMP%"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0app\uninstall.ps1" -FromCmd %*
set "EXIT_CODE=%ERRORLEVEL%"
if exist "%~dp0app\uninstall.ps1" exit /b %EXIT_CODE%
rem The app was removed: this file removes itself as well (this must stay the last line).
(goto) 2>nul & del "%~f0"

:missing
echo app\uninstall.ps1 bulunamadi / not found: "%~dp0app\uninstall.ps1"
echo Bu dosya kurulum klasorunde (ornegin C:\mcserver) olmali. Uygulama zaten kaldirilmis olabilir.
echo This file must be in the install folder (for example C:\mcserver). The app may already have been removed.
pause
exit /b 1