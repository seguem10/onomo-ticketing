<#
  Sauvegarde nocturne d'Onomo Support IT vers le NAS.
  - Copie complète de la base (pg_dump, format personnalisé) avec le compte
    en lecture seule « onomo_backup ».
  - Copie des fichiers joints (si rclone et le distant « onomo-storage »
    sont configurés).
  - Garde 30 jours de copies (au moins les 7 dernières).
  Réglages : %ProgramData%\OnomoBackup\config.json (créé par
  Install-OnomoBackup.ps1). Mot de passe chiffré pour l'utilisateur Windows
  qui exécute la tâche (DPAPI) : %ProgramData%\OnomoBackup\db-password.txt.
  Code de sortie : 0 = réussi, 1 = échec (visible dans le Planificateur).
#>
[CmdletBinding()]
param(
  [string]$ConfigDir = (Join-Path $env:ProgramData 'OnomoBackup')
)
$ErrorActionPreference = 'Stop'
$stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
$localLog = Join-Path $ConfigDir 'backup.log'

function Write-Log([string]$message) {
  $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $message
  Add-Content -Path $localLog -Value $line -Encoding UTF8
  if ($script:nasLog) { try { Add-Content -Path $script:nasLog -Value $line -Encoding UTF8 } catch {} }
  Write-Output $line
}

# pg_dump 17 or newer (the database runs PostgreSQL 17).
function Find-PgTool([string]$name) {
  $found = Get-Command $name -ErrorAction SilentlyContinue
  if ($found) { return $found.Source }
  $candidates = Get-ChildItem 'C:\Program Files\PostgreSQL\*\bin' -Directory -ErrorAction SilentlyContinue |
    Where-Object { Test-Path (Join-Path $_.FullName "$name.exe") } |
    Sort-Object { [int]($_.Parent.Name -replace '\D','') } -Descending
  if ($candidates) { return (Join-Path $candidates[0].FullName "$name.exe") }
  return $null
}

$script:nasLog = $null
$tempFile = $null
try {
  New-Item -ItemType Directory -Force -Path $ConfigDir | Out-Null
  $configFile = Join-Path $ConfigDir 'config.json'
  if (-not (Test-Path $configFile)) { throw "Réglages absents : lancez d'abord Install-OnomoBackup.ps1 ($configFile)." }
  $config = Get-Content $configFile -Raw -Encoding UTF8 | ConvertFrom-Json
  $keepDays = 30; if ($config.KeepDays) { $keepDays = [int]$config.KeepDays }

  if (-not (Test-Path $config.NasFolder)) { throw "Dossier du NAS inaccessible : $($config.NasFolder)" }
  $dbDir = Join-Path $config.NasFolder 'base'
  $filesDir = Join-Path $config.NasFolder 'fichiers'
  $logDir = Join-Path $config.NasFolder 'journaux'
  New-Item -ItemType Directory -Force -Path $dbDir, $filesDir, $logDir | Out-Null
  $script:nasLog = Join-Path $logDir ('sauvegarde-{0}.log' -f (Get-Date -Format 'yyyy-MM'))
  Write-Log "Début de la sauvegarde ($env:COMPUTERNAME)"

  $pgDump = Find-PgTool 'pg_dump'
  $pgRestore = Find-PgTool 'pg_restore'
  if (-not $pgDump -or -not $pgRestore) { throw 'pg_dump introuvable : installez les outils PostgreSQL 17 (voir le guide).' }

  # Password: encrypted for this Windows user only.
  $secure = (Get-Content (Join-Path $ConfigDir 'db-password.txt') -Raw).Trim() | ConvertTo-SecureString
  $env:PGPASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))
  $env:PGSSLMODE = 'require'
  $env:PGCONNECT_TIMEOUT = '30'

  # 1. Database: dump locally, check it, then copy it to the NAS.
  $tempFile = Join-Path $env:TEMP "onomo-ticketing-$stamp.dump"
  & $pgDump --host $config.PgHost --port $config.PgPort --username $config.PgUser --dbname $config.PgDatabase `
    --format custom --compress 9 --no-password --file $tempFile
  if ($LASTEXITCODE -ne 0) { throw "pg_dump a échoué (code $LASTEXITCODE)." }
  $entries = (& $pgRestore --list $tempFile | Where-Object { $_ -and -not $_.StartsWith(';') }).Count
  if ($LASTEXITCODE -ne 0 -or $entries -lt 50) { throw "Copie de la base illisible ou incomplète ($entries éléments)." }
  $target = Join-Path $dbDir "onomo-ticketing-$stamp.dump"
  Copy-Item $tempFile $target -Force
  $size = [math]::Round((Get-Item $target).Length / 1MB, 2)
  Write-Log "Base copiée : $target ($size Mo, $entries éléments)"

  # 2. Attached files (optional): rclone remote "onomo-storage" (Supabase S3).
  $rclone = Get-Command rclone -ErrorAction SilentlyContinue
  if ($rclone -and ((& $rclone.Source listremotes) -contains 'onomo-storage:')) {
    foreach ($bucket in @('ticket-attachments','ticket-message-files','it-assistant-images','profile-photos')) {
      # copy never deletes on the NAS: a file removed in the app stays saved.
      & $rclone.Source copy "onomo-storage:$bucket" (Join-Path $filesDir $bucket) --s3-no-check-bucket --quiet
      if ($LASTEXITCODE -ne 0) { throw "Copie des fichiers « $bucket » échouée (code $LASTEXITCODE)." }
    }
    Write-Log 'Fichiers joints copiés.'
  } else {
    Write-Log 'Fichiers joints : non configurés (rclone / onomo-storage), étape ignorée.'
  }

  # 3. Retention: older than $keepDays days, but always the 7 most recent.
  $dumps = Get-ChildItem $dbDir -Filter 'onomo-ticketing-*.dump' | Sort-Object LastWriteTime -Descending
  $old = $dumps | Select-Object -Skip 7 | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-$keepDays) }
  foreach ($file in $old) { Remove-Item $file.FullName -Force; Write-Log "Ancienne copie supprimée : $($file.Name)" }

  Set-Content -Path (Join-Path $config.NasFolder 'DERNIERE-SAUVEGARDE.txt') -Encoding UTF8 -Value @(
    "Dernière sauvegarde réussie : $(Get-Date -Format 'dd/MM/yyyy HH:mm')",
    "Fichier : base\onomo-ticketing-$stamp.dump ($size Mo)",
    "Poste : $env:COMPUTERNAME"
  )
  Write-Log 'Sauvegarde terminée.'
  exit 0
} catch {
  Write-Log "ÉCHEC : $($_.Exception.Message)"
  exit 1
} finally {
  if ($tempFile -and (Test-Path $tempFile)) { Remove-Item $tempFile -Force -ErrorAction SilentlyContinue }
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
}
