<#
.SYNOPSIS
    Plant die Integritaetspruefung (Invoke-JtlCheckDb.ps1) woechentlich als
    Windows-Aufgabe ein. Laeuft auch ohne angemeldeten Benutzer.

.DESCRIPTION
    - Konto      : der Benutzer, der dieses Skript startet. Er braucht im SQL
                   Server sysadmin oder db_owner. Es wird kein Passwort
                   gespeichert (LogonType S4U).
    - Idempotent : erneutes Ausfuehren ueberschreibt die Aufgabe.
    - Nur noetig, wenn CHECKDB nicht schon ueber
      Install-MaintenanceSolution-Express.ps1 eingeplant ist.
    - Die Aufgabe laeuft mit Adminrechten. Deshalb wird das Pruefskript nach
      %ProgramFiles%\JTL-Wartung kopiert, wo normale Benutzer es nicht
      austauschen koennen. Nach einem Update dieses Skript erneut ausfuehren.

.PARAMETER SqlInstance
    SQL-Instanz. Standard: .\JTLWAWI

.PARAMETER Database
    Zu pruefende Datenbank. Standard: eazybusiness

.PARAMETER DayOfWeek
    Wochentag. Standard: Sunday

.PARAMETER At
    Uhrzeit. Standard: 03:00

.PARAMETER StartNow
    Die Pruefung nach dem Einrichten sofort einmal starten.

.EXAMPLE
    .\Register-JtlCheckDbTask.ps1 -StartNow

.NOTES
    Als Administrator ausfuehren.
    Ergebnis : Get-Content "$env:ProgramFiles\JTL-Wartung\checkdb.log" -Tail 5
    Entfernen: Unregister-ScheduledTask -TaskName JTL_CheckDb -Confirm:$false
#>
[CmdletBinding()]
param(
    [string]$SqlInstance  = '.\JTLWAWI',
    [string]$Database     = 'eazybusiness',
    [DayOfWeek]$DayOfWeek = 'Sunday',
    [string]$At           = '03:00',
    [switch]$StartNow
)

$ErrorActionPreference = 'Stop'
$taskName = 'JTL_CheckDb'

$source = Join-Path $PSScriptRoot 'Invoke-JtlCheckDb.ps1'
if (-not (Test-Path $source)) {
    throw "Invoke-JtlCheckDb.ps1 wurde neben diesem Skript nicht gefunden ($source)."
}

# Kopie in einen Ordner, den nur Administratoren beschreiben koennen
$installDir = Join-Path $env:ProgramFiles 'JTL-Wartung'
if (-not (Test-Path $installDir)) { New-Item -ItemType Directory -Path $installDir | Out-Null }
$script  = Join-Path $installDir 'Invoke-JtlCheckDb.ps1'
$logPath = Join-Path $installDir 'checkdb.log'
Copy-Item $source -Destination $script -Force

$argList = @(
    '-NoProfile',
    '-NonInteractive',
    '-ExecutionPolicy', 'Bypass',
    '-File', "`"$script`"",
    '-SqlInstance', "`"$SqlInstance`"",
    '-Database', "`"$Database`"",
    '-LogPath', "`"$logPath`""
)

$user      = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ($argList -join ' ')
$trigger   = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $DayOfWeek -At $At
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType S4U -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -StartWhenAvailable -DontStopOnIdleEnd `
                -ExecutionTimeLimit (New-TimeSpan -Hours 4)

Register-ScheduledTask -TaskName $taskName `
    -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
    -Description "Woechentliche Integritaetspruefung (CHECKDB) von $Database." `
    -Force | Out-Null

Write-Host "Aufgabe '$taskName' registriert: $DayOfWeek $At, Konto $user." -ForegroundColor Green

if ($StartNow) {
    Start-ScheduledTask -TaskName $taskName
    Write-Host 'Pruefung gestartet. Abmelden ist moeglich, sie laeuft weiter.' -ForegroundColor Green
}

Write-Host "Ergebnis ansehen: Get-Content '$logPath' -Tail 5"
