@echo off
rem Minecraft Server Panel - setup / update. Double-click to run.
rem Options are passed to setup.ps1 unchanged.
rem Example: Setup.cmd -Folder D:\Games\mcserver -Language en
setlocal
title Minecraft Server Panel - Kurulum / Setup
if not exist "%~dp0setup.ps1" goto missing
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1" %*
set "EXIT_CODE=%ERRORLEVEL%"
if "%EXIT_CODE%"=="0" exit /b 0
echo.
echo Kurulum tamamlanamadi, hata kodu: %EXIT_CODE%. Nedeni yukarida yaziyor.
echo Setup did not complete, error code: %EXIT_CODE%. The reason is shown above.
pause
exit /b %EXIT_CODE%

:missing
echo setup.ps1 bulunamadi / not found: "%~dp0setup.ps1"
echo ZIP dosyasini once sag tiklayip "Tumunu ayikla" ile bir klasore cikarin,
echo sonra o klasordeki Setup.cmd dosyasini calistirin.
echo First right-click the ZIP file and choose "Extract All" to extract it to a folder,
echo then run Setup.cmd from that folder.
pause
exit /b 1
