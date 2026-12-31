# encollab-server Windows installer
#   irm https://encollab.cc/s.ps1 | iex
#
# Environment:
#   ENCOLLAB_UPDATER  Set to no to skip updater installation
#   ENCOLLAB_VERSION         Pin a stable tag (vX.Y or vX.Y.Z)
#   ENCOLLAB_SYSTEM_INSTALL  yes/no; skip the scheduled-task prompt
#   ENCOLLAB_DNS_NAMES       default localhost,127.0.0.1
#   ENCOLLAB_BIND            default [::]:8443 (IPv4 and IPv6)
#   ENCOLLAB_PREFIX          User-mode install directory

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Repo = 'encrypted-collaboration/encollab'
$ApiReleases = "https://api.github.com/repos/$Repo/releases"
$HtmlReleases = "https://github.com/$Repo/releases"
$DownloadBase = "https://github.com/$Repo/releases/download"
$UserAgent = 'encollab-install/1.0'
$Component = 'server'
$BinName = 'encollab-server.exe'
$SumsName = 'SHA256SUMS-server.txt'
$ArchiveSuffix = 'x86_64-windows.zip'
$TaskName = 'encollab-server'

function Write-Info([string]$Message) {
  [Console]::Error.WriteLine($Message)
}

function Fail([string]$Message) {
  Write-Info "encollab-server install: $Message"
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
    Fail "unsupported OS. This PowerShell installer supports Windows x64. Linux users should run: curl -fsSL https://encollab.cc/s | sh"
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

function Test-Administrator {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = New-Object Security.Principal.WindowsPrincipal($identity)
  return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-SystemInstallChoice {
  if ($env:ENCOLLAB_SYSTEM_INSTALL) { return $env:ENCOLLAB_SYSTEM_INSTALL.ToLowerInvariant() }
  if (-not [Environment]::UserInteractive) {
    Write-Info 'No interactive session; installing encollab-server for the current user.'
    Write-Info 'Re-run with ENCOLLAB_SYSTEM_INSTALL=yes to register the startup scheduled task.'
    return 'no'
  }
  $answer = Read-Host 'Install encollab-server as a startup scheduled task with Administrator privileges? [y/N]'
  if ($answer -match '^(y|yes)$') { return 'yes' }
  return 'no'
}

function Install-ServerBinary([string]$SourceExe, [string]$DestDir) {
  New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
  $dest = Join-Path $DestDir $BinName
  Copy-Item -Force -Path $SourceExe -Destination $dest
  return $dest
}

function Register-ServerTask([string]$BinPath, [string]$DataDir, [string]$BindAddr, [string]$DnsNames) {
  $arg = "serve --data-dir `"$DataDir`" --bind `"$BindAddr`" --dns-names $DnsNames"
  $action = New-ScheduledTaskAction -Execute $BinPath -Argument $arg
  $trigger = New-ScheduledTaskTrigger -AtStartup
  $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
  $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
  Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
  Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal | Out-Null
  Start-ScheduledTask -TaskName $TaskName
  Write-Info "Registered and started scheduled task '$TaskName'"
}

function Get-SignedRelease([string]$WorkDir) {
  # Authenticate the verifier independently of the manifest it will check.
  $bootstrap = 'https://github.com/encrypted-collaboration/updater/releases/download/v0.1.1/encollab-updater-x86_64-windows.exe'
  $pin = '4787329650513f6cac04ad11a4f0b14e0c3027ce420b5fb6bbd56b3ccdca0767'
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
  $dir = Join-Path $env:ProgramFiles 'encollab-server-update'
  $exe = Join-Path $dir 'updater.exe'
  $cfg = Join-Path $dir 'config.toml'
  $tmp = Join-Path $work 'updater.exe'
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  Copy-Item -LiteralPath $tmp -Destination $exe -Force
  if (-not (Test-Path -LiteralPath $cfg)) {
    & $exe init $cfg server $BinPath
    if ($LASTEXITCODE -ne 0) { Fail 'Updater configuration failed' }
  }
  $action = New-ScheduledTaskAction -Execute $exe -Argument ('"' + $cfg + '"')
  $trigger = New-ScheduledTaskTrigger -Daily -At 3am -RandomDelay (New-TimeSpan -Minutes 60)
  $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable
  $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
  Register-ScheduledTask -TaskName "$TaskName-update" -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
}

function Main {
  if ($args -contains '-h' -or $args -contains '--help') {
    Write-Output 'irm https://encollab.cc/s.ps1 | iex'
    return
  }

  Assert-WindowsX64
  $installUpdater = -not $env:ENCOLLAB_VERSION -and $env:ENCOLLAB_UPDATER -notin @('no','0','false')
  $work = Join-Path ([IO.Path]::GetTempPath()) ("encollab-server-install-" + [guid]::NewGuid().ToString('N'))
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

    $dnsNames = $env:ENCOLLAB_DNS_NAMES
    if (-not $dnsNames) { $dnsNames = 'localhost,127.0.0.1' }
    $bindAddr = $env:ENCOLLAB_BIND
    if (-not $bindAddr) { $bindAddr = '[::]:8443' }

    $wantSystem = Get-SystemInstallChoice
    $hive = "HKCU"
    if ($wantSystem -in @('y', 'yes', '1', 'true')) {
      if (-not (Test-Administrator)) {
        Write-Info 'Administrator privileges are required for the startup scheduled task.'
        Write-Info 'Falling back to a current-user install. Re-run PowerShell as Administrator to register the task.'
        $wantSystem = 'no'
      }
      $hive = "HKLM"
    }

    if ($wantSystem -in @('y', 'yes', '1', 'true')) {
      if ([Environment]::UserInteractive -and -not $env:ENCOLLAB_DNS_NAMES) {
        $entered = Read-Host "Server DNS names (comma-separated) [$dnsNames]"
        if ($entered) { $dnsNames = $entered }
      }
      if ([Environment]::UserInteractive -and -not $env:ENCOLLAB_BIND) {
        $entered = Read-Host "Bind address [$bindAddr]"
        if ($entered) { $bindAddr = $entered }
      }
      $installDir = 'C:\encollab'
      $dataDir = 'C:\encollab\server'
      $binPath = Install-ServerBinary $source $installDir
      New-Item -ItemType Directory -Force -Path $dataDir | Out-Null
      Write-Info "Installed encollab-server $tag to $binPath"
      Register-ServerTask $binPath $dataDir $bindAddr $dnsNames
      Install-Updates $binPath
      Write-Info ''
      Write-Info 'Create the initial Owner invite:'
      Write-Info "  `"$binPath`" admin --data-dir `"$dataDir`" invite-create --role owner --uses 1"
      $listenPort = ($bindAddr -split ':')[-1]
      if (-not $listenPort) { $listenPort = '8443' }
      Write-Info "The default bind [::]:8443 listens on IPv4 and IPv6. Open TCP and UDP $listenPort (or 443)."
      Write-Info 'TCP carries HTTP/2; UDP carries QUIC/HTTP/3. Do not terminate TLS at a reverse proxy in front of encollab-server.'
    } else {
      $installDir = $env:ENCOLLAB_PREFIX
      if (-not $installDir) { $installDir = Join-Path $env:LOCALAPPDATA 'encollab\bin' }
      $dataDir = Join-Path $env:LOCALAPPDATA 'encollab\server'
      $binPath = Install-ServerBinary $source $installDir
      New-Item -ItemType Directory -Force -Path $dataDir | Out-Null
      if ($installUpdater) { Copy-Item -LiteralPath (Join-Path $work 'updater.exe') -Destination (Join-Path $installDir 'encollab-updater.exe') -Force }
      $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
      if (-not $userPath) { $userPath = '' }
      $parts = $userPath.Split(';') | Where-Object { $_ -and $_.Trim() -ne '' }
      if ($parts -notcontains $installDir) {
        $newPath = if ($userPath) { "$installDir;$userPath" } else { $installDir }
        [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
      }
      Write-Info "Installed encollab-server $tag to $binPath"
      Write-Info ''
      Write-Info 'Run the server as this user:'
      Write-Info "  `"$binPath`" serve --data-dir `"$dataDir`" --bind $bindAddr --dns-names $dnsNames"
      Write-Info ''
      Write-Info 'Then create the Owner invite:'
      Write-Info "  `"$binPath`" admin --data-dir `"$dataDir`" invite-create --role owner --uses 1"
      Write-Info ''
      $listenPort = ($bindAddr -split ':')[-1]
      if (-not $listenPort) { $listenPort = '8443' }
      Write-Info "The default bind [::]:8443 listens on IPv4 and IPv6. Open TCP and UDP $listenPort (or 443)."
      Write-Info 'TCP carries HTTP/2; UDP carries QUIC/HTTP/3. Do not terminate TLS at a reverse proxy in front of encollab-server.'
    }
    $uninstallString = "PowerShell.exe -NoProfile -Command `"Stop-Process -Name encollab-server -Force; Unregister-ScheduledTask -TaskName 'encollab-server-update' -ErrorAction SilentlyContinue -Confirm:`$false; Unregister-ScheduledTask -TaskName 'encollab-server' -Confirm:`$false; Remove-Item -LiteralPath '$binPath' -Force; Remove-Item -Path '${hive}:\Software\Microsoft\Windows\CurrentVersion\Uninstall\encollab' -Recurse -Force`""
    New-Item -Path "${hive}:\Software\Microsoft\Windows\CurrentVersion\Uninstall\encollab" -Force
    Set-ItemProperty -Path "${hive}:\Software\Microsoft\Windows\CurrentVersion\Uninstall\encollab" -Name "DisplayName" -Value "encollab encrypted collaboration server"
    Set-ItemProperty -Path "${hive}:\Software\Microsoft\Windows\CurrentVersion\Uninstall\encollab" -Name "UninstallString" -Value $uninstallString
    Set-ItemProperty -Path "${hive}:\Software\Microsoft\Windows\CurrentVersion\Uninstall\encollab" -Name "NoModify" -Value 1 -Type DWord
    Set-ItemProperty -Path "${hive}:\Software\Microsoft\Windows\CurrentVersion\Uninstall\encollab" -Name "NoRepair" -Value 1 -Type DWord
  } finally {
    Remove-Item -Recurse -Force -Path $work -ErrorAction SilentlyContinue
  }
}

Main @args
