@echo off
REM ==============================================================
REM  WTS SUITE V11 - abre a INTERFACE GRAFICA (pede elevacao sozinho)
REM  Mantenha na mesma pasta: WTS_Suite_GUI.ps1 e WTS_Suite.ps1
REM  Menu classico em texto: ABRIR_WTS_SUITE_CONSOLE.bat
REM ==============================================================
cd /d "%~dp0"
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0WTS_Suite_GUI.ps1"
