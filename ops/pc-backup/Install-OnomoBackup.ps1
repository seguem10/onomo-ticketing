<#
  Installation de la sauvegarde nocturne d'Onomo Support IT sur ce PC.
  À lancer une fois, par l'utilisateur Windows qui exécutera la tâche :
    powershell -ExecutionPolicy Bypass -File .\Install-OnomoBackup.ps1
  Le script demande les réglages, enregistre le mot de passe chiffré pour
  cet utilisateur (DPAPI), lance une première sauvegarde puis crée la tâche
  planifiée « Onomo - Sauvegarde NAS ».
#>
$ErrorActionPreference = 'Stop'
$configDir = Join-Path $env:ProgramData 'OnomoBackup'
New-Item -ItemType Directory -Force -Path $configDir | Out-Null

function Ask([string]$label, [string]$default) {
  $answer = Read-Host "$label [$default]"
  if ([string]::IsNullOrWhiteSpace($answer)) { return $default }
  return $answer.Trim()
}

Write-Host "Sauvegarde Onomo Support IT vers le NAS" -ForegroundColor Cyan
Write-Host "Les informations de connexion se trouvent dans Supabase : bouton « Connect » > Session pooler."
$config = [ordered]@{
  NasFolder  = Ask 'Dossier du NAS (ex. \\NAS\Sauvegardes\onomo-ticketing)' '\\NAS\Sauvegardes\onomo-ticketing'
  PgHost     = Ask 'Hôte (Session pooler)' 'aws-0-eu-central-1.pooler.supabase.com'
  PgPort     = Ask 'Port' '5432'
  PgUser     = Ask 'Utilisateur' 'onomo_backup.aljnwqrjplqvehctsdqj'
  PgDatabase = Ask 'Base' 'postgres'
  KeepDays   = [int](Ask 'Jours de conservation' '30')
}
$hour = Ask 'Heure de la sauvegarde (HH:mm)' '02:00'

if (-not (Test-Path $config.NasFolder)) {
  New-Item -ItemType Directory -Force -Path $config.NasFolder | Out-Null
}
$config | ConvertTo-Json | Set-Content -Path (Join-Path $configDir 'config.json') -Encoding UTF8

# The password is typed by the administrator and never shown or saved in clear.
$secure = Read-Host 'Mot de passe du compte onomo_backup' -AsSecureString
$secure | ConvertFrom-SecureString | Set-Content -Path (Join-Path $configDir 'db-password.txt')
# Only this Windows user, the administrators and SYSTEM can read the folder.
icacls $configDir /inheritance:r /grant:r "$($env:USERNAME):(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" | Out-Null

# Scripts are copied next to the settings, so the task never depends on the repository.
$scriptPath = Join-Path $configDir 'Backup-Onomo.ps1'
Copy-Item (Join-Path $PSScriptRoot 'Backup-Onomo.ps1') $scriptPath -Force

Write-Host "Première sauvegarde..." -ForegroundColor Cyan
& powershell -NoProfile -ExecutionPolicy Bypass -File $scriptPath
if ($LASTEXITCODE -ne 0) {
  Write-Host "La première sauvegarde a échoué : voir $configDir\backup.log. La tâche n'est pas créée." -ForegroundColor Red
  exit 1
}

$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`""
$trigger = New-ScheduledTaskTrigger -Daily -At $hour
# StartWhenAvailable: a run missed while the PC was off starts at the next start-up.
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 2) -RestartCount 2 -RestartInterval (New-TimeSpan -Minutes 30)
Register-ScheduledTask -TaskName 'Onomo - Sauvegarde NAS' -Action $action -Trigger $trigger -Settings $settings `
  -Description 'Sauvegarde nocturne de la base et des fichiers Onomo Support IT vers le NAS.' -Force | Out-Null
Write-Host "Tâche « Onomo - Sauvegarde NAS » créée : tous les jours à $hour." -ForegroundColor Green
Write-Host "Pour qu'elle tourne même session fermée : Planificateur de tâches > la tâche > Propriétés > « Exécuter même si l'utilisateur n'est pas connecté »."
