<#
    Agent.ps1
    El "Agente" que corre en cada PC/servidor que quieres controlar desde
    la web. Se conecta al servidor cada pocos segundos preguntando "¿hay
    algo que hacer?", y si hay un comando pendiente, lo ejecuta usando los
    mismos módulos del Asistente de Mantenimiento de escritorio, y manda
    el resultado de vuelta.

    CÓMO USARLO:
    1. Ejecuta este archivo como Administrador (clic derecho -> Ejecutar
       con PowerShell). La primera vez te pedirá la URL del servidor, un
       nombre para identificar esta PC, y la "clave de inscripción" que
       te dio el servidor al arrancar por primera vez.
    2. Déjalo corriendo — mientras esta ventana esté abierta, la PC
       aparecerá "En línea" en el panel web.

    (Más adelante podemos configurarlo para que arranque solo con Windows,
    sin tener que dejar la ventana abierta manualmente.)
#>

param(
    [string]$ServerUrl,
    [string]$PcName,
    [string]$EnrollKey,
    [switch]$Silencioso  # Usado por el inicio automático de Windows: nunca pausa esperando Enter
)

$RootPath = Split-Path -Parent $MyInvocation.MyCommand.Path
$ModulesPath = Join-Path $RootPath "Modules"
$ConfigFile = Join-Path $RootPath "agent-config.json"
$LogsPath = Join-Path $RootPath "Logs"

function Get-DetalleError {
    param($ErrorRecord)
    $detalle = $ErrorRecord.Exception.Message
    if ($ErrorRecord.ErrorDetails -and $ErrorRecord.ErrorDetails.Message) {
        try {
            $json = $ErrorRecord.ErrorDetails.Message | ConvertFrom-Json
            if ($json.error) { return $json.error }
        } catch { return $ErrorRecord.ErrorDetails.Message }
    }
    return $detalle
}

# Windows PowerShell 5.1 tiene un problema conocido: si le pasas un string
# con tildes/eñes a Invoke-RestMethod, a veces lo manda con la codificación
# equivocada y las tildes llegan dañadas al servidor. Para evitarlo,
# convertimos el texto a bytes UTF-8 nosotros mismos antes de enviarlo.
function Invoke-JsonPost {
    param(
        [Parameter(Mandatory)] [string]$Uri,
        [Parameter(Mandatory)] $Objeto
    )
    $json = $Objeto | ConvertTo-Json -Depth 6
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    return Invoke-RestMethod -Uri $Uri -Method Post -ContentType "application/json; charset=utf-8" -Body $bytes -ErrorAction Stop
}

# Si algo truena en cualquier parte del script, esta ventana NUNCA se cierra
# sola — siempre te va a mostrar el error y esperar a que presiones Enter.
try {

Import-Module (Join-Path $ModulesPath "Logging.psm1")             -Force
Import-Module (Join-Path $ModulesPath "SessionState.psm1")        -Force
Import-Module (Join-Path $ModulesPath "PC-Maintenance.psm1")      -Force
Import-Module (Join-Path $ModulesPath "Printer-Maintenance.psm1") -Force
Import-Module (Join-Path $ModulesPath "USB-Disk.psm1")            -Force
Import-Module (Join-Path $ModulesPath "Diagnostics.psm1")         -Force
Import-Module (Join-Path $ModulesPath "PrinterDiagnostics.psm1")  -Force
Initialize-Log -LogFolder $LogsPath

# ---------------------------------------------------------------------------
# 1. Cargar configuración guardada, o pedirla la primera vez
# ---------------------------------------------------------------------------
$config = $null
if (Test-Path $ConfigFile) {
    try { $config = Get-Content -Path $ConfigFile -Raw | ConvertFrom-Json } catch { $config = $null }
}

if (-not $config -or -not $config.PcId -or -not $config.AgentToken) {
    Write-Host "=== Primera configuración del Agente ===" -ForegroundColor Cyan

    if (-not $ServerUrl) { $ServerUrl = Read-Host "URL del servidor (ej: http://192.168.1.10:4000)" }
    if (-not $PcName)    { $PcName = Read-Host "Nombre para identificar esta PC (ej: PC-Recepcion)" }
    if (-not $EnrollKey) { $EnrollKey = Read-Host "Clave de inscripción (te la dio el servidor al arrancar)" }

    $ServerUrl = $ServerUrl.TrimEnd('/').Trim()
    $PcName = $PcName.Trim()
    $EnrollKey = $EnrollKey.Trim()

    Write-Host ""
    Write-Host "Conectando a: $ServerUrl/api/agent/register ..." -ForegroundColor DarkGray

    try {
        $resp = Invoke-JsonPost -Uri "$ServerUrl/api/agent/register" -Objeto @{ pcName = $PcName; enrollKey = $EnrollKey }

        $config = [pscustomobject]@{
            ServerUrl  = $ServerUrl
            PcId       = $resp.pcId
            AgentToken = $resp.agentToken
            PcName     = $PcName
        }
        $config | ConvertTo-Json | Out-File -FilePath $ConfigFile -Encoding UTF8
        Write-Host "Registrado correctamente como '$PcName'. Configuración guardada." -ForegroundColor Green
    } catch {
        $detalle = Get-DetalleError -ErrorRecord $_
        Write-Host ""
        Write-Host "No se pudo registrar con el servidor." -ForegroundColor Red
        Write-Host "Motivo: $detalle" -ForegroundColor Red
        Write-Host ""
        Write-Host "Revisa: 1) que la ventana del servidor siga abierta, 2) que la URL sea exactamente http://localhost:4000, 3) que la clave de inscripción esté copiada completa, sin espacios." -ForegroundColor Yellow
        if (-not $Silencioso) { Read-Host "Presiona Enter para cerrar esta ventana" }
        exit 1
    }
}

Write-Host ""
Write-Host "=== Agente activo: $($config.PcName) ===" -ForegroundColor Cyan
Write-Host "Servidor: $($config.ServerUrl)"
Write-Host "Deja esta ventana abierta para que la PC aparezca 'En línea' en el panel web."
Write-Host "Presiona Ctrl+C para detener el Agente."
Write-Host ""

# ---------------------------------------------------------------------------
# 2. Catálogo de comandos: qué función ejecutar según el tipo recibido
# ---------------------------------------------------------------------------
function Invoke-ComandoRemoto {
    param([string]$Tipo, [string]$Payload)

    switch ($Tipo) {
        "diagnostico_pc" {
            Get-HardwareReport -OutputControl $null -ScrollControl $null
        }
        "componentes_pc" {
            Get-ComponentInventory -OutputControl $null -ScrollControl $null
        }
        "mantenimiento_pc" {
            Invoke-FullPCMaintenance -OutputControl $null -ScrollControl $null -ProgressControl $null
        }
        "identificar_impresora" {
            Get-PrinterIdentity -OutputControl $null -ScrollControl $null
        }
        "comando_ia" {
            Write-AppLog -Message "Ejecutando comando sugerido por la IA: $Payload" -Level WARN
            try {
                $salida = Invoke-Expression $Payload 2>&1 | Out-String
                if ($salida.Trim()) {
                    Write-AppLog -Message "Resultado: $($salida.Trim())"
                }
                Write-AppLog -Message "Comando ejecutado correctamente." -Level OK
            } catch {
                Write-AppLog -Message "Error al ejecutar el comando: $($_.Exception.Message)" -Level ERROR
                throw
            }
        }
        default {
            Write-AppLog -Message "Comando desconocido recibido: $Tipo" -Level ERROR
        }
    }
}

# ---------------------------------------------------------------------------
# 3. Bucle principal: preguntar al servidor cada pocos segundos
# ---------------------------------------------------------------------------
while ($true) {
    try {
        $respuesta = Invoke-JsonPost -Uri "$($config.ServerUrl)/api/agent/poll" -Objeto @{ pcId = $config.PcId; agentToken = $config.AgentToken }

        if ($respuesta.command) {
            $cmd = $respuesta.command
            Write-Host "--> Comando recibido: $($cmd.type)" -ForegroundColor Yellow

            Clear-LogBuffer
            Clear-StructuredOutput
            $estadoFinal = "ok"
            try {
                Invoke-ComandoRemoto -Tipo $cmd.type -Payload $cmd.payload
            } catch {
                Write-AppLog -Message "Error ejecutando el comando: $($_.Exception.Message)" -Level ERROR
                $estadoFinal = "error"
            }
            $estructurado = Get-StructuredOutput
            if ($estructurado) {
                $salida = $estructurado
            } else {
                $salida = Get-LogBuffer
            }

            $objetoResultado = @{
                pcId       = $config.PcId
                agentToken = $config.AgentToken
                commandId  = $cmd.id
                output     = $salida
                status     = $estadoFinal
            }
            Invoke-JsonPost -Uri "$($config.ServerUrl)/api/agent/result" -Objeto $objetoResultado | Out-Null
            Write-Host "--> Resultado enviado al servidor." -ForegroundColor Green
        }
    } catch {
        Write-Host "(sin conexión con el servidor, reintentando...) $($_.Exception.Message)" -ForegroundColor DarkGray
    }

    Start-Sleep -Seconds 4
}

} catch {
    Write-Host ""
    Write-Host "El Agente se detuvo por un error inesperado:" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host ""
    try {
        "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  [FATAL]  $($_.Exception.Message)" | Out-File -FilePath (Join-Path $LogsPath "Agente_errores.log") -Append -Encoding UTF8
    } catch { }
    if (-not $Silencioso) { Read-Host "Presiona Enter para cerrar esta ventana" }
}
