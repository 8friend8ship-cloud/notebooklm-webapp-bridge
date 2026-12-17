param([Parameter(Mandatory=$true)][string]$SourcePath)
$ErrorActionPreference='Stop'
$t=$null;$e=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($SourcePath,[ref]$t,[ref]$e)
if($e.Count){throw 'SOURCE_PARSE_FAILED'}
foreach($name in @('Test-Central','Find-CentralFolder','Get-ContentSha256','Write-SyncStatus','Sync-Once')){
  $f=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true))
  if($f.Count -ne 1){throw ('FUNCTION_NOT_UNIQUE: '+$name)}
  . ([scriptblock]::Create($f[0].Extent.Text))
}
$a=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$TargetName'},$true))
if($a.Count -ne 1){throw 'TARGET_NAME_NOT_UNIQUE'}
. ([scriptblock]::Create($a[0].Extent.Text))
$expected=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('MDBf7KSR7JWZ7JeQ7J207KCE7Yq4'))
$myDrive=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('64K0IOuTnOudvOydtOu4jA=='))
$root=Join-Path ([IO.Path]::GetTempPath()) ('chrome-sync-test-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$CachePath=Join-Path $root 'cache.json'
$ReportPath=Join-Path $root 'state.json'
$InventoryPath=Join-Path $root 'inventory.json'
$script:matchPath='G:\'+$myDrive+'\'+$expected
function Test-Central([string]$Path){return ($Path -eq $script:matchPath)}
function Get-PSDrive {return @()}
$results=@()
try{
  $results+=@{case='utf8-target-name';pass=($TargetName -eq $expected)}
  $found=Find-CentralFolder
  $results+=@{case='korean-drive-resolved';pass=($found -eq $script:matchPath)}
  $script:matchPath='NONE'
  $found=Find-CentralFolder
  $results+=@{case='missing-folder-held';pass=[string]::IsNullOrEmpty($found)}

  $script:central=Join-Path $root 'central'
  [void][IO.Directory]::CreateDirectory($script:central)
  function Find-CentralFolder {return $script:central}
  $out=Join-Path $script:central 'Chrome_Extension_Governor'
  $dest=Join-Path $out 'CHROME_EXTENSION_GOVERNOR_RESULT.json'
  $destInv=Join-Path $out 'CHROME_EXTENSION_INVENTORY.json'
  [IO.File]::WriteAllText($ReportPath,'{"generatedAt":"2026-12-17T01:00:00Z","ok":true}')
  [IO.File]::WriteAllText($InventoryPath,'[{"id":"fixture"}]')
  $ok=Sync-Once
  $status=[IO.File]::ReadAllText($CachePath)|ConvertFrom-Json
  $results+=@{case='copy-and-readback';pass=($ok -and $status.ok -and $status.reportSha256 -eq (Get-ContentSha256 $dest) -and $status.inventorySha256 -eq (Get-ContentSha256 $destInv))}

  [IO.File]::WriteAllText($dest,'{"generatedAt":"2026-12-18T01:00:00Z","ok":true}')
  $before=Get-ContentSha256 $dest
  $ok=Sync-Once
  $status=[IO.File]::ReadAllText($CachePath)|ConvertFrom-Json
  $results+=@{case='newer-target-preserved';pass=((-not $ok) -and $status.reason -eq 'DESTINATION_REPORT_NEWER' -and (Get-ContentSha256 $dest) -eq $before)}

  Remove-Item -LiteralPath $InventoryPath
  $ok=Sync-Once
  $status=[IO.File]::ReadAllText($CachePath)|ConvertFrom-Json
  $results+=@{case='missing-source-no-ack';pass=(( -not $ok) -and $status.reason -eq 'SOURCE_PAIR_MISSING')}
  [IO.File]::WriteAllText($InventoryPath,'[{"id":"fixture"}]')
  [IO.File]::WriteAllText($dest,'{"generatedAt":"2026-12-16T01:00:00Z"}')
  function Copy-Item {
    [CmdletBinding()]param([string]$LiteralPath,[string]$Destination,[switch]$Force)
    [IO.File]::WriteAllText($Destination,'corrupted')
  }
  $ok=Sync-Once
  $status=[IO.File]::ReadAllText($CachePath)|ConvertFrom-Json
  $results+=@{case='bad-copy-no-ack';pass=((-not $ok) -and $status.reason -eq 'COPY_READBACK_MISMATCH')}
}finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
$failed=@($results|Where-Object{-not $_.pass}).Count
[pscustomobject]@{total=$results.Count;passed=($results.Count-$failed);failed=$failed;cases=$results}|ConvertTo-Json -Depth 5 -Compress
if($failed){exit 1}
