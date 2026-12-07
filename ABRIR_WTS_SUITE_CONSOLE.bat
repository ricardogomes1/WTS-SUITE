@echo off
REM ==============================================================
REM  WTS SUITE V11 - menu classico em modo texto (pede elevacao)
REM  Aceita parametros, ex.: ABRIR_WTS_SUITE_CONSOLE.bat -Acao Simular -Perfil Padrao
REM ==============================================================
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0WTS_Suite.ps1" %*
