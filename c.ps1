# encollab-client Windows installer
#   irm https://encollab.cc/c.ps1 | iex
#
# Environment:
#   ENCOLLAB_UPDATER  Set to no to skip updater installation
#   ENCOLLAB_VERSION     Pin a stable tag (vX.Y or vX.Y.Z)
#   ENCOLLAB_PERSIST     task | none
#   ENCOLLAB_SERVER_URL  Optional --server-url for persistent serve
#   ENCOLLAB_PREFIX      Install directory (default: $env:LOCALAPPDATA\encollab\bin)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Repo = 'encrypted-collaboration/encollab'
$ApiReleases = "https://api.github.com/repos/$Repo/releases"
$HtmlReleases = "https://github.com/$Repo/releases"
$DownloadBase = "https://github.com/$Repo/releases/download"
$UserAgent = 'encollab-install/1.0'
$Component = 'client'
$BinName = 'encollab-client.exe'
$SumsName = 'SHA256SUMS-client.txt'
$ArchiveSuffix = 'x86_64-windows.zip'
$TaskName = 'encollab-client'

function Write-Info([string]$Message) {
  [Console]::Error.WriteLine($Message)
}

function Fail([string]$Message) {
  Write-Info "encollab-client install: $Message"
  exit 1
}

function Test-StableTag([string]$Tag) {
  return $Tag -match '^v[0-9]+\.[0-9]+(\.[0-9]+)?$'
}

function ConvertTo-NormalizedTag([string]$Tag) {
  if ($Tag.StartsWith('v')) { return $Tag }
  return "v$Tag"
}

function Get-VersionKey([string]$Tag) {
  $parts = $Tag.TrimStart('v').Split('.')
  $major = [int]$parts[0]
  $minor = [int]$parts[1]
  $patch = 0
  if ($parts.Length -ge 3) { $patch = [int]$parts[2] }
  return ('{0:D10} {1:D10} {2:D10}' -f $major, $minor, $patch)
}

function Select-LatestTag([string[]]$Tags) {
  $best = $null
  $bestKey = $null
  foreach ($tag in $Tags) {
    if (-not (Test-StableTag $tag)) { continue }
    $key = Get-VersionKey $tag
    if (-not $best -or $key -gt $bestKey) {
      $best = $tag
      $bestKey = $key
    }
  }
  return $best
}

function Invoke-EncollabRequest([string]$Url) {
  return Invoke-WebRequest -Uri $Url -Headers @{
    'User-Agent' = $UserAgent
    'Accept' = 'application/vnd.github+json'
  } -UseBasicParsing
}

function Get-ReleaseTag {
  if ($env:ENCOLLAB_VERSION) {
    $pinned = ConvertTo-NormalizedTag $env:ENCOLLAB_VERSION
    if (-not (Test-StableTag $pinned)) {
      Fail "ENCOLLAB_VERSION='$($env:ENCOLLAB_VERSION)' is not a stable tag (expected vX.Y or vX.Y.Z)"
    }
    Write-Info "Using pinned release $pinned"
    return $pinned
  }

  $tags = @()
  try {
    $response = Invoke-EncollabRequest "$ApiReleases`?per_page=100"
    $releases = $response.Content | ConvertFrom-Json
    foreach ($release in $releases) {
      if (-not $release.draft -and -not $release.prerelease) {
        $tags += [string]$release.tag_name
      }
    }
  } catch {
    $tags = @()
  }

  if (-not $tags -or $tags.Count -eq 0) {
    Write-Info 'GitHub Releases API unavailable or empty; falling back to the releases HTML page'
    $html = Invoke-EncollabRequest $HtmlReleases
    $matches = [regex]::Matches($html.Content, 'releases/tag/([^"<>\s/?#]+)')
    foreach ($match in $matches) {
      $tags += $match.Groups[1].Value
    }
  }

  $latest = Select-LatestTag $tags
  if (-not $latest) {
    Fail "no stable vX.Y or vX.Y.Z release found at $HtmlReleases"
  }
  Write-Info "Latest stable release: $latest"
  return $latest
}

function Assert-WindowsX64 {
  $arch = $env:PROCESSOR_ARCHITECTURE
  if ($env:PROCESSOR_ARCHITEW6432) { $arch = $env:PROCESSOR_ARCHITEW6432 }
  $onWindows = $false
  if ($PSVersionTable.PSVersion.Major -ge 6) {
    $onWindows = [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)
  } else {
    $onWindows = $env:OS -eq 'Windows_NT'
  }
  if (-not $onWindows) {
    Fail "unsupported OS. This PowerShell installer supports Windows x64. Linux users should run: curl -fsSL https://encollab.cc/c | sh"
  }
  if ($arch -notin @('AMD64', 'x86_64')) {
    Fail "unsupported architecture '$arch'. Official Windows packages are currently published for x86_64 only. See $HtmlReleases"
  }
}

function Get-Checksum([string]$SumsPath, [string]$FileName) {
  foreach ($line in Get-Content -Path $SumsPath) {
    $parts = ($line -split '\s+', 2)
    if ($parts.Count -lt 2) { continue }
    $name = $parts[1].Trim().TrimStart('*')
    if ($name -eq $FileName) { return $parts[0].Trim().ToLowerInvariant() }
  }
  return $null
}

function Install-ClientBinary([string]$SourceExe, [string]$DestDir) {
  New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
  $dest = Join-Path $DestDir $BinName
  Copy-Item -Force -Path $SourceExe -Destination $dest
  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  if (-not $userPath) { $userPath = '' }
  $parts = $userPath.Split(';') | Where-Object { $_ -and $_.Trim() -ne '' }
  if ($parts -notcontains $DestDir) {
    $newPath = if ($userPath) { "$DestDir;$userPath" } else { $DestDir }
    [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
    Write-Info "Added $DestDir to the user PATH"
  }
  if ($env:Path -notlike "*$DestDir*") {
    $env:Path = "$DestDir;$env:Path"
  }
  return $dest
}

function Get-PersistChoice {
  if ($env:ENCOLLAB_PERSIST) { return $env:ENCOLLAB_PERSIST.ToLowerInvariant() }
  if (-not [Environment]::UserInteractive) {
    Write-Info 'No interactive session; installing the client binary only.'
    Write-Info 'Re-run with ENCOLLAB_PERSIST=task|none to configure persistence.'
    return 'none'
  }
  Write-Info ''
  Write-Info 'How should encollab-client stay running?'
  Write-Info '  1) Scheduled task at logon'
  Write-Info '  2) None / manual (install binary only)'
  $choice = Read-Host 'Choose [1-2] (default 1)'
  if (-not $choice) { $choice = '1' }
  switch ($choice) {
    '1' { return 'task' }
    'task' { return 'task' }
    default { return 'none' }
  }
}

function Register-ClientTask([string]$BinPath, [string]$DataDir, [string]$ServerUrl) {
  $arg = "serve --data-dir `"$DataDir`" --bind 127.0.0.1:8080"
  if ($ServerUrl) { $arg = "$arg --server-url $ServerUrl" }
  $action = New-ScheduledTaskAction -Execute $BinPath -Argument $arg
  $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
  $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
  Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
  Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings | Out-Null
  Start-ScheduledTask -TaskName $TaskName
  Write-Info "Registered and started scheduled task '$TaskName'"
}

function Start-ClientNow([string]$BinPath, [string]$DataDir, [string]$ServerUrl) {
  New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
  $existing = Get-Process -Name 'encollab-client' -ErrorAction SilentlyContinue
  if ($existing) {
    Write-Info 'encollab-client is already running'
    return
  }
  $args = @('serve', '--data-dir', $DataDir, '--bind', '127.0.0.1:8080')
  if ($ServerUrl) { $args += @('--server-url', $ServerUrl) }
  Start-Process -FilePath $BinPath -ArgumentList $args -WindowStyle Hidden
  Write-Info 'Started encollab-client (Web UI: http://127.0.0.1:8080)'
}

function Get-SignedRelease([string]$WorkDir) {
  # Authenticate the verifier independently of the manifest it will check.
  $bootstrap = 'https://github.com/encrypted-collaboration/updater/releases/download/v0.1.2/encollab-updater-x86_64-windows.exe'
  $pin = 'c660735ddeaf4eb405547ac07be164d8441fbd1f1969c243c3a46d8a1c9294f5'
  $manifest = Join-Path $WorkDir 'up'
  $tmp = Join-Path $WorkDir 'updater.exe'
  Invoke-WebRequest -Uri 'https://encollab.cc/up' -OutFile $manifest -UseBasicParsing
  Invoke-WebRequest -Uri $bootstrap -OutFile $tmp -UseBasicParsing
  if ((Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash -ne $pin) { Fail 'Verifier checksum mismatch' }
  & $tmp --verify $manifest | Out-Null
  if ($LASTEXITCODE -ne 0) { Fail 'Invalid signed manifest' }
  $envelope = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
  $json = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($envelope.payload))
  $stable = ($json | ConvertFrom-Json).channels.stable
  $app = $stable.$Component.'x86_64-windows'
  if (-not (Test-StableTag $app.version) -or -not $app.sha256) { Fail "Missing stable $Component release" }
  if ($installUpdater) {
    $asset = $stable.updater.'x86_64-windows'
    if (-not $asset.sha256) { Fail 'Missing signed updater hash' }
    if ($asset.sha256 -ne $pin) {
      Invoke-WebRequest -Uri $asset.url -OutFile $tmp -UseBasicParsing
      if ((Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash -ne $asset.sha256) { Fail 'Updater checksum mismatch' }
    }
  }
  return $app
}

function Install-Updates([string]$BinPath) {
  if (-not $installUpdater) { return }
  $dir = Join-Path $env:LOCALAPPDATA 'encollab-client-update'
  $exe = Join-Path $dir 'updater.exe'
  $cfg = Join-Path $dir 'config.toml'
  $tmp = Join-Path $work 'updater.exe'
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  Copy-Item -LiteralPath $tmp -Destination $exe -Force
  if (-not (Test-Path -LiteralPath $cfg)) {
    & $exe init $cfg client $BinPath
    if ($LASTEXITCODE -ne 0) { Fail 'Updater configuration failed' }
  }
  $action = New-ScheduledTaskAction -Execute $exe -Argument ('"' + $cfg + '"')
  $trigger = New-ScheduledTaskTrigger -Daily -At 3am -RandomDelay (New-TimeSpan -Minutes 60)
  $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable
  $principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive
  Register-ScheduledTask -TaskName "$TaskName-update" -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
}

function Main {
  if ($args -contains '-h' -or $args -contains '--help') {
    Write-Output 'irm https://encollab.cc/c.ps1 | iex'
    return
  }

  Assert-WindowsX64
  $installUpdater = -not $env:ENCOLLAB_VERSION -and $env:ENCOLLAB_UPDATER -notin @('no','0','false')
  $work = Join-Path ([IO.Path]::GetTempPath()) ("encollab-client-install-" + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force -Path $work | Out-Null
  try {
    $archivePath = Join-Path $work 'app.zip'
    if ($env:ENCOLLAB_VERSION) {
      $tag = Get-ReleaseTag
      $archiveName = "encollab-$Component-$tag-$ArchiveSuffix"
      $archiveUrl = "$DownloadBase/$tag/$archiveName"
      $sumsPath = Join-Path $work $SumsName
      Invoke-WebRequest -Uri "$DownloadBase/$tag/$SumsName" -OutFile $sumsPath -Headers @{ 'User-Agent' = $UserAgent } -UseBasicParsing
      $expected = Get-Checksum $sumsPath $archiveName
      if (-not $expected) { Fail "checksum for $archiveName not found in $SumsName" }
    } else {
      $app = Get-SignedRelease $work
      $tag = $app.version
      $archiveName = "encollab-$Component-$tag-$ArchiveSuffix"
      $archiveUrl = $app.url
      $expected = $app.sha256
    }
    Write-Info "Downloading $archiveName"
    Invoke-WebRequest -Uri $archiveUrl -OutFile $archivePath -Headers @{ 'User-Agent' = $UserAgent } -UseBasicParsing
    $actual = (Get-FileHash -Algorithm SHA256 -Path $archivePath).Hash.ToLowerInvariant()
    if ($actual -ne $expected) {
      Fail "SHA-256 mismatch for $archiveName`: expected $expected, got $actual"
    }
    Write-Info "SHA-256 verified: $actual"

    $extract = Join-Path $work 'extract'
    Expand-Archive -Path $archivePath -DestinationPath $extract -Force
    $source = Join-Path $extract $BinName
    if (-not (Test-Path $source)) { Fail "archive $archiveName did not contain $BinName" }

    $prefix = $env:ENCOLLAB_PREFIX
    if (-not $prefix) { $prefix = Join-Path $env:LOCALAPPDATA 'encollab\bin' }
    $dataDir = Join-Path $env:APPDATA 'encollab'
    $binPath = Install-ClientBinary $source $prefix
    Write-Info "Installed encollab-client $tag to $binPath"

    $persist = Get-PersistChoice
    $serverUrl = $env:ENCOLLAB_SERVER_URL

    switch ($persist) {
      'task' {
        Register-ClientTask $binPath $dataDir $serverUrl
        Install-Updates $binPath
      }
      'none' {
        if ($installUpdater) { Copy-Item -LiteralPath (Join-Path $work 'updater.exe') -Destination (Join-Path $prefix 'encollab-updater.exe') -Force }
        Write-Info ''
        Write-Info 'Run the client with:'
        $cmd = "`"$binPath`" serve --data-dir `"$dataDir`" --bind 127.0.0.1:8080"
        if ($serverUrl) { $cmd = "$cmd --server-url $serverUrl" }
        Write-Info "  $cmd"
      }
      default {
        Fail "unknown ENCOLLAB_PERSIST='$persist' (use task or none)"
      }
    }

    if ($persist -eq 'none' -and $env:ENCOLLAB_START -eq 'yes') {
      Start-ClientNow $binPath $dataDir $serverUrl
    }
    $uninstallString = "PowerShell.exe -NoProfile -Command `"Stop-Process -Name encollab-client -Force; Unregister-ScheduledTask -TaskName 'encollab-client-update' -ErrorAction SilentlyContinue -Confirm:`$false; Unregister-ScheduledTask -TaskName 'encollab-client' -Confirm:`$false; Remove-Item -LiteralPath '$binPath' -Force; Remove-Item -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\encollabclient' -Recurse -Force`""
    New-Item -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\encollabclient" -Force
    Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\encollabclient" -Name "DisplayName" -Value "encollab encrypted collaboration client"
    Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\encollabclient" -Name "UninstallString" -Value $uninstallString
    Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\encollabclient" -Name "NoModify" -Value 1 -Type DWord
    Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\encollabclient" -Name "NoRepair" -Value 1 -Type DWord

    Write-Info ''
    Write-Info 'Open http://127.0.0.1:8080 to register or unlock.'
    Write-Info "Git hosting needs the host 'git' command on PATH."
  } finally {
    Remove-Item -Recurse -Force -Path $work -ErrorAction SilentlyContinue
  }
}

Main @args
