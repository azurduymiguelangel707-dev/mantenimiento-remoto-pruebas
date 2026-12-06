<#
    SessionState.psm1
    Guarda pequeños datos temporales (última impresora identificada,
    último comando sugerido por la IA) en un archivo en disco, para que
    esa información esté disponible aunque cada botón se ejecute en un
    proceso en segundo plano independiente.
#>

$Script:StateFilePath = $null

function Initialize-SessionState {
    param([string]$ConfigFolder)
    if (-not (Test-Path $ConfigFolder)) {
        New-Item -Path $ConfigFolder -ItemType Directory -Force | Out-Null
    }
    $Script:StateFilePath = Join-Path $ConfigFolder "session-state.json"
    if (-not (Test-Path $Script:StateFilePath)) {
        "{}" | Out-File -FilePath $Script:StateFilePath -Encoding UTF8
    }
}

function Set-SessionValue {
    param(
        [Parameter(Mandatory)] [string]$Key,
        [Parameter(Mandatory)] [AllowNull()] $Value
    )
    $datos = @{}
    if (Test-Path $Script:StateFilePath) {
        try {
            $contenido = Get-Content -Path $Script:StateFilePath -Raw | ConvertFrom-Json
            $contenido.PSObject.Properties | ForEach-Object { $datos[$_.Name] = $_.Value }
        } catch { }
    }
    $datos[$Key] = $Value
    ($datos | ConvertTo-Json -Depth 5) | Out-File -FilePath $Script:StateFilePath -Encoding UTF8
}

function Get-SessionValue {
    param([Parameter(Mandatory)] [string]$Key)
    if (-not (Test-Path $Script:StateFilePath)) { return $null }
    try {
        $contenido = Get-Content -Path $Script:StateFilePath -Raw | ConvertFrom-Json
        return $contenido.$Key
    } catch {
        return $null
    }
}

function Clear-SessionValue {
    param([Parameter(Mandatory)] [string]$Key)
    Set-SessionValue -Key $Key -Value $null
}

Export-ModuleMember -Function Initialize-SessionState, Set-SessionValue, Get-SessionValue, Clear-SessionValue
