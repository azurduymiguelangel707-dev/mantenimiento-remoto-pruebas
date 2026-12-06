@echo off
title Servidor de Mantenimiento Remoto
cd /d "%~dp0"

if not exist "config.env" (
    echo ============================================================
    echo   Todavia no configuraste tu API key de Gemini.
    echo   1. Copia el archivo "config.env.example"
    echo   2. Renombra la copia a "config.env"
    echo   3. Abrelo con el Bloc de notas y pega tu API key
    echo   4. Vuelve a abrir Iniciar-Servidor.bat
    echo ============================================================
    pause
    exit /b
)

echo Iniciando el servidor...
node server.js
pause
