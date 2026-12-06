<#
    PC-Maintenance.psm1
    Funciones de mantenimiento profundo de la computadora.
    Cada función recibe el TextBlock/ScrollViewer de salida para reportar avances en vivo.
#>

function Invoke-TempCleanup {
    param($OutputControl, $ScrollControl)
    Write-AppLog -Message "Buscando archivos temporales..." -OutputControl $OutputControl -ScrollControl $ScrollControl

    $rutas = @(
        "$env:TEMP",
        "$env:WINDIR\Temp",
        "$env:LOCALAPPDATA\Temp"
    )

    $totalLiberado = 0
    foreach ($ruta in $rutas) {
        if (Test-Path $ruta) {
            $archivos = Get-ChildItem -Path $ruta -Recurse -Force -ErrorAction SilentlyContinue
            $tamano = ($archivos | Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum
            $archivos | Remove-Item -Force -Recurse -ErrorAction SilentlyContinue
            if ($tamano) { $totalLiberado += $tamano }
        }
    }

    $mb = [math]::Round($totalLiberado / 1MB, 1)
    Write-AppLog -Message "Espacio liberado: $mb MB de archivos temporales" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
}

function Get-DiskHealthReport {
    param($OutputControl, $ScrollControl)
    Write-AppLog -Message "Revisando salud de los discos (S.M.A.R.T.)..." -OutputControl $OutputControl -ScrollControl $ScrollControl

    try {
        $discos = Get-PhysicalDisk -ErrorAction Stop
        foreach ($d in $discos) {
            $estado = $d.HealthStatus
            $nivel = if ($estado -eq "Healthy") { "OK" } else { "WARN" }
            Write-AppLog -Message "Disco '$($d.FriendlyName)': estado $estado" -Level $nivel -OutputControl $OutputControl -ScrollControl $ScrollControl
        }
    } catch {
        Write-AppLog -Message "No se pudo leer el estado S.M.A.R.T. de los discos" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Get-DiskSpaceReport {
    param($OutputControl, $ScrollControl)
    Write-AppLog -Message "Revisando espacio en unidades..." -OutputControl $OutputControl -ScrollControl $ScrollControl
    Get-Volume | Where-Object { $_.DriveLetter } | ForEach-Object {
        $libreGB = [math]::Round($_.SizeRemaining / 1GB, 1)
        $totalGB = [math]::Round($_.Size / 1GB, 1)
        Write-AppLog -Message "Unidad $($_.DriveLetter): $libreGB GB libres de $totalGB GB" -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Test-WindowsUpdatesPending {
    param($OutputControl, $ScrollControl)
    Write-AppLog -Message "Revisando actualizaciones de Windows pendientes..." -OutputControl $OutputControl -ScrollControl $ScrollControl
    try {
        $session = New-Object -ComObject Microsoft.Update.Session
        $searcher = $session.CreateUpdateSearcher()
        $result = $searcher.Search("IsInstalled=0")
        $pendientes = $result.Updates.Count
        if ($pendientes -gt 0) {
            Write-AppLog -Message "Hay $pendientes actualizaciones pendientes" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
        } else {
            Write-AppLog -Message "El sistema está al día con actualizaciones" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
        }
    } catch {
        Write-AppLog -Message "No se pudo consultar el estado de actualizaciones" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Get-StartupProgramsReport {
    param($OutputControl, $ScrollControl)
    Write-AppLog -Message "Revisando programas que inician con Windows..." -OutputControl $OutputControl -ScrollControl $ScrollControl
    try {
        $items = Get-CimInstance Win32_StartupCommand -ErrorAction Stop
        Write-AppLog -Message "Se encontraron $($items.Count) programas en el inicio automático" -OutputControl $OutputControl -ScrollControl $ScrollControl
    } catch {
        Write-AppLog -Message "No se pudo leer la lista de inicio automático" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Repair-SystemFiles {
    param($OutputControl, $ScrollControl)
    Write-AppLog -Message "Verificando integridad de archivos del sistema (esto puede tardar varios minutos)..." -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
    try {
        sfc /scannow | Out-Null
        Write-AppLog -Message "Verificación de archivos del sistema completada" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
    } catch {
        Write-AppLog -Message "Ocurrió un problema al ejecutar la verificación del sistema" -Level ERROR -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Invoke-FullPCMaintenance {
    param($OutputControl, $ScrollControl, $ProgressControl)

    Write-AppLog -Message "=== Iniciando mantenimiento de la computadora ===" -OutputControl $OutputControl -ScrollControl $ScrollControl
    $pasos = @(
        { Invoke-TempCleanup -OutputControl $OutputControl -ScrollControl $ScrollControl },
        { Get-DiskSpaceReport -OutputControl $OutputControl -ScrollControl $ScrollControl },
        { Get-DiskHealthReport -OutputControl $OutputControl -ScrollControl $ScrollControl },
        { Get-StartupProgramsReport -OutputControl $OutputControl -ScrollControl $ScrollControl },
        { Test-WindowsUpdatesPending -OutputControl $OutputControl -ScrollControl $ScrollControl }
    )

    $i = 0
    foreach ($paso in $pasos) {
        & $paso
        $i++
        if ($ProgressControl) {
            $pct = [int](($i / $pasos.Count) * 100)
            $ProgressControl.Dispatcher.Invoke([action]{ $ProgressControl.Value = $pct })
        }
    }
    Write-AppLog -Message "=== Mantenimiento de PC finalizado ===" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
}

Export-ModuleMember -Function Invoke-TempCleanup, Get-DiskHealthReport, Get-DiskSpaceReport, Test-WindowsUpdatesPending, Get-StartupProgramsReport, Repair-SystemFiles, Invoke-FullPCMaintenance
