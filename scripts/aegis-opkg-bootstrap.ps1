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
  [switch]$ForceOpkgInstall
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
  # Step A — SSH TCP Port Probe (Branch A: OPKG already running)
  # -------------------------------------------------------------------------
  if (-not $ForceOpkgInstall -and (Test-TcpPort -TargetHost $HostName -TargetPort $Port -TimeoutMs 2500)) {
    Resolve-ChangedKnownHost -TargetHost $HostName -TargetPort $Port
    exit 0
  }

  # -------------------------------------------------------------------------
  # Step B — NDM Web-API /auth Discovery & Login
  # -------------------------------------------------------------------------
  Write-Info "SSH Entware (${HostName}:${Port}) не отвечает — подключаюсь к веб-API роутера (${HostName}) для запуска/установки OPKG..."

  $envBase = [Environment]::GetEnvironmentVariable('AEGIS_NDM_BASE_URL')
  if (-not [string]::IsNullOrWhiteSpace($envBase)) {
    $ndmBase = $envBase.Trim().TrimEnd('/')
    if ($ndmBase.ToLowerInvariant().StartsWith('https://')) { $ndmTls = @('-k') } else { $ndmTls = @() }
  } else {
    if (Invoke-NdmProbeBase -BaseUrl "http://$urlHost" -TlsArgs @()) {
      $ndmBase = "http://$urlHost"
      $ndmTls = @()
    } elseif (Invoke-NdmProbeBase -BaseUrl "https://$urlHost" -TlsArgs @('-k')) {
      $ndmBase = "https://$urlHost"
      $ndmTls = @('-k')
    } elseif (Invoke-NdmProbeBase -BaseUrl "https://${urlHost}:8443" -TlsArgs @('-k')) {
      $ndmBase = "https://${urlHost}:8443"
      $ndmTls = @('-k')
    } else {
      Fail-Bootstrap "Веб-API роутера (${HostName}) не отвечает (не найден заголовок X-NDM-Challenge). Проверьте адрес роутера и доступность веб-панели."
    }
  }

  $envLogin = [Environment]::GetEnvironmentVariable('AEGIS_NDM_LOGIN')
  $envPass = [Environment]::GetEnvironmentVariable('AEGIS_NDM_PASS')
  $useEnvCreds = (-not [string]::IsNullOrEmpty($envLogin) -and -not [string]::IsNullOrEmpty($envPass))
  $maxTries = if ($useEnvCreds) { 1 } else { 2 }
  if ($useEnvCreds) {
    $ndmLogin = $envLogin
    $ndmPass = $envPass
  }

  $authed = $false
  for ($try = 1; $try -le $maxTries; $try++) {
    if (-not $useEnvCreds) {
      $defLogin = if (-not [string]::IsNullOrEmpty($ndmLogin)) { $ndmLogin } elseif (-not [string]::IsNullOrEmpty($envLogin)) { $envLogin } else { 'admin' }
      $inLogin = Read-Host "Логин веб-панели роутера [$defLogin]"
      $ndmLogin = if ([string]::IsNullOrEmpty($inLogin)) { $defLogin } else { $inLogin }
      $secPass = Read-Host "Пароль веб-панели роутера ($ndmLogin@$HostName)" -AsSecureString
      $ndmPass = Read-PlainFromSecureString $secPass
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
      Fail-Bootstrap "Веб-API роутера ($ndmBase/auth) не вернул корректный X-NDM-Challenge."
    }
  }
  if (-not $authed) {
    Fail-Bootstrap "Не удалось авторизоваться в веб-API роутера."
  }
  Write-Ok "Подключение к веб-API роутера ($ndmBase) выполнено."

  # -------------------------------------------------------------------------
  # Step C — Architecture & Firmware Components
  # -------------------------------------------------------------------------
  $verState = Get-VersionState
  if ($null -eq $verState) {
    Fail-Bootstrap "Не удалось получить /rci/show/version от веб-API роутера."
  }
  $modelLabel = if ($verState.Model) { $verState.Model } else { 'Keenetic/Netcraze' }
  Write-Info "Роутер: $modelLabel, NDMS $($verState.Release), arch=$($verState.Arch)."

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

  if ($verState.Missing.Length -gt 0) {
    $missStr = $verState.Missing -join ', '
    Write-Warn "Отсутствуют компоненты прошивки: $missStr."
    $autoComp = ([Environment]::GetEnvironmentVariable('AEGIS_AUTO_COMPONENTS') -eq '1')
    $doInstallComps = $autoComp
    if (-not $autoComp) {
      $ans = ''
      try {
        $ans = Read-Host "Установить недостающие компоненты ($missStr) через веб-API роутера (потребуется перезагрузка)? [y/N]"
      } catch {
        $ans = ''
      }
      if ($ans -match '^(y|yes|д|да)$') { $doInstallComps = $true }
    }

    if (-not $doInstallComps) {
      Write-Fail "Требуются компоненты прошивки: $missStr."
      Write-Info "Установите их в веб-интерфейсе роутера: Управление -> Общие настройки -> Изменить набор компонентов -> Поддержка открытых пакетов (OPKG) + Модули ядра подсистемы Netfilter"
      exit 1
    }

    $parts = New-Object Collections.Generic.List[string]
    foreach ($mc in $verState.Missing) {
      [void]$parts.Add('{"parse":"components install ' + (Escape-JsonString $mc) + '"}')
    }
    [void]$parts.Add('{"parse":"components commit"}')
    $compBody = '[' + ($parts -join ',') + ']'

    Write-Info "Отправляю запрос на установку компонентов ($missStr) и перезагрузку роутера..."
    $compRes = Invoke-RciPostJson -Path '/rci/' -BodyJson $compBody -OutFile (Join-Path $td 'comp.json')
    if (-not $compRes.Ok) {
      Fail-Bootstrap "Не удалось запустить установку компонентов через /rci/."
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
      Write-Fail "Компоненты ($missStr) не появились за ${rebMax}с."
      Write-Info "Установите компоненты вручную: Управление -> Общие настройки -> Изменить набор компонентов -> Поддержка открытых пакетов (OPKG) + Модули ядра подсистемы Netfilter"
      exit 1
    }
    Write-Ok "Компоненты прошивки (opkg, opkg-kmod-netfilter) установлены."
  } else {
    Write-Ok "Компоненты прошивки opkg и opkg-kmod-netfilter установлены."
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
  exit 0
} catch {
  if (-not $script:FailReported) {
    Write-Fail $_.Exception.Message
  }
  exit 1
} finally {
  $ndmPass = ''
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
