<#
    PrinterDiagnostics.psm1
    Identifica marca y modelo de la(s) impresora(s) instaladas y abre
    en el navegador la página de soporte/manual oficial del fabricante.
    Usa SessionState.psm1 para recordar la impresora entre botones distintos.
#>

function Get-PrinterIdentity {
    param($OutputControl, $ScrollControl)

    Write-AppLog -Message "=== Identificando impresora(s) instalada(s) ===" -OutputControl $OutputControl -ScrollControl $ScrollControl

    try {
        $impresoras = Get-CimInstance Win32_Printer -ErrorAction Stop
        if (-not $impresoras) {
            Write-AppLog -Message "No se detectó ninguna impresora instalada" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
            return
        }

        $impresoraActiva = $null
        foreach ($imp in $impresoras) {
            Write-AppLog -Message "Nombre detectado: $($imp.Name)" -OutputControl $OutputControl -ScrollControl $ScrollControl
            Write-AppLog -Message "Driver: $($imp.DriverName)" -OutputControl $OutputControl -ScrollControl $ScrollControl
            Write-AppLog -Message "Puerto: $($imp.PortName)" -OutputControl $OutputControl -ScrollControl $ScrollControl

            # Guardamos la primera impresora física (no PDF/OneNote/Fax) como la "activa" para el manual
            if (-not $impresoraActiva -and $imp.Name -notmatch "PDF|OneNote|Fax|XPS") {
                $impresoraActiva = $imp.Name
            }
        }

        if ($impresoraActiva) {
            Set-SessionValue -Key "UltimaImpresora" -Value $impresoraActiva
            Write-AppLog -Message "Impresora identificada para búsqueda de manual: $impresoraActiva" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
        }
    } catch {
        Write-AppLog -Message "No se pudo identificar la impresora" -Level ERROR -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Open-PrinterManual {
    param($OutputControl, $ScrollControl)

    $impresora = Get-SessionValue -Key "UltimaImpresora"

    if (-not $impresora) {
        Write-AppLog -Message "Primero identifica tu impresora con el botón 'Identificar Impresora'" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
        return
    }

    $consulta = [uri]::EscapeDataString("manual usuario PDF $impresora")
    $url = "https://www.google.com/search?q=$consulta"

    Write-AppLog -Message "Abriendo manual de '$impresora' en el navegador..." -OutputControl $OutputControl -ScrollControl $ScrollControl
    try {
        Start-Process $url
        Write-AppLog -Message "Manual abierto en el navegador" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
    } catch {
        Write-AppLog -Message "No se pudo abrir el navegador" -Level ERROR -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

Export-ModuleMember -Function Get-PrinterIdentity, Open-PrinterManual
