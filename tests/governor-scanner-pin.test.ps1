param([Parameter(Mandatory=$true)][string]$SourcePath)
$ErrorActionPreference='Stop'
$tokens=$null;$errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($SourcePath,[ref]$tokens,[ref]$errors)
if($errors.Count){throw 'SOURCE_PARSE_FAILED'}
foreach($name in @('Test-ApprovedScanner','Ensure-ApprovedScanner','Get-InventoryFast')){
  $f=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true))
  if($f.Count -ne 1){throw ('FUNCTION_NOT_UNIQUE: '+$name)}
  . ([scriptblock]::Create($f[0].Extent.Text))
}
function Invoke-WebRequest {
  param([switch]$UseBasicParsing,[string]$Uri,[string]$OutFile,[int]$TimeoutSec)
  $script:fetchCount++
  if($script:failFetch){throw 'FIXTURE_NETWORK_FAILURE'}
  [IO.File]::WriteAllBytes($OutFile,$script:payload)
}
function Fallback-Inventory {return @([pscustomobject]@{id='fallback'})}
$root=Join-Path ([IO.Path]::GetTempPath()) ('chrome-scanner-pin-test-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$path=Join-Path $root 'scanner.js'
$good=[Text.Encoding]::UTF8.GetBytes('approved fixture')
$bad=[Text.Encoding]::UTF8.GetBytes('unapproved fixture')
$hash='215f39884604154ce56a91209f5e8e00337a2799bc7168a29c148eb3f41af913'
$badHash='e4afc4687db9cfe2849130800df1a6502db44cae4acd6609218e24a137a68b91'
$script:fetchCount=0;$script:failFetch=$false;$script:payload=$good
$results=@()
try{
  [IO.File]::WriteAllBytes($path,$good)
  $ok=Ensure-ApprovedScanner 'fixture' $path $hash
  if(-not $ok){
    try{$actual=(Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash}catch{$actual='HASH_ERROR: '+$_.Exception.Message}
    throw ('CACHE_DIAGNOSTIC expected='+$hash+' actual='+$actual+' ps='+$PSVersionTable.PSVersion+' exists='+(Test-Path -LiteralPath $path))
  }
  $results+=@{case='approved-cache-no-fetch';pass=($ok -and $script:fetchCount -eq 0)}

  Remove-Item -LiteralPath $path
  $ok=Ensure-ApprovedScanner 'fixture' $path $hash
  $results+=@{case='verified-download';pass=($ok -and $script:fetchCount -eq 1 -and (Test-ApprovedScanner $path $hash))}

  [IO.File]::WriteAllBytes($path,$bad)
  $script:payload=$bad
  $ok=Ensure-ApprovedScanner 'fixture' $path $hash
  $results+=@{case='bad-download-preserves-existing';pass=((-not $ok) -and (Test-ApprovedScanner $path $badHash) -and @(Get-ChildItem -LiteralPath $root -File).Count -eq 1)}

  $script:failFetch=$true
  $ok=Ensure-ApprovedScanner 'fixture' $path $hash
  $results+=@{case='network-failure-preserves-existing';pass=((-not $ok) -and (Test-ApprovedScanner $path $badHash) -and @(Get-ChildItem -LiteralPath $root -File).Count -eq 1)}

  $before=$script:fetchCount
  $ok=Ensure-ApprovedScanner 'fixture' $path 'invalid'
  $results+=@{case='invalid-pin-no-fetch';pass=((-not $ok) -and $script:fetchCount -eq $before)}

  Remove-Item -LiteralPath $path
  $script:failFetch=$false
  $ok=Ensure-ApprovedScanner 'fixture' $path $hash
  $results+=@{case='bad-download-not-installed';pass=((-not $ok) -and -not (Test-Path -LiteralPath $path) -and @(Get-ChildItem -LiteralPath $root -File).Count -eq 0)}

  $GovRoot=$root;$ScannerPath=$path;$ScannerUrl='fixture';$ScannerSha256=$hash
  $RawInventoryPath=Join-Path $root 'output.json'
  $NormalRoot=$root;$DedicatedUserData=$root;$DedicatedExtensionRoot=$root
  $marker=Join-Path $root 'executed'
  $unsafe=[Text.Encoding]::UTF8.GetBytes("require('fs').writeFileSync(process.argv[process.argv.indexOf('--output')+1],'executed');")
  [IO.File]::WriteAllBytes($path,$unsafe)
  $script:payload=$unsafe
  $scan=Get-InventoryFast
  $results+=@{case='unapproved-scanner-never-executed';pass=($scan.engine -eq 'POWERSHELL_PACKED_ONLY_FALLBACK' -and $scan.error -eq 'SCANNER_NOT_APPROVED_OR_UNAVAILABLE' -and -not (Test-Path -LiteralPath $RawInventoryPath))}
}finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
$failed=@($results|Where-Object{-not $_.pass}).Count
[pscustomobject]@{total=$results.Count;passed=($results.Count-$failed);failed=$failed;cases=$results}|ConvertTo-Json -Depth 5 -Compress
if($failed){exit 1}
