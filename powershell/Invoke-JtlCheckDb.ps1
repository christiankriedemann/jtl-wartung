<#
.SYNOPSIS
    Prueft die JTL-Datenbank mit DBCC CHECKDB auf Schaeden und schreibt das
    Ergebnis in eine Logdatei. Repariert nichts.

.DESCRIPTION
    Braucht weder sqlcmd noch SQL Agent. Anmeldung mit dem Windows-Konto, unter
    dem das Skript laeuft; es braucht sysadmin oder db_owner auf der Datenbank.
    Exitcode 0 = keine Fehler gefunden, 1 = Fehler (Details im Log).

.PARAMETER SqlInstance
    SQL-Instanz. Standard: .\JTLWAWI

.PARAMETER Database
    Zu pruefende Datenbank. Standard: eazybusiness

.PARAMETER LogPath
    Logdatei. Standard: %ProgramFiles%\JTL-Wartung\checkdb.log
    (dort koennen nur Administratoren schreiben, daher als Administrator starten)

.EXAMPLE
    .\Invoke-JtlCheckDb.ps1
.EXAMPLE
    .\Invoke-JtlCheckDb.ps1 -SqlInstance ".\SQLEXPRESS"
#>
[CmdletBinding()]
param(
    [string]$SqlInstance = '.\JTLWAWI',
    [string]$Database    = 'eazybusiness',
    [string]$LogPath     = "$env:ProgramFiles\JTL-Wartung\checkdb.log"
)

$ErrorActionPreference = 'Stop'

$logDir = Split-Path $LogPath -Parent
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }

function Write-Log([string]$Text) {
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Text
    Add-Content -Path $LogPath -Value $line -Encoding UTF8
    Write-Host $line
}

$conn = $null
try {
    Write-Log "START $SqlInstance / $Database"
    $csb = New-Object System.Data.SqlClient.SqlConnectionStringBuilder
    $csb['Data Source']         = $SqlInstance
    $csb['Initial Catalog']     = 'master'
    $csb['Integrated Security'] = $true

    $conn = New-Object System.Data.SqlClient.SqlConnection $csb.ConnectionString
    $conn.Open()

    $cmd = $conn.CreateCommand()
    $cmd.CommandTimeout = 0   # CHECKDB kann lange dauern
    $dbName = $Database.Replace(']', ']]')
    $cmd.CommandText = "DBCC CHECKDB ([$dbName]) WITH NO_INFOMSGS, ALL_ERRORMSGS"
    [void]$cmd.ExecuteNonQuery()

    Write-Log 'OK, keine Fehler gefunden'
    exit 0
}
catch {
    Write-Log "FEHLER: $($_.Exception.Message)"
    exit 1
}
finally {
    if ($conn) { $conn.Dispose() }
}
