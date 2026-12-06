<#
    USB-Disk.psm1
    Funciones para detectar, revisar y gestionar unidades USB y discos.
#>

function Get-ConnectedDrives {
    param($OutputControl, $ScrollControl)
    Write-AppLog -Message "Detectando unidades conectadas (USB y discos)..." -OutputControl $OutputControl -ScrollControl $ScrollControl
    try {
        $unidades = Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -in @("Removable","Fixed") }
        foreach ($u in $unidades) {
            $libreGB = [math]::Round($u.SizeRemaining / 1GB, 2)
            $totalGB = [math]::Round($u.Size / 1GB, 2)
            $tipo = if ($u.DriveType -eq "Removable") { "USB/Extraíble" } else { "Disco interno" }
            Write-AppLog -Message "$($u.DriveLetter): [$tipo] $libreGB GB libres de $totalGB GB — Sistema: $($u.FileSystem)" -OutputControl $OutputControl -ScrollControl $ScrollControl
        }
        if (-not $unidades) {
            Write-AppLog -Message "No se detectaron unidades USB conectadas" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
        }
    } catch {
        Write-AppLog -Message "No se pudo obtener la lista de unidades" -Level ERROR -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Test-DriveErrors {
    param($OutputControl, $ScrollControl, [string]$DriveLetter)
    if (-not $DriveLetter) {
        Write-AppLog -Message "No se especificó una unidad para revisar" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
        return
    }
    Write-AppLog -Message "Escaneando errores en la unidad $DriveLetter (solo lectura)..." -OutputControl $OutputControl -ScrollControl $ScrollControl
    try {
        $resultado = Repair-Volume -DriveLetter $DriveLetter.TrimEnd(':') -Scan -ErrorAction Stop
        Write-AppLog -Message "Escaneo de $DriveLetter completado" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
    } catch {
        Write-AppLog -Message "No se pudo escanear la unidad $DriveLetter" -Level ERROR -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Get-DriveHealthSummary {
    param($OutputControl, $ScrollControl)
    Write-AppLog -Message "Revisando salud física de los discos..." -OutputControl $OutputControl -ScrollControl $ScrollControl
    try {
        Get-PhysicalDisk | ForEach-Object {
            $nivel = if ($_.HealthStatus -eq "Healthy") { "OK" } else { "WARN" }
            Write-AppLog -Message "$($_.FriendlyName): $($_.HealthStatus) — Tipo: $($_.MediaType)" -Level $nivel -OutputControl $OutputControl -ScrollControl $ScrollControl
        }
    } catch {
        Write-AppLog -Message "No se pudo leer la salud física de los discos" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Dismount-SafeRemoval {
    param($OutputControl, $ScrollControl, [string]$DriveLetter)
    Write-AppLog -Message "Preparando expulsión segura de $DriveLetter..." -OutputControl $OutputControl -ScrollControl $ScrollControl
    try {
        $driveEject = New-Object -ComObject Shell.Application
        $driveEject.Namespace(17).ParseName("$DriveLetter\").InvokeVerb("Eject")
        Write-AppLog -Message "Unidad $DriveLetter lista para retirar" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
    } catch {
        Write-AppLog -Message "No se pudo expulsar la unidad $DriveLetter de forma segura" -Level ERROR -OutputControl $OutputControl -ScrollControl $ScrollControl
    }
}

function Invoke-FullDriveMaintenance {
    param($OutputControl, $ScrollControl, $ProgressControl)

    Write-AppLog -Message "=== Iniciando revisión de USB / Discos ===" -OutputControl $OutputControl -ScrollControl $ScrollControl
    $pasos = @(
        { Get-ConnectedDrives -OutputControl $OutputControl -ScrollControl $ScrollControl },
        { Get-DriveHealthSummary -OutputControl $OutputControl -ScrollControl $ScrollControl }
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
    Write-AppLog -Message "=== Revisión de USB / Discos finalizada ===" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
}

Export-ModuleMember -Function Get-ConnectedDrives, Test-DriveErrors, Get-DriveHealthSummary, Dismount-SafeRemoval, Invoke-FullDriveMaintenance
