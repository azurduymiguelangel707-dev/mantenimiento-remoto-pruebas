@echo off
title Desinstalar inicio automatico del Agente

net session >nul 2>&1
if %errorLevel% neq 0 (
    echo Solicitando permisos de administrador...
    powershell -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo Quitando el inicio automatico del Agente...
schtasks /Delete /TN "AsistenteMantenimiento-Agent" /F

echo.
echo Listo. El Agente ya no arrancara solo. Si esta corriendo ahora mismo,
echo puedes detenerlo desde el Administrador de tareas (busca "powershell").
pause
