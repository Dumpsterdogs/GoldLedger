# Registers a daily background addon check (4:41 AM, or as soon as the PC is next on; skips itself while WoW is open)
# and an hourly market-price download from the guild's GitHub (works while WoW is open; /reload to use new prices).
$script = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'update.ps1'
$a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $script + '" -Quiet')
$t = New-ScheduledTaskTrigger -Daily -At '4:41am'
$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 20)
Register-ScheduledTask -TaskName 'GoldLedger Addon Updater' -Action $a -Trigger $t -Settings $s -Force | Out-Null
Write-Host 'Daily addon check scheduled.'

$pa = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $script + '" -Quiet -PricesOnly')
$pt = New-ScheduledTaskTrigger -Once -At ((Get-Date).AddMinutes(5)) -RepetitionInterval (New-TimeSpan -Hours 1)
$ps = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
Register-ScheduledTask -TaskName 'GoldLedger Market Prices' -Action $pa -Trigger $pt -Settings $ps -Force | Out-Null
Write-Host 'Hourly market-price download scheduled.'

# a desktop shortcut so next time it's one double-click (made once; delete it if you don't want it)
try {
  $desk = [Environment]::GetFolderPath('Desktop')
  $lnk = Join-Path $desk 'Update WoW addons.lnk'
  if (-not (Test-Path $lnk)) {
    $here = Split-Path -Parent $MyInvocation.MyCommand.Path
    $ws = New-Object -ComObject WScript.Shell
    $sc = $ws.CreateShortcut($lnk)
    $sc.TargetPath = Join-Path $here 'Update addons.cmd'
    $sc.WorkingDirectory = $here
    # use the game's icon if we can find Wow.exe a few folders up
    $d = $here
    for ($i = 0; $i -lt 5 -and $d; $i++) {
      $exe = Join-Path $d 'Wow.exe'
      if (Test-Path $exe) { $sc.IconLocation = "$exe,0"; break }
      $d = Split-Path -Parent $d
    }
    $sc.Description = 'Update your WoW Forever addons (close WoW first)'
    $sc.Save()
    Write-Host 'Added "Update WoW addons" to your desktop.'
  }
} catch { Write-Host "Could not add the desktop shortcut: $($_.Exception.Message)" }
