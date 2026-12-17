param(
  [string]$SourceRoot=(Split-Path -Parent $PSScriptRoot)
)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$wrapper=Join-Path $SourceRoot 'local-agent\governor\ChromeExtensionGovernor.ps1'
$reader=Join-Path $SourceRoot 'local-agent\governor\RunChromeGovernorReadbackV2.ps1'
$root=Join-Path ([IO.Path]::GetTempPath()) ('chrome-wake-test-'+[Guid]::NewGuid().ToString('N'))
$passed=0
function Assert-True($Condition,[string]$Name){if(-not $Condition){throw ('FAIL '+$Name)};$script:passed++}
function ReadJson([string]$Path){if(-not(Test-Path -LiteralPath $Path)){return $null};try{return [IO.File]::ReadAllText($Path)|ConvertFrom-Json}catch{return $null}}
function Import-TestFunctions([string]$Path,[string[]]$Names){
  $tokens=$null;$errors=$null
  $ast=[Management.Automation.Language.Parser]::ParseFile($Path,[ref]$tokens,[ref]$errors)
  if($errors.Count){throw ('PARSE '+($errors|ForEach-Object Message|Out-String))}
  $definitions=@()
  foreach($name in $Names){
    $f=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
    if(-not $f){throw ('FUNCTION_MISSING '+$name)}
    $definitions+= $f.Extent.Text
  }
  return [ScriptBlock]::Create(($definitions -join "`n"))
}
try{
  New-Item -ItemType Directory -Path $root|Out-Null
  foreach($p in @($wrapper,$reader)){
    $tokens=$null;$errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile($p,[ref]$tokens,[ref]$errors)
    Assert-True ($errors.Count -eq 0) ('PARSE '+(Split-Path $p -Leaf))
  }
  . (Import-TestFunctions $reader @('Get-GovernorDigest','Invoke-GovernorDriveSync','Invoke-GovernorCycle'))
  $GovRoot=Join-Path $root 'gov';$target=Join-Path $root 'mirror'
  New-Item -ItemType Directory -Path $GovRoot,$target,(Join-Path $target 'Chrome_Extension_Governor')|Out-Null
  $GovStatePath=Join-Path $GovRoot 'state.json';$InventoryPath=Join-Path $GovRoot 'inventory.json'
  $stamp='2026-12-17T00:00:00Z'
  $fixtureReport='{"generatedAt":"'+$stamp+'","scanEngine":"NODE","policyUpdatedAt":"policy-fixture"}'
  [IO.File]::WriteAllText($GovStatePath,$fixtureReport)
  [IO.File]::WriteAllText($InventoryPath,'[{"id":"fixture"}]')
  $script:mode='ok';$script:syncCalls=0; $script:runOk=$true
  function RunApprovedGovernor{return @{ok=$script:runOk;reportGeneratedAt=$stamp}}
  function Invoke-ApprovedGovernorSource($Path,$Sha){
    $script:syncCalls++
    if($script:mode -eq 'sourceFail'){return @{ok=$false}}
    $dest=Join-Path $target 'Chrome_Extension_Governor'
    $rp=Join-Path $dest 'CHROME_EXTENSION_GOVERNOR_RESULT.json'
    $ip=Join-Path $dest 'CHROME_EXTENSION_INVENTORY.json'
    [IO.File]::Copy($GovStatePath,$rp,$true);[IO.File]::Copy($InventoryPath,$ip,$true)
    if($script:mode -eq 'corrupt'){[IO.File]::WriteAllText($ip,'bad')}
    $when=[DateTime]::UtcNow.ToString('o')
    if($script:mode -eq 'stale'){$when=[DateTime]::UtcNow.AddMinutes(-5).ToString('o')}
    $out=$dest;if($script:mode -eq 'badPath'){$out=$root}
    $status=@{ok=$true;status='SYNCED';at=$when;path=$target;outDir=$out;reportSha256=(Get-GovernorDigest $GovStatePath);inventorySha256=(Get-GovernorDigest $InventoryPath)}
    $status|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $GovRoot 'drive-sync.json') -Encoding UTF8
    return @{ok=$true}
  }
  foreach($mode in @('ok','sourceFail','stale','corrupt','badPath')){
    $script:mode=$mode
    $r=Invoke-GovernorCycle $true
    Assert-True (($mode -eq 'ok' -and $r.driveSync.ok) -or ($mode -ne 'ok' -and -not $r.driveSync.ok)) ('SYNC '+$mode)
  }
  [IO.File]::WriteAllText($GovStatePath,('{"generatedAt":"'+$stamp+'","scanEngine":"NODE"}'))
  $script:mode='ok';$before=$script:syncCalls;$r=Invoke-GovernorCycle $true
  Assert-True (-not $r.driveSync.ok -and $script:syncCalls -eq $before) 'NO_SYNC_WITHOUT_POLICY'
  [IO.File]::WriteAllText($GovStatePath,$fixtureReport)
  $script:runOk=$false;$before=$script:syncCalls;$r=Invoke-GovernorCycle $true
  Assert-True (-not $r.governorRun.ok -and $script:syncCalls -eq $before) 'NO_SYNC_AFTER_SCAN_FAILURE'
  $script:runOk=$true;$r=Invoke-GovernorCycle $false
  Assert-True ($r.driveSync.status -eq 'NOT_REQUESTED' -and $script:syncCalls -eq $before) 'NO_SYNC_WITHOUT_REQUEST'
  . $wrapper
  Assert-True ((Get-WakeHash $reader) -eq $ReadbackSha) 'WRAPPER_PINNED_READER'
  $WakeState=Join-Path $root 'wake.json'
  $Readback=Join-Path $root 'mock.ps1'
  $mock=@'
param([switch]$RunGovernor,[switch]$SyncDrive)
if($env:WAKE_TEST_MODE -eq 'exitFail'){exit 9}
if($env:WAKE_TEST_MODE -eq 'invalid'){Write-Output 'not-json';exit 0}
$ok=($env:WAKE_TEST_MODE -ne 'syncFail')
@{governorRun=@{ok=$true;reportGeneratedAt='fixture'};driveSync=@{ok=$ok;status=$(if($ok){'SYNCED'}else{'FAILED'});reportSha256='a';inventorySha256='b'}}|ConvertTo-Json -Depth 4 -Compress
exit 0
'@
  [IO.File]::WriteAllText($Readback,$mock,[Text.UTF8Encoding]::new($true))
  $ReadbackSha=Get-WakeHash $Readback
  foreach($mode in @('ok','exitFail','invalid','syncFail')){
    $env:WAKE_TEST_MODE=$mode
    $r=Invoke-WakeCycle
    Assert-True (($mode -eq 'ok' -and $r.ok) -or ($mode -ne 'ok' -and -not $r.ok)) ('WAKE '+$mode)
    $saved=ReadJson $WakeState
    Assert-True ($saved.ok -eq $r.ok) ('STATE '+$mode)
  }
  $ReadbackSha='0'*64;$r=Invoke-WakeCycle
  Assert-True (-not $r.ok -and $r.error -eq 'READBACK_SOURCE_HASH_MISMATCH') 'WAKE_HASH_REJECTED'
  @{total=$passed;failed=0}|ConvertTo-Json -Compress
}finally{
  Remove-Item Env:\WAKE_TEST_MODE -ErrorAction SilentlyContinue
  if(Test-Path -LiteralPath $root){Remove-Item -LiteralPath $root -Recurse -Force}
}
