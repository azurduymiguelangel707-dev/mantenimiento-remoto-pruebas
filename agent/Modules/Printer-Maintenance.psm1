<#
    Printer-Maintenance.psm1
    Funciones de diagnóstico y mantenimiento de impresoras.
#>

function Get-PrinterList {
    param($OutputControl, $ScrollControl)
    Write-AppLog -Message "Buscando impresoras instaladas..." -OutputControl $OutputControl -ScrollControl $ScrollControl
    try {
        $impresoras = Get-Printer -ErrorAction Stop
        if ($impresoras.Count -eq 0) {
            Write-AppLog -Message "No se encontraron impresoras instaladas" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
        }
        foreach ($imp in $impresoras) {
            Write-AppLog -Message "Impresora: $($imp.Name) — Estado: $($imp.PrinterStatus)" -OutputControl $OutputControl -ScrollControl $ScrollControl
        }
    } catch {
        Write-AppLog -Message "No se pudo obtener la lista de impresoras" -Level ERROR -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Clear-PrintQueue {
    param($OutputControl, $ScrollControl)
    Write-AppLog -Message "Limpiando cola de impresión..." -OutputControl $OutputControl -ScrollControl $ScrollControl
    try {
        Stop-Service -Name Spooler -Force -ErrorAction Stop
        Remove-Item -Path "$env:WINDIR\System32\spool\PRINTERS\*" -Force -ErrorAction SilentlyContinue
        Start-Service -Name Spooler -ErrorAction Stop
        Write-AppLog -Message "Cola de impresión limpiada correctamente" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
    } catch {
        Write-AppLog -Message "No se pudo limpiar la cola de impresión (revisa permisos de administrador)" -Level ERROR -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Restart-PrintSpooler {
    param($OutputControl, $ScrollControl)
    Write-AppLog -Message "Reiniciando el servicio de impresión (Spooler)..." -OutputControl $OutputControl -ScrollControl $ScrollControl
    try {
        Restart-Service -Name Spooler -Force -ErrorAction Stop
        Write-AppLog -Message "Servicio de impresión reiniciado" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
    } catch {
        Write-AppLog -Message "No se pudo reiniciar el servicio de impresión" -Level ERROR -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Test-PrinterConnection {
    param($OutputControl, $ScrollControl)
    Write-AppLog -Message "Verificando conexión de impresoras..." -OutputControl $OutputControl -ScrollControl $ScrollControl
    try {
        $impresoras = Get-Printer -ErrorAction Stop
        foreach ($imp in $impresoras) {
            $enLinea = if ($imp.PrinterStatus -eq "Normal") { "OK" } else { "WARN" }
            Write-AppLog -Message "'$($imp.Name)' -> $($imp.PrinterStatus)" -Level $enLinea -OutputControl $OutputControl -ScrollControl $ScrollControl
        }
    } catch {
        Write-AppLog -Message "No se pudo verificar la conexión de las impresoras" -Level ERROR -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Invoke-FullPrinterMaintenance {
    param($OutputControl, $ScrollControl, $ProgressControl)

    Write-AppLog -Message "=== Iniciando mantenimiento de impresora ===" -OutputControl $OutputControl -ScrollControl $ScrollControl
    $pasos = @(
        { Get-PrinterList -OutputControl $OutputControl -ScrollControl $ScrollControl },
        { Test-PrinterConnection -OutputControl $OutputControl -ScrollControl $ScrollControl },
        { Clear-PrintQueue -OutputControl $OutputControl -ScrollControl $ScrollControl },
        { Restart-PrintSpooler -OutputControl $OutputControl -ScrollControl $ScrollControl }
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
    Write-AppLog -Message "=== Mantenimiento de impresora finalizado ===" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
}

Export-ModuleMember -Function Get-PrinterList, Clear-PrintQueue, Restart-PrintSpooler, Test-PrinterConnection, Invoke-FullPrinterMaintenance
