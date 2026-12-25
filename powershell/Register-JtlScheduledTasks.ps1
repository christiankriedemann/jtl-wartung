<#
.SYNOPSIS
    Registriert wiederkehrende Wartungsaufgaben (Health-Report + Cleanup) im Task Scheduler.
.DESCRIPTION
    Legt zwei Windows-Aufgaben an, die die mitgelieferten Skripte regelmaessig ausfuehren:
      - JTL_HealthReport   : woechentlich ein HTML-Gesundheitsbericht
      - JTL_Cleanup        : monatlich Temp-/Log-Bereinigung (mit -Execute)
    SQL-Wartung wird hier NICHT angelegt - dafuer:
      - Express:  Install-MaintenanceSolution-Express.ps1
      - Standard: sql/setup/Setup-SqlAgentJobs-Standard.sql
    Beide Aufgaben laufen als SYSTEM. Deshalb werden die Skripte nach
    %ProgramFiles%\JTL-Wartung kopiert, wo normale Benutzer sie nicht austauschen
    koennen. Nach einem Update dieses Skript erneut ausfuehren.
.PARAMETER SqlInstance
    Optional fuer den Health-Report (DB-Groessen). Z. B. ".\SQLEXPRESS".
.PARAMETER ReportPath
    Zielordner fuer die HTML-Reports. Standard: %ProgramFiles%\JTL-Wartung\reports
    Ein eigener Ordner darf nur fuer Administratoren beschreibbar sein, weil
    SYSTEM dort Dateien anlegt.
.EXAMPLE
    .\Register-JtlScheduledTasks.ps1 -SqlInstance ".\SQLEXPRESS"
.NOTES
    Als Administrator ausfuehren.
#>
[CmdletBinding()]
param(
    [string]$SqlInstance,
    [string]$ReportPath
)

$ErrorActionPreference = 'Stop'
$scripts = 'Get-JtlServerHealthReport.ps1','Invoke-JtlCleanup.ps1'
foreach ($f in $scripts) {
    if (-not (Test-Path (Join-Path $PSScriptRoot $f))) {
        throw "$f wurde neben diesem Skript nicht gefunden ($PSScriptRoot)."
    }
}

# Kopie in einen Ordner, den nur Administratoren beschreiben koennen
$installDir = Join-Path $env:ProgramFiles 'JTL-Wartung'
if (-not $ReportPath) { $ReportPath = Join-Path $installDir 'reports' }
if (-not (Test-Path $installDir)) { New-Item -ItemType Directory -Path $installDir -Force | Out-Null }
foreach ($f in $scripts) {
    Copy-Item (Join-Path $PSScriptRoot $f) -Destination (Join-Path $installDir $f) -Force
}
if (-not (Test-Path $ReportPath)) { New-Item -ItemType Directory -Path $ReportPath -Force | Out-Null }

$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 1)
$psExe     = 'powershell.exe'

# --- Health-Report: woechentlich Montag 06:00 ---
$sqlPart = if ($SqlInstance) { " -SqlInstance `"$SqlInstance`"" } else { '' }
$healthArgs = "-NoProfile -ExecutionPolicy Bypass -NonInteractive -File `"$installDir\Get-JtlServerHealthReport.ps1`" -OutputPath `"$ReportPath`"$sqlPart"
Register-ScheduledTask -TaskName 'JTL_HealthReport' `
    -Action (New-ScheduledTaskAction -Execute $psExe -Argument $healthArgs) `
    -Trigger (New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday -At '06:00') `
    -Principal $principal -Settings $settings `
    -Description 'Woechentlicher JTL-Server-Gesundheitsbericht (HTML).' -Force | Out-Null
Write-Host "Aufgabe registriert: JTL_HealthReport (Mo 06:00)" -ForegroundColor Green

# --- Cleanup: monatlich am 1. um 05:00 (mit -Execute) ---
$cleanupArgs = "-NoProfile -ExecutionPolicy Bypass -NonInteractive -File `"$installDir\Invoke-JtlCleanup.ps1`" -Execute -LogDays 30"
$cls = Get-CimClass -Namespace ROOT\Microsoft\Windows\TaskScheduler -ClassName MSFT_TaskMonthlyTrigger
$mTrigger = New-CimInstance -CimClass $cls -ClientOnly
$mTrigger.DaysOfMonth   = 1            # Bitmaske: 1 = erster Tag
$mTrigger.MonthsOfYear  = 4095         # alle Monate
$mTrigger.StartBoundary = ([datetime]::Today.ToString('yyyy-MM-dd') + 'T05:00:00')
$mTrigger.Enabled = $true
Register-ScheduledTask -TaskName 'JTL_Cleanup' `
    -Action (New-ScheduledTaskAction -Execute $psExe -Argument $cleanupArgs) `
    -Trigger $mTrigger -Principal $principal -Settings $settings `
    -Description 'Monatliche Temp-/Log-Bereinigung.' -Force | Out-Null
Write-Host "Aufgabe registriert: JTL_Cleanup (monatlich, 1. um 05:00)" -ForegroundColor Green

Write-Host "`nUebersicht:  Get-ScheduledTask -TaskName JTL_*" -ForegroundColor Cyan
