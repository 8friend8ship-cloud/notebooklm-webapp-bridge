param([Parameter(Mandatory=$true)][string]$SourcePath)
$ErrorActionPreference='Stop'
$tokens=$null;$errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($SourcePath,[ref]$tokens,[ref]$errors)
if($errors.Count){throw 'SOURCE_PARSE_FAILED'}
foreach($name in @('ReadJson','QuoteArgs','KillTree','Test-ApprovedGovernorSource','Invoke-ApprovedGovernorSource','RunApprovedGovernor')){
  $f=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true))
  if($f.Count -ne 1){throw ('FUNCTION_NOT_UNIQUE: '+$name)}
  . ([scriptblock]::Create($f[0].Extent.Text))
}
function Fixture-Hash([string]$Path){
  $sha=[Security.Cryptography.SHA256]::Create()
  try{return ([BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($Path)))).Replace('-','')}finally{$sha.Dispose()}
}
$root=Join-Path ([IO.Path]::GetTempPath()) ('chrome caller test '+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$src=Join-Path $root 'fixture script.ps1'
$marker=Join-Path $root 'executed'
$escaped=$marker.Replace("'","''")
$results=@()
try{
  [IO.File]::WriteAllText($src,"[IO.File]::WriteAllText('$escaped','yes');Write-Output 'fixture-ok'")
  $hash=Fixture-Hash $src
  $r=Invoke-ApprovedGovernorSource $src ('0'*64)
  $results+=@{case='wrong-hash-blocked';pass=(-not $r.ok -and -not(Test-Path -LiteralPath $marker))}
  $r=Invoke-ApprovedGovernorSource (Join-Path $root 'missing.ps1') $hash
  $results+=@{case='missing-blocked';pass=(-not $r.ok -and -not(Test-Path -LiteralPath $marker))}
  $r=Invoke-ApprovedGovernorSource $src $hash
  $results+=@{case='approved-path-runs';pass=($r.ok -and $r.stdout -eq 'fixture-ok' -and (Test-Path -LiteralPath $marker))}
  [IO.File]::WriteAllText($src,'exit 7')
  $r=Invoke-ApprovedGovernorSource $src (Fixture-Hash $src)
  $results+=@{case='nonzero-propagated';pass=(-not $r.ok -and $r.exitCode -eq 7)}

  function Invoke-ApprovedGovernorSource {return [ordered]@{ok=$true;exitCode=0;timedOut=$false}}
  $GovStatePath=Join-Path $root 'state.json'
  $ApprovedOneShotPath=$src;$ApprovedOneShotSha256=$hash
  $now=[DateTime]::UtcNow.ToString('o')
  [IO.File]::WriteAllText($GovStatePath,('{"ok":true,"generatedAt":"'+$now+'","scanEngine":"NODE","summary":{"total":1},"extensions":[{"id":"a"}]}'))
  $r=RunApprovedGovernor
  $results+=@{case='fresh-report-accepted';pass=($r.ok -and $r.scanEngine -eq 'NODE')}
  [IO.File]::WriteAllText($GovStatePath,'{"ok":true,"generatedAt":"2000-01-01T00:00:00Z","scanEngine":"NODE","summary":{"total":1},"extensions":[{"id":"a"}]}')
  $r=RunApprovedGovernor
  $results+=@{case='stale-report-blocked';pass=(-not $r.ok)}
  [IO.File]::WriteAllText($GovStatePath,('{"ok":true,"generatedAt":"'+$now+'","scanEngine":"POWERSHELL_PACKED_ONLY_FALLBACK","summary":{"total":1},"extensions":[{"id":"a"}]}'))
  $r=RunApprovedGovernor
  $results+=@{case='fallback-report-blocked';pass=(-not $r.ok)}
  [IO.File]::WriteAllText($GovStatePath,('{"ok":true,"generatedAt":"'+$now+'","scanEngine":"NODE","summary":{"total":2},"extensions":[{"id":"a"}]}'))
  $r=RunApprovedGovernor
  $results+=@{case='count-mismatch-blocked';pass=(-not $r.ok)}
}finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
$failed=@($results|Where-Object{-not $_.pass}).Count
[pscustomobject]@{total=$results.Count;passed=($results.Count-$failed);failed=$failed;cases=$results}|ConvertTo-Json -Depth 5 -Compress
if($failed){exit 1}
