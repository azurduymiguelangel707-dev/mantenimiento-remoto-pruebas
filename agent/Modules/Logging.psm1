<#
    Logging.psm1 (versión para el Agente remoto)
    Misma función Write-AppLog que usan los módulos de mantenimiento, pero
    en vez de escribir en una ventana WPF, guarda los mensajes en una lista
    en memoria. Al terminar un comando, el Agente junta todos los mensajes
    y los manda al servidor como el resultado a mostrar en la web.
    También los muestra en la consola del Agente y los guarda en un log
    en disco, para poder revisar qué pasó en cada PC localmente.
#>

$Script:Buffer = [System.Collections.Generic.List[string]]::new()
$Script:LogFilePath = $null
$Script:SalidaEstructurada = $null

function Initialize-Log {
    param([string]$LogFolder)
    if (-not (Test-Path $LogFolder)) {
        New-Item -Path $LogFolder -ItemType Directory -Force | Out-Null
    }
    $fecha = Get-Date -Format "yyyy-MM-dd"
    $Script:LogFilePath = Join-Path $LogFolder "Agente_$fecha.log"
}

function Clear-LogBuffer {
    $Script:Buffer.Clear()
}

function Get-LogBuffer {
    return ($Script:Buffer -join "`n")
}

# Para comandos que devuelven datos con forma (tablas, listas), en vez de
# solo texto libre. El Agente manda esto tal cual al servidor, y la web
# lo reconoce y lo dibuja como tabla en vez de como texto plano.
function Clear-StructuredOutput {
    $Script:SalidaEstructurada = $null
}
function Set-StructuredOutput {
    param([Parameter(Mandatory)] $Datos)
    $Script:SalidaEstructurada = $Datos | ConvertTo-Json -Depth 6
}
function Get-StructuredOutput {
    return $Script:SalidaEstructurada
}

function Write-AppLog {
    param(
        [Parameter(Mandatory)] [string]$Message,
        [ValidateSet("INFO","OK","WARN","ERROR")] [string]$Level = "INFO",
        $OutputControl,
        $ScrollControl
    )

    $prefijo = switch ($Level) {
        "OK"    { "✔ " }
        "WARN"  { "⚠ " }
        "ERROR" { "✖ " }
        default { "•  " }
    }

    $linea = "$prefijo$Message"
    $Script:Buffer.Add($linea)
    Write-Host $linea

    if ($Script:LogFilePath) {
        "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  [$Level]  $Message" | Out-File -FilePath $Script:LogFilePath -Append -Encoding UTF8
    }
}

Export-ModuleMember -Function Initialize-Log, Write-AppLog, Clear-LogBuffer, Get-LogBuffer, Clear-StructuredOutput, Set-StructuredOutput, Get-StructuredOutput
