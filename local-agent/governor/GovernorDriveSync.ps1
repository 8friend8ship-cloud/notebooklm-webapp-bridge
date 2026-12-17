param(
  [switch]$Loop,
  [int]$PollSeconds = 900,
  [string]$ReportPath = "$env:LOCALAPPDATA\HomeDesignAutomationV7\ChromeGovernor\state.json",
  [string]$InventoryPath = "$env:LOCALAPPDATA\HomeDesignAutomationV7\ChromeGovernor\inventory.json"
)

$ErrorActionPreference='Continue'
$CachePath=Join-Path $env:LOCALAPPDATA 'HomeDesignAutomationV7\ChromeGovernor\drive-sync.json'
$TargetName='00_중앙에이전트'
$PollSeconds=[Math]::Max(300,$PollSeconds)

function Test-Central([string]$Path){
  if(-not $Path){return $false}
  try{return [bool](Test-Path -LiteralPath $Path -PathType Container -ErrorAction Stop)}catch{return $false}
}
function Find-CentralFolder {
  if(Test-Path -LiteralPath $CachePath){
    try{$c=Get-Content -LiteralPath $CachePath -Raw -Encoding UTF8|ConvertFrom-Json;if($c.path -and (Test-Central ([string]$c.path))){return [string]$c.path}}catch{}
  }

  # Google Drive for Desktop commonly exposes a virtual drive letter that is not always returned as a normal PSDrive.
  foreach($code in 68..90){
    $letter=[char]$code
    foreach($candidate in @(
      "$letter`:\My Drive\$TargetName",
      "$letter`:\내 드라이브\$TargetName",
      "$letter`:\Google Drive\$TargetName",
      "$letter`:\$TargetName"
    )){if(Test-Central $candidate){return $candidate}}
  }

  foreach($candidate in @(
    (Join-Path $env:USERPROFILE ('My Drive\'+$TargetName)),
    (Join-Path $env:USERPROFILE ('내 드라이브\'+$TargetName)),
    (Join-Path $env:USERPROFILE ('Google Drive\'+$TargetName)),
    (Join-Path $env:USERPROFILE ('Google Drive\My Drive\'+$TargetName))
  )){if(Test-Central $candidate){return $candidate}}

  $roots=@()
  try{$roots += @(Get-PSDrive -PSProvider FileSystem | ForEach-Object {$_.Root})}catch{}
  $roots=@($roots|Where-Object{$_ -and (Test-Path -LiteralPath $_)}|Select-Object -Unique)
  foreach($r in $roots){
    foreach($candidate in @(
      (Join-Path $r $TargetName),
      (Join-Path $r ('My Drive\'+$TargetName)),
      (Join-Path $r ('내 드라이브\'+$TargetName)),
      (Join-Path $r ('Google Drive\'+$TargetName))
    )){if(Test-Central $candidate){return $candidate}}
  }
  return $null
}

function Get-ContentSha256([string]$Path){
  $stream=$null;$sha=$null
  try{
    $stream=[IO.File]::OpenRead($Path);$sha=[Security.Cryptography.SHA256]::Create()
    return (([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-','').ToLowerInvariant())
  }finally{if($sha){$sha.Dispose()};if($stream){$stream.Dispose()}}
}
function Write-SyncStatus($Status){
  $Status|ConvertTo-Json -Depth 5|Set-Content -LiteralPath $CachePath -Encoding UTF8 -ErrorAction Stop
}
function Sync-Once {
  try{
    $target=Find-CentralFolder
    if(-not $target){
      Write-SyncStatus @{ok=$false;status='DRIVE_SYNC_FOLDER_NOT_FOUND';at=(Get-Date).ToString('o')}
      return $false
    }
    if(-not (Test-Path -LiteralPath $ReportPath -PathType Leaf) -or -not (Test-Path -LiteralPath $InventoryPath -PathType Leaf)){throw 'SOURCE_PAIR_MISSING'}
    $outDir=Join-Path $target 'Chrome_Extension_Governor'
    $reportDest=Join-Path $outDir 'CHROME_EXTENSION_GOVERNOR_RESULT.json'
    $inventoryDest=Join-Path $outDir 'CHROME_EXTENSION_INVENTORY.json'
    $sourceReport=[IO.File]::ReadAllText($ReportPath)|ConvertFrom-Json
    $sourceAt=[DateTimeOffset]::Parse([string]$sourceReport.generatedAt)
    if(Test-Path -LiteralPath $reportDest -PathType Leaf){
      $existing=[IO.File]::ReadAllText($reportDest)|ConvertFrom-Json
      $existingAt=[DateTimeOffset]::Parse([string]$existing.generatedAt)
      if($existingAt -gt $sourceAt){throw 'DESTINATION_REPORT_NEWER'}
    }
    $reportHash=Get-ContentSha256 $ReportPath
    $inventoryHash=Get-ContentSha256 $InventoryPath
    New-Item -ItemType Directory -Force -Path $outDir -ErrorAction Stop|Out-Null
    Copy-Item -LiteralPath $ReportPath -Destination $reportDest -Force -ErrorAction Stop
    Copy-Item -LiteralPath $InventoryPath -Destination $inventoryDest -Force -ErrorAction Stop
    if((Get-ContentSha256 $reportDest) -ne $reportHash -or (Get-ContentSha256 $inventoryDest) -ne $inventoryHash -or
       (Get-ContentSha256 $ReportPath) -ne $reportHash -or (Get-ContentSha256 $InventoryPath) -ne $inventoryHash){throw 'COPY_READBACK_MISMATCH'}
    Write-SyncStatus @{ok=$true;status='SYNCED';path=$target;outDir=$outDir;at=(Get-Date).ToString('o');reportSha256=$reportHash;inventorySha256=$inventoryHash}
    return $true
  }catch{
    Write-SyncStatus @{ok=$false;status='DRIVE_SYNC_FAILED';reason=$_.Exception.Message;at=(Get-Date).ToString('o')}
    return $false
  }
}
$mutex=New-Object Threading.Mutex($false,'HomeDesignChromeGovernorDriveSyncV1')
if(-not $mutex.WaitOne(0,$false)){exit 0}
try{do{[void](Sync-Once);if($Loop){Start-Sleep -Seconds $PollSeconds}}while($Loop)}finally{try{$mutex.ReleaseMutex()}catch{};$mutex.Dispose()}
