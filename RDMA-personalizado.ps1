<#
.SYNOPSIS
    Inventario de RDMA / SMB Direct en los servidores Windows Server del dominio.

.DESCRIPTION
    - Obtiene de Active Directory los servidores Windows Server habilitados.
    - Consulta en paralelo (WinRM) el estado de RDMA, NetworkDirect, SMB Server/Client
      y las conexiones SMB Multichannel con RDMA.
    - Genera:
        RDMA_Inventory.csv  -> una fila por servidor con todos los datos
        RDMA_Issues.csv     -> servidores que requieren atención y motivo (solo si hay)
        RDMA_Summary.csv    -> totales del resumen
    - Muestra un resumen en consola.

.NOTES
    Requisitos: módulo ActiveDirectory, WinRM habilitado en los destinos y
    permisos de administrador local en ellos.
    RDMAConnections es una foto del momento y solo desde el lado cliente SMB:
    0 conexiones no implica que RDMA no funcione.
#>

#Requires -Modules ActiveDirectory
Import-Module ActiveDirectory

# ---------- Servidores desde AD ----------
$Servers = Get-ADComputer -Filter 'OperatingSystem -like "*Windows Server*" -and Enabled -eq $true' `
        -Properties DNSHostName |
    Where-Object DNSHostName |
    Select-Object -ExpandProperty DNSHostName

# Para pruebas, descomenta la línea siguiente:
# $Servers = $Servers | Select-Object -First 5

$SessionOption = New-PSSessionOption -OpenTimeout 15000 -OperationTimeout 120000

# ---------- Bloque remoto ----------
$ScriptBlock = {
    $R = [ordered]@{
        OS              = $null
        NetworkDirect   = $null
        RDMACapable     = $null
        RDMAEnabled     = $null
        RDMAAdapters    = $null
        SMBServerRDMA   = $null
        SMBClientRDMA   = $null
        RDMAConnections = $null
        Status          = 'OK'
    }
    $Err = [System.Collections.Generic.List[string]]::new()

    try { $R.OS = (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).Caption }
    catch { $Err.Add("OS: $($_.Exception.Message)") }

    try { $R.NetworkDirect = [string](Get-NetOffloadGlobalSetting -ErrorAction Stop).NetworkDirect }
    catch { $Err.Add("NetworkDirect: $($_.Exception.Message)") }

    try {
        $Rdma    = @(Get-NetAdapterRdma -ErrorAction Stop)
        $Enabled = @($Rdma | Where-Object Enabled)
        $R.RDMACapable  = $Rdma.Count -gt 0
        $R.RDMAEnabled  = $Enabled.Count -gt 0
        $R.RDMAAdapters = $Enabled.Name -join ';'
    } catch { $Err.Add("NetAdapterRdma: $($_.Exception.Message)") }

    try {
        $R.SMBServerRDMA = @(Get-SmbServerNetworkInterface -ErrorAction Stop |
            Where-Object RdmaCapable).Count -gt 0
    } catch { $Err.Add("SmbServer: $($_.Exception.Message)") }

    try {
        $R.SMBClientRDMA = @(Get-SmbClientNetworkInterface -ErrorAction Stop |
            Where-Object RdmaCapable).Count -gt 0
    } catch { $Err.Add("SmbClient: $($_.Exception.Message)") }

    try {
        $R.RDMAConnections = @(Get-SmbMultichannelConnection -ErrorAction Stop |
            Where-Object { $_.Selected -and $_.ClientRdmaCapable -and $_.ServerRdmaCapable }).Count
    } catch { $Err.Add("Multichannel: $($_.Exception.Message)") }

    if ($Err.Count) { $R.Status = 'Partial: ' + ($Err -join ' | ') }
    [PSCustomObject]$R
}

# ---------- Ejecución en paralelo ----------
$Ok = Invoke-Command -ComputerName $Servers -ScriptBlock $ScriptBlock `
        -SessionOption $SessionOption -ThrottleLimit 32 `
        -ErrorAction SilentlyContinue -ErrorVariable RemoteErrors

# ---------- Servidores que no respondieron ----------
$Responded = @($Ok.PSComputerName)
$Failed = foreach ($S in $Servers | Where-Object { $_ -notin $Responded }) {
    $E = $RemoteErrors | Where-Object { $_.TargetObject -eq $S } | Select-Object -First 1
    [PSCustomObject]@{
        PSComputerName = $S
        Status         = if ($E) { "Error: $($E.Exception.Message)" } else { 'Error: sin respuesta' }
    }
}

# ---------- Inventario completo ----------
$Inventory = @($Ok) + @($Failed) |
    Select-Object @{n='ComputerName'; e={$_.PSComputerName}},
        OS, NetworkDirect, RDMACapable, RDMAEnabled, RDMAAdapters,
        SMBServerRDMA, SMBClientRDMA, RDMAConnections, Status |
    Sort-Object ComputerName

$Inventory | Export-Csv -Path '.\RDMA_Inventory.csv' -NoTypeInformation -Encoding UTF8

# ---------- Resumen ----------
$Reachable   = @($Inventory | Where-Object { $_.Status -notlike 'Error*' })
$Unreachable = @($Inventory | Where-Object { $_.Status -like 'Error*' })
$Partial     = @($Inventory | Where-Object { $_.Status -like 'Partial*' })
$Capable     = @($Reachable | Where-Object { $_.RDMACapable -eq $true })

# Casos que requieren atención
$Issues = foreach ($S in $Capable) {
    $Reasons = @()
    if ($S.RDMAEnabled -ne $true) {
        $Reasons += 'Hay RDMA en el adaptador, pero no está activado'
    }
    if ($S.RDMAEnabled -eq $true -and $S.NetworkDirect -eq 'Disabled') {
        $Reasons += 'NetworkDirect está desactivado a nivel de sistema'
    }
    if ($S.RDMAEnabled -eq $true -and $S.SMBServerRDMA -ne $true -and $S.SMBClientRDMA -ne $true) {
        $Reasons += 'SMB no ve ninguna interfaz RDMA'
    }
    if ($Reasons) {
        [PSCustomObject]@{
            ComputerName = $S.ComputerName
            Adapters     = $S.RDMAAdapters
            Issue        = $Reasons -join ' | '
        }
    }
}

$Summary = [ordered]@{
    'Servidores en AD'                                = $Inventory.Count
    'Accesibles'                                      = $Reachable.Count
    'No accesibles (error)'                           = $Unreachable.Count
    'Con datos parciales'                             = $Partial.Count
    'Con adaptador RDMA'                              = $Capable.Count
    'RDMA activado en el adaptador'                   = @($Capable | Where-Object RDMAEnabled).Count
    'Hay RDMA en el adaptador, pero no está activado' = @($Capable | Where-Object { $_.RDMAEnabled -ne $true }).Count
    'NetworkDirect desactivado (con RDMA)'            = @($Capable | Where-Object NetworkDirect -eq 'Disabled').Count
    'SMB Server con RDMA'                             = @($Reachable | Where-Object SMBServerRDMA).Count
    'SMB Client con RDMA'                             = @($Reachable | Where-Object SMBClientRDMA).Count
    'Con conexiones SMB RDMA activas'                 = @($Reachable | Where-Object { $_.RDMAConnections -gt 0 }).Count
}

Write-Host "`n===== RESUMEN RDMA =====" -ForegroundColor Cyan
[PSCustomObject]$Summary | Format-List

if ($Issues) {
    Write-Host "===== SERVIDORES QUE REQUIEREN ATENCIÓN ($(@($Issues).Count)) =====" -ForegroundColor Yellow
    $Issues | Format-Table -AutoSize -Wrap
    $Issues | Export-Csv -Path '.\RDMA_Issues.csv' -NoTypeInformation -Encoding UTF8
}

if ($Unreachable) {
    Write-Host "===== SERVIDORES NO ACCESIBLES ($($Unreachable.Count)) =====" -ForegroundColor Red
    $Unreachable | Select-Object ComputerName, Status | Format-Table -AutoSize -Wrap
}

[PSCustomObject]$Summary |
    Export-Csv -Path '.\RDMA_Summary.csv' -NoTypeInformation -Encoding UTF8
