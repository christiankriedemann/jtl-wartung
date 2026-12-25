<#
.SYNOPSIS
    Installiert den Dauer-Monitor (Start-JtlMonitor.ps1) als Aufgabenplaner-
    Aufgabe unter SYSTEM, sodass er beim Server-Start automatisch laeuft,
    Logoffs ueberlebt und bei Fehlern neu startet.

.DESCRIPTION
    - Trigger      : beim Systemstart, sofort
    - Konto        : SYSTEM (laeuft auch ohne angemeldeten Benutzer)
    - Ausfuehrung  : unbegrenzt, nicht stoppen bei Leerlauf
    - Selbstheilung: bei Fehlschlag automatischer Neustart der Aufgabe
    - Idempotent   : erneutes Ausfuehren stoppt den laufenden Monitor und
                     ueberschreibt die Aufgabe.
    - Ablageort    : Die Aufgabe laeuft als SYSTEM. Deshalb wird das Skript nach
                     %ProgramFiles%\JTL-Wartung kopiert, wo normale Benutzer es
                     nicht austauschen koennen. Nach einem Update dieses Skript
                     erneut ausfuehren.

.PARAMETER OutputPath
    Ordner fuer die CSV-Dateien des Monitors.
    Standard: %ProgramFiles%\JTL-Wartung\monitor
    Ein eigener Ordner darf nur fuer Administratoren beschreibbar sein, weil
    SYSTEM dort Dateien anlegt und loescht. Ordner direkt unter C:\ sind das
    in der Regel nicht.

.PARAMETER IntervalSeconds
    An den Monitor durchgereicht. Standard 60.

.PARAMETER TopProcessCount
    An den Monitor durchgereicht. Standard 10.

.PARAMETER SqlInstance
    Optional. Wird durchgereicht; weglassen, wenn kein lokales SQL vorhanden.

.PARAMETER RetentionDays
    An den Monitor durchgereicht. Standard 14.

.EXAMPLE
    .\Register-JtlMonitorTask.ps1
.EXAMPLE
    .\Register-JtlMonitorTask.ps1 -SqlInstance ".\JTLWAWI" -IntervalSeconds 30

.NOTES
    Als Administrator ausfuehren.
    Pruefen :  Get-ScheduledTask -TaskName JTL_Monitor
    Stoppen :  Stop-ScheduledTask -TaskName JTL_Monitor
    Starten :  Start-ScheduledTask -TaskName JTL_Monitor
    Entfernen: Unregister-ScheduledTask -TaskName JTL_Monitor -Confirm:$false
#>
[CmdletBinding()]
param(
    [string]$OutputPath,
    [int]$IntervalSeconds    = 60,
    [int]$TopProcessCount    = 10,
    [string]$SqlInstance,
    [int]$RetentionDays      = 14
)

$ErrorActionPreference = 'Stop'
$taskName = 'JTL_Monitor'

$srcScript = Join-Path $PSScriptRoot 'Start-JtlMonitor.ps1'
if (-not (Test-Path $srcScript)) {
    throw "Start-JtlMonitor.ps1 wurde neben diesem Skript nicht gefunden ($srcScript)."
}

# --- Kopie in einen Ordner, den nur Administratoren beschreiben koennen -------
$installDir = Join-Path $env:ProgramFiles 'JTL-Wartung'
if (-not $OutputPath)               { $OutputPath = Join-Path $installDir 'monitor' }
if (-not (Test-Path $installDir))   { New-Item -ItemType Directory -Path $installDir -Force | Out-Null }
if (-not (Test-Path $OutputPath))   { New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null }
$dstScript = Join-Path $installDir 'Start-JtlMonitor.ps1'
Copy-Item $srcScript -Destination $dstScript -Force
Write-Host "Monitor-Skript kopiert nach $dstScript" -ForegroundColor DarkGray

# --- Argumente fuer die Aufgabe zusammensetzen --------------------------------
$argList = @(
    '-NoProfile',
    '-ExecutionPolicy', 'Bypass',
    '-NonInteractive',
    '-WindowStyle', 'Hidden',
    '-File', "`"$dstScript`"",
    '-OutputPath', "`"$OutputPath`"",
    '-IntervalSeconds', $IntervalSeconds,
    '-TopProcessCount', $TopProcessCount,
    '-RetentionDays', $RetentionDays
)
if ($SqlInstance) { $argList += @('-SqlInstance', "`"$SqlInstance`"") }

$action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ($argList -join ' ')
$trigger   = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest

# Unbegrenzte Laufzeit, nicht bei Leerlauf stoppen, bei Fehler neu starten
$settings  = New-ScheduledTaskSettingsSet `
                -AllowStartIfOnBatteries `
                -DontStopIfGoingOnBatteries `
                -DontStopOnIdleEnd `
                -StartWhenAvailable `
                -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 5) `
                -ExecutionTimeLimit ([TimeSpan]::Zero)   # keine Laufzeit-Begrenzung

# --- Laufenden Monitor stoppen ------------------------------------------------
# Sonst liefe die alte Instanz mit dem alten Skript weiter und der Start unten
# bliebe wirkungslos.
$old = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
if ($old -and $old.State -eq 'Running') {
    Stop-ScheduledTask -TaskName $taskName
    for ($i = 0; $i -lt 15 -and (Get-ScheduledTask -TaskName $taskName).State -eq 'Running'; $i++) {
        Start-Sleep -Seconds 1
    }
    if ((Get-ScheduledTask -TaskName $taskName).State -eq 'Running') {
        throw "Der laufende Monitor liess sich nicht stoppen. Aufgabe '$taskName' von Hand beenden und dieses Skript erneut starten."
    }
}

# --- Registrieren -------------------------------------------------------------
Register-ScheduledTask -TaskName $taskName `
    -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
    -Description "Dauer-Monitor: CPU/RAM/Disk/Netz/Top-Prozesse$(if($SqlInstance){' + SQL'}) - CSV in $OutputPath." `
    -Force | Out-Null

Write-Host "Aufgabe '$taskName' registriert." -ForegroundColor Green
Write-Host ("  Skript    : {0}" -f $dstScript)
Write-Host ("  Ausgabe   : {0}" -f $OutputPath)
Write-Host ("  Intervall : {0} s, Top-N: {1}, Aufbewahrung: {2} Tage{3}" -f `
    $IntervalSeconds, $TopProcessCount, $RetentionDays, $(if($SqlInstance){", SQL: $SqlInstance"}else{''}))

# --- Sofort starten -----------------------------------------------------------
Start-ScheduledTask -TaskName $taskName
Start-Sleep -Seconds 2
$state = (Get-ScheduledTask -TaskName $taskName).State
Write-Host "Status: $state" -ForegroundColor $(if ($state -eq 'Running') {'Green'} else {'Yellow'})

Write-Host ""
Write-Host "Verwaltung:" -ForegroundColor Cyan
Write-Host "  Get-ScheduledTask -TaskName $taskName"
Write-Host "  Stop-ScheduledTask -TaskName $taskName"
Write-Host "  Start-ScheduledTask -TaskName $taskName"
Write-Host "  Unregister-ScheduledTask -TaskName $taskName -Confirm:`$false"
