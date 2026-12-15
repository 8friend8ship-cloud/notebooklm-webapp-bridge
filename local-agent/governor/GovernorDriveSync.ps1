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

function Test-Central([string]$Path){return ($Path -and (Test-Path -LiteralPath $Path))}
function Find-CentralFolder {
  if(Test-Path -LiteralPath $CachePath){
    try{$c=Get-Content -LiteralPath $CachePath -Raw -Encoding UTF8|ConvertFrom-Json;if($c.path -and (Test-Central ([string]$c.path))){return [string]$c.path}}catch{}
  }

  # Google Drive for Desktop commonly exposes a virtual drive letter that is not always returned as a normal PSDrive.
  foreach($letterCode in (68..90)){
    $letter=[char]$letterCode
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

function Sync-Once {
  $target=Find-CentralFolder
  $state=@{ok=$false;status='HOLD_LOCAL_COPY';localCopyVerified=$false;cloudVerified=$false;consumerAck=$false;at=(Get-Date).ToString('o')}
  if(-not $target){$state.status='DRIVE_SYNC_FOLDER_NOT_FOUND';$state|ConvertTo-Json|Set-Content -LiteralPath $CachePath -Encoding UTF8;return $false}
  $state.path=$target
  $stage=$null
  try {
    if(!(Test-Path -LiteralPath $ReportPath -PathType Leaf) -or !(Test-Path -LiteralPath $InventoryPath -PathType Leaf)){throw 'SOURCE_PAIR_MISSING'}
    $a=(Get-FileHash -LiteralPath $ReportPath -Algorithm SHA256 -ErrorAction Stop).Hash
    $b=(Get-FileHash -LiteralPath $InventoryPath -Algorithm SHA256 -ErrorAction Stop).Hash
    $report=Get-Content -LiteralPath $ReportPath -Raw -Encoding UTF8 -ErrorAction Stop|ConvertFrom-Json -ErrorAction Stop
    $inventoryRaw=Get-Content -LiteralPath $InventoryPath -Raw -Encoding UTF8 -ErrorAction Stop
    if(!$inventoryRaw.TrimStart().StartsWith('[')){throw 'SOURCE_INVENTORY_NOT_ARRAY'}
    $inventoryParsed=ConvertFrom-Json -InputObject $inventoryRaw -ErrorAction Stop
    $inventory=@($inventoryParsed)
    if($null -eq $report.summary.total -or $report.summary.total -ne $inventory.Count -or @($report.extensions).Count -ne $inventory.Count){throw 'SOURCE_PAIR_COUNT_MISMATCH'}
    $rk=@($report.extensions|ForEach-Object { @([string]$_.profile,[string]$_.id,[string]$_.installedVersion) -join '|' }|Sort-Object)
    $ik=@($inventory|ForEach-Object { @([string]$_.profile,[string]$_.id,[string]$_.version) -join '|' }|Sort-Object)
    if(($rk -join "`n") -cne ($ik -join "`n")){throw 'SOURCE_PAIR_IDENTITY_MISMATCH'}
    $outDir=Join-Path $target 'Chrome_Extension_Governor'
    New-Item -ItemType Directory -Force -Path $outDir -ErrorAction Stop|Out-Null
    $stage=Join-Path $outDir ('.sync-review-'+[guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $stage -ErrorAction Stop|Out-Null
    $ra=Join-Path $stage 'CHROME_EXTENSION_GOVERNOR_RESULT.json';$rb=Join-Path $stage 'CHROME_EXTENSION_INVENTORY.json'
    Copy-Item -LiteralPath $ReportPath -Destination $ra -ErrorAction Stop
    Copy-Item -LiteralPath $InventoryPath -Destination $rb -ErrorAction Stop
    if((Get-FileHash -LiteralPath $ra -Algorithm SHA256 -ErrorAction Stop).Hash -ne $a -or (Get-FileHash -LiteralPath $rb -Algorithm SHA256 -ErrorAction Stop).Hash -ne $b -or (Get-FileHash -LiteralPath $ReportPath -Algorithm SHA256 -ErrorAction Stop).Hash -ne $a -or (Get-FileHash -LiteralPath $InventoryPath -Algorithm SHA256 -ErrorAction Stop).Hash -ne $b){throw 'SOURCE_CHANGED_OR_STAGE_HASH_MISMATCH'}
    # Review candidate: immutable content-addressed pair; old fixed names remain legacy copies.
    $pairHasher=[System.Security.Cryptography.SHA256]::Create()
    try {$pairKey=([BitConverter]::ToString($pairHasher.ComputeHash([Text.Encoding]::UTF8.GetBytes(($a+':'+$b))))).Replace('-','').ToLowerInvariant()} finally {$pairHasher.Dispose()}
    $generation=Join-Path $outDir ('pair-'+$pairKey)
    if(!(Test-Path -LiteralPath $generation)){
      [IO.Directory]::Move($stage,$generation)
      $stage=$null
    }
    $ra=Join-Path $generation 'CHROME_EXTENSION_GOVERNOR_RESULT.json';$rb=Join-Path $generation 'CHROME_EXTENSION_INVENTORY.json'
    if((Get-FileHash -LiteralPath $ra -Algorithm SHA256 -ErrorAction Stop).Hash -ne $a -or (Get-FileHash -LiteralPath $rb -Algorithm SHA256 -ErrorAction Stop).Hash -ne $b){throw 'IMMUTABLE_PAIR_HASH_MISMATCH'}
    $dstA=Join-Path $outDir 'CHROME_EXTENSION_GOVERNOR_RESULT.json';$dstB=Join-Path $outDir 'CHROME_EXTENSION_INVENTORY.json'
    Copy-Item -LiteralPath $ra -Destination $dstA -Force -ErrorAction Stop
    Copy-Item -LiteralPath $rb -Destination $dstB -Force -ErrorAction Stop
    if((Get-FileHash -LiteralPath $dstA -Algorithm SHA256 -ErrorAction Stop).Hash -ne $a -or (Get-FileHash -LiteralPath $dstB -Algorithm SHA256 -ErrorAction Stop).Hash -ne $b){throw 'DESTINATION_HASH_MISMATCH'}
    # Publish the local pointer last. No claim of remote atomicity or cloud consumer ACK.
    $pointer=Join-Path $outDir 'PAIR_REVIEW_CURRENT.json'
    $pointerTmp=Join-Path $outDir ('.pair-pointer-'+[guid]::NewGuid().ToString('N')+'.tmp')
    $pairRecord=[ordered]@{schema='GOVERNOR_LOCAL_PAIR_REVIEW_V1';pairKey=$pairKey;directory=('pair-'+$pairKey);reportSha256=$a;inventorySha256=$b;cloudVerified=$false;consumerAck=$false;dispatchEnabled=$false}
    $pointerBackup=Join-Path $outDir ('.pair-pointer-backup-'+[guid]::NewGuid().ToString('N')+'.json')
    $pointerVerified=$false
    try {
      [IO.File]::WriteAllText($pointerTmp,($pairRecord|ConvertTo-Json -Compress),[Text.UTF8Encoding]::new($false))
      if([IO.File]::Exists($pointer)){[IO.File]::Replace($pointerTmp,$pointer,$pointerBackup)}else{[IO.File]::Move($pointerTmp,$pointer)}
      $readback=Get-Content -LiteralPath $pointer -Raw -Encoding UTF8 -ErrorAction Stop|ConvertFrom-Json -ErrorAction Stop
      if($readback.pairKey -cne $pairKey -or $readback.reportSha256 -cne $a -or $readback.inventorySha256 -cne $b){throw 'POINTER_READBACK_MISMATCH'}
      $state.pairKey=$pairKey;$state.localPairPointer=$pointer;$state.legacyFixedNamesAuthoritative=$false
      $pointerVerified=$true
    } finally {
      if([IO.File]::Exists($pointerTmp)){[IO.File]::Delete($pointerTmp)}
      if([IO.File]::Exists($pointerBackup)){
        if($pointerVerified){[IO.File]::Delete($pointerBackup)}else{$state.pointerRecoveryBackup=$pointerBackup}
      }
    }
    $state.ok=$true;$state.status='LOCAL_COPY_VERIFIED_CLOUD_PENDING';$state.localCopyVerified=$true;$state.outDir=$outDir;$state.reportSha256=$a;$state.inventorySha256=$b
  } catch {$state.ok=$false;$state.localCopyVerified=$false;$state.status='HOLD_LOCAL_COPY_FAILED';$state.error=$_.Exception.Message}
  finally {if($stage -and (Test-Path -LiteralPath $stage)){Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue}}
  $state|ConvertTo-Json|Set-Content -LiteralPath $CachePath -Encoding UTF8 -ErrorAction Stop
  return [bool]$state.ok
}

$mutex=New-Object Threading.Mutex($false,'HomeDesignChromeGovernorDriveSyncV1')
if(-not $mutex.WaitOne(0,$false)){exit 0}
try{do{[void](Sync-Once);if($Loop){Start-Sleep -Seconds $PollSeconds}}while($Loop)}finally{try{$mutex.ReleaseMutex()}catch{};$mutex.Dispose()}
