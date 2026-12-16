@echo off
REM ==============================================================
REM  WTS SUITE V11 - Gerenciador de sessoes (pede elevacao sozinho)
REM  Logoff em lote, logoff de desconectadas, reset, processos.
REM  Mantenha na mesma pasta: WTS_Sessoes.ps1
REM ==============================================================
cd /d "%~dp0"
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0WTS_Sessoes.ps1"
