@echo off
rem Abre o Servidor de testes LED (PC principal de testes, notebook pelo cabo)
start "" powershell -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0ServidorTestesLED.ps1"
