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
$WatchdogCommit='06f3959b43de365776e0bf9ad56b338dc14ca6d4'
$KeepAliveCommit='178eb2c03fcc1b992d94e03fe0d9873cc9cd9a55'
$KeepAliveBlob='dd9000c76c76e62c5da982f6fc7ee2ffbd56357c'
$WatchdogBlob='ab2e1e7225c095e9f9b447aba90a5360a7448537'
$ResumeCommit='91c35b421446d7ddaab22731ca4089deb32c9f20'
$ResumeBlob='00024421ddabb3e86253fa96f4030ab49c324495'
New-Item -ItemType Directory -Force -Path $Root|Out-Null
function Log([string]$m){Add-Content -LiteralPath $Log -Value "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $m" -Encoding UTF8}
function HostHealthy{try{$h=Invoke-RestMethod -Uri 'http://127.0.0.1:8765/health' -Method Get -TimeoutSec 3;return [bool]$h.ok}catch{return $false}}
function GitBlobSha1([string]$Path){$bytes=[IO.File]::ReadAllBytes($Path);$header=[Text.Encoding]::ASCII.GetBytes(("blob "+$bytes.Length+[char]0));$all=New-Object byte[]($header.Length+$bytes.Length);[Buffer]::BlockCopy($header,0,$all,0,$header.Length);[Buffer]::BlockCopy($bytes,0,$all,$header.Length,$bytes.Length);$sha=[Security.Cryptography.SHA1]::Create();try{return (($sha.ComputeHash($all)|ForEach-Object{$_.ToString('x2')})-join '')}finally{$sha.Dispose()}}
function ApiContent([string]$Path){$headers=@{'User-Agent'='HomeDesign-AutoResume';'Accept'='application/vnd.github+json'};$url='https://api.github.com/repos/'+$Repo+'/contents/'+$Path+'?ref=main&cb='+[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds();Invoke-RestMethod -Uri $url -Headers $headers -Method Get -TimeoutSec 30}
function RawUrl([string]$Path){'https://raw.githubusercontent.com/'+$Repo+'/main/'+$Path+'?cb='+[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()}
function RefreshFile([string]$RepoPath,[string]$Dest,[string]$Label){
  $tmp=$Dest+'.download';$mode='';$expected=''
  try{Invoke-WebRequest -UseBasicParsing -Uri (RawUrl $RepoPath) -Headers @{'User-Agent'='HomeDesign-AutoResume-V9'} -OutFile $tmp -TimeoutSec 30;$mode='RAW'}catch{$r=ApiContent $RepoPath;[IO.File]::WriteAllBytes($tmp,[Convert]::FromBase64String(([string]$r.content-replace'\s','')));$expected=([string]$r.sha).ToLowerInvariant();$mode='API_FALLBACK'}
  $actual=(GitBlobSha1 $tmp).ToLowerInvariant();if($expected -and $actual-ne$expected){Remove-Item $tmp -Force -ErrorAction SilentlyContinue;throw("${Label}_SHA_MISMATCH actual=$actual expected=$expected")}
  Move-Item -LiteralPath $tmp -Destination $Dest -Force;Log ($Label+'_REFRESHED_'+$mode+' sha='+$actual);return $actual
}
function RefreshPinnedFile([string]$Commit,[string]$Blob,[string]$RepoPath,[string]$Dest,[string]$Label){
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
      # Run morning UI resume with a bound shorter than the scheduled task's 10-minute limit.
      # Do not kill the process tree: Google Drive and Chrome may be healthy child processes.
      $morningExe=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
      $morningProc=Start-Process -FilePath $morningExe -ArgumentList @(
        '-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass',
        '-File',('"' + $morningScript + '"'),'-InteractiveResume'
      ) -WindowStyle Hidden -PassThru
      if($morningProc.WaitForExit(240000)){
        Log ('MORNING_INTERACTIVE_RESUME_EXIT='+$morningProc.ExitCode+' pid='+$morningProc.Id)
      }else{
        Log ('MORNING_INTERACTIVE_RESUME_TIMEOUT_240S pid='+$morningProc.Id+' downstream=HOLD')
        try{$morningProc.Kill()}catch{Log ('MORNING_INTERACTIVE_RESUME_STOP_FAILED '+$_.Exception.Message)}
        exit 3 # Fail closed: no downstream bootstrap while the morning gate is unresolved.
      }
    }
  }
}catch{Log ('MORNING_INTERACTIVE_RESUME_EXCEPTION '+$_.Exception.Message)}
try{$taskRepair=RepairVisibleScheduledActions;Log ('HIDDEN_TASK_REPAIR count='+@($taskRepair).Count)}catch{Log ('HIDDEN_TASK_REPAIR_FAILED '+$_.Exception.Message)}
try{[void](RefreshPinnedFile $WatchdogCommit $WatchdogBlob 'local-agent/bootstrap/HomeDesignLocalWatchdog.ps1' $WatchdogLocal 'WATCHDOG')}catch{Log ('WATCHDOG_REFRESH_FAILED '+$_.Exception.Message);if(-not(Test-Path -LiteralPath $WatchdogLocal)){exit 2}}
try{[void](RefreshPinnedFile $KeepAliveCommit $KeepAliveBlob 'local-agent/bootstrap/DesktopCommanderKeepAlive.ps1' $KeepAliveLocal 'KEEPALIVE')}catch{Log ('KEEPALIVE_REFRESH_FAILED '+$_.Exception.Message);if(-not(Test-Path -LiteralPath $KeepAliveLocal)){exit 2}}
try{[void](RefreshFile 'local-agent/bootstrap/AgentBootstrap.ps1' $BootstrapLocal 'BOOTSTRAP')}catch{Log ('BOOTSTRAP_REFRESH_FAILED '+$_.Exception.Message);if(-not(Test-Path -LiteralPath $BootstrapLocal)){exit 2}}
try{[void](RefreshPinnedFile $ResumeCommit $ResumeBlob 'local-agent/bootstrap/RESUME_LOCAL_AGENT_ONCE.ps1' $ResumeLocal 'RESUME_SCRIPT')}catch{Log ('RESUME_REFRESH_FAILED '+$_.Exception.Message);if(-not(Test-Path -LiteralPath $ResumeLocal)){exit 2}}
try{[void](RefreshFile 'local-agent/bootstrap/OpenAIWebSyncGuard.ps1' $OpenAISyncLocal 'OPENAI_WEB_SYNC')}catch{Log ('OPENAI_WEB_SYNC_REFRESH_FAILED '+$_.Exception.Message)}
try{[void](RefreshFile 'local-agent/bootstrap/DriveMirrorExactDiffFinalize.py' $DriveMirrorFixLocal 'DRIVE_MIRROR_EXACT_DIFF')}catch{Log ('DRIVE_MIRROR_FIX_REFRESH_FAILED '+$_.Exception.Message)}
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
      Log 'PYTHON_CONTROL_SKIP_DISABLED_OR_MISSING_BY_OWNER'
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
if(Test-Path -LiteralPath $KeepAliveLocal){
  try{
    $psi=New-Object Diagnostics.ProcessStartInfo;$psi.FileName='powershell.exe';$psi.UseShellExecute=$false;$psi.CreateNoWindow=$true
    $psi.Arguments="-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$KeepAliveLocal`""
    $kp=[Diagnostics.Process]::Start($psi);$done=$kp.WaitForExit(45000)
    if(-not$done){try{& taskkill.exe /PID ([int]$kp.Id) /T /F 2>$null|Out-Null}catch{};$kaRc=124}else{$kaRc=[int]$kp.ExitCode}
    $kaStatus='';try{if(Test-Path (Join-Path $Root 'REMOTE_DC_KEEPALIVE_LAST.json')){$kj=Get-Content (Join-Path $Root 'REMOTE_DC_KEEPALIVE_LAST.json') -Raw -Encoding UTF8|ConvertFrom-Json;$kaStatus=[string]$kj.status}}catch{}
    Log ('KEEPALIVE_EXIT='+$kaRc+' status='+$kaStatus)
  }catch{Log ('KEEPALIVE_EXCEPTION '+$_.Exception.Message)}
}
if(Test-Path -LiteralPath $OpenAISyncLocal){
  try{$syncRaw=& powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File $OpenAISyncLocal -Apply 2>&1|Out-String;$syncRc=$LASTEXITCODE;Log ('OPENAI_WEB_SYNC_EXIT='+$syncRc+' '+($syncRaw.Trim()))}catch{Log ('OPENAI_WEB_SYNC_EXCEPTION '+$_.Exception.Message)}
}
if((Test-Path -LiteralPath $DriveMirrorFixLocal) -and -not(DriveMirrorAlreadyVerified) -and -not(DriveMirrorFixRunning)){
  try{$py=(Get-Command python.exe -ErrorAction SilentlyContinue).Source;if(-not$py){$py=(Get-Command python -ErrorAction SilentlyContinue).Source};if($py){Start-Process -FilePath $py -ArgumentList @("`"$DriveMirrorFixLocal`"") -WindowStyle Hidden|Out-Null;Log 'DRIVE_MIRROR_EXACT_DIFF_STARTED'}else{Log 'DRIVE_MIRROR_EXACT_DIFF_PYTHON_MISSING'}}catch{Log ('DRIVE_MIRROR_EXACT_DIFF_START_FAILED '+$_.Exception.Message)}
}else{Log ('DRIVE_MIRROR_EXACT_DIFF_SKIP verified='+(DriveMirrorAlreadyVerified)+' running='+(DriveMirrorFixRunning))}
try{
  $psi=New-Object Diagnostics.ProcessStartInfo
  $psi.FileName='powershell.exe';$psi.UseShellExecute=$false;$psi.CreateNoWindow=$true
  $psi.Arguments="-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$BootstrapLocal`""
  $bp=[Diagnostics.Process]::Start($psi)
  Log ('BOOTSTRAP_ONESHOT_STARTED pid='+$bp.Id)
}catch{Log ('BOOTSTRAP_ONESHOT_START_FAILED '+$_.Exception.Message)}
try{& powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File $ResumeLocal;$rc=$LASTEXITCODE;Log ("RESUME_EXIT=$rc HOST_HEALTH="+(HostHealthy)+" BOOTSTRAP_LOOP="+(BootstrapLoopPresent));exit $rc}catch{Log ('RESUME_EXCEPTION '+$_.Exception.Message);exit 3}