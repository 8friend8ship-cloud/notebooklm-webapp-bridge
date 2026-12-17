param()
$ErrorActionPreference='Continue'
$ProgressPreference='SilentlyContinue'
$Repo='8friend8ship-cloud/notebooklm-webapp-bridge'
$Version='HOME_DESIGN_AUTO_RESUME_V17_SINGLE_ACTION_PYTHON_LANE_20261013'
$Root=Join-Path $env:LOCALAPPDATA 'HomeDesignAutomationV7\LocalAgent'
$Log=Join-Path $Root 'auto-resume.log'
$ResumeLocal=Join-Path $Root 'RESUME_LOCAL_AGENT_ONCE.ps1'
$BootstrapLocal=Join-Path $Root 'AgentBootstrap.ps1'
$WatchdogLocal=Join-Path $Root 'HomeDesignLocalWatchdog.ps1'
$KeepAliveLocal=Join-Path $Root 'DesktopCommanderKeepAlive.ps1'
$OpenAISyncLocal=Join-Path $Root 'OpenAIWebSyncGuard.ps1'
$DriveMirrorFixLocal=Join-Path $Root 'DriveMirrorExactDiffFinalize.py'
$PythonControlLocal=Join-Path $Root 'central_control_worker_v1.py'
$WatchdogCommit='1f0d880a0a6fb20be6303aa3f92bf3ff76bc2ba3'
# Historical repository KeepAlive 178eb2c has a different execution contract.
# The existing owner uses the separately verified local receipt repair.
$KeepAliveLocalBlob='827d8ddf31e3d8b37012f81a341019065939c9d1'
$WatchdogBlob='2d5ca3ddb8084438382bb7723b5c0da2f3469e46'
$ResumeCommit='27eb9776b4e065c69e2563326435d314254cf4b1'
$ResumeBlob='d3c3704c1534d3508f6411cd98c7125ca5f47187'
# Review baseline only. Production release requires separate approval.
$BootstrapCommit='c567385ebf35d132cd839c68a6960825e07bf298'
$BootstrapBlob='35c6c57201d3933b1f54cb216d02a74f2928e7c2'
New-Item -ItemType Directory -Force -Path $Root|Out-Null
function Log([string]$m){
  try {
    if ([IO.File]::Exists($Log) -and ([IO.FileInfo]::new($Log)).Length -ge 8MB) {
      $archive=$Log+'.archive.'+(Get-Date -Format 'yyyyMMdd_HHmmss_fff')+'.'+[guid]::NewGuid().ToString('N')
      try { [IO.File]::Move($Log,$archive) } catch { Write-Warning ('AUTORESUME_LOG_ROTATION_DEFERRED '+$_.Exception.GetType().Name) }
    }
    Add-Content -LiteralPath $Log -Value "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $m" -Encoding UTF8 -ErrorAction Stop
  } catch {
    $failure=$_.Exception.GetType().Name
    try {
      $deferred=$Log+'.deferred.'+(Get-Date -Format 'yyyyMMdd_HHmmss_fff')+'.'+[guid]::NewGuid().ToString('N')
      [IO.File]::WriteAllText($deferred,"[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $m"+[Environment]::NewLine,[Text.UTF8Encoding]::new($true))
      Write-Warning ('AUTORESUME_LOG_WRITE_DEFERRED '+$failure)
    } catch { Write-Warning ('AUTORESUME_LOG_WRITE_FAILED '+$failure+' FALLBACK_FAILED '+$_.Exception.GetType().Name) }
  }
}
function HostHealthy{try{$h=Invoke-RestMethod -Uri 'http://127.0.0.1:8765/health' -Method Get -TimeoutSec 3;return [bool]$h.ok}catch{return $false}}
function GitBlobSha1([string]$Path){return (GitBlobBytesSha1 ([IO.File]::ReadAllBytes($Path)))}
function GitBlobBytesSha1([byte[]]$bytes){$header=[Text.Encoding]::ASCII.GetBytes(("blob "+$bytes.Length+[char]0));$all=New-Object byte[]($header.Length+$bytes.Length);[Buffer]::BlockCopy($header,0,$all,0,$header.Length);[Buffer]::BlockCopy($bytes,0,$all,$header.Length,$bytes.Length);$sha=[Security.Cryptography.SHA1]::Create();try{return (($sha.ComputeHash($all)|ForEach-Object{$_.ToString('x2')})-join '')}finally{$sha.Dispose()}}
function ApiContent([string]$Path){$headers=@{'User-Agent'='HomeDesign-AutoResume';'Accept'='application/vnd.github+json'};$url='https://api.github.com/repos/'+$Repo+'/contents/'+$Path+'?ref=main&cb='+[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds();Invoke-RestMethod -Uri $url -Headers $headers -Method Get -TimeoutSec 30}
function RawUrl([string]$Path){'https://raw.githubusercontent.com/'+$Repo+'/main/'+$Path+'?cb='+[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()}
function RefreshFile([string]$RepoPath,[string]$Dest,[string]$Label){
  $expected = ''
  try {
    $response = Invoke-WebRequest -UseBasicParsing -Uri (RawUrl $RepoPath) -Headers @{'User-Agent'='HomeDesign-AutoResume-V9'} -TimeoutSec 30
    $bytes = $response.RawContentStream.ToArray()
    $mode = 'RAW'
  } catch {
    $entry = ApiContent $RepoPath
    $bytes = [Convert]::FromBase64String(([string]$entry.content -replace '\s',''))
    $expected = ([string]$entry.sha).ToLowerInvariant()
    $mode = 'API_FALLBACK'
  }
  $actual = GitBlobBytesSha1 $bytes
  if ($expected -and $actual -ne $expected) {throw ("${Label}_SHA_MISMATCH actual=$actual expected=$expected")}
  if ([IO.File]::Exists($Dest) -and (GitBlobSha1 $Dest) -eq $actual) {
    Log ($Label+'_UNCHANGED_'+$mode+' sha='+$actual)
    return $actual
  }
  $tmp = $Dest+'.'+[guid]::NewGuid().ToString('N')+'.download'
  try {
    [IO.File]::WriteAllBytes($tmp,$bytes)
    if ((GitBlobSha1 $tmp) -ne $actual) {throw ("${Label}_STAGE_READBACK_MISMATCH")}
    Move-Item -LiteralPath $tmp -Destination $Dest -Force -ErrorAction Stop
  } finally {
    if ([IO.File]::Exists($tmp)) {[IO.File]::Delete($tmp)}
  }
  Log ($Label+'_REFRESHED_'+$mode+' sha='+$actual)
  return $actual
}
function RefreshPinnedFile([string]$Commit,[string]$Blob,[string]$RepoPath,[string]$Dest,[string]$Label){
  # Immutable commit/blob: reuse only a locally hash-verified exact copy.
  if(Test-Path -LiteralPath $Dest -PathType Leaf){
    try{
      $cached=(GitBlobSha1 $Dest).ToLowerInvariant()
      if($cached -eq $Blob.ToLowerInvariant()){Log ($Label+'_PINNED_CACHE_VERIFIED sha='+$cached);return $cached}
    }catch{}
  }
  $tmp=$Dest+'.download';$u='https://raw.githubusercontent.com/'+$Repo+'/'+$Commit+'/'+$RepoPath
  Invoke-WebRequest -UseBasicParsing -Uri $u -Headers @{'User-Agent'='HomeDesign-AutoResume-V13-Pinned'} -OutFile $tmp -TimeoutSec 30
  $actual=(GitBlobSha1 $tmp).ToLowerInvariant();if($actual-ne$Blob.ToLowerInvariant()){Remove-Item $tmp -Force -ErrorAction SilentlyContinue;throw("${Label}_PIN_SHA_MISMATCH actual=$actual expected=$Blob")}
  Move-Item -LiteralPath $tmp -Destination $Dest -Force;Log ($Label+'_PINNED sha='+$actual);return $actual
}
function Test-KeepAliveLocalPin([string]$Path,[string]$ExpectedSha256,[string]$ExpectedBlob) {
  if($ExpectedSha256 -notmatch '^[0-9a-fA-F]{64}$' -or $ExpectedBlob -notmatch '^[0-9a-fA-F]{40}$'){return $false}
  try{
    if(-not (Test-Path -LiteralPath $Path -PathType Leaf)){return $false}
    $actual=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
    return (($actual -ieq $ExpectedSha256) -and ((GitBlobSha1 $Path) -ieq $ExpectedBlob))
  }catch{return $false}
}
function Test-LocalPinnedBlob([string]$Path,[string]$Expected) {
  if($Expected -notmatch '^[0-9a-fA-F]{40}$'){return $false}
  try{return ((Test-Path -LiteralPath $Path -PathType Leaf) -and ((GitBlobSha1 $Path) -ieq $Expected))}catch{return $false}
}
function Test-PinnedLane([string]$Commit,[string]$Path,[string]$Blob) {
  if($Commit -notmatch '^[0-9a-fA-F]{40}$'){return $false}
  return (Test-LocalPinnedBlob $Path $Blob)
}
function BootstrapLoopPresent{try{return @((Get-CimInstance Win32_Process -ErrorAction SilentlyContinue|Where-Object{$_.Name -match 'powershell|pwsh' -and $_.CommandLine -and $_.CommandLine -like '*AgentBootstrap.ps1*' -and $_.CommandLine -match '(?i)(?:^|\s)-Loop(?:\s|$)'})).Count -gt 0}catch{return $false}}
function DriveMirrorFixRunning{try{return @((Get-CimInstance Win32_Process -Filter "Name='python.exe'" -ErrorAction SilentlyContinue|Where-Object{$_.CommandLine -and $_.CommandLine -like '*DriveMirrorExactDiffFinalize.py*'})).Count -gt 0}catch{return $false}}
function DriveMirrorAlreadyVerified{try{$p='F:\CENTRAL_AGENT_DATA\00_CONTROL\DRIVE_MIRROR_EXACT_DIFF_FINALIZE_LAST.json';if(Test-Path -LiteralPath $p){$j=Get-Content -LiteralPath $p -Raw -Encoding UTF8|ConvertFrom-Json;return ([string]$j.status -eq 'VERIFIED_COMPLETE_X2')}else{return $false}}catch{return $false}}
function RepairVisibleScheduledActions{
  $receipt=Join-Path $Root 'HIDDEN_TASK_ACTION_REPAIR_LAST.json'
  $rows=@()
  try{
    foreach($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue)){
      try{
        $a=$t.Actions[0];if(-not$a){continue}
        $exec=[string]$a.Execute;$args=[string]$a.Arguments;$hay=($exec+' '+$args)
        $newAction=$null;$mode=''
        if([string]$t.TaskName -eq 'HomeDesignAutomation-PythonControl'){
          $pyw='C:\Users\User\AppData\Local\Python\pythoncore-3.14-64\pythonw.exe'
          $script=Join-Path $Root 'central_control_worker_v1.py'
          if((Test-Path -LiteralPath $pyw) -and (($exec -ne $pyw) -or ($args -notlike ('*'+$script+'*')) -or (@($t.Actions).Count -ne 1))){
            $newAction=New-ScheduledTaskAction -Execute $pyw -Argument ('"'+$script+'"');$mode='PYTHON_CONTROL_CANONICAL_PYTHONW'
          }
        }elseif($hay -like '*Run-LumiRealDialogueBridgeV1.ps1*'){
          $pyw='C:\Users\User\AppData\Local\Python\pythoncore-3.14-64\pythonw.exe'
          $script='C:\Users\User\HomeDesignAutomationV7\NotebookPowerShellPythonPack\lumi_real_dialogue_bridge_v1.py'
          $newAction=New-ScheduledTaskAction -Execute $pyw -Argument ('"'+$script+'"');$mode='REAL_DIALOGUE_PYTHONW'
        }elseif($hay -like '*Run-LumiFeedWatchdogV1.cmd*'){
          $pyw='C:\Users\User\AppData\Local\Programs\Python\Python310\pythonw.exe'
          $script='C:\Users\User\HomeDesignAutomationV7\NotebookPowerShellPythonPack\lumi_feed_watchdog_v1.py'
          $newAction=New-ScheduledTaskAction -Execute $pyw -Argument ('"'+$script+'"');$mode='FEED_WATCHDOG_PYTHONW'
        }elseif($hay -like '*CentralCharacterCollector*run_collector.cmd*'){
          $wscript='C:\Windows\System32\wscript.exe'
          $launcher='C:\Users\User\Documents\CentralCharacterCollector\run_collector_hidden.vbs'
          $newAction=New-ScheduledTaskAction -Execute $wscript -Argument ('"'+$launcher+'"');$mode='CHARACTER_COLLECTOR_WSCRIPT'
        }
        if($newAction){
          Set-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -Action $newAction -ErrorAction Stop|Out-Null
          $fresh=Get-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath
          if(-not[bool]$fresh.Settings.Hidden){$s=$fresh.Settings;$s.Hidden=$true;Set-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -Settings $s -ErrorAction Stop|Out-Null}
          $verify=Get-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath
          $rows+=[pscustomobject]@{task=$t.TaskName;ok=$true;mode=$mode;exec=[string]$verify.Actions[0].Execute;args=[string]$verify.Actions[0].Arguments;hidden=[bool]$verify.Settings.Hidden}
        }
      }catch{$rows+=[pscustomobject]@{task=$t.TaskName;ok=$false;error=$_.Exception.Message}}
    }
  }catch{$rows+=[pscustomobject]@{task='ENUM';ok=$false;error=$_.Exception.Message}}
  try{[pscustomobject]@{time=(Get-Date).ToString('o');count=$rows.Count;rows=$rows}|ConvertTo-Json -Depth 8|Set-Content -LiteralPath $receipt -Encoding UTF8}catch{}
  return @($rows)
}

Log ('AUTO_RESUME_START '+$Version)
try{
  $morningPending=Join-Path $Root 'MORNING_INTERACTIVE_PENDING.json'
  $morningScript=Join-Path $Root 'MorningStartup0600.ps1'
  if((Test-Path -LiteralPath $morningPending) -and (Test-Path -LiteralPath $morningScript)){
    $sid=(Get-Process -Id $PID).SessionId
    if($sid -gt 0){
      # Existing MorningStartup priority guard, evaluated before spawning a child.
      $morningNow=[datetimeoffset]::Now
      $morningHour=$morningNow.Hour
      $morningWait=''
      if($morningHour -ge 10 -and $morningHour -lt 21){$morningWait='WAIT_DAYTIME_USER_PUBLICATION_PRIORITY'}
      elseif($morningHour -ge 2 -and $morningHour -lt 6){$morningWait='WAIT_POWER_REST_WINDOW'}
      if($morningWait){
        $morningWaitRoot=Join-Path $env:USERPROFILE 'HomeDesignAutomationV7\CentralRemotePack'
        $morningWaitReceipt=[ordered]@{at=$morningNow.ToString('o');state=$morningWait;pending_preserved=(Test-Path -LiteralPath $morningPending);ui_launched=$false;morning_gate_complete=$false;new_trigger=$false}
        $morningWaitReceipt|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $morningWaitRoot 'MorningStartup_PriorityWait_Last.json') -Encoding UTF8
        Log ('MORNING_INTERACTIVE_RESUME_EXIT=75 CHILD_SKIPPED_BY_EXISTING_PRIORITY_GUARD '+($morningWaitReceipt|ConvertTo-Json -Compress))
      }else{
        $morningRaw=& powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File $morningScript -InteractiveResume 2>&1|Out-String
        $morningRc=$LASTEXITCODE
        Log ('MORNING_INTERACTIVE_RESUME_EXIT='+$morningRc+' '+$morningRaw.Trim())
      }
    }
  }
}catch{Log ('MORNING_INTERACTIVE_RESUME_EXCEPTION '+$_.Exception.Message)}
try{$taskRepair=RepairVisibleScheduledActions;Log ('HIDDEN_TASK_REPAIR count='+@($taskRepair).Count)}catch{Log ('HIDDEN_TASK_REPAIR_FAILED '+$_.Exception.Message)}
try{[void](RefreshPinnedFile $WatchdogCommit $WatchdogBlob 'local-agent/bootstrap/HomeDesignLocalWatchdog.ps1' $WatchdogLocal 'WATCHDOG')}catch{Log ('WATCHDOG_REFRESH_FAILED '+$_.Exception.Message)}
$watchdogPinOk=Test-PinnedLane $WatchdogCommit $WatchdogLocal $WatchdogBlob
if(-not $watchdogPinOk){Log 'WATCHDOG_LOCAL_PIN_HOLD_EXTERNAL_STATE_UNCHANGED'}
# Explicit local repair pin: fail closed instead of silently restoring the old receipt writer.
$KeepAliveRepairSha='f4e12914f001f9a1a8e7883019df1349e60b9148db7cab48302a50405491f2a3'
if(-not (Test-KeepAliveLocalPin $KeepAliveLocal $KeepAliveRepairSha $KeepAliveLocalBlob)){Log 'KEEPALIVE_LOCAL_REPAIR_PIN_HOLD';exit 8}
Log ('KEEPALIVE_LOCAL_REPAIR_PIN_VERIFIED sha='+$KeepAliveRepairSha)
try{[void](RefreshPinnedFile $BootstrapCommit $BootstrapBlob 'local-agent/bootstrap/AgentBootstrap.ps1' $BootstrapLocal 'BOOTSTRAP')}catch{Log ('BOOTSTRAP_PIN_REFRESH_FAILED '+$_.Exception.Message)}
try{[void](RefreshPinnedFile $ResumeCommit $ResumeBlob 'local-agent/bootstrap/RESUME_LOCAL_AGENT_ONCE.ps1' $ResumeLocal 'RESUME_SCRIPT')}catch{Log ('RESUME_PIN_REFRESH_FAILED '+$_.Exception.Message)}
try{[void](RefreshFile 'local-agent/bootstrap/OpenAIWebSyncGuard.ps1' $OpenAISyncLocal 'OPENAI_WEB_SYNC')}catch{Log ('OPENAI_WEB_SYNC_REFRESH_FAILED '+$_.Exception.Message)}
Log 'DRIVE_MIRROR_LEGACY_REFRESH_SKIPPED_G_PRIMARY_F_TEMP_ONLY'
$pcOwner=Get-ScheduledTask -TaskName 'HomeDesignAutomation-PythonControl' -ErrorAction SilentlyContinue
if($pcOwner -and [string]$pcOwner.State -ne 'Disabled'){
  try{[void](RefreshFile 'local-agent/python/central_control_worker_v1.py' $PythonControlLocal 'PYTHON_CONTROL')}catch{Log ('PYTHON_CONTROL_REFRESH_FAILED '+$_.Exception.Message)}
}else{Log 'PYTHON_CONTROL_REFRESH_SKIP_OWNER_DISABLED_OR_MISSING'}
if(Test-Path -LiteralPath $PythonControlLocal){
  try{
    $pcTask=Get-ScheduledTask -TaskName 'HomeDesignAutomation-PythonControl' -ErrorAction SilentlyContinue
    # An enabled task is not proof that its worker still executes.
    # Fall back to the existing singleton Python worker after two missed 5m cycles.
    $pcReceipt=Join-Path $Root 'PYTHON_CONTROL_WORKER_LAST.json'
    $pcFresh=$false
    try{if(Test-Path -LiteralPath $pcReceipt -PathType Leaf){
      $pcFresh=(((Get-Date)-(Get-Item -LiteralPath $pcReceipt).LastWriteTime).TotalMinutes -lt 12)
    }}catch{}
    if(-not $pcTask -or [string]$pcTask.State -eq 'Disabled'){
      Log 'PYTHON_CONTROL_SKIP_DISABLED_BY_OWNER'
    }elseif($pcTask -and [string]$pcTask.State -eq 'Running'){
      Log 'PYTHON_CONTROL_DELEGATED_RUNNING_TASK'
    }elseif($pcTask -and [string]$pcTask.State -ne 'Disabled' -and $pcFresh){
      Log 'PYTHON_CONTROL_DELEGATED_FRESH_RECEIPT'
    }else{
      Log ('PYTHON_CONTROL_EXISTING_SINGLETON_FALLBACK taskState='+
        $(if($pcTask){[string]$pcTask.State}else{'MISSING'})+
        ' receiptFresh='+$pcFresh)
      $pyc=''
      foreach($candidate in @('C:\Users\User\AppData\Local\Python\pythoncore-3.14-64\python.exe','C:\Users\User\AppData\Local\Python\bin\python.exe','C:\Users\User\AppData\Local\Programs\Python\Python310\python.exe')){if(Test-Path -LiteralPath $candidate){$pyc=$candidate;break}}
      if(-not$pyc){
        $cmd=Get-Command python.exe -All -ErrorAction SilentlyContinue | Where-Object {$_.Source -and $_.Source -notlike '*\WindowsApps\*'} | Select-Object -First 1
        if($cmd){$pyc=$cmd.Source}
      }
      if($pyc){
        $psiPy=New-Object Diagnostics.ProcessStartInfo
        $psiPy.FileName=$pyc
        $psiPy.UseShellExecute=$false
        $psiPy.CreateNoWindow=$true
        $psiPy.RedirectStandardOutput=$true
        $psiPy.RedirectStandardError=$true
        $psiPy.Arguments='"'+$PythonControlLocal+'"'
        $pp=[Diagnostics.Process]::Start($psiPy)
        if(-not$pp.WaitForExit(180000)){
          try{& taskkill.exe /PID ([int]$pp.Id) /T /F 2>$null|Out-Null}catch{}
          Log 'PYTHON_CONTROL_FALLBACK_TIMEOUT_180S'
        }else{
          $pyOut=$pp.StandardOutput.ReadToEnd()
          $pyErr=$pp.StandardError.ReadToEnd()
          $pyRc=[int]$pp.ExitCode
          Log ('PYTHON_CONTROL_FALLBACK_EXIT='+$pyRc+' '+(($pyOut+' '+$pyErr).Trim()))
        }
      }else{Log 'PYTHON_CONTROL_PYTHON_MISSING'}
    }
  }catch{Log ('PYTHON_CONTROL_EXCEPTION '+$_.Exception.Message)}
}
function Get-KeepAliveReceiptGateRepair($Path,$Mirror,$Before,$Start,$End,$Rc,$RequestId,$RunId,$Caller){
 if($Rc -ne 0){return 'HOLD_EXECUTION_ERROR'}
 try{
  if(-not [IO.File]::Exists($Path) -or -not [IO.File]::Exists($Mirror)){return 'HOLD_RECEIPT_MISSING'}
  if((Get-Item -LiteralPath $Path).Length -gt 65536 -or (Get-Item -LiteralPath $Mirror).Length -gt 65536){return 'HOLD_RECEIPT_SIZE'}
  $after=(Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
  if($Before -and $after -ieq $Before){return 'HOLD_UNCHANGED_RECEIPT'}
  if($after -ine (Get-FileHash -LiteralPath $Mirror -Algorithm SHA256 -ErrorAction Stop).Hash){return 'HOLD_MIRROR_MISMATCH'}
  $r=[IO.File]::ReadAllText($Path)|ConvertFrom-Json -ErrorAction Stop
  if($r.schemaVersion -ne 2 -or $r.requestId -cne $RequestId -or $r.runId -cne $RunId -or $r.caller -cne $Caller){return 'HOLD_CORRELATION_MISMATCH'}
  if($r.device -cne 'BOOK-1HE2THGKRA'){return 'HOLD_DEVICE_MISMATCH'}
  foreach($field in @('startedAt','completedAt')){if([string]$r.$field -notmatch '(Z|[+-][0-9]{2}:[0-9]{2})$'){return 'HOLD_INVALID_TIME'}}
  $started=[datetimeoffset]::Parse([string]$r.startedAt,[Globalization.CultureInfo]::InvariantCulture)
  $stamp=[datetimeoffset]::Parse([string]$r.completedAt,[Globalization.CultureInfo]::InvariantCulture)
  $now=[datetimeoffset]::UtcNow
  if($Start -gt $End -or $End -gt $now.AddSeconds(5) -or $started -lt $Start -or $started -gt $stamp -or $stamp -gt $End -or ($now-$stamp).TotalSeconds -gt 600){return 'HOLD_STALE_RECEIPT'}
  if($r.ok -isnot [bool] -or -not $r.ok -or $r.humanGate -isnot [bool] -or $r.humanGate -or $r.remoteChainRootCountAfter -isnot [int] -or $r.remoteChainRootCountAfter -ne 1 -or $r.tcpEstablishedAfter -isnot [int] -or $r.tcpEstablishedAfter -le 0 -or $r.status -cne 'LOCAL_TRANSPORT_HEALTHY_PREFLIGHT_KEEP_SESSION'){return 'HOLD_TRANSPORT_EVIDENCE'}
  return 'VERIFIED_LOCAL_RECEIPT_PAIR_CLOUD_ACK_PENDING'
 }catch{return 'HOLD_INVALID_EVIDENCE'}
}
$kaReceiptVerified=$false
if(Test-KeepAliveLocalPin $KeepAliveLocal $KeepAliveRepairSha $KeepAliveLocalBlob){
 try{
  $kaRequest=[guid]::NewGuid().ToString('D');$kaRun=[guid]::NewGuid().ToString('D')
  $kaPath=Join-Path $Root 'REMOTE_DC_KEEPALIVE_LAST.json'
  $centralName=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('MDBf7KSR7JWZ7JeQ7J207KCE7Yq4'))
  $myDrive=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('64K0IOuTnOudvOydtOu4jA=='))
  $kaMirror=Join-Path ('G:\'+$myDrive+'\'+$centralName) 'Runtime_Readback\REMOTE_DC_KEEPALIVE_LAST.json'
  if(-not [IO.Directory]::Exists([IO.Path]::GetDirectoryName($kaMirror))){$kaMirror=Join-Path ('G:\My Drive\'+$centralName) 'Runtime_Readback\REMOTE_DC_KEEPALIVE_LAST.json'}
  $kaBefore=$null;if(Test-Path -LiteralPath $kaPath){$kaBefore=(Get-FileHash -LiteralPath $kaPath -Algorithm SHA256 -ErrorAction Stop).Hash}
  $kaStart=[datetimeoffset]::UtcNow
  $psi=New-Object Diagnostics.ProcessStartInfo;$psi.FileName='powershell.exe';$psi.UseShellExecute=$false;$psi.CreateNoWindow=$true
  $psi.Arguments='-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'+$KeepAliveLocal+'" -RequestId '+$kaRequest+' -RunId '+$kaRun+' -Caller AutoResume'
  $kp=[Diagnostics.Process]::Start($psi);$done=$kp.WaitForExit(45000)
  if(-not $done){try{& taskkill.exe /PID ([int]$kp.Id) /T /F 2>$null|Out-Null}catch{};$kaRc=124}else{$kaRc=[int]$kp.ExitCode}
  $kaEnd=[datetimeoffset]::UtcNow
  $kaStatus=Get-KeepAliveReceiptGateRepair $kaPath $kaMirror $kaBefore $kaStart $kaEnd $kaRc $kaRequest $kaRun 'AutoResume'
  $kaReceiptVerified=($kaStatus -ceq 'VERIFIED_LOCAL_RECEIPT_PAIR_CLOUD_ACK_PENDING')
  Log ('KEEPALIVE_EXIT='+$kaRc+' status='+$kaStatus+' requestId='+$kaRequest+' runId='+$kaRun)
 }catch{Log ('KEEPALIVE_EXCEPTION '+$_.Exception.Message)}
}else{Log 'KEEPALIVE_LAUNCH_HOLD_LOCAL_PIN_CHANGED'}
if(Test-Path -LiteralPath $OpenAISyncLocal){
  try{$syncRaw=& powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File $OpenAISyncLocal -Apply 2>&1|Out-String;$syncRc=$LASTEXITCODE;$receiptPath=Join-Path $Root 'OPENAI_WEB_SYNC_GUARD_LAST.json';$receiptExists=Test-Path -LiteralPath $receiptPath;Log ('OPENAI_WEB_SYNC_EXIT='+$syncRc+' output_chars='+$syncRaw.Length+' receipt_exists='+$receiptExists+' receipt_path='+$receiptPath)}catch{Log ('OPENAI_WEB_SYNC_EXCEPTION '+$_.Exception.Message)}
}
Log 'DRIVE_MIRROR_LEGACY_AUTORUN_DISABLED_G_PRIMARY_F_TEMP_ONLY'
$bootstrapLaunchOk=$false
if(Test-PinnedLane $BootstrapCommit $BootstrapLocal $BootstrapBlob){
if(BootstrapLoopPresent){
  $bootstrapLaunchOk=$true;Log 'BOOTSTRAP_LOOP_PRESENT_RUNTIME_IDENTITY_UNVERIFIED'
}else{
  try{
    $psi=New-Object Diagnostics.ProcessStartInfo
    $psi.FileName='powershell.exe';$psi.UseShellExecute=$false;$psi.CreateNoWindow=$true
    $psi.Arguments="-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$BootstrapLocal`" -Loop"
    $bp=[Diagnostics.Process]::Start($psi);$bootstrapLaunchOk=$true
    Log ('BOOTSTRAP_LOOP_START_REQUESTED pid='+$bp.Id)
  }catch{Log ('BOOTSTRAP_LOOP_START_FAILED '+$_.Exception.Message)}
}
}else{Log 'BOOTSTRAP_HOLD_UNVERIFIED'}
if(Test-PinnedLane $ResumeCommit $ResumeLocal $ResumeBlob){
try{& powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File $ResumeLocal;$rc=$LASTEXITCODE;Log ("RESUME_EXIT=$rc HOST_HEALTH="+(HostHealthy)+" BOOTSTRAP_LOOP="+(BootstrapLoopPresent));if(-not $kaReceiptVerified){exit 7};if($rc -ne 0){exit $rc};if(-not $bootstrapLaunchOk -or -not $watchdogPinOk){exit 7};exit 0}catch{Log ('RESUME_EXCEPTION '+$_.Exception.Message);exit 3}}else{Log 'RESUME_HOLD_UNVERIFIED';exit 7}
