@echo off
rem Minecraft Sunucu Paneli - kurulum / guncelleme. Cift tiklayin.
rem Secenekler kurulum.ps1'e aynen iletilir, ornek: Kurulum.cmd -Klasor D:\Oyunlar\mcserver
setlocal
title Minecraft Sunucu Paneli - Kurulum
if not exist "%~dp0kurulum.ps1" goto eksik
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0kurulum.ps1" %*
set "KOD=%ERRORLEVEL%"
if "%KOD%"=="0" exit /b 0
echo.
echo Kurulum tamamlanamadi, hata kodu: %KOD%. Nedeni yukarida yaziyor.
pause
exit /b %KOD%

:eksik
echo kurulum.ps1 bulunamadi: "%~dp0kurulum.ps1"
echo ZIP dosyasini once sag tiklayip "Tumunu ayikla" ile bir klasore cikarin,
echo sonra o klasordeki Kurulum.cmd dosyasini calistirin.
pause
exit /b 1
