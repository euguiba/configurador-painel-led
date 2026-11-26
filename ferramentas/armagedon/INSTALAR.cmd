@echo off
rem Instala o Armagedon neste PC e cria o atalho na area de trabalho (nao precisa de administrador)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0instalar.ps1"
pause
