param([switch]$Loop)

# Existing Chrome Governor startup entry. Only the approved inventory and Drive mirror are invoked.
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$Base=Join-Path $env:LOCALAPPDATA 'HomeDesignAutomationV7'
$GovRoot=Join-Path $Base 'ChromeGovernor'
$Readback=Join-Path $Base 'LocalAgent\RunChromeGovernorReadbackV2.ps1'
$ReadbackSha='e85a28214ed0ff62abe38d99eadd3902b9494283802b348f5c975b82d74c2335'
$WakeState=Join-Path $GovRoot 'governor-wake-state.json'
$IntervalSeconds=900

function Get-WakeHash([string]$Path){
  if(-not (Test-Path -LiteralPath $Path -PathType Leaf)){return $null}
  $stream=[IO.File]::OpenRead($Path);$sha=[Security.Cryptography.SHA256]::Create()
  try{return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-','').ToLowerInvariant()}
  finally{$sha.Dispose();$stream.Dispose()}
}
function Write-WakeState($State){
  $tmp=$WakeState+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
  $backup=$tmp+'.bak';$replaced=$false
  try{
    [IO.File]::WriteAllText($tmp,($State|ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
    if(Test-Path -LiteralPath $WakeState -PathType Leaf){[IO.File]::Replace($tmp,$WakeState,$backup);$replaced=$true}
    else{[IO.File]::Move($tmp,$WakeState)}
  }finally{
    if(Test-Path -LiteralPath $tmp){Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue}
    if($replaced -and (Test-Path -LiteralPath $backup)){Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue}
  }
}
function Invoke-WakeCycle{
  $start=[DateTime]::UtcNow
  $result=[ordered]@{schema='chrome_governor_wake_v1';pid=$PID;startedAt=$start.ToString('o');status='FAILED';ok=$false}
  try{
    if((Get-WakeHash $Readback) -ne $ReadbackSha){throw 'READBACK_SOURCE_HASH_MISMATCH'}
    $exe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $out=@(& $exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File $Readback -RunGovernor -SyncDrive 2>&1)
    $code=$LASTEXITCODE
    if($code -ne 0){throw ('READBACK_EXIT_'+$code)}
    $json=($out -join "`n")|ConvertFrom-Json
    if(-not $json.governorRun.ok -or -not $json.driveSync.ok -or $json.driveSync.status -ne 'SYNCED'){throw 'CYCLE_OR_SYNC_NOT_VERIFIED'}
    $result['status']='SYNCED';$result['ok']=$true
    $result['reportGeneratedAt']=$json.governorRun.reportGeneratedAt
    $result['reportSha256']=$json.driveSync.reportSha256
    $result['inventorySha256']=$json.driveSync.inventorySha256
  }catch{$result['error']=$_.Exception.Message}
  $result['completedAt']=[DateTime]::UtcNow.ToString('o')
  Write-WakeState $result
  return $result
}
if($MyInvocation.InvocationName -ne '.'){
  $mutex=[Threading.Mutex]::new($false,'HomeDesignChromeGovernorWakeV1')
  $owned=$false
  try{
    try{$owned=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true}
    if(-not $owned){exit 2}
    do{
      $r=Invoke-WakeCycle
      if(-not $Loop){$r|ConvertTo-Json -Depth 8 -Compress;if($r.ok){exit 0}else{exit 2}}
      Start-Sleep -Seconds $IntervalSeconds
    }while($Loop)
  }finally{if($owned){try{$mutex.ReleaseMutex()}catch{}};$mutex.Dispose()}
}
