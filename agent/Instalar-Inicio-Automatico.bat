@echo off
title Instalar inicio automatico del Agente

:: Verificar si ya tenemos permisos de administrador; si no, volver a
:: abrir este mismo archivo pidiendo permiso (sin que tengas que buscar
:: la opcion "Ejecutar como administrador" tu mismo).
net session >nul 2>&1
if %errorLevel% neq 0 (
    echo Solicitando permisos de administrador...
    powershell -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

cd /d "%~dp0"

if not exist "agent-config.json" (
    echo ============================================================
    echo   Antes de instalar el inicio automatico, configura el
    echo   Agente una vez de forma normal:
    echo.
    echo   1. Clic derecho en Agent.ps1 -^> "Ejecutar con PowerShell"
    echo   2. Contesta las 3 preguntas ^(URL, nombre, clave^)
    echo   3. Cuando veas "Agente activo", cierra esa ventana
    echo   4. Vuelve a correr este instalador
    echo ============================================================
    pause
    exit /b
)

echo Instalando el Agente para que arranque solo con Windows...
schtasks /Create /TN "AsistenteMantenimiento-Agent" /TR "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File \"%~dp0Agent.ps1\" -Silencioso" /SC ONLOGON /RL HIGHEST /F

if %errorLevel% equ 0 (
    echo.
    echo ============================================================
    echo   Listo. El Agente va a arrancar solo, sin ventana visible,
    echo   cada vez que inicies sesion en Windows en esta PC.
    echo   Iniciandolo ahora mismo para que no tengas que reiniciar...
    echo ============================================================
    schtasks /Run /TN "AsistenteMantenimiento-Agent"
    echo.
    echo Listo. Ya deberia aparecer "En linea" en el panel web en unos segundos.
) else (
    echo.
    echo Algo fallo al crear la tarea programada. Copia este mensaje y avisale a soporte.
)

pause
