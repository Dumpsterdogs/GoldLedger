# GoldLedger addon updater - keeps your WoW Forever addons current without any app.
# Reads addons.json, checks each addon's official release page (GitHub, WoWInterface, or CurseForge
# with your own free API key), and swaps in new versions. The old copy of each addon is kept in
# backup\ (next to this script) until the next update of that addon. Never runs while WoW is open.
# Works from _forever_\AddonUpdater\ or from inside an addon folder (AddOns\GoldLedger\Updater\).
# Only updates addons you already have installed.
param([switch]$CheckOnly, [switch]$Quiet, [switch]$PricesOnly)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
# find the AddOns folder: either we live inside it (AddOns\GoldLedger\Updater) or next to Interface\AddOns
function FindAddOns($start) {
  $d = $start
  for ($i = 0; $i -lt 6 -and $d; $i++) {
    if ((Split-Path -Leaf $d) -eq 'AddOns') { return $d }
    $c = Join-Path $d 'Interface\AddOns'
    if (Test-Path $c) { return $c }
    $d = Split-Path -Parent $d
  }
  return $null
}
$addons = FindAddOns $here
$logFile = Join-Path $here 'update.log'
$stateFile = Join-Path $here 'state.json'
$backupDir = Join-Path $here 'backup'
$ua = @{ 'User-Agent' = 'GoldLedger-AddonUpdater' }

function Log($t) {
  $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $t
  Add-Content -Path $logFile -Value $line
  if (-not $Quiet) { Write-Host $t }
}
function Has($o, $k) { return $o -ne $null -and ($o.PSObject.Properties.Name -contains $k) }

# keep the log short
if (Test-Path $logFile) { $l = Get-Content $logFile; if ($l.Count -gt 2000) { $l | Select-Object -Last 1000 | Set-Content $logFile } }

# ---- market prices: the guild's hourly price files from GitHub (safe while WoW is open - the game
# reads them at the next /reload). Only replaces yours when GitHub's are newer.
function FileStamp($path) {
  if (-not (Test-Path $path)) { return 0 }
  $head = @(Get-Content -LiteralPath $path -TotalCount 3)
  foreach ($l in $head) { if ($l -match '\bt = (\d+)') { return [long]$Matches[1] } }
  return 0
}
function UpdatePrices {
  $pcfg = $null
  try { $pcfg = (Get-Content (Join-Path $here 'addons.json') -Raw | ConvertFrom-Json).prices } catch { }
  if (-not $pcfg -or -not $pcfg.repo -or -not $addons) { return }
  $gl = Join-Path $addons 'GoldLedger'
  if (-not (Test-Path $gl)) { return }
  # your own hourly download (Feed\config.json present) always wins - nothing to fetch
  if (Test-Path (Join-Path $gl 'Feed\config.json')) { return }
  $tag = if ($pcfg.tag) { $pcfg.tag } else { 'prices' }
  $got = 0
  foreach ($f in @('GLFeedData.lua', 'GLHistData.lua')) {
    $tmp = Join-Path $env:TEMP ('glp-' + [guid]::NewGuid().ToString('N') + '.lua')
    try {
      Invoke-WebRequest -Uri ("https://github.com/{0}/releases/download/{1}/{2}" -f $pcfg.repo, $tag, $f) -OutFile $tmp -Headers $ua -UseBasicParsing -TimeoutSec 120
      $new = FileStamp $tmp; $old = FileStamp (Join-Path $gl $f)
      if ($new -gt $old) {
        # mark where it came from so GoldLedger can show "GitHub" next to the price age
        $txt = [IO.File]::ReadAllText($tmp)
        $txt = $txt -replace '(GoldLedger(Feed|Hist) = \{)', '$1 via = "GitHub",'
        [IO.File]::WriteAllText((Join-Path $gl $f), $txt)
        $got++
      }
    } catch { Log "  prices: could not get $f ($($_.Exception.Message))" }
    finally { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
  }
  if ($got -gt 0) { Log "  market prices updated from GitHub - /reload in game to use them" }
  elseif (-not $Quiet) { Write-Host "  market prices - up to date" }
}
if ($addons) { UpdatePrices }
if ($PricesOnly) { exit 0 }

if (Get-Process -Name 'Wow*' -ErrorAction SilentlyContinue) {
  Log 'WoW is running - skipped (addons are only swapped while the game is closed).'
  exit 0
}
if (-not $addons -or -not (Test-Path $addons)) { Log "AddOns folder not found near $here"; exit 1 }
if (-not $Quiet) { Write-Host "AddOns folder: $addons" }

$cfg = Get-Content (Join-Path $here 'addons.json') -Raw | ConvertFrom-Json
$state = @{}
if (Test-Path $stateFile) {
  (Get-Content $stateFile -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $state[$_.Name] = $_.Value }
}
$cfKey = $null
$keyFile = Join-Path $here 'curseforge-key.txt'
if (Test-Path $keyFile) { $cfKey = (Get-Content $keyFile -Raw).Trim() }

function InstalledVersion($folder) {
  $dir = Join-Path $addons $folder
  if (-not (Test-Path $dir)) { return $null }
  foreach ($toc in Get-ChildItem $dir -Filter *.toc) {
    $m = Select-String -Path $toc.FullName -Pattern '^## Version:\s*(.+)$' | Select-Object -First 1
    if ($m) { return $m.Matches[0].Groups[1].Value.Trim() }
  }
  return ''
}
function Norm($v) { if (-not $v) { return '' }; return ($v -replace '^bundle/', '' -replace '^v', '' -replace '-forever$', '' -replace '-guild$', '').Trim() }

# ---- sources: each returns @{ version = ...; url = ... } or $null --------------------------------
function FromGitHub($a) {
  $r = Invoke-RestMethod -Uri "https://api.github.com/repos/$($a.repo)/releases/latest" -Headers $ua
  $zips = @($r.assets | Where-Object { $_.name -like '*.zip' -and $_.name -notlike '*nolib*' })
  if ($zips.Count -eq 0) { return $null }
  $pick = $zips | Where-Object { $_.name -match 'forever' } | Select-Object -First 1
  if (-not $pick) { $pick = $zips[0] }
  # BigWigs-packaged releases say which game versions they support
  $rj = $r.assets | Where-Object { $_.name -eq 'release.json' } | Select-Object -First 1
  if ($rj) {
    try {
      $meta = Invoke-RestMethod -Uri $rj.browser_download_url -Headers $ua
      $flavors = @($meta.releases | ForEach-Object { $_.metadata } | ForEach-Object { $_.flavor })
      if ($flavors.Count -gt 0 -and -not ($flavors -contains 'forever')) {
        return @{ version = $r.tag_name; url = $null; note = 'latest release does not list WoW Forever - skipped' }
      }
    } catch { }
  }
  return @{ version = $r.tag_name; url = $pick.browser_download_url }
}
function FromWoWI($a) {
  $r = Invoke-RestMethod -Uri "https://api.mmoui.com/v3/game/WOW/filedetails/$($a.wowi).json" -Headers $ua
  $f = @($r)[0]
  if (-not $f) { return $null }
  return @{ version = $f.UIVersion; url = $f.UIDownload }
}
function FromCurse($a) {
  if (-not $cfKey) { return @{ version = $null; url = $null; note = 'needs a CurseForge API key (see README) - check by hand' } }
  $h = @{ 'x-api-key' = $cfKey; 'Accept' = 'application/json' }
  $id = $a.curse
  if (-not $id -and $a.slug) {
    $s = Invoke-RestMethod -Uri "https://api.curseforge.com/v1/mods/search?gameId=1&slug=$($a.slug)" -Headers $h
    $id = @($s.data)[0].id
  }
  if (-not $id) { return $null }
  $files = (Invoke-RestMethod -Uri "https://api.curseforge.com/v1/mods/$id/files?pageSize=40" -Headers $h).data
  $ok = @($files | Where-Object { $_.releaseType -eq 1 -and $_.isAvailable -and (($_.gameVersions -join ' ') -match 'Forever') } |
    Sort-Object { [datetime]$_.fileDate } -Descending)
  if ($ok.Count -eq 0) { return @{ version = $null; url = $null; note = 'no WoW Forever file on CurseForge' } }
  $f = $ok[0]
  $url = $f.downloadUrl
  if (-not $url) { return @{ version = $f.displayName; url = $null; note = 'author blocks third-party downloads - update by hand' } }
  return @{ version = $f.displayName; url = $url }
}

# ---- install -------------------------------------------------------------------------------------
function Install($a, $url) {
  $tmp = Join-Path $env:TEMP ('glupd-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $tmp | Out-Null
  try {
    $zip = Join-Path $tmp 'a.zip'
    Invoke-WebRequest -Uri $url -OutFile $zip -Headers $ua -UseBasicParsing
    $out = Join-Path $tmp 'x'
    Expand-Archive -Path $zip -DestinationPath $out -Force
    # the addon folders are the top-level folders that contain a .toc
    $folders = @(Get-ChildItem $out -Directory | Where-Object { Get-ChildItem $_.FullName -Filter *.toc })
    if ($folders.Count -eq 0) { throw 'download had no addon folders in it' }
    if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Path $backupDir | Out-Null }
    foreach ($f in $folders) {
      if ($f.Name -eq 'GoldLedger' -and -not $a.allowGoldLedger) { continue }
      # another addon in the list owns this folder (e.g. SkillUp ships its own ForeverCore): leave it to that one
      if ($owned.ContainsKey($f.Name) -and $owned[$f.Name] -ne $a.name) { continue }
      $dest = Join-Path $addons $f.Name
      $bak = Join-Path $backupDir $f.Name
      if ((Has $a 'inplace') -and $a.inplace -and (Test-Path $dest)) {
        # GoldLedger updates itself: copy the new files over the old ones (this script runs from inside
        # that folder, so the folder can't be moved). Your market price files are kept.
        if (Test-Path $bak) { Remove-Item $bak -Recurse -Force }
        New-Item -ItemType Directory -Path $bak -Force | Out-Null   # the old addon files (not its subfolders)
        Get-ChildItem $dest -File | Where-Object { $_.Name -notin @('GLFeedData.lua', 'GLHistData.lua') } | Copy-Item -Destination $bak -Force
        $keep = @('GLFeedData.lua', 'GLHistData.lua')
        Get-ChildItem $f.FullName -Recurse -File | ForEach-Object {
          $rel = $_.FullName.Substring($f.FullName.Length).TrimStart('\')
          $to = Join-Path $dest $rel
          if (($keep -contains $rel) -and (Test-Path $to)) { return }
          $dir = Split-Path -Parent $to
          if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
          Copy-Item $_.FullName $to -Force
        }
        continue
      }
      if (Test-Path $dest) {
        if (Test-Path $bak) { Remove-Item $bak -Recurse -Force }
        Move-Item $dest $bak
      }
      Move-Item $f.FullName $dest
    }
    return ($folders | ForEach-Object { $_.Name }) -join ', '
  } finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }
}

$owned = @{}
foreach ($x in $cfg.addons) { if ($x.folder) { $owned[$x.folder] = $x.name } }
# the Questie bundle also carries QuestieDB/QuestieTrace; if they have no entry of their own, Questie owns them
if (-not $owned.ContainsKey('QuestieDB')) { $owned['QuestieDB'] = 'Questie' }
if (-not $owned.ContainsKey('QuestieTrace')) { $owned['QuestieTrace'] = 'Questie' }

Log 'Checking addons...'
$updated = 0; $manual = @()
foreach ($a in $cfg.addons) {
  $name = $a.name
  # only addons you have (or that an addon you have needs, e.g. QuestieDB for Questie)
  $have = Test-Path (Join-Path $addons $a.folder)
  if (-not $have -and (Has $a 'needs')) { $have = Test-Path (Join-Path $addons $a.needs) }
  if (-not $have) { if (-not $Quiet) { Write-Host "  $name - not installed, skipped" }; continue }
  try {
    $rel = $null
    if (Has $a 'repo') { $rel = FromGitHub $a }
    elseif (Has $a 'wowi') { $rel = FromWoWI $a }
    elseif ((Has $a 'curse') -or (Has $a 'slug')) { $rel = FromCurse $a }
    if (-not $rel) { Log "  $name - no release found"; continue }
    if (-not $rel.url) {
      Log "  $name - $($rel.note)"
      $manual += $name
      continue
    }
    $cur = $state[$name]
    if (-not $cur) {
      # first run: if the installed version matches the latest, just remember it
      $inst = InstalledVersion $a.folder
      if ($inst -and (Norm $rel.version).Contains((Norm $inst))) { $state[$name] = $rel.version; Log "  $name $inst - up to date"; continue }
      $cur = $inst
    }
    if ($cur -eq $rel.version) { if (-not $Quiet) { Write-Host "  $name - up to date" }; continue }
    if ($CheckOnly) { Log "  $name $cur -> $($rel.version) available"; continue }
    $what = Install $a $rel.url
    $state[$name] = $rel.version
    $updated++
    Log "  $name updated $cur -> $($rel.version) ($what)"
  } catch {
    Log "  $name - ERROR: $($_.Exception.Message)"
  }
}
$state | ConvertTo-Json | Set-Content $stateFile
Log ("Done: {0} updated{1}" -f $updated, $(if ($manual.Count) { '; check by hand: ' + ($manual -join ', ') } else { '' }))
