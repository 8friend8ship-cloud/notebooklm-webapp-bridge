param([Parameter(Mandatory=$true)][string]$SourcePath)
$ErrorActionPreference = 'Stop'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($SourcePath,[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw 'SOURCE_PARSE_FAILED' }
foreach ($name in @('Read-Json','Get-InventoryFast','Classify')) {
  $fn = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true))
  if ($fn.Count -ne 1) { throw ('FUNCTION_NOT_UNIQUE: ' + $name) }
  . ([scriptblock]::Create($fn[0].Extent.Text))
}
# Isolate scanner invocation and fallback from network and real profiles.
function Ensure-ApprovedScanner([string]$Url,[string]$Path,[string]$ExpectedSha256) { return $true }
function Fallback-Inventory { return @() }
$root = Join-Path ([IO.Path]::GetTempPath()) ('chrome-oneshot-test-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$GovRoot=$root
$ScannerPath=Join-Path $root 'scanner.cjs'
$RawInventoryPath=Join-Path $root 'inventory.json'
$NormalRoot=Join-Path $root 'normal'
$DedicatedUserData=Join-Path $root 'dedicated'
$DedicatedExtensionRoot=Join-Path $root 'extension'
$ScannerUrl='unused'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$stub = "const fs=require('fs'),path=require('path');const i=process.argv.indexOf('--output');fs.copyFileSync(path.join(__dirname,'fixture.json'),process.argv[i+1]);"
$policy=[pscustomobject]@{managedExtensions=@([pscustomobject]@{name='Managed';mode='LOCAL_AGENT_STABLE';canonicalVersion='1'});securityHoldNames=@('Security');observeOnlyNames=@()}
$cases=@(
  @{name='empty';json='[]';count=0;engine='NODE'},
  @{name='one';json='[{"profile":"p","id":"a","name":"Managed","version":"1","fileIntegrityOk":true}]';count=1;engine='NODE'},
  @{name='three';json='[{"profile":"p","id":"a","name":"Managed","version":"1","fileIntegrityOk":true},{"profile":"p","id":"b","name":"Security","version":"1","fileIntegrityOk":true},{"profile":"p","id":"c","name":"Other","version":"1","fileIntegrityOk":true}]';count=3;engine='NODE'},
  @{name='invalid-json';json='{';count=0;engine='POWERSHELL_PACKED_ONLY_FALLBACK'},
  @{name='object-not-array';json='{"id":"a"}';count=0;engine='POWERSHELL_PACKED_ONLY_FALLBACK'}
)
$results=@()
try {
  [IO.File]::WriteAllText($ScannerPath,$stub,$utf8)
  foreach ($case in $cases) {
    try {
      if(Test-Path -LiteralPath $RawInventoryPath){Remove-Item -LiteralPath $RawInventoryPath -Force}
      [IO.File]::WriteAllText((Join-Path $root 'fixture.json'),$case.json,$utf8)
      $scan=Get-InventoryFast
      $inventory=@($scan.items)
      $classified=@(Classify $inventory $policy)
      if($scan.engine -ne $case.engine){throw 'ENGINE_MISMATCH'}
      if($inventory.Count -ne $case.count -or $classified.Count -ne $case.count){throw 'COUNT_MISMATCH'}
      if($case.name -eq 'three'){
        if($classified[0].classification -ne 'CENTRAL_MANAGED' -or $classified[1].classification -ne 'SECURITY_HOLD' -or $classified[2].classification -ne 'UNREGISTERED_OBSERVE_ONLY'){throw 'CLASSIFICATION_MISMATCH'}
      }
      $results+= [pscustomobject]@{case=$case.name;pass=$true}
    } catch {
      $results+= [pscustomobject]@{case=$case.name;pass=$false;reason=$_.Exception.Message}
    }
  }
} finally {
  Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
$failed=@($results|Where-Object{-not $_.pass}).Count
[pscustomobject]@{total=$results.Count;passed=($results.Count-$failed);failed=$failed;cases=$results}|ConvertTo-Json -Depth 5 -Compress
if($failed){exit 1}
