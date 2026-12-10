param()
$ErrorActionPreference='Continue'
$ProgressPreference='SilentlyContinue'
$Version='WATCHDOG_V27_P0_RDC_CANONICAL_PYTHON_20261013'
$Repo='8friend8ship-cloud/notebooklm-webapp-bridge'
$SupervisorCommit='33ce19639cd98348f05938028ae052a9926a499e'
$SupervisorBlob='866ba220ee121cb34fc9fb12ff978c33105320b3'
$FlowGuardCommit='f37b270a93015701dc1800e53d580e953f6cea1c'
$FlowGuardBlob='d81d03c728889eb9cd1564f11dc061dc82b7c836'
$RecoveryCommit='83e7e1015966c163fc47053264b40f2dd3af5ab6'
$RecoveryBlob='5f89e26561fa5d8ab590a11ff55e2538ddaba4a5'
$LegacyBlob='ecd3a75d2ad8314a44772d91df1905632eeec94d'
$Base=Join-Path $env:LOCALAPPDATA 'HomeDesignAutomationV7'
$Root=Join-Path $Base 'LocalAgent'
$DedicatedUserData=Join-Path $Base 'ChromeUserData'
$Receipt=Join-Path $Root 'WATCHDOG_LAST.json'
$Entry=Join-Path $Root 'WATCHDOG_ENTRY_LATEST.json'
$BootstrapLocal=Join-Path $Root 'AgentBootstrap.ps1'
$FlowGuardLocal=Join-Path $Root 'FlowDemandGuard.ps1'
$RemoteDataPlaneGuardLocal=Join-Path $Root 'RemoteDcDataPlaneGuard.ps1'
$DataPlaneCommit='843e6e7306c67ede701e01cf84e28154eecee4a6'
$DataPlaneBlob='0f1d93209dc7a166e49d9d5889ad832ed0d276aa'
$AuditCommit='c622685d3e13ae987bd9cf19defd60c395de20b3'
$AuditBlob='a2b85ddbc338c524c5542f7ea58dd240e2bffa9c'
New-Item -ItemType Directory -Force -Path $Root|Out-Null
$MutexName='Local\HomeDesignAutomationV7.HomeDesignLocalWatchdog'
$WatchdogMutex=$null
$WatchdogMutexAcquired=$false
try{$WatchdogMutex=New-Object System.Threading.Mutex($false,$MutexName);$WatchdogMutexAcquired=$WatchdogMutex.WaitOne(0)}catch{}
if(-not$WatchdogMutexAcquired){try{$dup=[ordered]@{ok=$true;action='WATCHDOG_DUPLICATE_SKIPPED';version=$Version;pid=$PID;timestamp=(Get-Date).ToString('o')};$dup|ConvertTo-Json -Depth 10|Set-Content -LiteralPath (Join-Path $Root 'WATCHDOG_DEDUP_LAST.json') -Encoding UTF8}catch{};exit 0}
function GitBlobSha1Bytes([byte[]]$Bytes){$h=[Text.Encoding]::ASCII.GetBytes(('blob '+$Bytes.Length+[char]0));$a=New-Object byte[]($h.Length+$Bytes.Length);[Buffer]::BlockCopy($h,0,$a,0,$h.Length);[Buffer]::BlockCopy($Bytes,0,$a,$h.Length,$Bytes.Length);$s=[Security.Cryptography.SHA1]::Create();try{return (($s.ComputeHash($a)|ForEach-Object{$_.ToString('x2')})-join '')}finally{$s.Dispose()}}
function GitBlobSha1([string]$Path){return GitBlobSha1Bytes ([IO.File]::ReadAllBytes($Path))}
function FindCentral{$n=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('MDBf7KSR7JWZ7JeQ7J207KCE7Yq4'));$m=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('64K0IOuTnOudvOydtOu4jA=='));foreach($d in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)){foreach($c in @((Join-Path $d.Root $n),(Join-Path $d.Root ($m+'\'+$n)),(Join-Path $d.Root ('My Drive\'+$n)),(Join-Path $d.Root ('Google Drive\'+$n)))){if(Test-Path -LiteralPath $c -PathType Container){return $c}}};''}
function Save([string]$Local,[string]$Name,$o){try{$j=$o|ConvertTo-Json -Depth 50;$j|Set-Content -LiteralPath $Local -Encoding UTF8;$c=FindCentral;if($c){$d=Join-Path $c 'Runtime_Readback';New-Item -ItemType Directory -Force -Path $d|Out-Null;$j|Set-Content -LiteralPath (Join-Path $d $Name) -Encoding UTF8}}catch{}}
function HostHealthy{try{$h=Invoke-RestMethod -Uri 'http://127.0.0.1:8765/health' -TimeoutSec 3;[bool]$h.ok}catch{$false}}
function EnsureHost129{
  $o=[ordered]@{before=(HostHealthy);refreshed=$false;restarted=$false;ok=$false;error=''}
  try{
    $apply=Join-Path $Root 'Apply-EmbeddedHost129.ps1'
    $host129=Join-Path $Root 'HomeDesignLocalCommandHost-1.2.9.ps1'
    $rec=Join-Path $Root 'EMBEDDED_HOST129_WATCHDOG_AUTORESTORE.json'
    $hf=FetchRepoBytes 'local-agent/releases/1.2.9/HomeDesignLocalCommandHost.final.ps1' 15
    if($hf.ok){
      $need=(-not(Test-Path $host129))
      if(-not$need){$need=((GitBlobSha1 $host129).ToLowerInvariant()-ne([string]$hf.sha).ToLowerInvariant())}
      if($need){[IO.File]::WriteAllBytes(($host129+'.download'),[byte[]]$hf.bytes);Move-Item ($host129+'.download') $host129 -Force;$o.refreshed=$true}
    }
    if($o.before-and-not$o.refreshed){$o.ok=$true;return [pscustomobject]$o}
    if(-not(Test-Path $apply)){throw 'APPLY_HOST129_MISSING'}
    if(-not(Test-Path $host129)){throw 'HOST129_MISSING'}
    & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $apply -HostPath $host129 -ReceiptPath $rec|Out-Null
    $o.restarted=$true
    Start-Sleep -Seconds 2
    $o.ok=(HostHealthy)
  }catch{$o.error=$_.Exception.Message}
  [pscustomobject]$o
}
function FlowCdpHealthy{try{$v=Invoke-RestMethod -Uri 'http://127.0.0.1:9224/json/version' -TimeoutSec 3;[bool]$v.Browser}catch{$false}}
function EnsureFlowCdp{
  $before=FlowCdpHealthy
  $guard=$null
  try{
    $gf=FetchPinnedBytes $FlowGuardCommit 'local-agent/bootstrap/FlowDemandGuard.ps1' $FlowGuardBlob 12
    if($gf.ok){$need=(-not(Test-Path $FlowGuardLocal));if(-not$need){$need=((GitBlobSha1 $FlowGuardLocal).ToLowerInvariant()-ne([string]$gf.sha).ToLowerInvariant())};if($need){[IO.File]::WriteAllBytes(($FlowGuardLocal+'.download'),[byte[]]$gf.bytes);Move-Item ($FlowGuardLocal+'.download') $FlowGuardLocal -Force}}
    if($gf.ok-and(Test-Path $FlowGuardLocal)-and((GitBlobSha1 $FlowGuardLocal).ToLowerInvariant()-eq$FlowGuardBlob)){$raw=& powershell.exe -NoProfile -NonInteractive -File $FlowGuardLocal -Apply 2>&1|Out-String;try{$guard=$raw|ConvertFrom-Json;if(-not[bool]$guard.ok){$guard=$null}}catch{}}
  }catch{}
  if($guard-and-not[bool]$guard.allowOpen){return [pscustomobject]@{before=$before;started=$false;ok=$true;error='';demandGuard=[string]$guard.decision;allowOpen=$false}}
  $o=[ordered]@{before=$before;started=$false;ok=$false;error='';demandGuard=$(if($guard){[string]$guard.decision}else{'GUARD_UNAVAILABLE_FAIL_CLOSED'});allowOpen=[bool]($guard-and$guard.allowOpen)}
  if(-not$guard){$o.ok=$false;$o.error='FLOW_GUARD_UNAVAILABLE_OR_UNVERIFIED';return [pscustomobject]$o}
  if($before){$o.ok=$true;return [pscustomobject]$o}
  try{$chrome=Get-ChildItem -LiteralPath (Join-Path $Base 'ChromeForTesting') -Recurse -Filter chrome.exe -File -ErrorAction Stop|Sort-Object FullName -Descending|Select-Object -First 1;if(-not$chrome){throw 'FLOW_CFT_CHROME_MISSING'};$ext=Join-Path $Base 'Extension\NotebookLM-WebApp-Bridge';if(-not(Test-Path $ext)){throw 'FLOW_EXTENSION_MISSING'};$args=@("--user-data-dir=$DedicatedUserData",'--profile-directory=Default',"--load-extension=$ext",'--remote-debugging-port=9224','--remote-debugging-address=127.0.0.1','--no-first-run','--no-default-browser-check','--disable-session-crashed-bubble','https://labs.google/fx/tools/flow');Start-Process -FilePath $chrome.FullName -ArgumentList $args -WorkingDirectory $chrome.DirectoryName|Out-Null;$o.started=$true;$deadline=(Get-Date).AddSeconds(20);while((Get-Date)-lt$deadline){Start-Sleep -Milliseconds 500;if(FlowCdpHealthy){$o.ok=$true;break}};if(-not$o.ok){throw 'FLOW_CDP_9224_START_TIMEOUT'}}catch{$o.error=$_.Exception.Message};[pscustomobject]$o
}
function BootstrapProcesses{try{return @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue|Where-Object{$_.Name-match'(?i)powershell|pwsh'-and[string]$_.CommandLine-match'(?i)AgentBootstrap\.ps1'-and[string]$_.CommandLine-match'(?i)(?:^|\s)-Loop(?:\s|$)'})}catch{return @()}}
function BootstrapPresent{return (@(BootstrapProcesses).Count-gt0)}
function RunBoundedPowerShell([string]$Path,[int]$TimeoutSeconds=120){
  try{
    $psi=New-Object Diagnostics.ProcessStartInfo
    $psi.FileName='powershell.exe'
    $psi.UseShellExecute=$false
    $psi.CreateNoWindow=$true
    $psi.Arguments="-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Path`""
    $p=[Diagnostics.Process]::Start($psi)
    if(-not$p.WaitForExit($TimeoutSeconds*1000)){
      try{& taskkill.exe /PID ([int]$p.Id) /T /F 2>$null|Out-Null}catch{}
      return 124
    }
    return [int]$p.ExitCode
  }catch{return 125}
}
function CurrentVersion{try{if(Test-Path (Join-Path $Root 'state.json')){[string]((Get-Content (Join-Path $Root 'state.json') -Raw -Encoding UTF8|ConvertFrom-Json).agentVersion)}else{''}}catch{''}}
function DedicatedNotebookProcesses{try{return @(Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" -ErrorAction SilentlyContinue|Where-Object{$_.CommandLine-and([string]$_.CommandLine-like('*'+$DedicatedUserData+'*'))-and(([string]$_.CommandLine-match'(?i)notebooklm\.google\.com')-or([string]$_.CommandLine-match'(?i)--remote-debugging-port=9223'))})}catch{return @()}}
function StopDedicatedNotebookLM{$before=@(DedicatedNotebookProcesses);foreach($p in $before){try{Stop-Process -Id ([int]$p.ProcessId) -Force -ErrorAction SilentlyContinue}catch{}};if($before.Count-gt0){Start-Sleep -Seconds 2};$after=@(DedicatedNotebookProcesses);[pscustomobject]@{before=[int]$before.Count;after=[int]$after.Count;stopped=[int]([Math]::Max(0,$before.Count-$after.Count));ok=([int]$after.Count-eq0)}}
function FetchRepoBytes([string]$Path,[int]$TimeoutSec=20){
  $o=[ordered]@{ok=$false;mode='';bytes=$null;sha='';error=''}
  try{$raw='https://raw.githubusercontent.com/'+$Repo+'/main/'+$Path+'?cb='+[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds();$wc=New-Object Net.WebClient;try{$wc.Headers['User-Agent']='HomeDesign-Watchdog-V19';$b=$wc.DownloadData($raw)}finally{$wc.Dispose()};if(-not$b-or$b.Length-eq0){throw 'RAW_EMPTY'};$o.ok=$true;$o.mode='RAW';$o.bytes=$b;$o.sha=(GitBlobSha1Bytes $b).ToLowerInvariant();return [pscustomobject]$o}catch{$o.error='RAW='+$_.Exception.Message}
  try{$headers=@{'User-Agent'='HomeDesign-Watchdog-V19';'Accept'='application/vnd.github+json'};$url='https://api.github.com/repos/'+$Repo+'/contents/'+$Path+'?ref=main';$x=Invoke-RestMethod -Uri $url -Headers $headers -Method Get -TimeoutSec $TimeoutSec;$b=[Convert]::FromBase64String(([string]$x.content-replace'\s',''));$actual=(GitBlobSha1Bytes $b).ToLowerInvariant();$expected=([string]$x.sha).ToLowerInvariant();if(-not$expected-or$actual-ne$expected){throw 'API_GIT_BLOB_SHA_MISMATCH'};$o.ok=$true;$o.mode='API_FALLBACK';$o.bytes=$b;$o.sha=$actual;$o.error='';return [pscustomobject]$o}catch{$o.error+=';API='+$_.Exception.Message}
  return [pscustomobject]$o
}
function FetchPinnedBytes([string]$Commit,[string]$Path,[string]$ExpectedSha,[int]$TimeoutSec=15){$o=[ordered]@{ok=$false;mode='PINNED';bytes=$null;sha='';error=''};try{$raw='https://raw.githubusercontent.com/'+$Repo+'/'+$Commit+'/'+$Path;$wc=New-Object Net.WebClient;try{$wc.Headers['User-Agent']='HomeDesign-Watchdog-V19-Pinned';$b=$wc.DownloadData($raw)}finally{$wc.Dispose()};if(-not$b-or$b.Length-eq0){throw 'PINNED_RAW_EMPTY'};$actual=(GitBlobSha1Bytes $b).ToLowerInvariant();if($actual-ne$ExpectedSha.ToLowerInvariant()){throw 'PINNED_BLOB_MISMATCH'};$o.ok=$true;$o.bytes=$b;$o.sha=$actual;return [pscustomobject]$o}catch{$o.error=$_.Exception.Message;return [pscustomobject]$o}}
function StableMeta{
  $o=[ordered]@{ok=$false;enabled=$true;version='';notes='';sha='';transport='';error=''}
  $f=FetchRepoBytes 'local-agent/stable/agent.json' 12
  if(-not$f.ok){$o.error=$f.error;return [pscustomobject]$o}
  try{$j=[Text.Encoding]::UTF8.GetString([byte[]]$f.bytes)|ConvertFrom-Json;$o.enabled=[bool]$j.enabled;$o.version=[string]$j.version;$o.notes=[string]$j.notes;$o.sha=[string]$f.sha;$o.transport=[string]$f.mode;$o.ok=$true}catch{$o.error='META_PARSE='+$_.Exception.Message}
  [pscustomobject]$o
}
function EnsureBootstrapLatest{
  $o=[ordered]@{ok=$false;beforePresent=(BootstrapPresent);refreshed=$false;restarted=$false;sha='';transport='';error=''}
  try{
    $f=FetchRepoBytes 'local-agent/bootstrap/AgentBootstrap.ps1' 20;if(-not$f.ok){throw $f.error}
    $o.sha=[string]$f.sha;$o.transport=[string]$f.mode
    $needs= -not(Test-Path -LiteralPath $BootstrapLocal -PathType Leaf)
    if(-not$needs){$needs=((GitBlobSha1 $BootstrapLocal).ToLowerInvariant()-ne([string]$f.sha).ToLowerInvariant())}
    if($needs){
      $tmp=$BootstrapLocal+'.watchdog-v19';[IO.File]::WriteAllBytes($tmp,[byte[]]$f.bytes);if((GitBlobSha1 $tmp).ToLowerInvariant()-ne([string]$f.sha).ToLowerInvariant()){Remove-Item $tmp -Force -ErrorAction SilentlyContinue;throw 'BOOTSTRAP_SHA_MISMATCH'}
      Move-Item $tmp $BootstrapLocal -Force;$o.refreshed=$true
      foreach($p in @(BootstrapProcesses)){try{& taskkill.exe /PID ([int]$p.ProcessId) /T /F 2>$null|Out-Null}catch{}}
      Start-Sleep -Milliseconds 500
    }
    if(-not(BootstrapPresent)){Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',"`"$BootstrapLocal`"") -WindowStyle Hidden|Out-Null;Start-Sleep -Seconds 2;$o.restarted=$true}
    $o.ok=$true
  }catch{$o.error=$_.Exception.Message}
  [pscustomobject]$o
}
$start=(Get-Date).ToString('o');Save $Entry 'WATCHDOG_ENTRY_LATEST.json' ([ordered]@{ok=$true;action='WATCHDOG_ENTRY_V19_PINNED_SUPERVISOR';version=$Version;pid=$PID;startedAt=$start;normalChromeTouched=$false;oauthChanged=$false;scopeChanged=$false})
Save (Join-Path $Root 'CENTRAL_INTERNAL_HEARTBEAT.json') 'CENTRAL_INTERNAL_HEARTBEAT.json' ([ordered]@{ok=$true;status='ACTIVE_INTERNAL_ALIVE';timestamp=(Get-Date).ToString('o');displayOffSeconds=1800;sleepTimeoutAc=0;sleepTimeoutDc=0;hibernateTimeoutAc=0;hibernateTimeoutDc=0;source='HomeDesignAutomation-AutoResume';normalChromeTouched=$false})
# P0: restore RemoteDC data plane before heavy/supervisor work.
try{
  $f=FetchPinnedBytes $DataPlaneCommit 'local-agent/bootstrap/RemoteDcDataPlaneGuard.ps1' $DataPlaneBlob 15
  if($f.ok){
    $need=(-not(Test-Path $RemoteDataPlaneGuardLocal))
    if(-not$need){$need=((GitBlobSha1 $RemoteDataPlaneGuardLocal).ToLowerInvariant()-ne([string]$f.sha).ToLowerInvariant())}
    if($need){[IO.File]::WriteAllBytes(($RemoteDataPlaneGuardLocal+'.download'),[byte[]]$f.bytes);Move-Item ($RemoteDataPlaneGuardLocal+'.download') $RemoteDataPlaneGuardLocal -Force}
  }
  if(Test-Path -LiteralPath $RemoteDataPlaneGuardLocal -PathType Leaf){
    & powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File $RemoteDataPlaneGuardLocal | Out-Null
  }
}catch{}

try{& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $Root 'HeavyAppRunOwnedWatchdog.ps1')|Out-Null}catch{}
try{
$cleanupLocal=Join-Path $Root 'RunOwnedUiCleanup.ps1'
$cf=FetchRepoBytes 'local-agent/bootstrap/RunOwnedUiCleanup.ps1' 15
if($cf.ok){$needs=(-not(Test-Path $cleanupLocal));$fetchedText=[Text.Encoding]::UTF8.GetString([byte[]]$cf.bytes);$localArrayFix=$false;if(Test-Path $cleanupLocal){try{$localArrayFix=[bool](Select-String -LiteralPath $cleanupLocal -Pattern '\$parsed=Get-Content' -Quiet)}catch{}};if($localArrayFix-and$fetchedText-notmatch '\$parsed=Get-Content'){$needs=$false}elseif(-not$needs){$needs=((GitBlobSha1 $cleanupLocal).ToLowerInvariant()-ne([string]$cf.sha).ToLowerInvariant())};if($needs){[IO.File]::WriteAllBytes(($cleanupLocal+'.download'),[byte[]]$cf.bytes);Move-Item ($cleanupLocal+'.download') $cleanupLocal -Force}}
$supervisorLocal=Join-Path $Root 'CentralAgentTabSupervisor.ps1'
$recoveryLocal=Join-Path $Root 'CentralTabAutoRecovery.ps1'
try{$f=FetchPinnedBytes $SupervisorCommit 'local-agent/bootstrap/CentralAgentTabSupervisor.ps1' $SupervisorBlob 12;if($f.ok){$need=(-not(Test-Path $supervisorLocal));if(-not$need){$need=((GitBlobSha1 $supervisorLocal).ToLowerInvariant()-ne([string]$f.sha).ToLowerInvariant())};if($need){[IO.File]::WriteAllBytes(($supervisorLocal+'.download'),[byte[]]$f.bytes);Move-Item ($supervisorLocal+'.download') $supervisorLocal -Force}}}catch{}
try{$f=FetchPinnedBytes $RecoveryCommit 'local-agent/bootstrap/CentralTabAutoRecovery.ps1' $RecoveryBlob 12;if($f.ok){$need=(-not(Test-Path $recoveryLocal));if(-not$need){$need=((GitBlobSha1 $recoveryLocal).ToLowerInvariant()-ne([string]$f.sha).ToLowerInvariant())};if($need){[IO.File]::WriteAllBytes(($recoveryLocal+'.download'),[byte[]]$f.bytes);Move-Item ($recoveryLocal+'.download') $recoveryLocal -Force}}}catch{}
if((Test-Path $supervisorLocal)-and((GitBlobSha1 $supervisorLocal).ToLowerInvariant()-eq$SupervisorBlob)){$supervisorRc=RunBoundedPowerShell $supervisorLocal 120;if($supervisorRc-eq124){Save (Join-Path $Root 'SUPERVISOR_TIMEOUT_LAST.json') 'SUPERVISOR_TIMEOUT_LAST.json' ([ordered]@{ok=$false;status='SUPERVISOR_TIMEOUT';version=$Version;timeoutSeconds=120;timestamp=(Get-Date).ToString('o')})}}else{Save (Join-Path $Root 'SUPERVISOR_TIMEOUT_LAST.json') 'SUPERVISOR_TIMEOUT_LAST.json' ([ordered]@{ok=$false;status='SUPERVISOR_PIN_UNVERIFIED_HOLD';version=$Version;timestamp=(Get-Date).ToString('o')})}
}catch{}
try{
  $auditLocal=Join-Path $Root 'NotebookAuditPack.ps1'
  foreach($spec in @(@('local-agent/bootstrap/RemoteDcDataPlaneGuard.ps1',$RemoteDataPlaneGuardLocal,$DataPlaneCommit,$DataPlaneBlob),@('local-agent/bootstrap/NotebookAuditPack.ps1',$auditLocal,$AuditCommit,$AuditBlob))){try{$f=FetchPinnedBytes $spec[2] $spec[0] $spec[3] 15;if($f.ok){$need=(-not(Test-Path $spec[1]));if(-not$need){$need=((GitBlobSha1 $spec[1]).ToLowerInvariant()-ne([string]$f.sha).ToLowerInvariant())};if($need){[IO.File]::WriteAllBytes(($spec[1]+'.download'),[byte[]]$f.bytes);Move-Item ($spec[1]+'.download') $spec[1] -Force}}}catch{}}
  if(Test-Path -LiteralPath $RemoteDataPlaneGuardLocal -PathType Leaf){& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $RemoteDataPlaneGuardLocal | Out-Null}
  if(Test-Path -LiteralPath $auditLocal -PathType Leaf){& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $auditLocal | Out-Null}
}catch{}
try{
  $pyWorkerLocal=Join-Path $Root 'central_control_worker_v1.py'
  $pf=FetchRepoBytes 'local-agent/python/central_control_worker_v1.py' 15
  if($pf.ok){
    $need=(-not(Test-Path $pyWorkerLocal))
    if(-not$need){$need=((GitBlobSha1 $pyWorkerLocal).ToLowerInvariant()-ne([string]$pf.sha).ToLowerInvariant())}
    if($need){[IO.File]::WriteAllBytes(($pyWorkerLocal+'.download'),[byte[]]$pf.bytes);Move-Item ($pyWorkerLocal+'.download') $pyWorkerLocal -Force}
  }
  if(Test-Path -LiteralPath $pyWorkerLocal -PathType Leaf){
    $pyPath=''
    foreach($candidate in @(
      'C:\Users\User\AppData\Local\Python\pythoncore-3.14-64\python.exe',
      'C:\Users\User\AppData\Local\Python\bin\python.exe',
      'C:\Users\User\AppData\Local\Programs\Python\Python310\python.exe'
    )){if(Test-Path -LiteralPath $candidate){$pyPath=$candidate;break}}
    if(-not$pyPath){
      $cmd=Get-Command python.exe -All -ErrorAction SilentlyContinue | Where-Object {$_.Source -and $_.Source -notlike '*\WindowsApps\*'} | Select-Object -First 1
      if($cmd){$pyPath=$cmd.Source}
    }
    if($pyPath){& $pyPath $pyWorkerLocal | Out-Null}
  }
}catch{}
$chatgptAutoOpenDisabled=$true
$s=StableMeta
$hold=[bool]($s.ok-and-not$s.enabled-and([string]$s.notes-match'TABLET_PRIMARY_HOLD|TABLET_OWNER_LOCK_ACTIVE'))
if($hold){
  $shutdown=StopDedicatedNotebookLM;$hostRestore=EnsureHost129;$flowRestore=EnsureFlowCdp;$bootstrap=EnsureBootstrapLatest;$ok=[bool]($shutdown.ok-and$hostRestore.ok-and$flowRestore.ok-and$bootstrap.ok)
  Save $Receipt 'WATCHDOG_LAST.json' ([ordered]@{ok=$ok;action='WATCHDOG_TABLET_PRIMARY_HOLD_V19_PINNED_SUPERVISOR';version=$Version;startedAt=$start;completedAt=(Get-Date).ToString('o');hostHealthy=(HostHealthy);hostRestoreBefore=[bool]$hostRestore.before;hostRestoreRestarted=[bool]$hostRestore.restarted;hostRestoreOk=[bool]$hostRestore.ok;hostRestoreError=[string]$hostRestore.error;flowCdp9224Before=[bool]$flowRestore.before;flowCdp9224Started=[bool]$flowRestore.started;flowCdp9224Ok=[bool]$flowRestore.ok;flowCdp9224Error=[string]$flowRestore.error;flowDemandGuard=[string]$flowRestore.demandGuard;flowAutoOpenAllowed=[bool]$flowRestore.allowOpen;tabletPrimaryOwner=$true;notebookLaptopHeld=$true;flowLaptopFallbackEnabled=[bool]$flowRestore.allowOpen;stableMetaReachable=$true;stableMetaTransport=[string]$s.transport;stableEnabled=$false;stableNotes=[string]$s.notes;bootstrapBefore=[bool]$bootstrap.beforePresent;bootstrapRefreshed=[bool]$bootstrap.refreshed;bootstrapRestarted=[bool]$bootstrap.restarted;bootstrapOk=[bool]$bootstrap.ok;bootstrapSha=[string]$bootstrap.sha;bootstrapTransport=[string]$bootstrap.transport;bootstrapError=[string]$bootstrap.error;currentVersion=(CurrentVersion);notebooklmRuntimeChecked=$true;dedicatedNotebookChromeBefore=[int]$shutdown.before;dedicatedNotebookChromeStopped=[int]$shutdown.stopped;dedicatedNotebookChromeAfter=[int]$shutdown.after;autoResumeInvoked=$false;independentLanesExpected='FLOW,IMAGE,APPSCRIPT';normalChromeTouched=$false;oauthChanged=$false;scopeChanged=$false;exitCode=($(if($ok){0}else{4}))})
  try{$WatchdogMutex.ReleaseMutex();$WatchdogMutex.Dispose()}catch{}
  if($ok){exit 0}else{exit 4}
}
if(-not$s.ok){Save $Receipt 'WATCHDOG_LAST.json' ([ordered]@{ok=$true;action='WATCHDOG_STABLE_API_AND_RAW_UNREACHABLE_FAIL_CLOSED_V19';version=$Version;startedAt=$start;completedAt=(Get-Date).ToString('o');hostHealthy=(HostHealthy);bootstrapLoopPresent=(BootstrapPresent);currentVersion=(CurrentVersion);stableMetaReachable=$false;autoResumeInvoked=$false;normalChromeTouched=$false;error=[string]$s.error;exitCode=0});try{$WatchdogMutex.ReleaseMutex();$WatchdogMutex.Dispose()}catch{};exit 0}
try{
  $raw='https://raw.githubusercontent.com/'+$Repo+'/'+$LegacyBlob+'/local-agent/bootstrap/HomeDesignLocalWatchdog.ps1'
  $wc=New-Object Net.WebClient;try{$wc.Headers['User-Agent']='HomeDesign-Watchdog-V19';$legacy=$wc.DownloadData($raw)}finally{$wc.Dispose()}
  if(-not$legacy-or$legacy.Length-eq0){throw 'LEGACY_WATCHDOG_RAW_EMPTY'}
  $p=Join-Path $Root 'HomeDesignLocalWatchdog-V6-delegate.ps1';[IO.File]::WriteAllBytes($p,$legacy);try{$WatchdogMutex.ReleaseMutex();$WatchdogMutex.Dispose()}catch{};& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $p;exit $LASTEXITCODE
}catch{Save $Receipt 'WATCHDOG_LAST.json' ([ordered]@{ok=$false;action='WATCHDOG_V19_DELEGATE_ERROR';version=$Version;startedAt=$start;completedAt=(Get-Date).ToString('o');autoResumeInvoked=$false;error=$_.Exception.Message;exitCode=3});try{$WatchdogMutex.ReleaseMutex();$WatchdogMutex.Dispose()}catch{};exit 3}