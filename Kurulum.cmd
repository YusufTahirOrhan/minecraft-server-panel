@echo off
rem Bedrock Server Panel (Sunucu Paneli) - kurulum / guncelleme (setup / update). Cift tiklayin / double-click.
rem Secenekler kurulum.ps1'e aynen iletilir / options are passed to kurulum.ps1 unchanged.
rem Ornek / example: Kurulum.cmd -Klasor D:\Oyunlar\mcserver -Dil en
setlocal
title Bedrock Server Panel - Kurulum / Setup
if not exist "%~dp0kurulum.ps1" goto eksik
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0kurulum.ps1" %*
set "KOD=%ERRORLEVEL%"
if "%KOD%"=="0" exit /b 0
echo.
echo Kurulum tamamlanamadi, hata kodu: %KOD%. Nedeni yukarida yaziyor.
echo Setup did not complete, error code: %KOD%. The reason is shown above.
pause
exit /b %KOD%

:eksik
echo kurulum.ps1 bulunamadi / not found: "%~dp0kurulum.ps1"
echo ZIP dosyasini once sag tiklayip "Tumunu ayikla" ile bir klasore cikarin,
echo sonra o klasordeki Kurulum.cmd dosyasini calistirin.
echo First right-click the ZIP file and choose "Extract All" to extract it to a folder,
echo then run Kurulum.cmd from that folder.
pause
exit /b 1
