@echo off
title Stream Deck iPad
cd /d "%~dp0"
set OPTION=
:debut
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0serveur.ps1" %OPTION%
if %ERRORLEVEL% EQU 42 goto relance
if not exist maj-en-cours goto fin
if not exist maj-avant\serveur.ps1 goto fin
echo   La mise a jour n'a pas demarre. L'ancienne version est remise.
copy /y maj-en-cours maj-refusee >nul
copy /y maj-avant\*.* . >nul
del maj-en-cours
:relance
set OPTION=-SansEditeur
goto debut
:fin
pause
