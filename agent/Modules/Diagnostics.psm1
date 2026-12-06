<#
    Diagnostics.psm1
    Genera una "ficha técnica" real del equipo: marca, modelo, RAM, CPU,
    disco y tipo de disco. Todo se lee directamente del hardware con WMI/CIM,
    sin necesidad de internet.
#>

function Get-HardwareReport {
    param($OutputControl, $ScrollControl)

    Write-AppLog -Message "=== Generando ficha técnica del equipo ===" -OutputControl $OutputControl -ScrollControl $ScrollControl

    # --- Marca y modelo ---
    try {
        $equipo = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        $bios   = Get-CimInstance Win32_BIOS -ErrorAction Stop
        Write-AppLog -Message "Marca: $($equipo.Manufacturer)" -OutputControl $OutputControl -ScrollControl $ScrollControl
        Write-AppLog -Message "Modelo: $($equipo.Model)" -OutputControl $OutputControl -ScrollControl $ScrollControl
        Write-AppLog -Message "Número de serie: $($bios.SerialNumber)" -OutputControl $OutputControl -ScrollControl $ScrollControl
    } catch {
        Write-AppLog -Message "No se pudo leer la marca/modelo del equipo" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
    }

    # --- Procesador ---
    try {
        $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1
        Write-AppLog -Message "Procesador: $($cpu.Name.Trim())" -OutputControl $OutputControl -ScrollControl $ScrollControl
        Write-AppLog -Message "Núcleos: $($cpu.NumberOfCores) — Hilos: $($cpu.NumberOfLogicalProcessors)" -OutputControl $OutputControl -ScrollControl $ScrollControl
    } catch {
        Write-AppLog -Message "No se pudo leer información del procesador" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
    }

    # --- Memoria RAM ---
    try {
        $modulos = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop)
        $totalGB = [math]::Round((($modulos | Measure-Object -Property Capacity -Sum).Sum) / 1GB, 1)
        Write-AppLog -Message "Memoria RAM total: $totalGB GB en $($modulos.Count) módulo(s)" -OutputControl $OutputControl -ScrollControl $ScrollControl
        foreach ($m in $modulos) {
            $capGB = [math]::Round($m.Capacity / 1GB, 1)
            $marca = if ($m.Manufacturer) { $m.Manufacturer.Trim() } else { "Desconocida" }
            Write-AppLog -Message "  - Módulo: $capGB GB, $($m.Speed) MHz, marca: $marca" -OutputControl $OutputControl -ScrollControl $ScrollControl
        }
    } catch {
        Write-AppLog -Message "No se pudo leer información de la memoria RAM" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
    }

    # --- Discos físicos (tipo SSD/HDD y salud) ---
    try {
        $discos = Get-PhysicalDisk -ErrorAction Stop
        foreach ($d in $discos) {
            $capGB = [math]::Round($d.Size / 1GB, 1)
            Write-AppLog -Message "Disco: $($d.FriendlyName) — $capGB GB — Tipo: $($d.MediaType) — Estado: $($d.HealthStatus)" -OutputControl $OutputControl -ScrollControl $ScrollControl
        }
    } catch {
        Write-AppLog -Message "No se pudo leer información de los discos" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
    }

    # --- Espacio en unidades ---
    try {
        Get-Volume | Where-Object { $_.DriveLetter } | ForEach-Object {
            $libreGB = [math]::Round($_.SizeRemaining / 1GB, 1)
            $totalGB2 = [math]::Round($_.Size / 1GB, 1)
            Write-AppLog -Message "Unidad $($_.DriveLetter): $libreGB GB libres de $totalGB2 GB" -OutputControl $OutputControl -ScrollControl $ScrollControl
        }
    } catch {
        Write-AppLog -Message "No se pudo leer el espacio en disco" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
    }

    # --- Sistema operativo ---
    try {
        $so = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        Write-AppLog -Message "Sistema operativo: $($so.Caption) (Build $($so.BuildNumber))" -OutputControl $OutputControl -ScrollControl $ScrollControl
    } catch {
        Write-AppLog -Message "No se pudo leer la versión del sistema operativo" -Level WARN -OutputControl $OutputControl -ScrollControl $ScrollControl
    }

    Write-AppLog -Message "=== Ficha técnica completada ===" -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
}

function Nuevo-Componente {
    param($Componente, $MarcaModelo, $NumeroSerie, $Estado, $Notas = "")
    return [pscustomobject]@{
        componente  = $Componente
        marcaModelo = if ($MarcaModelo) { $MarcaModelo.ToString().Trim() } else { "No disponible" }
        numeroSerie = if ($NumeroSerie) { $NumeroSerie.ToString().Trim() } else { "No disponible" }
        estado      = $Estado
        notas       = $Notas
    }
}

function Get-ComponentInventory {
    param($OutputControl, $ScrollControl)

    Write-AppLog -Message "=== Generando inventario de componentes ===" -OutputControl $OutputControl -ScrollControl $ScrollControl
    $lista = New-Object System.Collections.Generic.List[object]

    # --- Caja / Chasis ---
    try {
        $chasis = Get-CimInstance Win32_SystemEnclosure -ErrorAction Stop | Select-Object -First 1
        $lista.Add((Nuevo-Componente "Caja de PC" $chasis.Manufacturer $chasis.SerialNumber "Info"))
    } catch {
        $lista.Add((Nuevo-Componente "Caja de PC" $null $null "Desconocido" "No se pudo leer"))
    }

    # --- Procesador (CPU) ---
    try {
        $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1
        $lista.Add((Nuevo-Componente "Procesador (CPU)" $cpu.Name $cpu.ProcessorId "OK" "$($cpu.NumberOfCores) núcleos, $($cpu.NumberOfLogicalProcessors) hilos"))
    } catch {
        $lista.Add((Nuevo-Componente "Procesador (CPU)" $null $null "Desconocido" "No se pudo leer"))
    }

    # --- Placa madre ---
    try {
        $board = Get-CimInstance Win32_BaseBoard -ErrorAction Stop
        $lista.Add((Nuevo-Componente "Placa madre" "$($board.Manufacturer) $($board.Product)" $board.SerialNumber "OK"))
    } catch {
        $lista.Add((Nuevo-Componente "Placa madre" $null $null "Desconocido" "No se pudo leer"))
    }

    # --- RAM (un renglón por módulo) ---
    try {
        $modulos = @(Get-CimInstance Win32_PhysicalMemory -ErrorAction Stop)
        $i = 1
        foreach ($m in $modulos) {
            $capGB = [math]::Round($m.Capacity / 1GB, 1)
            $marcaModelo = "$($m.Manufacturer) $($m.PartNumber) - $capGB GB $($m.Speed)MHz"
            $lista.Add((Nuevo-Componente "RAM (módulo $i)" $marcaModelo $m.SerialNumber "OK"))
            $i++
        }
        if ($modulos.Count -eq 0) {
            $lista.Add((Nuevo-Componente "RAM" $null $null "Desconocido" "No se detectaron módulos"))
        }
    } catch {
        $lista.Add((Nuevo-Componente "RAM" $null $null "Desconocido" "No se pudo leer"))
    }

    # --- Tarjeta gráfica (GPU) ---
    try {
        $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction Stop)
        foreach ($g in $gpus) {
            $notasGpu = ""
            if ($g.AdapterRAM) { $notasGpu = "$([math]::Round($g.AdapterRAM / 1GB, 1)) GB VRAM" }
            $lista.Add((Nuevo-Componente "Tarjeta gráfica (GPU)" $g.Name $null "OK" $notasGpu))
        }
    } catch {
        $lista.Add((Nuevo-Componente "Tarjeta gráfica (GPU)" $null $null "Desconocido" "No se pudo leer"))
    }

    # --- Discos: distingue SSD SATA, SSD M.2 (NVMe) y HDD, con salud ---
    try {
        $discos = Get-PhysicalDisk -ErrorAction Stop
        foreach ($d in $discos) {
            $tipoNombre = "Disco duro (HDD)"
            if ($d.BusType -eq "NVMe") { $tipoNombre = "SSD M.2 (NVMe)" }
            elseif ($d.MediaType -eq "SSD") { $tipoNombre = "SSD (SATA)" }

            $estadoTexto = "OK"
            if ($d.HealthStatus -ne "Healthy") { $estadoTexto = "FALLA" }

            $capGB = [math]::Round($d.Size / 1GB, 1)
            $lista.Add((Nuevo-Componente $tipoNombre "$($d.FriendlyName) - $capGB GB" $null $estadoTexto "Salud reportada: $($d.HealthStatus)"))
        }
    } catch {
        $lista.Add((Nuevo-Componente "Discos" $null $null "Desconocido" "No se pudo leer"))
    }

    # --- Monitor conectado ---
    try {
        $monitores = @(Get-CimInstance -Namespace "root\wmi" -ClassName WmiMonitorID -ErrorAction Stop)
        if ($monitores.Count -eq 0) { throw "sin monitores reportados" }
        foreach ($mon in $monitores) {
            $fabricante = "No disponible"
            $nombre = "No disponible"
            $serie = "No disponible"
            if ($mon.ManufacturerName) { $fabricante = ([System.Text.Encoding]::ASCII.GetString($mon.ManufacturerName) -replace "\0", "") }
            if ($mon.UserFriendlyName) { $nombre = ([System.Text.Encoding]::ASCII.GetString($mon.UserFriendlyName) -replace "\0", "") }
            if ($mon.SerialNumberID)   { $serie = ([System.Text.Encoding]::ASCII.GetString($mon.SerialNumberID) -replace "\0", "") }
            $lista.Add((Nuevo-Componente "Monitor" "$fabricante $nombre" $serie "OK"))
        }
    } catch {
        $lista.Add((Nuevo-Componente "Monitor" $null $null "Desconocido" "No se pudo leer automáticamente en este equipo"))
    }

    # --- Teclado y mouse (best-effort: Windows rara vez reporta la marca real) ---
    try {
        $teclado = Get-CimInstance Win32_Keyboard -ErrorAction Stop | Select-Object -First 1
        $lista.Add((Nuevo-Componente "Teclado" $teclado.Description $null "Info" "Windows no siempre reporta la marca real del fabricante"))
    } catch {
        $lista.Add((Nuevo-Componente "Teclado" $null $null "Desconocido" "No se pudo leer"))
    }
    try {
        $mouse = Get-CimInstance Win32_PointingDevice -ErrorAction Stop | Select-Object -First 1
        $lista.Add((Nuevo-Componente "Mouse" $mouse.Description $null "Info" "Windows no siempre reporta la marca real del fabricante"))
    } catch {
        $lista.Add((Nuevo-Componente "Mouse" $null $null "Desconocido" "No se pudo leer"))
    }

    # --- Componentes que Windows NO puede leer por software ---
    # Se marcan explícitamente para que se sepa que hace falta una foto
    # (usando Diagnóstico Visual) para identificarlos.
    $lista.Add((Nuevo-Componente "Fuente de alimentación" "No se puede leer por software" "—" "Foto requerida" "Toma una foto de la etiqueta con Diagnóstico Visual"))
    $lista.Add((Nuevo-Componente "Disipador de CPU" "No se puede leer por software" "—" "Foto requerida" "Toma una foto con Diagnóstico Visual"))
    $lista.Add((Nuevo-Componente "Ventiladores de caja" "No se puede leer por software" "—" "Foto requerida" "Toma una foto con Diagnóstico Visual"))
    $lista.Add((Nuevo-Componente "UPS" "No se puede leer por software" "—" "Foto requerida" "Toma una foto de la etiqueta con Diagnóstico Visual"))
    $lista.Add((Nuevo-Componente "AVR" "No se puede leer por software" "—" "Foto requerida" "Toma una foto de la etiqueta con Diagnóstico Visual"))

    Set-StructuredOutput -Datos $lista
    Write-AppLog -Message "Inventario de $($lista.Count) componentes generado." -Level OK -OutputControl $OutputControl -ScrollControl $ScrollControl
}

Export-ModuleMember -Function Get-HardwareReport, Get-ComponentInventory
