param(
  [string]$DownloadFolder = (Join-Path $env:USERPROFILE 'Downloads'),
  [string]$CaptureFolder = 'C:\HomeDesignAutomationV7\CaptureBridge\INBOX\NotebookLM',
  [string]$FilenamePattern = '*',
  [int]$RunSeconds = 180,
  [int]$StableChecks = 3,
  [int]$StableCheckMilliseconds = 750
)

$ErrorActionPreference = 'Stop'
$allowedExtensions = @('.mp3','.wav','.m4a','.ogg','.mp4','.webm','.mov','.pdf','.pptx','.xlsx','.csv','.png','.jpg','.jpeg','.webp','.docx','.txt','.json')

if (-not (Test-Path -LiteralPath $DownloadFolder -PathType Container)) {
  throw ("DOWNLOAD_FOLDER_NOT_FOUND:{0}" -f $DownloadFolder)
}
New-Item -ItemType Directory -Path $CaptureFolder -Force | Out-Null

function Test-NotebookLMCandidate([string]$path) {
  if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
  $item = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
  if (-not $item) { return $false }
  if ($item.Name -like '*.crdownload' -or $item.Name -like '*.tmp') { return $false }
  if ($item.Name -notlike $FilenamePattern) { return $false }
  if ($allowedExtensions -notcontains $item.Extension.ToLowerInvariant()) { return $false }
  return $true
}

function Wait-StableFile([string]$path) {
  $required = [Math]::Max(2, $StableChecks)
  $lastLength = -1L
  $stable = 0
  for ($i = 0; $i -lt ($required + 12); $i++) {
    if (-not (Test-NotebookLMCandidate $path)) {
      Start-Sleep -Milliseconds $StableCheckMilliseconds
      continue
    }
    try {
      $item = Get-Item -LiteralPath $path -ErrorAction Stop
      if ($item.Length -gt 0 -and $item.Length -eq $lastLength) {
        $stable++
      } else {
        $stable = 0
      }
      $lastLength = $item.Length
      if ($stable -ge $required) {
        $stream = [IO.File]::Open($item.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        $stream.Dispose()
        return $item
      }
    } catch {
      $stable = 0
    }
    Start-Sleep -Milliseconds $StableCheckMilliseconds
  }
  return $null
}

$watcher = [IO.FileSystemWatcher]::new($DownloadFolder)
$watcher.IncludeSubdirectories = $false
$watcher.NotifyFilter = [IO.NotifyFilters]'FileName, LastWrite, Size, CreationTime'
$watcher.EnableRaisingEvents = $true

$copied = [System.Collections.Generic.List[object]]::new()
$seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$startedUtc = [DateTime]::UtcNow
$deadline = $startedUtc.AddSeconds([Math]::Max(10,$RunSeconds))
# Only an exact basename can be reconciled without a watcher event.
# Do not enumerate or recover arbitrary files from the user's download folder.
$exactName = $FilenamePattern -and
  [IO.Path]::GetFileName($FilenamePattern) -eq $FilenamePattern -and
  $FilenamePattern -notmatch '[*?\[\]]'

try {
  while ([DateTime]::UtcNow -lt $deadline) {
    $remainingMs = [int][Math]::Max(50,[Math]::Min(750,($deadline - [DateTime]::UtcNow).TotalMilliseconds))
    $change = $watcher.WaitForChanged([IO.WatcherChangeTypes]::All,$remainingMs)
    $changeType = [string]$change.ChangeType
    if ($change.TimedOut -or -not $change.Name) {
      if (-not $exactName) { continue }
      $path = Join-Path $DownloadFolder $FilenamePattern
      $observed = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
      if (-not $observed -or $observed.LastWriteTimeUtc -lt $startedUtc) { continue }
      $changeType = 'EXACT_NAME_RECONCILE'
    } else {
      $path = Join-Path $DownloadFolder ([string]$change.Name)
    }
    if ($seen.Contains($path)) { continue }
    if (-not (Test-NotebookLMCandidate $path)) { continue }

    $stable = Wait-StableFile $path
    if (-not $stable) { continue }
    $dest = Join-Path $CaptureFolder $stable.Name
    # File identity, not length alone. Never replace a different existing artifact.
    $sourceHash = (Get-FileHash -LiteralPath $stable.FullName -Algorithm SHA256).Hash
    $copyState = 'COPIED_NEW'
    if (Test-Path -LiteralPath $dest -PathType Leaf) {
      if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -ne $sourceHash) {
        throw 'HOLD_CAPTURE_DESTINATION_CONFLICT'
      }
      $copyState = 'EXISTING_IDENTICAL'
    } else {
      # The overwrite=false overload also protects against a concurrent creator.
      [IO.File]::Copy($stable.FullName,$dest,$false)
    }
    $destItem = Get-Item -LiteralPath $dest -ErrorAction Stop
    $destHash = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash
    $sourceAfterHash = (Get-FileHash -LiteralPath $stable.FullName -Algorithm SHA256).Hash
    if ($destItem.Length -ne $stable.Length -or $destItem.Length -le 0 -or
        $destHash -ne $sourceHash -or $sourceAfterHash -ne $sourceHash) {
      throw 'HOLD_CAPTURE_COPY_HASH_MISMATCH'
    }
    [void]$seen.Add($stable.FullName)
    $copied.Add([pscustomobject]@{
      sourcePath = $stable.FullName
      destinationPath = $destItem.FullName
      changeType = $changeType
      bytes = $destItem.Length
      sha256 = $destHash.ToLowerInvariant()
      copyState = $copyState
      cloudVerified = $false
      consumerAck = $false
      copiedAt = (Get-Date).ToString('o')
    })
  }
} finally {
  $watcher.Dispose()
}

[pscustomobject]@{
  ok = ($copied.Count -gt 0)
  status = $(if ($copied.Count -gt 0) { 'LOCAL_CAPTURE_VERIFIED' } else { 'HOLD_NO_CAPTURE' })
  action = 'WATCH_NOTEBOOKLM_DOWNLOADS_TO_CAPTUREBRIDGE_FALLBACK'
  mode = 'FALLBACK_ONLY'
  waitMode = 'SYNCHRONOUS_WAIT_FOR_CHANGED'
  downloadFolder = $DownloadFolder
  captureFolder = $CaptureFolder
  filenamePattern = $FilenamePattern
  copiedCount = $copied.Count
  copied = $copied
} | ConvertTo-Json -Depth 8 -Compress
