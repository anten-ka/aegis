<#
.SYNOPSIS
  PC-side Entware (OPKG) bootstrap for Keenetic / Netcraze routers via NDM Web-API.
.DESCRIPTION
  Compatible with Windows PowerShell 5.1 (.NET Framework 4.x) and PowerShell 7+.
  Probes SSH port via .NET TcpClient; if closed (or -ForceOpkgInstall), logs into
  the router's NDM Web-API (/auth challenge-response), checks firmware architecture
  and components (opkg + opkg-kmod-netfilter), selects an eligible volume
  (ext4/ext3/ext2 >= 100 MB or storage: ubifs >= 90 MB), fast-reattaches existing
  Entware or deploys a fresh installer tarball (FTP -> SMB -> native NDMS online URL),
  waits for readiness, and persists opkg initrc.
#>
param(
  [Parameter(Mandatory = $true)]
  [string]$HostName,
  [int]$Port = 222,
  [string]$Disk = '',
  [switch]$ForceOpkgInstall,
  [switch]$VerifyAuth,
  [string]$OutPassFile = '',
  [string]$OutHostFile = '',
  [string]$OutPortFile = ''
)

$ErrorActionPreference = 'Stop'
$script:Utf8NoBom = [Text.UTF8Encoding]::new($false)
try {
  [Console]::OutputEncoding = $script:Utf8NoBom
} catch {
  # Non-console host
}

function Write-Ok   { param([string]$Msg) [Console]::Error.WriteLine("[OK]   $Msg") }
function Write-Warn { param([string]$Msg) [Console]::Error.WriteLine("[WARN] $Msg") }
function Write-Fail { param([string]$Msg) [Console]::Error.WriteLine("[FAIL] $Msg") }
function Write-Info { param([string]$Msg) [Console]::Error.WriteLine("[INFO] $Msg") }

$script:FailReported = $false
function Fail-Bootstrap {
  param([string]$Msg)
  $script:FailReported = $true
  Write-Fail $Msg
  throw $Msg
}

# Upfront -HostName / -Port validation parity with aegis-xkeen-setup.sh
$HostName = if ($null -eq $HostName) { '' } else { $HostName.Trim().Trim('[', ']') }
if ([string]::IsNullOrWhiteSpace($HostName) -or $HostName.Length -gt 64 -or $HostName.StartsWith('-') -or $HostName -match '[\x00-\x1f\x7f\s''"`$;|&<>(){}\\/]') {
  Write-Fail "Некорректный адрес -HostName: $HostName."
  exit 1
}
if ($Port -lt 1 -or $Port -gt 65535) {
  Write-Fail "Некорректный порт -Port: $Port (допустимо 1..65535)."
  exit 1
}

function Test-IsUnix {
  $onLinux = (Test-Path Variable:\IsLinux) -and $IsLinux
  $onMac = (Test-Path Variable:\IsMacOS) -and $IsMacOS
  return ($onLinux -or $onMac)
}

function Get-CurlBinary {
  if (Test-IsUnix) { return 'curl' }
  return 'curl.exe'
}

function Get-Prop {
  param($Obj, [string]$Name)
  if ($null -eq $Obj) { return $null }
  if ($Obj -is [Collections.IDictionary]) {
    if ($Obj.Contains($Name)) { return $Obj[$Name] }
    return $null
  }
  $p = $Obj.PSObject.Properties[$Name]
  if ($null -ne $p) { return $p.Value }
  return $null
}

function Get-UrlHost {
  param([string]$H)
  if ($H.Contains(':') -and -not $H.StartsWith('[')) {
    return "[$H]"
  }
  return $H
}

function Escape-JsonString {
  param([string]$Val)
  if ($null -eq $Val) { return '' }
  $s = $Val.Replace('\', '\\').Replace('"', '\"')
  $s = $s.Replace("`r", '').Replace("`n", '')
  return $s
}

function Get-Md5Hex {
  param([string]$Text)
  $h = [Security.Cryptography.MD5]::Create()
  try {
    $hash = $h.ComputeHash($script:Utf8NoBom.GetBytes($Text))
    return ([BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant())
  } finally {
    $h.Dispose()
  }
}

function Get-Sha256Hex {
  param([string]$Text)
  $h = [Security.Cryptography.SHA256]::Create()
  try {
    $hash = $h.ComputeHash($script:Utf8NoBom.GetBytes($Text))
    return ([BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant())
  } finally {
    $h.Dispose()
  }
}

function Test-TcpPort {
  param(
    [string]$TargetHost,
    [int]$TargetPort,
    [int]$TimeoutMs = 2500
  )
  $client = $null
  try {
    $cleanHost = $TargetHost.Trim('[', ']')
    $ip = $null
    if ([Net.IPAddress]::TryParse($cleanHost, [ref]$ip)) {
      $client = [Net.Sockets.TcpClient]::new($ip.AddressFamily)
    } else {
      $client = [Net.Sockets.TcpClient]::new()
    }
    $ar = $client.BeginConnect($cleanHost, $TargetPort, $null, $null)
    if (-not $ar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
      return $false
    }
    $client.EndConnect($ar)
    return $true
  } catch {
    return $false
  } finally {
    if ($null -ne $client) {
      try { $client.Close() } catch {}
      try { $client.Dispose() } catch {}
    }
  }
}

function Get-EnvInt {
  param([string]$Name, [int]$Default, [int]$Min = 1)
  $raw = [Environment]::GetEnvironmentVariable($Name)
  $num = 0
  if (-not [string]::IsNullOrWhiteSpace($raw) -and [int]::TryParse($raw.Trim(), [ref]$num) -and $num -ge $Min) {
    return $num
  }
  return $Default
}

function Read-PlainFromSecureString {
  param([Security.SecureString]$Sec)
  if ($null -eq $Sec) { return '' }
  $bstr = [IntPtr]::Zero
  try {
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Sec)
    return [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
  } finally {
    if ($bstr -ne [IntPtr]::Zero) {
      [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
  }
}

function Get-HeaderValue {
  param([string]$HeaderFile, [string]$HeaderName)
  if (-not (Test-Path -LiteralPath $HeaderFile)) { return '' }
  $lines = [IO.File]::ReadAllLines($HeaderFile, $script:Utf8NoBom)
  $prefix = $HeaderName.ToLowerInvariant() + ':'
  $result = ''
  foreach ($line in $lines) {
    $clean = $line.TrimEnd("`r")
    if ($clean.ToLowerInvariant().StartsWith($prefix)) {
      $result = $clean.Substring($prefix.Length).Trim()
    }
  }
  return $result
}

function Test-TarGzContents {
  param([string]$TarGzPath)
  $hasDoinstall = $false
  $hasBinInstall = $false
  $fs = $null
  $gz = $null
  try {
    $fs = [IO.File]::OpenRead($TarGzPath)
    $gz = [IO.Compression.GZipStream]::new($fs, [IO.Compression.CompressionMode]::Decompress)
    $hdr = New-Object byte[] 512
    $skipBuf = New-Object byte[] 8192
    $zeroBlocks = 0

    while ($true) {
      $readTotal = 0
      while ($readTotal -lt 512) {
        $n = $gz.Read($hdr, $readTotal, 512 - $readTotal)
        if ($n -le 0) { break }
        $readTotal += $n
      }
      if ($readTotal -lt 512) { break }

      $allZero = $true
      for ($i = 0; $i -lt 512; $i++) {
        if ($hdr[$i] -ne 0) { $allZero = $false; break }
      }
      if ($allZero) {
        $zeroBlocks++
        if ($zeroBlocks -ge 2) { break }
        continue
      }
      $zeroBlocks = 0

      $nameEnd = 0
      while ($nameEnd -lt 100 -and $hdr[$nameEnd] -ne 0) { $nameEnd++ }
      $name = [Text.Encoding]::ASCII.GetString($hdr, 0, $nameEnd)

      $prefEnd = 0
      while ($prefEnd -lt 155 -and $hdr[345 + $prefEnd] -ne 0) { $prefEnd++ }
      if ($prefEnd -gt 0) {
        $prefix = [Text.Encoding]::ASCII.GetString($hdr, 345, $prefEnd)
        $fullName = ($prefix.TrimEnd('/') + '/' + $name.TrimStart('/'))
      } else {
        $fullName = $name
      }
      $norm = $fullName -replace '^\./', ''
      if ($norm -eq 'etc/init.d/doinstall') { $hasDoinstall = $true }
      if ($norm -eq 'bin/install') { $hasBinInstall = $true }

      $sizeStr = [Text.Encoding]::ASCII.GetString($hdr, 124, 12).Trim([char]0, ' ')
      [int64]$entrySize = 0
      if ($sizeStr -match '^[0-7]+$') {
        $entrySize = [Convert]::ToInt64($sizeStr, 8)
      }
      [int64]$rem = $entrySize % 512
      [int64]$padded = if ($rem -eq 0) { $entrySize } else { $entrySize + (512 - $rem) }
      while ($padded -gt 0) {
        $toRead = [int][Math]::Min([int64]$skipBuf.Length, $padded)
        $n = $gz.Read($skipBuf, 0, $toRead)
        if ($n -le 0) { break }
        $padded -= $n
      }
    }
  } finally {
    if ($null -ne $gz) { $gz.Dispose() }
    if ($null -ne $fs) { $fs.Dispose() }
  }
  return ($hasDoinstall -and $hasBinInstall)
}

function Test-RciLsHasEntry {
  param($ParsedJson, [string]$EntryName)
  if ($null -eq $ParsedJson) { return $false }
  $items = @($ParsedJson)
  foreach ($item in $items) {
    if ($null -eq $item) { continue }
    $lsObj = Get-Prop $item 'ls'
    $entry = $null
    if ($null -ne $lsObj) {
      $entry = Get-Prop $lsObj 'entry'
    } else {
      $entry = Get-Prop $item 'entry'
    }
    if ($null -eq $entry) { continue }
    if ($entry -is [Array]) {
      foreach ($e in $entry) {
        if ([string]$e -eq $EntryName) { return $true }
      }
    } else {
      if ($null -ne (Get-Prop $entry $EntryName)) { return $true }
      foreach ($p in $entry.PSObject.Properties) {
        if ($p.Name -eq $EntryName) { return $true }
      }
    }
  }
  return $false
}

function Select-OpkgVolume {
  param($LsObj, [string]$ReqDisk, [string]$CfgDisk)

  $entry = Get-Prop $LsObj 'entry'
  if ($null -eq $entry) {
    $lsSub = Get-Prop $LsObj 'ls'
    if ($null -ne $lsSub) { $entry = Get-Prop $lsSub 'entry' }
  }
  if ($null -eq $entry) {
    return @{ Status = 'ERR_NONE'; BadFs = '' }
  }

  $reqBase = $ReqDisk.TrimEnd('/', ':')
  $cfgBase = $CfgDisk.TrimEnd('/', ':')

  $bestExtPrio = -1
  [int64]$bestExtFree = -1
  $bestExt = $null
  $storageVol = $null
  $cfgMatch = $null
  $badFsList = New-Object Collections.Generic.List[string]

  foreach ($prop in $entry.PSObject.Properties) {
    $vKey = [string]$prop.Name
    $vObj = $prop.Value
    if ($null -eq $vObj) { continue }

    $vType = [string](Get-Prop $vObj 'type')
    if (-not [string]::IsNullOrEmpty($vType) -and $vType -ne 'V') { continue }
    if ([string]::IsNullOrEmpty($vType) -and -not $vKey.EndsWith(':')) { continue }

    $vFs = ([string](Get-Prop $vObj 'fstype')).ToLowerInvariant()
    $vMnt = ([string](Get-Prop $vObj 'mounted')).ToLowerInvariant()
    [int64]$vFree = 0
    $rawFree = [string](Get-Prop $vObj 'free')
    [void][int64]::TryParse($rawFree, [ref]$vFree)
    $vLabel = [string](Get-Prop $vObj 'label')
    $vUuid = [string](Get-Prop $vObj 'uuid')
    $vBase = $vKey.TrimEnd('/', ':')

    $isMounted = ($vMnt -eq 'yes' -or $vMnt -eq 'true')
    $prio = 0
    [int64]$minBytes = 104857600
    switch ($vFs) {
      'ext4'  { $prio = 4; $minBytes = 104857600 }
      'ext3'  { $prio = 3; $minBytes = 104857600 }
      'ext2'  { $prio = 2; $minBytes = 104857600 }
      'ubifs' { $prio = 1; $minBytes = 94371840 }
    }
    $isOk = ($isMounted -and $prio -gt 0 -and $vFree -ge $minBytes)

    if ($vFs -match '^(ntfs|vfat|fat|fat16|fat32|exfat|msdos|hfs|hfsplus|apfs)$') {
      if (-not $badFsList.Contains($vFs)) { [void]$badFsList.Add($vFs) }
    }

    $safeLabel = (-not [string]::IsNullOrEmpty($vLabel) -and ($vLabel -match '^[A-Za-z0-9._-]+$'))
    $safeUuid  = (-not [string]::IsNullOrEmpty($vUuid)  -and ($vUuid  -match '^[A-Za-z0-9._-]+$'))
    $safeBase  = (-not [string]::IsNullOrEmpty($vBase)  -and ($vBase  -match '^[A-Za-z0-9._-]+$'))
    $isStorage = ($vKey -eq 'storage:' -or $vBase -eq 'storage')
    if ($isStorage) {
      $ftpVol = ''
      $autoDisk = 'storage:'
    } elseif ($safeLabel) {
      $ftpVol = $vLabel
      $autoDisk = "${vLabel}:"
    } elseif ($safeUuid) {
      $ftpVol = $vUuid
      $autoDisk = "${vUuid}:"
    } elseif ($safeBase) {
      $ftpVol = $vBase
      $autoDisk = "${vBase}:"
    } else {
      $ftpVol = ''
      $autoDisk = ''
    }

    if (-not [string]::IsNullOrEmpty($reqBase)) {
      if ($vBase -eq $reqBase -or ($vLabel -ne '' -and $vLabel -eq $reqBase) -or ($vUuid -ne '' -and $vUuid -eq $reqBase)) {
        $reqDiskVal = if ($reqBase -match '^[A-Za-z0-9._-]+$') { "${reqBase}:" } else { $autoDisk }
        if ($isOk -and -not [string]::IsNullOrEmpty($reqDiskVal)) {
          return @{ Status = 'OK'; Disk = $reqDiskVal; FtpVol = $ftpVol; Fstype = $vFs; Free = $vFree }
        } else {
          return @{ Status = 'ERR_REQ_INVALID'; Vol = $vKey; Fstype = $vFs; Mounted = $vMnt; Free = $vFree }
        }
      }
      continue
    }

    if (-not [string]::IsNullOrEmpty($cfgBase) -and $null -eq $cfgMatch) {
      if ($vBase -eq $cfgBase -or ($vLabel -ne '' -and $vLabel -eq $cfgBase) -or ($vUuid -ne '' -and $vUuid -eq $cfgBase)) {
        $candDiskVal = if ($cfgBase -match '^[A-Za-z0-9._-]+$') { "${cfgBase}:" } else { $autoDisk }
        if ($isOk -and -not [string]::IsNullOrEmpty($candDiskVal)) {
          $cfgMatch = @{ Status = 'OK'; Disk = $candDiskVal; FtpVol = $ftpVol; Fstype = $vFs; Free = $vFree }
        }
      }
    }

    if ($isOk -and $prio -ge 2 -and -not [string]::IsNullOrEmpty($autoDisk)) {
      if ($prio -gt $bestExtPrio -or ($prio -eq $bestExtPrio -and $vFree -gt $bestExtFree)) {
        $bestExtPrio = $prio
        $bestExtFree = $vFree
        $bestExt = @{ Status = 'OK'; Disk = $autoDisk; FtpVol = $ftpVol; Fstype = $vFs; Free = $vFree }
      }
    } elseif ($isOk -and $isStorage -and $vFs -eq 'ubifs') {
      $storageVol = @{ Status = 'OK'; Disk = 'storage:'; FtpVol = ''; Fstype = 'ubifs'; Free = $vFree }
    }
  }

  if (-not [string]::IsNullOrEmpty($reqBase)) {
    return @{ Status = 'ERR_REQ_MISSING'; Disk = "${reqBase}:" }
  }
  if ($null -ne $cfgMatch) { return $cfgMatch }
  if ($null -ne $bestExt)  { return $bestExt }
  if ($null -ne $storageVol) { return $storageVol }
  return @{ Status = 'ERR_NONE'; BadFs = ($badFsList -join ',') }
}

$curlBin = Get-CurlBinary
$urlHost = Get-UrlHost $HostName
$td = Join-Path ([IO.Path]::GetTempPath()) ("aegis-opkg-" + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($td)

$jarFile = Join-Path $td 'jar'
$hdrFile = Join-Path $td 'hdr'
$nullOut = Join-Path $td 'null.out'
$ndmBase = ''
$ndmTls = @()
$ndmLogin = ''
$ndmPass = ''
$opkgPass = ''

function Write-OutFileNoNewline {
  param([string]$Path, [string]$Value)
  if ([string]::IsNullOrWhiteSpace($Path)) { return }
  if ($Path -match '[\x00-\x1F\x7F]') {
    Fail-Bootstrap "Некорректный путь выходного файла."
  }
  if (Test-Path -LiteralPath $Path) {
    $it = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -ne $it -and ($it.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      Fail-Bootstrap "Выходной файл не может быть симлинком: $Path."
    }
  }
  [IO.File]::WriteAllText($Path, $Value, $script:Utf8NoBom)
}

function Get-NormalizedNdmsVersion {
  param([string]$Raw)
  if ([string]::IsNullOrWhiteSpace($Raw)) { return '0.0.0' }
  $parts = $Raw.Trim() -split '[.-]'
  $maj = 0; $min = 0; $pat = 0
  if ($parts.Length -ge 1 -and $parts[0] -match '^\d+$') { $maj = [int]$parts[0] }
  if ($parts.Length -ge 2 -and $parts[1] -match '^\d+$') { $min = [int]$parts[1] }
  if ($parts.Length -ge 3 -and $parts[2] -match '^\d+$') {
    $pat = [int]$parts[2]
  } elseif ($parts.Length -ge 4 -and $parts[3] -match '^\d+$') {
    $pat = [int]$parts[3]
  }
  return "${maj}.${min}.${pat}"
}

function Assert-NdmsVersionSupported {
  param([string]$Release)
  if ([string]::IsNullOrWhiteSpace($Release)) { return }
  $norm = Get-NormalizedNdmsVersion $Release
  if ($norm -eq '5.1.9' -or $norm -eq '4.3.10') {
    Fail-Bootstrap "Прошивка NDMS $Release ($norm) заблокирована (дефект авторизации RCI; токен создать невозможно). Обновите прошивку роутера."
  }
  $maj = [int](($norm -split '\.')[0])
  if ($maj -gt 0 -and $maj -lt 4) {
    Fail-Bootstrap "Требуется NDMS >= 4.0 (обнаружено $Release)."
  }
}

function Get-DefaultIpv4Gateway {
  $envGw = [Environment]::GetEnvironmentVariable('AEGIS_PC_DEFAULT_GW')
  if (-not [string]::IsNullOrWhiteSpace($envGw)) {
    $g = $envGw.Trim()
    if ($g -match '^(\d{1,3}\.){3}\d{1,3}$') { return $g }
  }
  try {
    if (Get-Command 'Get-NetRoute' -ErrorAction SilentlyContinue) {
      $r = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Sort-Object -Property RouteMetric, InterfaceMetric |
        Select-Object -First 1
      if ($null -ne $r -and -not [string]::IsNullOrWhiteSpace([string]$r.NextHop) -and $r.NextHop -ne '0.0.0.0') {
        $nh = [string]$r.NextHop
        if ($nh -match '^(\d{1,3}\.){3}\d{1,3}$') { return $nh }
      }
    }
  } catch {}
  try {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
      $rtOut = (& route.exe print 0.0.0.0 2>$null) -join "`n"
    } finally {
      $ErrorActionPreference = $prevEap
    }
    if ($rtOut -match '0\.0\.0\.0\s+0\.0\.0\.0\s+(\d{1,3}(?:\.\d{1,3}){3})') {
      return $Matches[1]
    }
  } catch {}
  return ''
}

function Try-DiscoverNdmHost {
  param([string]$TargetHost, [string]$OverrideUrl = '')
  if (-not [string]::IsNullOrWhiteSpace($OverrideUrl)) {
    $b = $OverrideUrl.Trim().TrimEnd('/')
    $t = if ($b.ToLowerInvariant().StartsWith('https://')) { @('-k') } else { @() }
    if (Invoke-NdmProbeBase -BaseUrl $b -TlsArgs $t) {
      $script:ndmBase = $b
      $script:ndmTls = $t
      return $true
    }
    return $false
  }
  $uh = Get-UrlHost $TargetHost
  if (Invoke-NdmProbeBase -BaseUrl "http://$uh" -TlsArgs @()) {
    $script:ndmBase = "http://$uh"
    $script:ndmTls = @()
    return $true
  }
  if (Invoke-NdmProbeBase -BaseUrl "https://$uh" -TlsArgs @('-k')) {
    $script:ndmBase = "https://$uh"
    $script:ndmTls = @('-k')
    return $true
  }
  if (Invoke-NdmProbeBase -BaseUrl "https://${uh}:8443" -TlsArgs @('-k')) {
    $script:ndmBase = "https://${uh}:8443"
    $script:ndmTls = @('-k')
    return $true
  }
  return $false
}

function Invoke-SshBatchCheck {
  param(
    [string]$TargetHost,
    [int]$TargetPort,
    [string]$RemoteCmd
  )
  $sshCmd = Get-Command 'ssh.exe' -ErrorAction SilentlyContinue
  if ($null -eq $sshCmd) { $sshCmd = Get-Command 'ssh' -ErrorAction SilentlyContinue }
  if ($null -eq $sshCmd) { return @{ Status = 1; Output = '' } }
  $SshSource = $sshCmd.Source
  $clean = $TargetHost.Trim('[', ']')
  $khEnv = $env:AEGIS_KNOWN_HOSTS_FILE
  $argsList = @('-p', [string]$TargetPort, '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=3', '-o', 'NumberOfPasswordPrompts=0', '-o', 'StrictHostKeyChecking=accept-new')
  if (-not [string]::IsNullOrWhiteSpace($khEnv) -and $khEnv -notmatch '[\r\n"]') {
    $khOpt = if ($khEnv -match '\s') {
      $legacyArg = (-not (Test-IsUnix)) -and (-not (Test-Path Variable:\PSNativeCommandArgumentPassing) -or $PSNativeCommandArgumentPassing -eq 'Legacy')
      if ($legacyArg) { "UserKnownHostsFile=\`"$khEnv\`"" } else { "UserKnownHostsFile=`"$khEnv`"" }
    } else {
      "UserKnownHostsFile=$khEnv"
    }
    $argsList += @('-o', $khOpt)
  }
  $argsList += @("root@$clean", $RemoteCmd)

  $out = ''
  $rc = 1
  $prevEap = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $out = (@(& $SshSource @argsList 2>&1) | ForEach-Object { [string]$_ }) -join "`n"
    $rc = $LASTEXITCODE
  } catch {
    $out = [string]$_
    $rc = 1
  } finally {
    $ErrorActionPreference = $prevEap
  }
  if ($out -match 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key for .* has changed') {
    return @{ Status = 2; Output = $out }
  }
  if ($rc -eq 0 -and $out -match '__AEGIS_SSH_OK__') {
    return @{ Status = 0; Output = $out }
  }
  return @{ Status = 1; Output = $out }
}

function Write-WinAskPassScript {
  param([string]$ScriptPath)
  $body = "if(`$args[0]-match'password|\u043f\u0430\u0440\u043e\u043b\u044c'){`$b=[IO.File]::ReadAllBytes(`$env:AEGIS_AP_PW);`$s=[Console]::OpenStandardOutput();`$s.Write(`$b,0,`$b.Length);`$s.WriteByte(10)}else{exit 1}`n"
  [IO.File]::WriteAllText($ScriptPath, $body, $script:Utf8NoBom)
}

function Invoke-SshPasswordVerify {
  param(
    [string]$TargetHost,
    [int]$TargetPort,
    [string]$Password,
    [string]$RemoteCmd = 'echo __AEGIS_SSH_OK__ && [ -x /bin/ndmc ] && [ -d /opt/etc ]',
    [string]$ExpectToken = '__AEGIS_SSH_OK__'
  )
  $sshCmd = Get-Command 'ssh.exe' -ErrorAction SilentlyContinue
  if ($null -eq $sshCmd) { $sshCmd = Get-Command 'ssh' -ErrorAction SilentlyContinue }
  if ($null -eq $sshCmd) { return @{ Status = 1; Output = '' } }
  $clean = $TargetHost.Trim('[', ']')
  $khEnv = $env:AEGIS_KNOWN_HOSTS_FILE

  $pwFile = Join-Path $td 'ap.pw'
  [IO.File]::WriteAllText($pwFile, $Password, $script:Utf8NoBom)
  if (Test-IsUnix) {
    $apScript = Join-Path $td 'ap.sh'
    $apBody = "#!/bin/sh`ncase `"`${1:-}`" in`n  *[Pp]assword*|*PASSWORD*|*[Пп]ароль*|*ПАРОЛЬ*) cat `"`$AEGIS_AP_PW`"; printf '\n' ;;`n  *) exit 1 ;;`nesac`n"
    [IO.File]::WriteAllText($apScript, $apBody, $script:Utf8NoBom)
    try { & chmod 700 $apScript 2>$null | Out-Null } catch {}
    $apAskPassVal = $apScript
  } else {
    $apScript = Join-Path $td 'ap.ps1'
    Write-WinAskPassScript -ScriptPath $apScript
    $apAskPassVal = "powershell.exe -NoP -Ep Bypass -File `"$apScript`""
  }

  $khPart = ''
  if (-not [string]::IsNullOrWhiteSpace($khEnv) -and $khEnv -notmatch '[\r\n"]') {
    $khPart = if ($khEnv -match '\s') { " -o `"UserKnownHostsFile=\`"$khEnv\`"`"" } else { " -o UserKnownHostsFile=$khEnv" }
  }
  $escapedCmd = $RemoteCmd.Replace('"', '\"')
  $argStr = "-T -p $TargetPort -o ConnectTimeout=5 -o NumberOfPasswordPrompts=1 -o StrictHostKeyChecking=accept-new$khPart root@$clean `"$escapedCmd`""

  $out = ''
  $rc = 1
  $proc = $null
  try {
    $psi = [Diagnostics.ProcessStartInfo]::new($sshCmd.Source, $argStr)
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $script:Utf8NoBom
    $psi.StandardErrorEncoding = $script:Utf8NoBom
    $psi.EnvironmentVariables['AEGIS_AP_PW'] = $pwFile
    $psi.EnvironmentVariables['SSH_ASKPASS'] = $apAskPassVal
    $psi.EnvironmentVariables['SSH_ASKPASS_REQUIRE'] = 'force'
    $psi.EnvironmentVariables['DISPLAY'] = '1'
    $proc = [Diagnostics.Process]::Start($psi)
    try { $proc.StandardInput.Close() } catch {}
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $proc.WaitForExit()
    $out = $outTask.Result + "`n" + $errTask.Result
    $rc = $proc.ExitCode
  } catch {
    $out = [string]$_
    $rc = 1
  } finally {
    if ($null -ne $proc) { try { $proc.Dispose() } catch {} }
    if (Test-Path -LiteralPath $pwFile) {
      try { [IO.File]::WriteAllBytes($pwFile, [byte[]]@()) } catch {}
      try { Remove-Item -LiteralPath $pwFile -Force -ErrorAction SilentlyContinue } catch {}
    }
  }

  if ($out -match 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key for .* has changed') {
    return @{ Status = 2; Output = $out }
  }
  if ($rc -eq 0 -and $out -match [Text.RegularExpressions.Regex]::Escape($ExpectToken)) {
    return @{ Status = 0; Output = $out }
  }
  return @{ Status = 1; Output = $out }
}

function Assert-RouterInternetOverSsh {
  param([bool]$UsePassword = $false)
  # Fresh Entware ships HTTP-only BusyBox wget (no SSL/--spider) and no curl/ca-bundle yet;
  # chain HTTPS curl (only when CA bundle exists) -> HTTP wget -> nslookup via ||.
  $baseCmd = 'PATH="$PATH:/opt/bin:/opt/sbin"; { { command -v curl >/dev/null 2>&1 && { [ -s /opt/etc/ssl/certs/ca-certificates.crt ] || [ -s /etc/ssl/certs/ca-certificates.crt ]; } && { curl --noproxy "*" -fsSI --connect-timeout 5 --max-time 10 https://raw.githubusercontent.com >/dev/null 2>&1 || curl --noproxy "*" -fsSI --connect-timeout 5 --max-time 10 https://bin.entware.net >/dev/null 2>&1; }; } || { command -v wget >/dev/null 2>&1 && wget -qO /dev/null http://bin.entware.net/ >/dev/null 2>&1; } || { command -v nslookup >/dev/null 2>&1 && { nslookup raw.githubusercontent.com >/dev/null 2>&1 || nslookup bin.entware.net >/dev/null 2>&1; }; }; }'
  if ($UsePassword) {
    $ir = Invoke-SshPasswordVerify -TargetHost $HostName -TargetPort $Port -Password $script:opkgPass -RemoteCmd ($baseCmd + ' && echo __AEGIS_INET_OK__') -ExpectToken '__AEGIS_INET_OK__'
    if ($ir.Status -eq 0) {
      Write-Ok "Доступ роутера к интернету (DNS / HTTPS) подтверждён."
      return
    }
  } else {
    $ir = Invoke-SshBatchCheck -TargetHost $HostName -TargetPort $Port -RemoteCmd ($baseCmd + ' && echo __AEGIS_SSH_OK__')
    if ($ir.Status -eq 0) {
      Write-Ok "Доступ роутера к интернету (DNS / HTTPS) подтверждён."
      return
    }
  }
  Fail-Bootstrap "[✗] Доступ роутера к интернету (DNS / HTTPS) не подтверждён (raw.githubusercontent.com / bin.entware.net недоступны). Проверьте DNS/время роутера или используйте офлайн-скрипт."
}

function Write-Stage0Checklist {
  $pDots = '.' * [Math]::Max(3, 16 - ([string]$Port).Length)
  [Console]::Error.WriteLine('')
  [Console]::Error.WriteLine('=== Чек-лист готовности (ШАГ 1/2) ===')
  [Console]::Error.WriteLine('  [✓] Интернет на ПК и целостность установщика (SHA-256) .... OK')
  [Console]::Error.WriteLine('  [✓] Связь с роутером, прошивка NDMS и пароль веб-панели ... OK')
  [Console]::Error.WriteLine('  [✓] Компоненты Keenetic (OPKG, Netfilter, IPv6) ........... OK')
  [Console]::Error.WriteLine('  [✓] Накопитель под OPKG (ext4 / внутренняя память) ........ OK')
  [Console]::Error.WriteLine("  [✓] Доступ SSH OPKG (root, порт $Port) и пароль $pDots OK")
  [Console]::Error.WriteLine('  [✓] Доступ роутера к интернету (DNS / HTTPS) .............. OK')
}

function Invoke-Stage0OpkgSshVerify {
  param([bool]$FreshEntware = $false)

  $batch = Invoke-SshBatchCheck -TargetHost $HostName -TargetPort $Port -RemoteCmd 'echo __AEGIS_SSH_OK__ && [ -x /bin/ndmc ] && [ -d /opt/etc ]'
  if ($batch.Status -eq 2) {
    Resolve-ChangedKnownHost -TargetHost $HostName -TargetPort $Port
    $batch = Invoke-SshBatchCheck -TargetHost $HostName -TargetPort $Port -RemoteCmd 'echo __AEGIS_SSH_OK__ && [ -x /bin/ndmc ] && [ -d /opt/etc ]'
  }
  if ($batch.Status -eq 0) {
    Write-Ok "Вход по SSH-ключу на root@${HostName}:${Port} подтверждён."
    Assert-RouterInternetOverSsh -UsePassword $false
    Write-Stage0Checklist
    return
  }

  $envOpkg = [Environment]::GetEnvironmentVariable('AEGIS_OPKG_PASS')
  $hasEnvOpkg = ($null -ne $envOpkg)
  $maxTries = 3
  for ($try = 1; $try -le $maxTries; $try++) {
    if ($FreshEntware -and $try -eq 1) {
      $script:opkgPass = if (-not [string]::IsNullOrEmpty($envOpkg)) { $envOpkg } else { 'keenetic' }
    } elseif ($hasEnvOpkg -and $try -eq 1) {
      $script:opkgPass = if ([string]::IsNullOrEmpty($envOpkg)) { 'keenetic' } else { $envOpkg }
    } else {
      $sec = Read-Host "2) Пароль SSH Entware/OPKG (root@${HostName}, порт ${Port}) [Enter = keenetic]" -AsSecureString
      $plain = Read-PlainFromSecureString $sec
      $script:opkgPass = if ([string]::IsNullOrEmpty($plain)) { 'keenetic' } else { $plain }
    }

    $vr = Invoke-SshPasswordVerify -TargetHost $HostName -TargetPort $Port -Password $script:opkgPass
    if ($vr.Status -eq 2) {
      Resolve-ChangedKnownHost -TargetHost $HostName -TargetPort $Port
      $vr = Invoke-SshPasswordVerify -TargetHost $HostName -TargetPort $Port -Password $script:opkgPass
    }
    if ($vr.Status -eq 0) {
      Write-Ok "Пароль SSH Entware/OPKG (root@${HostName}:${Port}) подтверждён."
      Assert-RouterInternetOverSsh -UsePassword $true
      if (-not [string]::IsNullOrWhiteSpace($OutPassFile)) {
        Write-OutFileNoNewline -Path $OutPassFile -Value $script:opkgPass
        $outDir = [IO.Path]::GetDirectoryName($OutPassFile)
        if (-not [string]::IsNullOrWhiteSpace($outDir)) {
          Write-WinAskPassScript -ScriptPath (Join-Path $outDir 'a.ps1')
        }
      }
      Write-Stage0Checklist
      return
    }

    if (-not [string]::IsNullOrEmpty($script:ndmPass) -and $script:opkgPass -ceq $script:ndmPass -and $script:ndmPass -cne 'keenetic') {
      $lblLogin = if ([string]::IsNullOrEmpty($script:ndmLogin)) { 'admin' } else { $script:ndmLogin }
      Write-Warn "Вы ввели пароль от веб-панели роутера ($lblLogin), а нужен пароль root от SSH/OPKG (по умолчанию: keenetic — просто нажмите Enter)!"
    } else {
      Write-Warn "Неверный пароль SSH Entware/OPKG для root@${HostName}:${Port} (попытка $try/$maxTries)."
    }
    if ($hasEnvOpkg -and $try -eq 1 -and [Environment]::GetEnvironmentVariable('AEGIS_VERIFY_PROMPT_STDIN') -ne '1') {
      break
    }
  }
  Fail-Bootstrap "[✗] Не удалось войти по SSH (root@${HostName}:${Port}) — установка XKeen не начиналась, изменения на роутере не вносились."
}

function Invoke-NdmInteractiveLogin {
  $envLogin = [Environment]::GetEnvironmentVariable('AEGIS_NDM_LOGIN')
  $envPass = [Environment]::GetEnvironmentVariable('AEGIS_NDM_PASS')
  $useEnvCreds = (-not [string]::IsNullOrEmpty($envPass))
  $maxTries = if ($useEnvCreds) { 1 } else { 2 }
  if ($useEnvCreds) {
    $script:ndmLogin = if (-not [string]::IsNullOrEmpty($envLogin)) { $envLogin } else { 'admin' }
    $script:ndmPass = $envPass
  }
  $pref = if ($VerifyAuth) { '1) ' } else { '' }
  $authed = $false
  $emptyWarned = $false
  $try = 1
  while ($try -le $maxTries) {
    if (-not $useEnvCreds) {
      $defLogin = if (-not [string]::IsNullOrEmpty($script:ndmLogin)) { $script:ndmLogin } elseif (-not [string]::IsNullOrEmpty($envLogin)) { $envLogin } else { 'admin' }
      $inLoginRaw = Read-Host "${pref}Логин веб-панели роутера [$defLogin]"
      $inLogin = if ($null -eq $inLoginRaw) { '' } else { $inLoginRaw.Trim() }
      $script:ndmLogin = if ([string]::IsNullOrEmpty($inLogin)) { $defLogin } else { $inLogin }
      $secPass = Read-Host "Пароль веб-панели роутера ($($script:ndmLogin)@$HostName)" -AsSecureString
      $script:ndmPass = Read-PlainFromSecureString $secPass
      if ([string]::IsNullOrEmpty($script:ndmPass) -and $try -eq 1 -and -not $emptyWarned) {
        $emptyWarned = $true
        Write-Warn "Пароль не введён — введите пароль веб-панели или нажмите Enter повторно, если пароль пустой."
        continue
      }
    }

    $rc = Invoke-NdmAuthOnce
    if ($rc -eq 0) {
      $authed = $true
      break
    } elseif ($rc -eq 2) {
      Write-Warn "Неверный логин или пароль веб-панели (попытка $try/$maxTries)."
      if ($try -ge $maxTries) {
        Fail-Bootstrap "Авторизация в веб-API роутера отклонена (HTTP 401). Остановлено до срабатывания блокировки NDMS."
      }
    } else {
      Fail-Bootstrap "Веб-API роутера ($($script:ndmBase)/auth) не вернул корректный X-NDM-Challenge."
    }
    $try++
  }
  if (-not $authed) {
    Fail-Bootstrap "Не удалось авторизоваться в веб-API роутера."
  }
  Write-Ok "Подключение к веб-API роутера ($($script:ndmBase)) выполнено."
}

function Get-ComponentRuName {
  param([string]$Comp)
  switch ($Comp) {
    'opkg' { return 'Поддержка открытых пакетов OPKG (opkg)' }
    'opkg-kmod-netfilter' { return 'Модули ядра подсистемы Netfilter (opkg-kmod-netfilter)' }
    'ip6' { return 'Протокол IPv6 (ip6)' }
    'ipv6' { return 'Протокол IPv6 (ip6)' }
    default { return $Comp }
  }
}

function Ensure-FirmwareComponents {
  param($VerState)
  if ($VerState.Missing.Length -gt 0) {
    $missStr = $VerState.Missing -join ', '
    Write-Warn "Отсутствуют компоненты прошивки: $missStr."
    foreach ($mcDisp in $VerState.Missing) {
      [Console]::Error.WriteLine("  [✗] Отсутствует компонент: $(Get-ComponentRuName $mcDisp)")
    }
    $autoComp = ([Environment]::GetEnvironmentVariable('AEGIS_AUTO_COMPONENTS') -eq '1')
    $doInstallComps = $autoComp
    if (-not $autoComp) {
      $ans = ''
      try {
        $ans = Read-Host "Установить недостающие компоненты ($missStr) через веб-API роутера (потребуется перезагрузка)? [y/N]"
      } catch {
        $ans = ''
      }
      if ($null -eq $ans) { $ans = '' }
      if ($ans.Trim() -match '^(y|yes|д|да)$') { $doInstallComps = $true }
    }

    if (-not $doInstallComps) {
      Write-Fail "[✗] Требуются компоненты прошивки: $missStr."
      Write-Info "Установите их в веб-интерфейсе роутера: Управление -> Общие настройки -> Изменить набор компонентов -> Поддержка открытых пакетов (OPKG) + Модули ядра подсистемы Netfilter + Протокол IPv6"
      exit 1
    }

    $parts = New-Object Collections.Generic.List[string]
    foreach ($mc in $VerState.Missing) {
      [void]$parts.Add('{"parse":"components install ' + (Escape-JsonString $mc) + '"}')
    }
    $compInstallBody = '[' + ($parts -join ',') + ']'

    Write-Info "Отправляю запрос на установку компонентов ($missStr)..."
    $compRes = Invoke-RciPostJson -Path '/rci/' -BodyJson $compInstallBody -OutFile (Join-Path $td 'comp_install.json')
    if (-not $compRes.Ok) {
      Fail-Bootstrap "Не удалось выбрать компоненты ($missStr) через /rci/ — перезагрузка роутера НЕ запускалась."
    }

    Write-Info "Компоненты выбраны — отправляю components commit и перезагрузку роутера..."
    $commitRes = Invoke-RciPostJson -Path '/rci/' -BodyJson '[{"parse":"components commit"}]' -OutFile (Join-Path $td 'comp_commit.json')
    if (-not $commitRes.Ok) {
      Fail-Bootstrap "Не удалось запустить components commit через /rci/."
    }

    $rebMax = Get-EnvInt 'AEGIS_REBOOT_TIMEOUT' 240
    $rebStep = Get-EnvInt 'AEGIS_REBOOT_POLL_STEP' 3
    $rebStart = [DateTime]::UtcNow
    $rebAuthFails = 0
    $compReady = $false
    Write-Info "Ожидаю обновления компонентов и возврата роутера (до ${rebMax}с)..."
    while (([DateTime]::UtcNow - $rebStart).TotalSeconds -lt $rebMax) {
      $arc = Invoke-NdmAuthOnce
      if ($arc -eq 0) {
        $rebAuthFails = 0
        $vs2 = Get-VersionState
        if ($null -ne $vs2 -and $vs2.Missing.Length -eq 0) {
          $compReady = $true
          break
        }
      } elseif ($arc -eq 2) {
        $rebAuthFails++
        if ($rebAuthFails -ge 2) {
          Fail-Bootstrap "Авторизация в веб-API роутера отклонена после перезагрузки (HTTP 401/403). Остановлено до срабатывания блокировки NDMS."
        }
      }
      if (([DateTime]::UtcNow - $rebStart).TotalSeconds -ge $rebMax) { break }
      Start-Sleep -Seconds $rebStep
    }
    if (-not $compReady) {
      Write-Fail "[✗] Компоненты ($missStr) не появились за ${rebMax}с."
      Write-Info "Установите компоненты вручную: Управление -> Общие настройки -> Изменить набор компонентов -> Поддержка открытых пакетов (OPKG) + Модули ядра подсистемы Netfilter + Протокол IPv6"
      exit 1
    }
    if ($VerifyAuth) {
      Write-Ok "Компоненты прошивки (opkg, opkg-kmod-netfilter, ip6) установлены."
    } else {
      Write-Ok "Компоненты прошивки (opkg, opkg-kmod-netfilter) установлены."
    }
    return $true
  } else {
    if ($VerifyAuth) {
      Write-Ok "Компоненты прошивки opkg, opkg-kmod-netfilter и ip6 (IPv6) установлены."
    } else {
      Write-Ok "Компоненты прошивки opkg и opkg-kmod-netfilter установлены."
    }
    return $false
  }
}

function Invoke-NdmProbeBase {
  param([string]$BaseUrl, [string[]]$TlsArgs)
  $probeHdr = Join-Path $td 'probe.hdr'
  [IO.File]::WriteAllText($probeHdr, '', $script:Utf8NoBom)
  $argsList = @('--noproxy', '*', '-sS') + $TlsArgs + @(
    '--connect-timeout', '3', '--max-time', '6',
    '-D', $probeHdr, '-o', $nullOut, "$BaseUrl/auth"
  )
  try { & $curlBin @argsList 2>$null | Out-Null } catch {}
  $chal = Get-HeaderValue -HeaderFile $probeHdr -HeaderName 'X-NDM-Challenge'
  return (-not [string]::IsNullOrEmpty($chal))
}

function Invoke-NdmAuthOnce {
  [IO.File]::WriteAllText($jarFile, '', $script:Utf8NoBom)
  [IO.File]::WriteAllText($hdrFile, '', $script:Utf8NoBom)
  $reqFile = Join-Path $td 'auth.json'
  [IO.File]::WriteAllText($reqFile, '', $script:Utf8NoBom)

  $getArgs = @('--noproxy', '*', '-sS') + $ndmTls + @(
    '--connect-timeout', '3', '--max-time', '6',
    '-D', $hdrFile, '-c', $jarFile, '-b', $jarFile,
    '-o', $nullOut, '-w', '%{http_code}', "$ndmBase/auth"
  )
  $getCode = ''
  try { $getCode = ((& $curlBin @getArgs 2>$null) -join '').Trim() } catch { $getCode = '000' }
  if ($getCode -eq '200') { return 0 }

  $realm = Get-HeaderValue -HeaderFile $hdrFile -HeaderName 'X-NDM-Realm'
  $chal = Get-HeaderValue -HeaderFile $hdrFile -HeaderName 'X-NDM-Challenge'
  if ([string]::IsNullOrEmpty($chal)) { return 1 }

  $md5Hex = Get-Md5Hex ("${ndmLogin}:${realm}:${ndmPass}")
  $shaHex = Get-Sha256Hex ("${chal}${md5Hex}")
  $loginEsc = Escape-JsonString $ndmLogin
  [IO.File]::WriteAllText($reqFile, ('{"login":"' + $loginEsc + '","password":"' + $shaHex + '"}'), $script:Utf8NoBom)

  $postArgs = @('--noproxy', '*', '-sS') + $ndmTls + @(
    '--connect-timeout', '3', '--max-time', '6',
    '-H', 'Content-Type: application/json',
    '-b', $jarFile, '-c', $jarFile,
    '--data-binary', "@$reqFile",
    '-o', $nullOut, '-w', '%{http_code}', "$ndmBase/auth"
  )
  $postCode = ''
  try { $postCode = ((& $curlBin @postArgs 2>$null) -join '').Trim() } catch { $postCode = '000' }
  [IO.File]::WriteAllText($reqFile, '', $script:Utf8NoBom)

  if ($postCode -eq '200') { return 0 }
  if ($postCode -eq '401' -or $postCode -eq '403') { return 2 }
  return 1
}

function Invoke-RciGetJson {
  param([string]$Path, [string]$OutFile)
  [IO.File]::WriteAllText($OutFile, '', $script:Utf8NoBom)
  $argsList = @('--noproxy', '*', '-sS') + $ndmTls + @(
    '--connect-timeout', '3', '--max-time', '10',
    '-b', $jarFile, '-c', $jarFile,
    '-o', $OutFile, '-w', '%{http_code}', "$ndmBase$Path"
  )
  $code = ''
  try { $code = ((& $curlBin @argsList 2>$null) -join '').Trim() } catch { $code = '000' }
  if ($code -ne '200') { return $null }
  $raw = [IO.File]::ReadAllText($OutFile, $script:Utf8NoBom)
  if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
  try { return ($raw | ConvertFrom-Json) } catch { return $null }
}

function Test-RciHasError {
  param($Node)
  if ($null -eq $Node) { return $false }
  if ($Node -is [string] -or $Node -is [ValueType]) { return $false }
  if ($Node -is [Collections.IDictionary]) {
    foreach ($k in $Node.Keys) {
      $v = $Node[$k]
      if ([string]$k -eq 'status' -and $v -is [string] -and $v.ToLowerInvariant() -eq 'error') {
        return $true
      }
      if (Test-RciHasError $v) { return $true }
    }
    return $false
  }
  if ($Node -is [Collections.IEnumerable]) {
    foreach ($item in $Node) {
      if (Test-RciHasError $item) { return $true }
    }
    return $false
  }
  foreach ($p in $Node.PSObject.Properties) {
    $val = $p.Value
    if ($p.Name -eq 'status' -and $val -is [string] -and $val.ToLowerInvariant() -eq 'error') {
      return $true
    }
    if (Test-RciHasError $val) { return $true }
  }
  return $false
}

function Invoke-RciPostJson {
  param([string]$Path, [string]$BodyJson, [string]$OutFile)
  $reqFile = Join-Path $td 'rci_req.json'
  [IO.File]::WriteAllText($reqFile, $BodyJson, $script:Utf8NoBom)
  [IO.File]::WriteAllText($OutFile, '', $script:Utf8NoBom)
  $argsList = @('--noproxy', '*', '-sS') + $ndmTls + @(
    '--connect-timeout', '3', '--max-time', '15',
    '-H', 'Content-Type: application/json',
    '-b', $jarFile, '-c', $jarFile,
    '--data-binary', "@$reqFile",
    '-o', $OutFile, '-w', '%{http_code}', "$ndmBase$Path"
  )
  $code = ''
  try { $code = ((& $curlBin @argsList 2>$null) -join '').Trim() } catch { $code = '000' }
  if ($code -ne '200') { return @{ Ok = $false; Data = $null } }
  $raw = [IO.File]::ReadAllText($OutFile, $script:Utf8NoBom)
  $parsed = $null
  if (-not [string]::IsNullOrWhiteSpace($raw)) {
    try { $parsed = ($raw | ConvertFrom-Json) } catch { $parsed = $null }
  }
  return @{ Ok = (-not (Test-RciHasError $parsed)); Data = $parsed }
}

function Invoke-RciParseOne {
  param([string]$Cmd, [string]$OutFile)
  $esc = Escape-JsonString $Cmd
  return (Invoke-RciPostJson -Path '/rci/' -BodyJson ('[{"parse":"' + $esc + '"}]') -OutFile $OutFile)
}

function Get-VersionState {
  $verFile = Join-Path $td 'version.json'
  $ver = Invoke-RciGetJson -Path '/rci/show/version' -OutFile $verFile
  if ($null -eq $ver) { return $null }
  $arch = [string](Get-Prop $ver 'arch')
  $model = [string](Get-Prop $ver 'model')
  if ([string]::IsNullOrEmpty($model)) { $model = [string](Get-Prop $ver 'device') }
  if ([string]::IsNullOrEmpty($model)) { $model = [string](Get-Prop $ver 'title') }
  $rel = [string](Get-Prop $ver 'release')
  $ndw = Get-Prop $ver 'ndw'
  $comps = ''
  if ($null -ne $ndw) { $comps = [string](Get-Prop $ndw 'components') }
  if ([string]::IsNullOrEmpty($comps)) { $comps = [string](Get-Prop $ver 'components') }

  $missing = New-Object Collections.Generic.List[string]
  $wrapped = ",$comps,"
  if (-not $wrapped.Contains(',opkg,')) { [void]$missing.Add('opkg') }
  if (-not $wrapped.Contains(',opkg-kmod-netfilter,')) { [void]$missing.Add('opkg-kmod-netfilter') }
  if ($VerifyAuth -and -not $wrapped.Contains(',ip6,') -and -not $wrapped.Contains(',ipv6,')) { [void]$missing.Add('ip6') }

  return @{
    Arch    = $arch
    Model   = $model
    Release = $rel
    Comps   = $comps
    Missing = $missing.ToArray()
  }
}

$script:SeenLogLines = New-Object Collections.Generic.HashSet[string]

function Unescape-JsonString {
  param([string]$Val)
  if ([string]::IsNullOrEmpty($Val) -or -not $Val.Contains('\')) { return $Val }
  $sb = New-Object Text.StringBuilder $Val.Length
  $i = 0
  while ($i -lt $Val.Length) {
    $ch = $Val[$i]
    if ($ch -eq '\' -and ($i + 1) -lt $Val.Length) {
      $next = [string]$Val[$i + 1]
      switch -CaseSensitive ($next) {
        '"'  { [void]$sb.Append('"'); $i += 2; break }
        '\'  { [void]$sb.Append('\'); $i += 2; break }
        '/'  { [void]$sb.Append('/'); $i += 2; break }
        'n'  { [void]$sb.Append(' '); $i += 2; break }
        't'  { [void]$sb.Append(' '); $i += 2; break }
        'f'  { [void]$sb.Append(' '); $i += 2; break }
        'r'  { $i += 2; break }
        'b'  { $i += 2; break }
        'u'  {
          if (($i + 5) -lt $Val.Length) {
            $hex = $Val.Substring($i + 2, 4)
            $code = 0
            if ([int]::TryParse($hex, [Globalization.NumberStyles]::HexNumber, [Globalization.CultureInfo]::InvariantCulture, [ref]$code)) {
              [void]$sb.Append([char]$code)
            } else {
              [void]$sb.Append('\u' + $hex)
            }
            $i += 6
          } else {
            [void]$sb.Append('\u')
            $i += 2
          }
          break
        }
        default { [void]$sb.Append($next); $i += 2 }
      }
    } else {
      [void]$sb.Append($ch)
      $i++
    }
  }
  return $sb.ToString()
}

function Test-RouterLogHeaderValid {
  param([string]$Path)
  if (-not (Test-Path -LiteralPath $Path)) { return $false }
  $fs = $null
  $headText = ''
  try {
    $fs = [IO.File]::OpenRead($Path)
    if ($fs.Length -le 0) { return $false }
    $toRead = [int][Math]::Min([int64]4096, $fs.Length)
    $buf = New-Object byte[] $toRead
    $off = 0
    while ($off -lt $toRead) {
      $n = $fs.Read($buf, $off, $toRead - $off)
      if ($n -le 0) { break }
      $off += $n
    }
    $headText = $script:Utf8NoBom.GetString($buf, 0, $off)
  } catch {
    return $false
  } finally {
    if ($null -ne $fs) { $fs.Dispose() }
  }
  if ([string]::IsNullOrWhiteSpace($headText)) { return $false }

  $logMatch = [Text.RegularExpressions.Regex]::Match($headText, '"log"\s*:')
  $errMatch = [Text.RegularExpressions.Regex]::Match($headText, '"status"\s*:\s*"error"', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
  if ($errMatch.Success -and (-not $logMatch.Success -or $errMatch.Index -lt $logMatch.Index)) {
    return $false
  }
  if ($logMatch.Success) { return $true }
  $hasStatus = [Text.RegularExpressions.Regex]::IsMatch($headText, '"status"\s*:', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
  if (-not $hasStatus -and ($headText -cmatch '"(ident|message)"\s*:' -or $headText -match 'installer:|npkg|Opkg::Manager')) {
    return $true
  }
  return $false
}

function Test-JsonUnclosedQuote {
  param([string]$Text)
  $clean = [Text.RegularExpressions.Regex]::Replace($Text, '\\.', '')
  $count = 0
  for ($i = 0; $i -lt $clean.Length; $i++) {
    if ($clean[$i] -eq '"') { $count++ }
  }
  return (($count % 2) -eq 1)
}

function Parse-RouterLogChunk {
  param(
    [string]$Chunk,
    [Collections.Generic.List[string]]$Candidates
  )
  $tokMatches = [Text.RegularExpressions.Regex]::Matches($Chunk, '"(?:[^"\\]|\\.)*"|\{')
  $pending = ''
  $curIdent = ''
  $curMsg = ''
  $curStatus = $false
  $raws = New-Object Collections.Generic.List[string]

  foreach ($m in $tokMatches) {
    $tok = $m.Value
    if ($tok -eq '{') {
      if (-not $curStatus -and -not [string]::IsNullOrEmpty($curMsg)) {
        $line = if ($curIdent) { "${curIdent}: ${curMsg}" } else { $curMsg }
        if ($line -match 'installer:|npkg|Opkg::Manager') { [void]$Candidates.Add($line) }
      }
      $curIdent = ''
      $curMsg = ''
      $curStatus = $false
      $pending = ''
      continue
    }

    $val = Unescape-JsonString ($tok.Substring(1, $tok.Length - 2))
    $idx = $m.Index + $m.Length
    while ($idx -lt $Chunk.Length -and [char]::IsWhiteSpace($Chunk[$idx])) { $idx++ }
    if ($idx -lt $Chunk.Length -and $Chunk[$idx] -eq ':') {
      $idx++
      while ($idx -lt $Chunk.Length -and [char]::IsWhiteSpace($Chunk[$idx])) { $idx++ }
      if ($idx -lt $Chunk.Length -and $Chunk[$idx] -eq '[') {
        $pending = ''
      } elseif ($val -ceq 'ident' -or $val -ceq 'message' -or $val -ceq 'status') {
        $pending = $val
      } else {
        $pending = ''
      }
    } else {
      if ($pending -ceq 'ident') {
        $curIdent = $val
        $pending = ''
      } elseif ($pending -ceq 'message') {
        $curMsg = $val
        $pending = ''
      } elseif ($pending -ceq 'status') {
        $curStatus = $true
        $pending = ''
      } elseif (-not $curStatus -and $val -match 'installer:|npkg|Opkg::Manager') {
        [void]$raws.Add($val)
      }
    }
  }

  if (-not $curStatus -and -not [string]::IsNullOrEmpty($curMsg)) {
    $line = if ($curIdent) { "${curIdent}: ${curMsg}" } else { $curMsg }
    if ($line -match 'installer:|npkg|Opkg::Manager') { [void]$Candidates.Add($line) }
  }
  if (-not $curStatus) {
    foreach ($r in $raws) { [void]$Candidates.Add($r) }
  }
}

function Extract-RouterLogTailLines {
  param(
    [string]$Path,
    [Collections.Generic.List[string]]$Candidates
  )
  if (-not (Test-Path -LiteralPath $Path)) { return }
  $fs = $null
  $tail = ''
  $sliced = $false
  try {
    $fs = [IO.File]::OpenRead($Path)
    if ($fs.Length -le 0) { return }
    [int]$toRead = 65536
    if ($fs.Length -gt 65536) {
      [void]$fs.Seek(-65536, [IO.SeekOrigin]::End)
      $sliced = $true
    } else {
      $toRead = [int]$fs.Length
    }
    $buf = New-Object byte[] $toRead
    $off = 0
    while ($off -lt $toRead) {
      $n = $fs.Read($buf, $off, $toRead - $off)
      if ($n -le 0) { break }
      $off += $n
    }
    $tail = $script:Utf8NoBom.GetString($buf, 0, $off)
  } catch {
    return
  } finally {
    if ($null -ne $fs) { $fs.Dispose() }
  }
  if ([string]::IsNullOrEmpty($tail)) { return }

  $chunks = $tail.Split([char]'}')
  $carry = ''
  for ($ci = 0; $ci -lt $chunks.Length; $ci++) {
    $rec = $chunks[$ci]
    if ($sliced -and $ci -eq 0) {
      if ($rec.Length -gt 4096) {
        $syncM = [Text.RegularExpressions.Regex]::Match($rec, '"\s*,')
        if ($syncM.Success) {
          $rec = $rec.Substring($syncM.Index + $syncM.Length)
        } else {
          continue
        }
      } else {
        continue
      }
    }
    if (-not [string]::IsNullOrEmpty($carry)) {
      $rec = $carry + '}' + $rec
      $carry = ''
    } elseif ($rec -notmatch 'installer|npkg|Opkg::Manager') {
      continue
    }
    if ($rec.Contains('{') -and (Test-JsonUnclosedQuote $rec)) {
      if ($rec.Length -lt 8192) {
        $carry = $rec
        continue
      }
    }
    Parse-RouterLogChunk -Chunk $rec -Candidates $Candidates
  }
  if (-not [string]::IsNullOrEmpty($carry)) {
    Parse-RouterLogChunk -Chunk $carry -Candidates $Candidates
  }
}

function Show-RouterLogProgress {
  $logFile = Join-Path $td 'log.json'
  $reqFile = Join-Path $td 'log_req.json'
  [IO.File]::WriteAllText($reqFile, '[{"parse":"show log"}]', $script:Utf8NoBom)
  [IO.File]::WriteAllText($logFile, '', $script:Utf8NoBom)

  # NDMS 5.2+ returns HTTP 404 on GET /rci/show/log and ~1 MB on POST /rci/ parse "show log".
  # Fetch directly via curl and scan only the 64 KB tail without full ConvertFrom-Json.
  $haveLog = $false
  $postArgs = @('--noproxy', '*', '-sS') + $ndmTls + @(
    '--connect-timeout', '3', '--max-time', '15',
    '-H', 'Content-Type: application/json',
    '-b', $jarFile, '-c', $jarFile,
    '--data-binary', "@$reqFile",
    '-o', $logFile, '-w', '%{http_code}', "$ndmBase/rci/"
  )
  $postCode = ''
  try { $postCode = ((& $curlBin @postArgs 2>$null) -join '').Trim() } catch { $postCode = '000' }
  if ($postCode -eq '200' -and (Test-RouterLogHeaderValid -Path $logFile)) {
    $haveLog = $true
  }
  if (-not $haveLog) {
    [IO.File]::WriteAllText($logFile, '', $script:Utf8NoBom)
    $getArgs = @('--noproxy', '*', '-sS') + $ndmTls + @(
      '--connect-timeout', '3', '--max-time', '10',
      '-b', $jarFile, '-c', $jarFile,
      '-o', $logFile, '-w', '%{http_code}', "$ndmBase/rci/show/log"
    )
    $getCode = ''
    try { $getCode = ((& $curlBin @getArgs 2>$null) -join '').Trim() } catch { $getCode = '000' }
    if ($getCode -ne '200' -or -not (Test-Path -LiteralPath $logFile) -or (Get-Item -LiteralPath $logFile).Length -le 0) {
      return
    }
  }

  $candidates = New-Object Collections.Generic.List[string]
  Extract-RouterLogTailLines -Path $logFile -Candidates $candidates

  $latest = ''
  foreach ($c in $candidates) {
    if ($script:SeenLogLines.Add($c)) {
      $latest = $c
    }
  }
  if (-not [string]::IsNullOrEmpty($latest)) {
    Write-Info "Журнал роутера: $latest"
  }
}

function Ensure-SshDirectory {
  $khEnv = $env:AEGIS_KNOWN_HOSTS_FILE
  if (-not [string]::IsNullOrWhiteSpace($khEnv)) {
    if ($khEnv -match '[\r\n"]') { return }
    try {
      $parentDir = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($khEnv))
      if (-not [string]::IsNullOrEmpty($parentDir) -and -not (Test-Path -LiteralPath $parentDir)) {
        [void][IO.Directory]::CreateDirectory($parentDir)
      }
    } catch {}
    return
  }
  $baseHome = if (-not [string]::IsNullOrWhiteSpace($HOME)) { $HOME } else { $env:USERPROFILE }
  if (-not [string]::IsNullOrWhiteSpace($baseHome)) {
    try {
      $fullHome = [IO.Path]::GetFullPath($baseHome)
      $rootHome = [IO.Path]::GetPathRoot($fullHome)
      if (-not [string]::IsNullOrEmpty($fullHome) -and $fullHome -ne $rootHome) {
        $sshDir = Join-Path $fullHome '.ssh'
        if (-not (Test-Path -LiteralPath $sshDir)) {
          [void][IO.Directory]::CreateDirectory($sshDir)
        }
      }
    } catch {}
  }
}

function Clear-KnownHostFile {
  param([string]$FilePath, [string]$CleanHost, [int]$TargetPort)
  if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path -LiteralPath $FilePath -PathType Leaf)) { return }
  $kgCmd = Get-Command 'ssh-keygen.exe' -ErrorAction SilentlyContinue
  if ($null -eq $kgCmd) { $kgCmd = Get-Command 'ssh-keygen' -ErrorAction SilentlyContinue }
  if ($null -eq $kgCmd) { return }
  $tokens = if ($TargetPort -eq 22) { @($CleanHost, "[${CleanHost}]:22") } else { @("[${CleanHost}]:${TargetPort}") }
  foreach ($tok in $tokens) {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
      & $kgCmd.Source -f $FilePath -R $tok 2>&1 | Out-Null
    } catch {} finally {
      $ErrorActionPreference = $prevEap
    }
  }
}

function Clear-StaleKnownHost {
  param([string]$TargetHost, [int]$TargetPort, [string]$ExtraOffendingFile = '')
  if ($TargetPort -lt 1 -or $TargetPort -gt 65535) { return }
  $clean = $TargetHost.Trim('[', ']')
  if ([string]::IsNullOrWhiteSpace($clean) -or $clean.StartsWith('-') -or $clean -match '[\s\[\]\x00-\x1F\x7F]') { return }

  Ensure-SshDirectory

  $khEnv = $env:AEGIS_KNOWN_HOSTS_FILE
  if (-not [string]::IsNullOrWhiteSpace($khEnv)) {
    if ($khEnv -match '[\r\n"]') { return }
    Clear-KnownHostFile -FilePath $khEnv -CleanHost $clean -TargetPort $TargetPort
    return
  }

  $kgCmd = Get-Command 'ssh-keygen.exe' -ErrorAction SilentlyContinue
  if ($null -eq $kgCmd) { $kgCmd = Get-Command 'ssh-keygen' -ErrorAction SilentlyContinue }
  if ($null -ne $kgCmd) {
    $tokens = if ($TargetPort -eq 22) { @($clean, "[${clean}]:22") } else { @("[${clean}]:${TargetPort}") }
    foreach ($tok in $tokens) {
      $prevEap = $ErrorActionPreference
      $ErrorActionPreference = 'Continue'
      try {
        & $kgCmd.Source -R $tok 2>&1 | Out-Null
      } catch {} finally {
        $ErrorActionPreference = $prevEap
      }
    }
  }

  $baseHome = if (-not [string]::IsNullOrWhiteSpace($HOME)) { $HOME } else { $env:USERPROFILE }
  if ([string]::IsNullOrWhiteSpace($baseHome)) { return }
  $kh = Join-Path (Join-Path $baseHome '.ssh') 'known_hosts'
  Clear-KnownHostFile -FilePath $kh -CleanHost $clean -TargetPort $TargetPort

  if (-not [string]::IsNullOrWhiteSpace($ExtraOffendingFile)) {
    try {
      if ($ExtraOffendingFile -match '[\x00-\x1F\x7F]') { return }
      $fullHomeRaw = [IO.Path]::GetFullPath($baseHome)
      $rootHome = [IO.Path]::GetPathRoot($fullHomeRaw)
      if ([string]::IsNullOrEmpty($fullHomeRaw) -or $fullHomeRaw -eq $rootHome) { return }
      $fullHome = $fullHomeRaw.TrimEnd('\', '/')
      if ([string]::IsNullOrEmpty($fullHome) -or [IO.Path]::GetPathRoot($fullHome) -eq $fullHome) { return }

      $fullExtra = [IO.Path]::GetFullPath($ExtraOffendingFile)
      $fullKh = [IO.Path]::GetFullPath($kh)
      $cmp = if (Test-IsUnix) { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
      $sep = [string][IO.Path]::DirectorySeparatorChar
      $altSep = [string][IO.Path]::AltDirectorySeparatorChar

      $inHome = $fullExtra.StartsWith($fullHome + $sep, $cmp) -or ($altSep -ne $sep -and $fullExtra.StartsWith($fullHome + $altSep, $cmp))
      if (-not $inHome) { return }
      if ([string]::Equals($fullExtra, $fullKh, $cmp)) { return }
      if (-not (Test-Path -LiteralPath $fullExtra -PathType Leaf)) { return }

      $cur = $fullExtra
      $reparseSafe = $true
      while (-not [string]::IsNullOrEmpty($cur)) {
        $segItem = Get-Item -LiteralPath $cur -Force -ErrorAction SilentlyContinue
        if ($null -eq $segItem -or ($segItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
          $reparseSafe = $false
          break
        }
        if ([string]::Equals($cur, $fullHome, $cmp)) { break }
        $parent = [IO.Path]::GetDirectoryName($cur)
        if ([string]::IsNullOrEmpty($parent) -or [string]::Equals($parent, $cur, $cmp)) {
          $reparseSafe = $false
          break
        }
        $cur = $parent
      }
      if ($reparseSafe) {
        Clear-KnownHostFile -FilePath $fullExtra -CleanHost $clean -TargetPort $TargetPort
      }
    } catch {}
  }
}

function Invoke-SshHostKeyProbe {
  param(
    [string]$SshSource,
    [string[]]$BaseArgs,
    [string]$CleanHost,
    [int]$TargetPort,
    [string]$KhEnv
  )
  $probeArgs = $BaseArgs + @('-o', 'StrictHostKeyChecking=accept-new', "root@$CleanHost", 'true')
  $probeOut = ''
  $prevEap = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $probeOut = (@(& $SshSource @probeArgs 2>&1) | ForEach-Object { [string]$_ }) -join "`n"
  } catch {
    $probeOut = [string]$_
  } finally {
    $ErrorActionPreference = $prevEap
  }
  if ($probeOut -match 'bad configuration option|unsupported option') {
    $inKnown = $false
    $kgCmd = Get-Command 'ssh-keygen.exe' -ErrorAction SilentlyContinue
    if ($null -eq $kgCmd) { $kgCmd = Get-Command 'ssh-keygen' -ErrorAction SilentlyContinue }
    if ($null -ne $kgCmd) {
      $toks = if ($TargetPort -eq 22) { @($CleanHost, "[${CleanHost}]:22") } else { @("[${CleanHost}]:${TargetPort}") }
      foreach ($tok in $toks) {
        if ($inKnown) { break }
        if (-not [string]::IsNullOrWhiteSpace($KhEnv)) {
          if (Test-Path -LiteralPath $KhEnv -PathType Leaf) {
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
              $fOut = (@(& $kgCmd.Source -f $KhEnv -F $tok 2>&1) | ForEach-Object { [string]$_ }) -join "`n"
              if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($fOut)) { $inKnown = $true }
            } catch {} finally {
              $ErrorActionPreference = $prevEap
            }
          }
        } else {
          $prevEap = $ErrorActionPreference
          $ErrorActionPreference = 'Continue'
          try {
            $fOut = (@(& $kgCmd.Source -F $tok 2>&1) | ForEach-Object { [string]$_ }) -join "`n"
            if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($fOut)) { $inKnown = $true }
          } catch {} finally {
            $ErrorActionPreference = $prevEap
          }
          if (-not $inKnown) {
            $baseHome = if (-not [string]::IsNullOrWhiteSpace($HOME)) { $HOME } else { $env:USERPROFILE }
            if (-not [string]::IsNullOrWhiteSpace($baseHome)) {
              $defKh = Join-Path (Join-Path $baseHome '.ssh') 'known_hosts'
              if (Test-Path -LiteralPath $defKh -PathType Leaf) {
                $prevEap = $ErrorActionPreference
                $ErrorActionPreference = 'Continue'
                try {
                  $fOut = (@(& $kgCmd.Source -f $defKh -F $tok 2>&1) | ForEach-Object { [string]$_ }) -join "`n"
                  if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($fOut)) { $inKnown = $true }
                } catch {} finally {
                  $ErrorActionPreference = $prevEap
                }
              }
            }
          }
        }
      }
    }
    $fbArgs = if (-not $inKnown) {
      $BaseArgs + @('-o', 'StrictHostKeyChecking=no', "root@$CleanHost", 'true')
    } else {
      $BaseArgs + @("root@$CleanHost", 'true')
    }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
      $probeOut = (@(& $SshSource @fbArgs 2>&1) | ForEach-Object { [string]$_ }) -join "`n"
    } catch {
      $probeOut = [string]$_
    } finally {
      $ErrorActionPreference = $prevEap
    }
  }
  return $probeOut
}

function Resolve-ChangedKnownHost {
  param([string]$TargetHost, [int]$TargetPort)
  if ($TargetPort -lt 1 -or $TargetPort -gt 65535) {
    Fail-Bootstrap "Некорректный порт SSH: $TargetPort."
  }
  $clean = $TargetHost.Trim('[', ']')
  if ([string]::IsNullOrWhiteSpace($clean) -or $clean.StartsWith('-') -or $clean -match '[\s\[\]\x00-\x1F\x7F]') {
    Fail-Bootstrap "Некорректный адрес SSH: $TargetHost."
  }
  $khEnv = $env:AEGIS_KNOWN_HOSTS_FILE
  if (-not [string]::IsNullOrWhiteSpace($khEnv) -and $khEnv -match '[\r\n"]') {
    Fail-Bootstrap "Некорректный путь в AEGIS_KNOWN_HOSTS_FILE (запрещены кавычки и переводы строк)."
  }
  Ensure-SshDirectory

  $sshCmd = Get-Command 'ssh.exe' -ErrorAction SilentlyContinue
  if ($null -eq $sshCmd) { $sshCmd = Get-Command 'ssh' -ErrorAction SilentlyContinue }
  if ($null -eq $sshCmd) { return }

  $lbl = if ($TargetPort -eq 22) { $clean } else { "[${clean}]:${TargetPort}" }
  $baseArgs = @('-p', [string]$TargetPort, '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=3', '-o', 'NumberOfPasswordPrompts=0')
  if (-not [string]::IsNullOrWhiteSpace($khEnv)) {
    $khOpt = if ($khEnv -match '\s') {
      $legacyArg = (-not (Test-IsUnix)) -and (-not (Test-Path Variable:\PSNativeCommandArgumentPassing) -or $PSNativeCommandArgumentPassing -eq 'Legacy')
      if ($legacyArg) { "UserKnownHostsFile=\`"$khEnv\`"" } else { "UserKnownHostsFile=`"$khEnv`"" }
    } else {
      "UserKnownHostsFile=$khEnv"
    }
    $baseArgs += @('-o', $khOpt)
  }

  $probeOut = Invoke-SshHostKeyProbe -SshSource $sshCmd.Source -BaseArgs $baseArgs -CleanHost $clean -TargetPort $TargetPort -KhEnv $khEnv
  if ($probeOut -notmatch 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key for .* has changed') { return }
  Write-Warn "SSH-ключ роутера $lbl изменился (обычно после переустановки OPKG/Entware)."
  if ($probeOut -match '(SHA256:\S+)') { Write-Info "Новый отпечаток: $($Matches[1].TrimEnd('.'))" }
  $offFile = ''
  if ($probeOut -match 'Offending .+ in (.+?):\d+[ \t\r]*(?:\n|$)') { $offFile = $Matches[1].Trim() }
  $acceptEnv = [Environment]::GetEnvironmentVariable('AEGIS_ACCEPT_CHANGED_HOSTKEY')
  $accepted = $false
  if ($acceptEnv -eq '1') {
    $accepted = $true
  } elseif ($acceptEnv -eq '0') {
    $accepted = $false
  } else {
    $ans = ''
    try { $ans = Read-Host "Обновить запись $lbl в known_hosts и продолжить? [Y/n]" } catch { $ans = 'n' }
    if ($null -eq $ans) { $ans = '' }
    $ansTrim = $ans.Trim()
    if ($ansTrim -eq '' -or $ansTrim -match '^(y|yes|д|да)$') { $accepted = $true }
  }
  if (-not $accepted) {
    Fail-Bootstrap "Обновление SSH-ключа отклонено. Для ручного сброса выполните: ssh-keygen -R '$lbl'"
  }
  Clear-StaleKnownHost -TargetHost $clean -TargetPort $TargetPort -ExtraOffendingFile $offFile
  $reOut = Invoke-SshHostKeyProbe -SshSource $sshCmd.Source -BaseArgs $baseArgs -CleanHost $clean -TargetPort $TargetPort -KhEnv $khEnv
  if ($reOut -match 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key for .* has changed') {
    Fail-Bootstrap "Не удалось обновить запись $lbl в known_hosts. Выполните вручную: ssh-keygen -R '$lbl'"
  }
  Write-Ok "SSH-ключ роутера $lbl обновлён в known_hosts."
}

try {
  # -------------------------------------------------------------------------
  # Step A — SSH TCP Port Probe (Branch A: backward-compatible when -VerifyAuth is omitted)
  # -------------------------------------------------------------------------
  if (-not $VerifyAuth) {
    if (-not $ForceOpkgInstall -and (Test-TcpPort -TargetHost $HostName -TargetPort $Port -TimeoutMs 2500)) {
      Resolve-ChangedKnownHost -TargetHost $HostName -TargetPort $Port
      exit 0
    }
  }

  $webAuthed = $false
  $verState = $null

  if ($VerifyAuth) {
    $envBase0 = [Environment]::GetEnvironmentVariable('AEGIS_NDM_BASE_URL')
    $hasWeb = Try-DiscoverNdmHost -TargetHost $HostName -OverrideUrl $envBase0
    $sshOpen = (-not $ForceOpkgInstall) -and (Test-TcpPort -TargetHost $HostName -TargetPort $Port -TimeoutMs 2500)

    # Fast-path: non-Keenetic / mock-SSH tests where Web-API has no X-NDM-Challenge and BatchMode=yes already succeeds
    if (-not $hasWeb -and $sshOpen) {
      Resolve-ChangedKnownHost -TargetHost $HostName -TargetPort $Port
      $fastChk = Invoke-SshBatchCheck -TargetHost $HostName -TargetPort $Port -RemoteCmd 'echo __AEGIS_SSH_OK__'
      if ($fastChk.Status -eq 0) {
        exit 0
      }
    }

    # 0a. Wrong router IP -> Default IPv4 gateway auto-discovery
    if (-not $hasWeb -and -not $sshOpen) {
      $gw = Get-DefaultIpv4Gateway
      if (-not [string]::IsNullOrEmpty($gw) -and $gw -ne $HostName) {
        $gwBase = [Environment]::GetEnvironmentVariable('AEGIS_NDM_GW_BASE_URL')
        if (Try-DiscoverNdmHost -TargetHost $gw -OverrideUrl $gwBase) {
          $useGw = ([Environment]::GetEnvironmentVariable('AEGIS_ACCEPT_GW_SWITCH') -eq '1')
          if (-not $useGw) {
            $gwAns = ''
            try { $gwAns = Read-Host "Роутер по адресу $HostName не отвечает, но найден Keenetic/Netcraze на шлюзе $gw. Использовать ${gw}? [Y/n]" } catch { $gwAns = 'n' }
            if ($null -eq $gwAns) { $gwAns = '' }
            $gwTrim = $gwAns.Trim()
            if ($gwTrim -eq '' -or $gwTrim -match '^(y|yes|д|да)$') { $useGw = $true }
          }
          if ($useGw) {
            $HostName = $gw
            $urlHost = Get-UrlHost $HostName
            $hasWeb = $true
            Write-OutFileNoNewline -Path $OutHostFile -Value $HostName
            Write-Ok "Адрес роутера переключён на шлюз $HostName."
            $sshOpen = (-not $ForceOpkgInstall) -and (Test-TcpPort -TargetHost $HostName -TargetPort $Port -TimeoutMs 2500)
          } else {
            Fail-Bootstrap "Подключение к шлюзу $gw отклонено. Укажите корректный адрес роутера."
          }
        }
      }
      if (-not $hasWeb -and -not $sshOpen) {
        Fail-Bootstrap "Роутер по адресу $HostName не отвечает ни по SSH ($Port), ни по веб-API (не найден X-NDM-Challenge). Проверьте адрес роутера."
      }
    }

    # 0b. Port 22 (Keenetic NDMS CLI) vs 222 (Entware OPKG) guard
    if ($Port -eq 22) {
      $switch222 = $false
      if (Test-TcpPort -TargetHost $HostName -TargetPort 222 -TimeoutMs 2000) {
        $switch222 = $true
      } elseif ($hasWeb) {
        if (-not $sshOpen) {
          $switch222 = $true
        } else {
          $p22Chk = Invoke-SshBatchCheck -TargetHost $HostName -TargetPort 22 -RemoteCmd 'echo __AEGIS_SSH_OK__ && [ -x /bin/ndmc ] && [ -d /opt/etc ]'
          if ($p22Chk.Status -ne 0) { $switch222 = $true }
        }
      }
      if ($switch222) {
        Write-Warn "Порт 22 — это системная консоль Keenetic CLI, а для Entware/OPKG используется порт 222. Переключаюсь на порт 222."
        $Port = 222
        Write-OutFileNoNewline -Path $OutPortFile -Value '222'
        $sshOpen = (-not $ForceOpkgInstall) -and (Test-TcpPort -TargetHost $HostName -TargetPort $Port -TimeoutMs 2500)
      }
    }

    Write-Info "[ШАГ 1/2] Проверка паролей и готовности роутера (до начала установки)..."

    # 0c. Router Web-Panel Password + read-only version & component pre-check
    $hasTtyOrPass = (-not [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable('AEGIS_NDM_PASS'))) `
      -or ([Environment]::GetEnvironmentVariable('AEGIS_VERIFY_PROMPT_STDIN') -eq '1') `
      -or (-not [Console]::IsInputRedirected)
    $needWeb = (-not $sshOpen) -or $ForceOpkgInstall -or ($hasWeb -and $hasTtyOrPass)
    if ($needWeb) {
      if (-not $hasWeb) {
        if (-not [string]::IsNullOrWhiteSpace($envBase0)) {
          $ndmBase = $envBase0.Trim().TrimEnd('/')
          $ndmTls = if ($ndmBase.ToLowerInvariant().StartsWith('https://')) { @('-k') } else { @() }
        } elseif (-not (Try-DiscoverNdmHost -TargetHost $HostName)) {
          Fail-Bootstrap "Веб-API роутера (${HostName}) не отвечает (не найден заголовок X-NDM-Challenge). Проверьте адрес роутера и доступность веб-панели."
        }
      }
      Invoke-NdmInteractiveLogin
      $webAuthed = $true
      $verState = Get-VersionState
      if ($null -eq $verState) {
        Fail-Bootstrap "Не удалось получить /rci/show/version от веб-API роутера."
      }
      $modelLabel = if ($verState.Model) { $verState.Model } else { 'Keenetic/Netcraze' }
      Write-Info "Роутер: $modelLabel, NDMS $($verState.Release), arch=$($verState.Arch)."
      Assert-NdmsVersionSupported -Release $verState.Release
      if (Ensure-FirmwareComponents -VerState $verState) {
        $sshOpen = (-not $ForceOpkgInstall) -and (Test-TcpPort -TargetHost $HostName -TargetPort $Port -TimeoutMs 2500)
      }
    }

    if (-not $ForceOpkgInstall -and $sshOpen) {
      Resolve-ChangedKnownHost -TargetHost $HostName -TargetPort $Port
      Invoke-Stage0OpkgSshVerify -FreshEntware $false
      exit 0
    }
  }

  # -------------------------------------------------------------------------
  # Step B — NDM Web-API /auth Discovery & Login (when not already authenticated in Stage 0c)
  # -------------------------------------------------------------------------
  if (-not $webAuthed) {
    Write-Info "SSH Entware (${HostName}:${Port}) не отвечает — подключаюсь к веб-API роутера (${HostName}) для запуска/установки OPKG..."

    $envBase = [Environment]::GetEnvironmentVariable('AEGIS_NDM_BASE_URL')
    if (-not [string]::IsNullOrWhiteSpace($envBase)) {
      $ndmBase = $envBase.Trim().TrimEnd('/')
      if ($ndmBase.ToLowerInvariant().StartsWith('https://')) { $ndmTls = @('-k') } else { $ndmTls = @() }
    } else {
      if (-not (Try-DiscoverNdmHost -TargetHost $HostName)) {
        Fail-Bootstrap "Веб-API роутера (${HostName}) не отвечает (не найден заголовок X-NDM-Challenge). Проверьте адрес роутера и доступность веб-панели."
      }
    }

    Invoke-NdmInteractiveLogin

    # Step C — Architecture & Firmware Components
    $verState = Get-VersionState
    if ($null -eq $verState) {
      Fail-Bootstrap "Не удалось получить /rci/show/version от веб-API роутера."
    }
    $modelLabel = if ($verState.Model) { $verState.Model } else { 'Keenetic/Netcraze' }
    Write-Info "Роутер: $modelLabel, NDMS $($verState.Release), arch=$($verState.Arch)."
    Assert-NdmsVersionSupported -Release $verState.Release
    [void](Ensure-FirmwareComponents -VerState $verState)
  }

  $tarName = ''
  $tarUrl = ''
  switch ($verState.Arch) {
    'aarch64' {
      $tarName = 'aarch64-installer.tar.gz'
      $tarUrl = 'https://bin.entware.net/aarch64-k3.10/installer/aarch64-installer.tar.gz'
    }
    'mipsel' {
      $tarName = 'mipsel-installer.tar.gz'
      $tarUrl = 'https://bin.entware.net/mipselsf-k3.4/installer/mipsel-installer.tar.gz'
    }
    'mips' {
      $tarName = 'mips-installer.tar.gz'
      $tarUrl = 'https://bin.entware.net/mipssf-k3.4/installer/mips-installer.tar.gz'
    }
    default {
      Fail-Bootstrap "Неподдерживаемая архитектура роутера для автоустановки Entware: $($verState.Arch)."
    }
  }
  $urlOverride = [Environment]::GetEnvironmentVariable('AEGIS_ENTWARE_URL_OVERRIDE')
  if (-not [string]::IsNullOrWhiteSpace($urlOverride)) {
    $tarUrl = $urlOverride.Trim()
  }
  if ([string]::IsNullOrEmpty($tarUrl) -or ($tarUrl -match '[\s\x00-\x1F\x7F]')) {
    Fail-Bootstrap "Некорректный URL архива Entware (запрещены пробелы и управляющие символы)."
  }
  if ($tarUrl -notmatch '^(https://|http://(127\.0\.0\.1|localhost)([:/]|$))') {
    Fail-Bootstrap "Неподдерживаемая схема URL архива Entware (требуется https://): $tarUrl"
  }

  # -------------------------------------------------------------------------
  # Step D — Smart Volume Selection (GET /rci/ls + GET /rci/opkg)
  # -------------------------------------------------------------------------
  $lsObj = Invoke-RciGetJson -Path '/rci/ls' -OutFile (Join-Path $td 'ls.json')
  if ($null -eq $lsObj) {
    Fail-Bootstrap "Не удалось получить список разделов /rci/ls."
  }

  $cfgDisk = ''
  $opkgObj = Invoke-RciGetJson -Path '/rci/opkg' -OutFile (Join-Path $td 'opkg.json')
  if ($null -ne $opkgObj) {
    $dProp = Get-Prop $opkgObj 'disk'
    if ($dProp -is [string]) {
      $cfgDisk = $dProp
    } elseif ($null -ne $dProp) {
      $cfgDisk = [string](Get-Prop $dProp 'name')
    }
  }

  $volSel = Select-OpkgVolume -LsObj $lsObj -ReqDisk $Disk -CfgDisk $cfgDisk
  switch ($volSel.Status) {
    'OK' {
      $selDisk = [string]$volSel.Disk
      $ftpVol = [string]$volSel.FtpVol
      $selMb = [Math]::Round(([double]$volSel.Free) / 1048576.0)
      Write-Ok "Выбран раздел для OPKG: $selDisk ($($volSel.Fstype), свободно ${selMb} МБ)."
    }
    'ERR_REQ_MISSING' {
      Fail-Bootstrap "Указанный раздел -Disk $($volSel.Disk) не найден в /rci/ls."
    }
    'ERR_REQ_INVALID' {
      $invMb = [Math]::Round(([double]$volSel.Free) / 1048576.0)
      Fail-Bootstrap "Раздел $($volSel.Vol) не подходит для OPKG (ФС=$($volSel.Fstype), mounted=$($volSel.Mounted), свободно ${invMb} МБ; требуется ext4/ext3/ext2 >= 100 МБ или ubifs >= 90 МБ)."
    }
    default {
      if (-not [string]::IsNullOrEmpty($volSel.BadFs)) {
        Fail-Bootstrap "Найден USB-накопитель с неподдерживаемой ФС ($($volSel.BadFs)), а встроенной памяти storage: недостаточно (< 90 МБ). Отформатируйте USB-диск в ext4 (>= 100 МБ) и повторите запуск."
      }
      Fail-Bootstrap "Не найден подходящий раздел для OPKG: подключите USB-накопитель с разделом ext4 (>= 100 МБ) или освободите встроенную память storage: (>= 90 МБ)."
    }
  }

  # -------------------------------------------------------------------------
  # Step E — Sub-branch B1 (Fast Re-Attach) vs Sub-branch B2 (Fresh Install)
  # -------------------------------------------------------------------------
  $initdRes = Invoke-RciParseOne -Cmd "ls $selDisk/etc/init.d" -OutFile (Join-Path $td 'ls_initd.json')
  if (-not $ForceOpkgInstall `
      -and (Test-RciLsHasEntry -ParsedJson $initdRes.Data -EntryName 'rc.unslung') `
      -and (Test-RciLsHasEntry -ParsedJson $initdRes.Data -EntryName 'S51dropbear') `
      -and -not (Test-RciLsHasEntry -ParsedJson $initdRes.Data -EntryName 'doinstall')) {
    Write-Info "На разделе $selDisk уже найден установленный Entware — подключаю раздел без перезаписи данных..."
    $dEsc = Escape-JsonString $selDisk
    $reBody = '[{"parse":"opkg disk ' + $dEsc + '/"},{"parse":"opkg initrc /opt/etc/init.d/rc.unslung"},{"parse":"system configuration save"}]'
    $reRes = Invoke-RciPostJson -Path '/rci/' -BodyJson $reBody -OutFile (Join-Path $td 'reattach.json')
    if (-not $reRes.Ok) {
      Fail-Bootstrap "Не удалось подключить раздел $selDisk для OPKG через /rci/."
    }

    $rwMax = Get-EnvInt 'AEGIS_REATTACH_WAIT' 20
    $rwStep = Get-EnvInt 'AEGIS_REATTACH_STEP' 2
    $rwStart = [DateTime]::UtcNow
    while ($true) {
      if (Test-TcpPort -TargetHost $HostName -TargetPort $Port -TimeoutMs 2500) {
        Resolve-ChangedKnownHost -TargetHost $HostName -TargetPort $Port
        Write-Ok "Entware (OPKG) запущен на ${HostName}:${Port}."
        if ($VerifyAuth) {
          Invoke-Stage0OpkgSshVerify -FreshEntware $false
        }
        exit 0
      }
      if (([DateTime]::UtcNow - $rwStart).TotalSeconds -ge $rwMax) { break }
      Start-Sleep -Seconds $rwStep
    }
    Write-Warn "Существующий Entware не поднял SSH — выполняю чистую установку через install/..."
  }

  # Sub-branch B2 — Fresh Entware Deployment
  [void](Invoke-RciParseOne -Cmd "mkdir $selDisk/install" -OutFile (Join-Path $td 'mkdir_inst.json'))

  $tarFile = Join-Path $td $tarName
  $script:TarReady = $false
  function Ensure-ValidatedTarball {
    if ($script:TarReady) { return }
    Write-Info "Скачиваю архив Entware ($tarName)..."
    $dlArgs = @()
    if ($tarUrl -match '^http://(127\.0\.0\.1|localhost)') {
      $dlArgs = @('--noproxy', '*', '-fsSL', '--max-time', '120', '-o', $tarFile, $tarUrl)
    } else {
      $dlArgs = @('-fsSL', '--proto', '=https', '--tlsv1.2', '--max-time', '120', '-o', $tarFile, $tarUrl)
    }
    & $curlBin @dlArgs 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $tarFile)) {
      Fail-Bootstrap "Не удалось скачать архив Entware ($tarUrl)."
    }

    $minTar = Get-EnvInt -Name 'AEGIS_MIN_TAR_BYTES' -Default 1000000 -Min 0
    $tarLen = (Get-Item -LiteralPath $tarFile).Length
    if ($tarLen -lt $minTar -or $tarLen -gt 25000000) {
      Fail-Bootstrap "Некорректный размер архива ${tarName}: $tarLen байт (ожидалось ${minTar}..25000000)."
    }
    if (-not (Test-TarGzContents -TarGzPath $tarFile)) {
      Fail-Bootstrap "Архив $tarName повреждён или не содержит etc/init.d/doinstall и bin/install."
    }
    $script:TarReady = $true
  }

  $b2Triggered = $false
  $ftpPort = Get-EnvInt 'AEGIS_FTP_PORT' 21
  $skipFtp = ([Environment]::GetEnvironmentVariable('AEGIS_SKIP_FTP') -eq '1')
  $skipSmb = ([Environment]::GetEnvironmentVariable('AEGIS_SKIP_SMB') -eq '1')

  # Delivery 1a — FTP upload into <DISK>/install/ (using temp curl -K config, never password on argv)
  if ($selDisk -ne 'storage:' -and -not $skipFtp -and -not [string]::IsNullOrEmpty($ftpVol)) {
    $ftpCfg = Join-Path $td 'ftp.cfg'
    $ftpUserEsc = (Escape-JsonString $ndmLogin) + ':' + (Escape-JsonString $ndmPass)
    [IO.File]::WriteAllText($ftpCfg, ('user = "' + $ftpUserEsc + '"' + "`n"), $script:Utf8NoBom)
    try {
      $probeArgs = @('--noproxy', '*', '-fsS', '-I', '-K', $ftpCfg, '--connect-timeout', '3', '--max-time', '6', "ftp://${urlHost}:${ftpPort}/")
      & $curlBin @probeArgs 2>$null | Out-Null
      if ($LASTEXITCODE -eq 0) {
        Write-Info "FTP роутера доступен — подготавливаю архив Entware ($tarName)..."
        Ensure-ValidatedTarball

        Write-Info "Загружаю $tarName на $selDisk/install/ по FTP..."
        $upArgs = @('--noproxy', '*', '-fsS', '-K', $ftpCfg, '--ftp-create-dirs', '--max-time', '60', '-T', $tarFile, "ftp://${urlHost}:${ftpPort}/${ftpVol}/install/${tarName}")
        & $curlBin @upArgs 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) {
          $lsInst = Invoke-RciParseOne -Cmd "ls $selDisk/install" -OutFile (Join-Path $td 'ls_inst.json')
          if (Test-RciLsHasEntry -ParsedJson $lsInst.Data -EntryName $tarName) {
            Write-Ok "Архив $tarName загружен и подтверждён в $selDisk/install/."
            [void](Invoke-RciParseOne -Cmd 'no opkg disk' -OutFile (Join-Path $td 'no_disk.json'))
            Start-Sleep -Seconds 1
            $setRes = Invoke-RciParseOne -Cmd "opkg disk $selDisk/" -OutFile (Join-Path $td 'set_disk.json')
            if (-not $setRes.Ok) { Fail-Bootstrap "Не удалось запустить распаковку Entware (opkg disk $selDisk/)." }
            $b2Triggered = $true
          } else {
            Write-Warn "Файл $tarName не обнаружен в $selDisk/install/ после FTP — пробую альтернативную доставку."
          }
        } else {
          Write-Warn "Не удалось загрузить архив по FTP — пробую альтернативную доставку."
        }
      }
    } finally {
      if (Test-Path -LiteralPath $ftpCfg) {
        [IO.File]::WriteAllText($ftpCfg, '', $script:Utf8NoBom)
      }
    }
  }

  # Delivery 1b — Windows SMB share fallback (\\<HostName>\<Vol>\install\)
  if (-not $b2Triggered -and $selDisk -ne 'storage:' -and -not $skipSmb -and -not [string]::IsNullOrEmpty($ftpVol) `
      -and -not (Test-IsUnix) -and (Test-TcpPort -TargetHost $HostName -TargetPort 445 -TimeoutMs 1000)) {
    $smbShare = "\\$HostName\$ftpVol"
    try {
      if ([IO.Directory]::Exists($smbShare)) {
        Ensure-ValidatedTarball
        $smbInst = Join-Path $smbShare 'install'
        if (-not [IO.Directory]::Exists($smbInst)) {
          [void][IO.Directory]::CreateDirectory($smbInst)
        }
        Write-Info "Загружаю $tarName на $smbInst по SMB..."
        Copy-Item -LiteralPath $tarFile -Destination (Join-Path $smbInst $tarName) -Force
        $lsInst = Invoke-RciParseOne -Cmd "ls $selDisk/install" -OutFile (Join-Path $td 'ls_inst.json')
        if (Test-RciLsHasEntry -ParsedJson $lsInst.Data -EntryName $tarName) {
          Write-Ok "Архив $tarName загружен по SMB и подтверждён в $selDisk/install/."
          [void](Invoke-RciParseOne -Cmd 'no opkg disk' -OutFile (Join-Path $td 'no_disk.json'))
          Start-Sleep -Seconds 1
          $setRes = Invoke-RciParseOne -Cmd "opkg disk $selDisk/" -OutFile (Join-Path $td 'set_disk.json')
          if (-not $setRes.Ok) { Fail-Bootstrap "Не удалось запустить распаковку Entware (opkg disk $selDisk/)." }
          $b2Triggered = $true
        }
      }
    } catch {
      if ($script:FailReported) { throw }
      Write-Warn "SMB-доставка недоступна — перехожу на онлайн-установку NDMS."
    }
  }

  # Delivery 2 — Native NDMS Online URL Install over HTTP /rci/
  if (-not $b2Triggered) {
    Write-Info "Запускаю установку Entware на $selDisk/ силами NDMS ($tarName)..."
    [void](Invoke-RciParseOne -Cmd 'no opkg disk' -OutFile (Join-Path $td 'no_disk.json'))
    Start-Sleep -Seconds 1
    $setRes = Invoke-RciParseOne -Cmd "opkg disk $selDisk/ $tarUrl" -OutFile (Join-Path $td 'set_disk.json')
    if (-not $setRes.Ok) {
      Fail-Bootstrap "Не удалось запустить онлайн-установку Entware (opkg disk $selDisk/ $tarUrl)."
    }
  }

  # Readiness Poll (up to AEGIS_INSTALL_TIMEOUT, default 150s, 3s step, wall-clock bounded)
  $instMax = Get-EnvInt 'AEGIS_INSTALL_TIMEOUT' 150
  $instStep = Get-EnvInt 'AEGIS_INSTALL_POLL_STEP' 3
  $instStart = [DateTime]::UtcNow
  $instReady = $false

  Write-Info "Ожидаю завершения распаковки Entware и запуска SSH на ${HostName}:${Port} (до ${instMax}с)..."
  while ($true) {
    Show-RouterLogProgress
    $pollRes = Invoke-RciParseOne -Cmd "ls $selDisk/etc/init.d" -OutFile (Join-Path $td 'ls_poll.json')
    if ($pollRes.Ok `
        -and (Test-RciLsHasEntry -ParsedJson $pollRes.Data -EntryName 'rc.unslung') `
        -and (Test-RciLsHasEntry -ParsedJson $pollRes.Data -EntryName 'S51dropbear') `
        -and -not (Test-RciLsHasEntry -ParsedJson $pollRes.Data -EntryName 'doinstall') `
        -and (Test-TcpPort -TargetHost $HostName -TargetPort $Port -TimeoutMs 2500)) {
      $instReady = $true
      break
    }
    if (([DateTime]::UtcNow - $instStart).TotalSeconds -ge $instMax) { break }
    Start-Sleep -Seconds $instStep
  }

  if (-not $instReady) {
    Fail-Bootstrap "Истёк таймаут ожидания установки Entware (${instMax}с). Проверьте системный журнал роутера и повторите попытку."
  }

  $saveBody = '[{"parse":"opkg initrc /opt/etc/init.d/rc.unslung"},{"parse":"system configuration save"}]'
  $saveRes = Invoke-RciPostJson -Path '/rci/' -BodyJson $saveBody -OutFile (Join-Path $td 'save.json')
  if (-not $saveRes.Ok) {
    Write-Warn "Не удалось сохранить opkg initrc через /rci/ — проверьте настройки OPKG в веб-интерфейсе."
  }

  Clear-StaleKnownHost -TargetHost $HostName -TargetPort $Port
  Resolve-ChangedKnownHost -TargetHost $HostName -TargetPort $Port

  Write-Ok "Entware (OPKG) установлен и запущен на ${HostName}:${Port}! Пароль SSH для root по умолчанию: keenetic"
  if ($VerifyAuth) {
    Invoke-Stage0OpkgSshVerify -FreshEntware $true
  }
  exit 0
} catch {
  if (-not $script:FailReported) {
    Write-Fail $_.Exception.Message
  }
  exit 1
} finally {
  $ndmPass = ''
  $opkgPass = ''
  if (Test-Path -LiteralPath $td) {
    try {
      Get-ChildItem -LiteralPath $td -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try { [IO.File]::WriteAllBytes($_.FullName, [byte[]]@()) } catch {}
        try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } catch {}
      }
      Remove-Item -LiteralPath $td -Recurse -Force -ErrorAction SilentlyContinue
    } catch {}
  }
}
