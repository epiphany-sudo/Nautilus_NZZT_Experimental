#Requires -RunAsAdministrator
param(
    [switch]$AutoRun,
    [string]$ScriptVersion      = "",
    [ValidateSet("", "1", "2", "3")]
    [string]$IsoSourceChoice    = "",
    [string]$Workspace          = "C:\NautilusBuilder",
    [string]$IsoPath            = "",
    [string]$FinalISO           = "",
    [string]$WimIndex           = "1",
    [ValidateSet("1", "2")]
    [string]$CompressionChoice  = "1",
    [switch]$InjectDrivers,
    [string]$DriverFolder       = "",
    [switch]$AllowUnsignedDrivers,
    [switch]$NetFx3,
    [switch]$HardwareBypass,
    [switch]$SkipCompactWindowsRE,
    [switch]$AutoUpdate,
    [switch]$IncludePreview,
    [switch]$AllowWindows10ESU,
    [switch]$NoCustomWallpaper,
    [switch]$NoVcRedist,
    [ValidateSet("0", "1", "2", "3")]
    [string]$BrowserChoice      = "1",
    [switch]$KeepWorkspace
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
# ==============================================================================
# Channel Profile
# ==============================================================================
$script:ChannelName      = "Experimental"
$script:DefaultVersion   = "2.1.0-Experimental"
$script:DefaultIsoSource = "1"
$script:DefaultFinalIso  = "C:\Nautilus_Experimental.iso"
$script:UupSearchQuery   = "26300"
$script:UupBuildRegex    = "^26300\."
$script:UupAllowInsider  = $true
$script:UupOptionLabel   = "Auto-fetch Windows 11 26H2 Build 26300.xxxxx via UUP dump (via aria2c)"
$script:UupSummaryLabel  = "UUPdump (Windows 11 26H2 Build 26300.xxxxx)"

$script:IsAutoRun = [bool]$AutoRun

# ==============================================================================
# PastelPink Nautilus Bombs
# ==============================================================================
$script:ESC         = [char]27
$script:Pink        = "$script:ESC[38;2;255;183;197m" # #FFB7C5
$script:Lav         = "$script:ESC[38;2;203;166;247m" # #CBA6F7
$script:Mint        = "$script:ESC[38;2;166;227;161m" # #A6E3A1
$script:Peach       = "$script:ESC[38;2;250;179;135m" # #FAB387
$script:Rose        = "$script:ESC[38;2;243;139;168m" # #F38BA8
$script:Muted       = "$script:ESC[38;2;147;153;178m" # #9399B2
$script:White       = "$script:ESC[38;2;235;238;245m" # #EBEEF5
$script:Reset       = "$script:ESC[0m"
$script:TotalPhases = 15

# Runtime Unicode glyphs (strictly 7-bit ASCII source for PowerShell 5.1 BOM safety)
$script:cDot        = [char]0x00B7
$script:cSub        = [char]0x25B8
$script:cArrow      = [char]0x203A
$script:cOk         = [char]0x2713
$script:cErr        = [char]0x2717
$script:cTL         = [char]0x256D
$script:cTR         = [char]0x256E
$script:cBL         = [char]0x2570
$script:cBR         = [char]0x256F
$script:cH          = [char]0x2500
$script:cV          = [char]0x2502
$script:cLM         = [char]0x251C
$script:cRM         = [char]0x2524

function Write-Banner([string]$Label = "Stable") {
    $inner = "  PastelPink Nautilus ($Label)  $script:cDot  Windows 10/11 & LTSC ISO  "
    $line  = ([string]$script:cH) * $inner.Length
    Write-Host ""
    Write-Host "$script:Pink  $script:cTL$line$script:cTR$script:Reset"
    Write-Host "$script:Pink  $script:cV$inner$script:cV$script:Reset"
    Write-Host "$script:Pink  $script:cBL$line$script:cBR$script:Reset"
    Write-Host ""
}

function Write-Phase([int]$Step, [string]$Title) {
    $tag = "{0:D2}/{1:D2}" -f $Step, $script:TotalPhases
    Write-Host ""
    Write-Host "$script:Pink[$tag]$script:Reset $script:Lav$Title$script:Reset"
}

# Unified crisp white body text across Info, Sub, and Ok lines; glyph color indicates hierarchy
function Write-StepInfo([string]$Msg) { Write-Host "  $script:Muted$script:cDot$script:Reset $script:White$Msg$script:Reset" }
function Write-StepSub([string]$Msg)  { Write-Host "  $script:Lav$script:cSub$script:Reset $script:White$Msg$script:Reset" }
function Write-StepOk([string]$Msg)   { Write-Host "  $script:Mint$script:cOk$script:Reset $script:White$Msg$script:Reset" }
function Write-StepWarn([string]$Msg) { Write-Host "  $script:Peach!$script:Reset $script:Peach$Msg$script:Reset" }
function Write-StepErr([string]$Msg)  { Write-Host "  $script:Rose$script:cErr$script:Reset $script:Rose$Msg$script:Reset" }

function Read-Input([string]$Label, [string]$Default = "") {
    if ($script:IsAutoRun) { return $Default }
    $suffix = if ($Default) { " $script:Muted(Default: $Default)$script:Reset" } else { "" }
    Write-Host "$script:Pink$script:cArrow$script:Reset $script:White$Label$script:Reset${suffix}: " -NoNewline
    $val = Read-Host
    if ([string]::IsNullOrWhiteSpace($val)) { return $Default }
    return $val.Trim().Trim('"')
}

function Test-IsSubPath([string]$CandidatePath, [string]$BasePath) {
    $fullBase = [System.IO.Path]::GetFullPath($BasePath).TrimEnd('\')
    $fullCand = [System.IO.Path]::GetFullPath($CandidatePath).TrimEnd('\')
    return ($fullCand.Equals($fullBase, [System.StringComparison]::OrdinalIgnoreCase) -or
            $fullCand.StartsWith("$fullBase\", [System.StringComparison]::OrdinalIgnoreCase))
}

# ==============================================================================
# Console, Registry, Privilege & Tool Helpers
# ==============================================================================
function Set-ConsoleQuickEdit([bool]$Enable) {
    # Prevent accidental freeze when clicking inside a legacy PowerShell window
    $Definition = @"
    using System;
    using System.Runtime.InteropServices;
    public class ConsoleModeHelper {
        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern IntPtr GetStdHandle(int nStdHandle);
        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
    }
"@
    try {
        if (-not ([System.Management.Automation.PSTypeName]'ConsoleModeHelper').Type) {
            Add-Type -TypeDefinition $Definition
        }
        $handle = [ConsoleModeHelper]::GetStdHandle(-10)
        [uint32]$mode = 0
        if ([ConsoleModeHelper]::GetConsoleMode($handle, [ref]$mode)) {
            $quickEditFlag = [uint32]0x0040
            $extendedFlag  = [uint32]0x0080
            $newMode = if ($Enable) {
                ($mode -bor $quickEditFlag -bor $extendedFlag)
            } else {
                (($mode -band (-bnot $quickEditFlag)) -bor $extendedFlag)
            }
            [void][ConsoleModeHelper]::SetConsoleMode($handle, $newMode)
        }
    } catch {
        # Ignore when running in a non-interactive or redirected host
    }
}

function Ensure-HiveUnloaded([string]$HiveName) {
    $maxRetry = 5
    for ($i = 0; $i -lt $maxRetry; $i++) {
        reg query "HKLM\$HiveName" 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { return }
        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
        Start-Sleep -Milliseconds 500
        reg unload "HKLM\$HiveName" 2>$null | Out-Null
    }
    reg query "HKLM\$HiveName" 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-StepWarn "Failed to unload HKLM\$HiveName after $maxRetry retries."
    }
}

function Set-RegistryValue([string]$Path, [string]$Name, [string]$Type, [string]$Data) {
    reg add "$Path" /v "$Name" /t "$Type" /d "$Data" /f 2>$null | Out-Null
}

function Remove-RegistryValue([string]$Path, [string]$Name = "") {
    if ([string]::IsNullOrWhiteSpace($Name)) {
        reg delete "$Path" /f 2>$null | Out-Null
    } else {
        reg delete "$Path" /v "$Name" /f 2>$null | Out-Null
    }
}

function Remove-PathForce([string]$TargetPath) {
    if (-not (Test-Path -LiteralPath $TargetPath)) { return $false }
    if ((Get-Item -LiteralPath $TargetPath -Force) -is [System.IO.DirectoryInfo]) {
        takeown.exe /F "$TargetPath" /R /A /D Y 2>$null | Out-Null
        icacls.exe "$TargetPath" /grant "*S-1-5-32-544:(F)" /T /C /Q 2>$null | Out-Null
    } else {
        attrib.exe -H -S -R "$TargetPath" 2>$null | Out-Null
        takeown.exe /F "$TargetPath" /A 2>$null | Out-Null
        icacls.exe "$TargetPath" /grant "*S-1-5-32-544:(F)" /C /Q 2>$null | Out-Null
    }
    Remove-Item -LiteralPath $TargetPath -Recurse -Force -ErrorAction SilentlyContinue
    return (-not (Test-Path -LiteralPath $TargetPath))
}

function Enable-ProcessPrivileges {
    $Definition = @"
    using System;
    using System.Runtime.InteropServices;
    public class TokenManipulator {
        [DllImport("advapi32.dll", ExactSpelling = true, SetLastError = true)]
        internal static extern bool AdjustTokenPrivileges(IntPtr htok, bool disall, ref TokPriv1Luid newst, int len, IntPtr prev, IntPtr relen);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        internal static extern IntPtr GetCurrentProcess();
        [DllImport("advapi32.dll", ExactSpelling = true, SetLastError = true)]
        internal static extern bool OpenProcessToken(IntPtr h, int acc, ref IntPtr phtok);
        [DllImport("advapi32.dll", SetLastError = true)]
        internal static extern bool LookupPrivilegeValue(string host, string name, ref long pluid);
        [StructLayout(LayoutKind.Sequential, Pack = 1)]
        internal struct TokPriv1Luid { public int Count; public long Luid; public int Attr; }
        public static void AddPrivilege(string privilege) {
            IntPtr hproc = GetCurrentProcess();
            IntPtr htok = IntPtr.Zero;
            OpenProcessToken(hproc, 0x0028, ref htok);
            TokPriv1Luid tp = new TokPriv1Luid { Count = 1, Luid = 0, Attr = 0x00000002 };
            LookupPrivilegeValue(null, privilege, ref tp.Luid);
            AdjustTokenPrivileges(htok, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);
        }
    }
"@
    if (-not ([System.Management.Automation.PSTypeName]'TokenManipulator').Type) {
        Add-Type -TypeDefinition $Definition
    }
    [TokenManipulator]::AddPrivilege("SeTakeOwnershipPrivilege")
    [TokenManipulator]::AddPrivilege("SeRestorePrivilege")
    [TokenManipulator]::AddPrivilege("SeBackupPrivilege")
}

function Get-FileVersionObj([string]$FilePath) {
    if (-not (Test-Path -LiteralPath $FilePath)) { return (New-Object System.Version(0, 0, 0, 0)) }
    $vi = (Get-Item -LiteralPath $FilePath).VersionInfo
    return (New-Object System.Version($vi.FileMajorPart, $vi.FileMinorPart, $vi.FileBuildPart, $vi.FilePrivatePart))
}

function Get-BestDismPath {
    $adkCandidates = @(
        "$env:ProgramFiles\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\DISM\dism.exe",
        "${env:ProgramFiles(x86)}\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\DISM\dism.exe"
    )
    $sysDism = "$env:SystemRoot\System32\dism.exe"
    $best    = $sysDism
    $bestVer = Get-FileVersionObj $sysDism

    foreach ($cand in $adkCandidates) {
        if (Test-Path -LiteralPath $cand) {
            $ver = Get-FileVersionObj $cand
            if ($ver -gt $bestVer) {
                $best    = $cand
                $bestVer = $ver
            }
        }
    }
    return $best
}

function Get-HostBuildNumber {
    try {
        $prop = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction Stop
        if ($prop.CurrentBuild) { return [int]$prop.CurrentBuild }
    } catch {}
    return [Environment]::OSVersion.Version.Build
}

# ==============================================================================
# Automated ISO Helpers (UUPdump & Microsoft Official)
# ==============================================================================
function Test-IsZipArchive([string]$FilePath) {
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) { return $false }
    if ((Get-Item -LiteralPath $FilePath).Length -lt 4) { return $false }
    $fs = [System.IO.File]::OpenRead($FilePath)
    try {
        $sig = New-Object byte[] 2
        [void]$fs.Read($sig, 0, 2)
        return ($sig[0] -eq 0x50 -and $sig[1] -eq 0x4B) # "PK"
    } finally {
        $fs.Close()
        $fs.Dispose()
    }
}

function Invoke-DownloadFileRobust {
    param(
        [string]$Url,
        [string]$DestinationPath,
        [long]$MinBytes = 1048576,
        [int]$TimeoutSec = 600,
        [string]$PostBody = ""
    )
    $tmpPath = "$DestinationPath.tmp"
    if (Test-Path -LiteralPath $tmpPath) { Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue }

    $ok = $false
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        $curlArgs = @("-sS", "-L", "--fail", "--retry", "3", "--retry-delay", "5", "--connect-timeout", "30", "-A", "Mozilla/5.0")
        if (-not [string]::IsNullOrWhiteSpace($PostBody)) {
            $curlArgs += @("-X", "POST", "-H", "Content-Type: application/x-www-form-urlencoded", "-d", $PostBody)
        }
        $curlArgs += @("-o", $tmpPath, $Url)
        & curl.exe @curlArgs 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $tmpPath) -and ((Get-Item -LiteralPath $tmpPath).Length -ge $MinBytes)) {
            $ok = $true
        }
    }
    if (-not $ok) {
        if (Test-Path -LiteralPath $tmpPath) { Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue }
        $origProg = $ProgressPreference
        $ProgressPreference = 'SilentlyContinue'
        try {
            if (-not [string]::IsNullOrWhiteSpace($PostBody)) {
                Invoke-WebRequest -Uri $Url -Method Post -Body $PostBody -ContentType "application/x-www-form-urlencoded" `
                    -UserAgent "Mozilla/5.0" -OutFile $tmpPath -UseBasicParsing -TimeoutSec $TimeoutSec -ErrorAction Stop | Out-Null
            } elseif (Get-Command Start-BitsTransfer -ErrorAction SilentlyContinue) {
                Start-BitsTransfer -Source $Url -Destination $tmpPath -DisplayName "Nautilus ISO Download" -ErrorAction Stop | Out-Null
            } else {
                $wc = New-Object System.Net.WebClient
                $wc.Headers.Add("User-Agent", "Mozilla/5.0")
                $wc.DownloadFile($Url, $tmpPath)
            }
            if ((Test-Path -LiteralPath $tmpPath) -and ((Get-Item -LiteralPath $tmpPath).Length -ge $MinBytes)) {
                $ok = $true
            }
        } catch {
            Write-StepWarn "Download fallback error: $($_.Exception.Message)"
        } finally {
            $ProgressPreference = $origProg
        }
    }

    if ($ok) {
        Move-Item -LiteralPath $tmpPath -Destination $DestinationPath -Force
        return $true
    }
    if (Test-Path -LiteralPath $tmpPath) { Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue }
    return $false
}

function Invoke-FetchUupDumpIso {
    param(
        [string]$CacheRoot,
        [string]$SearchQuery  = "Windows 11 26H2",
        [string]$BuildRegex   = "",
        [bool]$AllowInsider   = $false,
        [string]$Language     = "en-us",
        [string]$Edition      = "professional"
    )
    Write-StepSub "Querying UUPdump API ($script:UupSummaryLabel)..."
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13

    $resp = $null
    try {
        $encodedQuery = [Uri]::EscapeDataString($SearchQuery)
        $apiUrl       = "https://api.uupdump.net/listid.php?search=$encodedQuery&sortByDate=1"
        $resp         = Invoke-RestMethod -Uri $apiUrl -Headers @{ "User-Agent" = "Mozilla/5.0" } -TimeoutSec 30 -ErrorAction Stop
    } catch {
        Write-StepErr "UUPdump API unreachable: $($_.Exception.Message)"
        return $null
    }

    $rawBuilds = $resp.response.builds
    $buildList = @()
    if ($rawBuilds -is [System.Collections.IEnumerable] -and $rawBuilds -isnot [string]) {
        $buildList = @($rawBuilds)
    } elseif ($null -ne $rawBuilds) {
        $buildList = @($rawBuilds.PSObject.Properties | ForEach-Object { $_.Value })
    }

    # Filter strictly by architecture, target build regex (26300.xxxxx for Experimental)
    $nonOsPattern = "OOBE Update|Dynamic Update|Cumulative Update|Servicing Stack|Setup|Safe OS|\.NET|Server|Feature on Demand|Language Pack|Malicious Software|Intelligence Update|Defender|Driver"
    $candidates = @(
        $buildList | Where-Object {
            $bNum   = [string]$_.build
            $bTitle = [string]$_.title
            $archOk = ($_.arch -eq "amd64")
            $baseOk = ($bTitle -match "Windows 11") -and ($bTitle -notmatch $nonOsPattern)
            $branchOk = if (-not [string]::IsNullOrWhiteSpace($BuildRegex)) {
                ($bNum -match $BuildRegex) -or ($bTitle -match "\($($BuildRegex.TrimStart('^'))\d+\)")
            } elseif (-not $AllowInsider) {
                ($bTitle -match "Windows 11.*26H2") -and
                ($bTitle -notmatch "Insider Preview|Canary|Dev Channel|Beta Channel|Release Preview")
            } else {
                $true
            }
            $archOk -and $baseOk -and $branchOk
        } | Sort-Object -Property created -Descending
    )

    if ($candidates.Count -eq 0) {
        Write-StepErr "No matching Windows 11 26H2 build found on UUPdump for query '$SearchQuery'."
        return $null
    }

    $selected     = $null
    $targetEd     = $Edition.ToLowerInvariant()
    $checkedCount = 0
    $apiErrors    = 0
    foreach ($cand in ($candidates | Select-Object -First 8)) {
        $checkedCount++
        try {
            $edUrl  = "https://api.uupdump.net/listeditions.php?lang=$Language&id=$($cand.uuid)"
            $edResp = Invoke-RestMethod -Uri $edUrl -Headers @{ "User-Agent" = "Mozilla/5.0" } -TimeoutSec 20 -ErrorAction Stop
            $edList = @()
            $rawEd  = $edResp.response.editionList
            if ($rawEd -is [System.Collections.IEnumerable] -and $rawEd -isnot [string]) {
                $edList = @($rawEd | ForEach-Object { ([string]$_).ToLowerInvariant() })
            } elseif ($null -ne $rawEd) {
                $edList = @($rawEd.PSObject.Properties | ForEach-Object { $_.Name.ToLowerInvariant() })
            }
            if ($edList -contains $targetEd) {
                $selected = $cand
                break
            }
        } catch {
            $apiErrors++
        }
        Start-Sleep -Milliseconds 350
    }
    if (-not $selected) {
        if ($apiErrors -eq $checkedCount) {
            $selected = $candidates[0]
        } else {
            Write-StepErr "No installable UUP build containing edition '$Edition' found for query '$SearchQuery'."
            return $null
        }
    }

    $uupId       = [string]$selected.uuid
    $uupTitle    = [string]$selected.title
    $uupBuildTag = ([string]$selected.build) -replace '[^0-9\.]', ''
    if ([string]::IsNullOrWhiteSpace($uupBuildTag)) { $uupBuildTag = $uupId.Substring(0, 8) }

    if (-not (Test-Path -LiteralPath $CacheRoot)) {
        New-Item -ItemType Directory -Force -Path $CacheRoot | Out-Null
    }
    $cachedIso = Join-Path $CacheRoot "UUP_Windows11_26H2_${uupBuildTag}_${Edition}_${Language}.iso"
    if ((Test-Path -LiteralPath $cachedIso) -and ((Get-Item -LiteralPath $cachedIso).Length -gt 3GB)) {
        $sizeGb = [Math]::Round((Get-Item -LiteralPath $cachedIso).Length / 1GB, 2)
        Write-StepOk "[Cache] Reusing compiled UUP ISO: $cachedIso ($sizeGb GB)"
        return $cachedIso
    }

    Write-StepOk "Matched UUP build: $uupTitle (Build $uupBuildTag)"
    $workDir = Join-Path $CacheRoot "UUPWork_$($uupId.Substring(0, 8))"
    if (Test-Path -LiteralPath $workDir) { Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Force -Path $workDir | Out-Null

    try {
        $zipPath = Join-Path $workDir "uup_converter.zip"
        $dlUrl   = "https://uupdump.net/get.php?id=$uupId&pack=$Language&edition=$Edition"
        Write-StepSub "Downloading UUP dump converter & aria2c package..."
        $gotZip  = Invoke-DownloadFileRobust -Url $dlUrl -DestinationPath $zipPath -MinBytes 2048 -TimeoutSec 120 -PostBody "autodl=2&updates=1&cleanup=1"
        if (-not $gotZip -or -not (Test-IsZipArchive $zipPath)) {
            $gotZip = Invoke-DownloadFileRobust -Url $dlUrl -DestinationPath $zipPath -MinBytes 2048 -TimeoutSec 120 -PostBody "autodl=2"
        }
        if (-not $gotZip -or -not (Test-IsZipArchive $zipPath)) {
            Write-StepErr "Failed to download a valid UUP dump ZIP converter package (rate-limited or invalid response)."
            return $null
        }

        Expand-Archive -LiteralPath $zipPath -DestinationPath $workDir -Force
        Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue

        $cfgFile = Join-Path $workDir "ConvertConfig.ini"
        if (Test-Path -LiteralPath $cfgFile) {
            $cfg = Get-Content -LiteralPath $cfgFile -Raw
            $cfg = $cfg -replace '(?m)^AutoExit\s*=\s*0', 'AutoExit=1'
            Set-Content -LiteralPath $cfgFile -Value $cfg -Encoding ASCII
        }

        Get-ChildItem -LiteralPath $workDir -Filter "*.cmd" -File -ErrorAction SilentlyContinue | ForEach-Object {
            $cmdText = Get-Content -LiteralPath $_.FullName -Raw
            $cmdText = [regex]::Replace($cmdText, '(?im)^([ \t]*)pause\b', '$1rem pause')
            Set-Content -LiteralPath $_.FullName -Value $cmdText -Encoding ASCII
        }

        Write-StepSub "Running aria2c & UUP ISO compiler (this takes ~10-15 minutes)..."
        Push-Location $workDir
        try {
            & cmd.exe /c "echo.| uup_download_windows.cmd" | Out-Host
        } finally {
            Pop-Location
        }

        $builtIso = Get-ChildItem -LiteralPath $workDir -Recurse -Filter "*.iso" -File -ErrorAction SilentlyContinue |
            Sort-Object Length -Descending | Select-Object -First 1
        if (-not $builtIso -or $builtIso.Length -lt 3GB) {
            Write-StepErr "UUP dump failed to compile a valid base ISO."
            return $null
        }

        if (Test-Path -LiteralPath $cachedIso) {
            attrib.exe -R -H -S "$cachedIso" 2>$null | Out-Null
            Remove-Item -LiteralPath $cachedIso -Force -ErrorAction SilentlyContinue
        }
        Move-Item -LiteralPath $builtIso.FullName -Destination $cachedIso -Force
        $sizeGb = [Math]::Round((Get-Item -LiteralPath $cachedIso).Length / 1GB, 2)
        Write-StepOk "Compiled base ISO ready: $cachedIso ($sizeGb GB)"
        return $cachedIso
    } finally {
        if (Test-Path -LiteralPath $workDir) {
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Invoke-FetchMicrosoftOfficialIso {
    param(
        [string]$CacheRoot,
        [string]$Language = "English (United States)"
    )
    Write-StepSub "Resolving official Windows 11 26H2 x64 ISO URL from Microsoft..."
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13

    if (-not (Test-Path -LiteralPath $CacheRoot)) {
        New-Item -ItemType Directory -Force -Path $CacheRoot | Out-Null
    }

    $existing = Get-ChildItem -LiteralPath $CacheRoot -Filter "*26H2*x64*.iso" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notlike "UUP_*" -and $_.Length -gt 4GB -and $_.LastWriteTime -gt (Get-Date).AddDays(-14) } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($existing) {
        $sizeGb = [Math]::Round($existing.Length / 1GB, 2)
        Write-StepOk "[Cache] Reusing official Microsoft ISO: $($existing.FullName) ($sizeGb GB)"
        return $existing.FullName
    }

    try {
        $ua       = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
        $pageUrl  = "https://www.microsoft.com/en-us/software-download/windows11"
        $pageHtml = (Invoke-WebRequest -Uri $pageUrl -UseBasicParsing -UserAgent $ua -TimeoutSec 30 -ErrorAction Stop).Content

        # Extract the latest Windows 11 multi-edition product ID from the official download page
        $prodMatch = [regex]::Match($pageHtml, '<option\s+value="(\d+)"[^>]*>[^<]*Windows 11[^<]*</option>', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if (-not $prodMatch.Success) {
            Write-StepErr "Could not parse Windows 11 Product ID from Microsoft download page."
            return $null
        }
        $productId = $prodMatch.Groups[1].Value
        $sessionId = [Guid]::NewGuid().ToString()
        $orgId     = "y6jn8c31"
        $profileId = "606624d44113"

        # Register session with Microsoft VLSC/PRSS endpoint
        $whitelistUrl = "https://vlscppe.microsoft.com/tags?org_id=$orgId&session_id=$sessionId"
        Invoke-WebRequest -Uri $whitelistUrl -UseBasicParsing -UserAgent $ua -TimeoutSec 20 -ErrorAction SilentlyContinue | Out-Null

        # Query available SKU IDs for the product
        $skuUrl  = "https://www.microsoft.com/software-download-connector/api/getskuinformationbyproductedition?profile=$profileId&ProductEditionId=$productId&SKU=undefined&friendlyFileName=undefined&Locale=en-US&sessionID=$sessionId"
        $skuResp = Invoke-RestMethod -Uri $skuUrl -Headers @{ "User-Agent" = $ua; "Referer" = $pageUrl } -TimeoutSec 30 -ErrorAction Stop

        $targetSku = $skuResp.Skus | Where-Object { $_.Language -eq $Language -or $_.LocalizedLanguage -like "*English*" } | Select-Object -First 1
        if (-not $targetSku) {
            Write-StepErr "Could not match '$Language' SKU from Microsoft API."
            return $null
        }

        # Request 24-hour signed x64 ISO download link
        $dlApiUrl = "https://www.microsoft.com/software-download-connector/api/GetProductDownloadLinksBySku?profile=$profileId&ProductEditionId=$productId&SKU=$($targetSku.Id)&friendlyFileName=undefined&Locale=en-US&sessionID=$sessionId"
        $dlResp   = Invoke-RestMethod -Uri $dlApiUrl -Headers @{ "User-Agent" = $ua; "Referer" = $pageUrl } -TimeoutSec 30 -ErrorAction Stop

        $x64Link = $dlResp.ProductDownloadOptions | Where-Object { $_.DownloadType -eq 1 -or $_.Uri -match 'x64' } | Select-Object -First 1
        if (-not $x64Link -or [string]::IsNullOrWhiteSpace($x64Link.Uri)) {
            Write-StepErr "Microsoft API did not return an x64 ISO download URL (IP may be rate-limited)."
            return $null
        }

        $isoUri   = [string]$x64Link.Uri
        $fileName = [System.IO.Path]::GetFileName(([Uri]$isoUri).LocalPath)
        if ([string]::IsNullOrWhiteSpace($fileName) -or $fileName -notlike "*.iso") {
            $fileName = "Windows11_26H2_Official_x64.iso"
        }
        $destIso = Join-Path $CacheRoot $fileName

        Write-StepSub "Downloading official ISO ($fileName) from Microsoft CDN..."
        if (-not (Invoke-DownloadFileRobust -Url $isoUri -DestinationPath $destIso -MinBytes 3GB -TimeoutSec 1800)) {
            Write-StepErr "Failed to download official Microsoft ISO."
            return $null
        }

        $sizeGb = [Math]::Round((Get-Item -LiteralPath $destIso).Length / 1GB, 2)
        Write-StepOk "Downloaded official ISO: $destIso ($sizeGb GB)"
        return $destIso
    } catch {
        Write-StepErr "Microsoft official ISO fetch failed: $($_.Exception.Message)"
        return $null
    }
}
function Get-ProtectedCbsPatterns {
    return @(
        "Package_for_RollupFix*",
        "Package_for_ServicingStack*",
        "Package_for_DotNetRollup*",
        "Package_for_KB*",
        "Package_*_for_KB*",
        "*Enablement*",
        "*Product-Data*",
        "*UpdateTargeting*EKB*",
        "*Edition*",
        "*Branding*",
        "*License*",
        "*-merged-Package*",
        "*-Wrapper*"
    )
}

function Unlock-OfflineCbsPackages {
    param (
        [string]$MountPath,
        [string[]]$TargetPatterns
    )
    Enable-ProcessPrivileges
    $AdminSID  = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-544")
    $AdminRule = New-Object System.Security.AccessControl.RegistryAccessRule(
        $AdminSID, "FullControl", "ContainerInherit,ObjectInherit", "None", "Allow"
    )

    $BackupMap = @{}

    Ensure-HiveUnloaded "zSOFTWARE"
    reg load HKLM\zSOFTWARE "$MountPath\Windows\System32\config\SOFTWARE" 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-StepWarn "Could not load offline SOFTWARE hive for CBS unlock."
        return $BackupMap
    }

    try {
        $CbsBaseKey  = "zSOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages"
        $AllPkgNames = @()

        $BaseHive = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($CbsBaseKey, $false)
        if (-not $BaseHive) { return $BackupMap }
        try {
            $AllPkgNames = $BaseHive.GetSubKeyNames()
        } finally {
            $BaseHive.Close()
            $BaseHive.Dispose()
        }

        $ProtectedPrefixes = Get-ProtectedCbsPatterns

        $MatchedSet = New-Object System.Collections.Generic.HashSet[string]
        foreach ($PkgName in $AllPkgNames) {
            $IsProtected = $false
            foreach ($Prot in $ProtectedPrefixes) {
                if ($PkgName -like $Prot) { $IsProtected = $true; break }
            }
            if ($IsProtected) { continue }

            foreach ($Pattern in $TargetPatterns) {
                if ($PkgName -like $Pattern) {
                    [void]$MatchedSet.Add($PkgName)
                    break
                }
            }
        }

        foreach ($PkgName in $MatchedSet) {
            try {
                $PkgRelativePath = "$CbsBaseKey\$PkgName"

                $StateOk      = $false
                $OrigVis      = $null
                $OrigDef      = $null
                $OwnersBackup = @()
                $ProbeKey     = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($PkgRelativePath, $false)
                if ($ProbeKey) {
                    try {
                        $CurState = $ProbeKey.GetValue("CurrentState")
                        if ($null -ne $CurState -and ([int]$CurState -eq 112)) {
                            $StateOk = $true
                            $OrigVis = $ProbeKey.GetValue("Visibility")
                            $OrigDef = $ProbeKey.GetValue("DefVis")
                            if ($ProbeKey.GetSubKeyNames() -contains "Owners") {
                                $OkProbe = $ProbeKey.OpenSubKey("Owners", $false)
                                if ($OkProbe) {
                                    try {
                                        foreach ($vn in $OkProbe.GetValueNames()) {
                                            $OwnersBackup += [PSCustomObject]@{
                                                Name = $vn
                                                Kind = $OkProbe.GetValueKind($vn)
                                                Val  = $OkProbe.GetValue($vn)
                                            }
                                        }
                                    } finally {
                                        $OkProbe.Close()
                                        $OkProbe.Dispose()
                                    }
                                }
                            }
                        }
                    } finally {
                        $ProbeKey.Close()
                        $ProbeKey.Dispose()
                    }
                }
                if (-not $StateOk) { continue }

                $BackupMap[$PkgName] = [PSCustomObject]@{
                    Visibility = $OrigVis
                    DefVis     = $OrigDef
                    Owners     = $OwnersBackup
                }

                $RegKey = $null
                try {
                    $RegKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
                        $PkgRelativePath,
                        [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
                        [System.Security.AccessControl.RegistryRights]::TakeOwnership
                    )
                    if ($RegKey) {
                        $Acl = $RegKey.GetAccessControl([System.Security.AccessControl.AccessControlSections]::None)
                        $Acl.SetOwner($AdminSID)
                        $RegKey.SetAccessControl($Acl)
                    }
                } finally {
                    if ($RegKey) { $RegKey.Close(); $RegKey.Dispose(); $RegKey = $null }
                }

                try {
                    $RegKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey(
                        $PkgRelativePath,
                        [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
                        [System.Security.AccessControl.RegistryRights]::ChangePermissions
                    )
                    if ($RegKey) {
                        $Acl = $RegKey.GetAccessControl()
                        $Acl.AddAccessRule($AdminRule)
                        $RegKey.SetAccessControl($Acl)
                    }
                } finally {
                    if ($RegKey) { $RegKey.Close(); $RegKey.Dispose(); $RegKey = $null }
                }

                try {
                    $RegKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($PkgRelativePath, $true)
                    if ($RegKey) {
                        $RegKey.SetValue("Visibility", 1, [Microsoft.Win32.RegistryValueKind]::DWord)
                        $RegKey.DeleteValue("DefVis", $false)

                        if ($RegKey.GetSubKeyNames() -contains "Owners") {
                            $OwnersKey = $null
                            try {
                                $OwnersKey = $RegKey.OpenSubKey(
                                    "Owners",
                                    [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
                                    [System.Security.AccessControl.RegistryRights]::TakeOwnership
                                )
                                if ($OwnersKey) {
                                    $OAcl = $OwnersKey.GetAccessControl([System.Security.AccessControl.AccessControlSections]::None)
                                    $OAcl.SetOwner($AdminSID)
                                    $OwnersKey.SetAccessControl($OAcl)
                                }
                            } finally {
                                if ($OwnersKey) { $OwnersKey.Close(); $OwnersKey.Dispose(); $OwnersKey = $null }
                            }

                            try {
                                $OwnersKey = $RegKey.OpenSubKey(
                                    "Owners",
                                    [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree,
                                    [System.Security.AccessControl.RegistryRights]::ChangePermissions
                                )
                                if ($OwnersKey) {
                                    $OAcl = $OwnersKey.GetAccessControl()
                                    $OAcl.AddAccessRule($AdminRule)
                                    $OwnersKey.SetAccessControl($OAcl)
                                }
                            } finally {
                                if ($OwnersKey) { $OwnersKey.Close(); $OwnersKey.Dispose(); $OwnersKey = $null }
                            }

                            $RegKey.DeleteSubKeyTree("Owners", $false)
                        }
                    }
                } finally {
                    if ($RegKey) { $RegKey.Close(); $RegKey.Dispose(); $RegKey = $null }
                }
            } catch {
                continue
            }
        }
    } finally {
        Ensure-HiveUnloaded "zSOFTWARE"
    }

    return $BackupMap
}

function Restore-FailedCbsUnlocks {
    param (
        [string]$MountPath,
        [hashtable]$BackupMap,
        [string[]]$FailedPackages
    )
    if (-not $FailedPackages -or $FailedPackages.Count -eq 0) { return }

    Ensure-HiveUnloaded "zSOFTWARE"
    reg load HKLM\zSOFTWARE "$MountPath\Windows\System32\config\SOFTWARE" 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { return }

    try {
        $CbsBaseKey = "zSOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages"
        foreach ($PkgName in $FailedPackages) {
            if (-not $BackupMap.ContainsKey($PkgName)) { continue }
            $Orig   = $BackupMap[$PkgName]
            $PkgKey = $null
            try {
                $PkgKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$CbsBaseKey\$PkgName", $true)
                if ($PkgKey) {
                    if ($null -ne $Orig.Visibility) {
                        $PkgKey.SetValue("Visibility", [int]$Orig.Visibility, [Microsoft.Win32.RegistryValueKind]::DWord)
                    } else {
                        $PkgKey.DeleteValue("Visibility", $false)
                    }
                    if ($null -ne $Orig.DefVis) {
                        $PkgKey.SetValue("DefVis", [int]$Orig.DefVis, [Microsoft.Win32.RegistryValueKind]::DWord)
                    }
                    if ($Orig.Owners -and $Orig.Owners.Count -gt 0) {
                        $OkKey = $PkgKey.CreateSubKey("Owners")
                        if ($OkKey) {
                            try {
                                foreach ($entry in $Orig.Owners) {
                                    $OkKey.SetValue($entry.Name, $entry.Val, $entry.Kind)
                                }
                            } finally {
                                $OkKey.Close()
                                $OkKey.Dispose()
                            }
                        }
                    }
                }
            } catch {
                # Non-fatal restore error
            } finally {
                if ($PkgKey) { $PkgKey.Close(); $PkgKey.Dispose() }
            }
        }
    } finally {
        Ensure-HiveUnloaded "zSOFTWARE"
    }
}

function Get-OscdimgPath {
    $candidates = @(
        "$env:SystemRoot\System32\oscdimg.exe",
        "$env:ProgramFiles\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe",
        "${env:ProgramFiles(x86)}\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe",
        "$env:ProgramFiles\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\x86\Oscdimg\oscdimg.exe",
        "${env:ProgramFiles(x86)}\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\x86\Oscdimg\oscdimg.exe"
    )
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    $cmd = Get-Command oscdimg.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

# ==============================================================================
# Auto-LCU (Windows 10 & Windows 11)
# ==============================================================================
function Invoke-AutoWindowsUpdate {
    param (
        [string]$MountPath,
        [int]$Build,
        [int]$UBR,
        [string]$DisplayVersion,
        [bool]$IsLTSC = $false,
        [bool]$IncludePreview = $false,
        [bool]$AllowWindows10ESU = $false,
        [string]$CacheDir,
        [string]$ScratchDir,
        [string]$DismExe = "dism.exe"
    )

    $IsWindows11 = ($Build -ge 22000)
    $OsName      = if ($IsWindows11) { "Windows 11" } else { "Windows 10" }
    $EditionTag  = if ($IsLTSC) { "$OsName LTSC" } else { $OsName }
    $PreviewText = if ($IncludePreview) { "Stable + Preview" } else { "Stable LCU only" }

    # Warn if servicing Windows 11 24H2+ Checkpoint LCUs with an older DISM binary
    if ($Build -ge 26100) {
        $dismBuild = (Get-FileVersionObj $DismExe).Build
        if ($dismBuild -gt 0 -and $dismBuild -lt 26100) {
            Write-StepWarn "Host DISM build ($dismBuild) is older than 26100 - Windows 11 24H2+ Checkpoint LCUs may fail (0x800f081e) unless Windows ADK 24H2+ is installed."
        }
    }

    Write-StepSub "Checking latest update for $EditionTag ($DisplayVersion) Build $Build.$UBR [$PreviewText]..."
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13

    $BuildRegex = if ($Build -eq 26200) { "26200|26100" } else { "$Build" }
    $ExcludePat = if ($IncludePreview) {
        'Server|ARM64|x86|Dynamic Update|\.NET|Hotpatch|Safe OS'
    } else {
        'Preview|Server|ARM64|x86|Dynamic Update|\.NET|Hotpatch|Safe OS'
    }

    $candidates     = New-Object System.Collections.Generic.List[object]
    $seenGuids      = New-Object System.Collections.Generic.HashSet[string]
    $catalogErrors  = 0
    $abortCatalog   = $false

    $QueryCatalogBlock = {
        param([string]$SearchTerm)
        if ($abortCatalog) { return }
        $SearchUrl = "https://www.catalog.update.microsoft.com/Search.aspx?q=" + [Uri]::EscapeDataString($SearchTerm)
        Write-StepInfo "Querying Catalog: $SearchTerm"
        try {
            $req = Invoke-WebRequest -Uri $SearchUrl -UseBasicParsing -TimeoutSec 15
        } catch {
            $catalogErrors++
            Write-StepWarn "Microsoft Update Catalog unreachable: $($_.Exception.Message)"
            if ($catalogErrors -ge 3) {
                Write-StepWarn "Catalog failed 3 consecutive requests - aborting update lookup."
                $abortCatalog = $true
            }
            return
        }

        $rows = [regex]::Matches($req.Content, "(?is)<a[^>]+id=['""]([0-9a-f\-]{36})_link['""][^>]*>(.*?)</a>")
        foreach ($m in $rows) {
            $guid = $m.Groups[1].Value.ToLowerInvariant()
            if ($seenGuids.Contains($guid)) { continue }

            $title = ($m.Groups[2].Value -replace '<[^>]+>', '' -replace '\s+', ' ').Trim()
            $um    = [regex]::Match($title, "\((?:$BuildRegex)\.(\d+)\)")
            $km    = [regex]::Match($title, "(KB\d+)", [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
            $dm    = [regex]::Match($title, "\b(\d{4})-(\d{2})\b")

            $anyBuildMatch = [regex]::Match($title, '\((\d{5})\.(\d+)\)')
            if ($anyBuildMatch.Success -and ($anyBuildMatch.Groups[1].Value -notmatch "^(?:$BuildRegex)$")) {
                continue
            }

            $isEsu = ($title -match '\bESU\b|Extended Security')
            if ($isEsu -and (-not $IsWindows11) -and (-not $IsLTSC) -and (-not $AllowWindows10ESU)) { continue }

            $matchesTarget = $um.Success -or (
                (-not $anyBuildMatch.Success) -and
                (-not [string]::IsNullOrWhiteSpace($DisplayVersion)) -and
                $title -match "$([regex]::Escape($OsName)).*version\s+$([regex]::Escape($DisplayVersion))\b"
            )

            $isLcuTitle = ($title -match '(Cumulative|Security|Preview|Out-of-band) Update')
            if ($matchesTarget -and $isLcuTitle -and ($title -notmatch $ExcludePat)) {
                [void]$seenGuids.Add($guid)
                $dateScore = if ($dm.Success) { [int]"$($dm.Groups[1].Value)$($dm.Groups[2].Value)" } else { 0 }
                $candidates.Add([PSCustomObject]@{
                    Guid      = $guid
                    Title     = $title
                    UBR       = if ($um.Success) { [int]$um.Groups[1].Value } else { -1 }
                    DateScore = $dateScore
                    KB        = if ($km.Success) { $km.Groups[1].Value.ToLowerInvariant() } else { "" }
                })
            }
        }
    }

    # Phase A: Query the most recent 3 months
    $Now = Get-Date
    for ($offset = 0; $offset -lt 3; $offset++) {
        if ($abortCatalog) { break }
        $dt    = $Now.AddMonths(-$offset)
        $ym    = $dt.ToString("yyyy-MM")
        $ymInt = [int]$dt.ToString("yyyyMM")

        $monthQueries = New-Object System.Collections.Generic.List[string]
        if ($IsWindows11) {
            $monthQueries.Add("$ym Security Update $Build")
            if ($IncludePreview) { $monthQueries.Add("$ym Preview Update $Build") }
            if ($Build -eq 26200) {
                $monthQueries.Add("$ym Security Update 26100")
                if ($IncludePreview) { $monthQueries.Add("$ym Preview Update 26100") }
            }
            if (-not [string]::IsNullOrWhiteSpace($DisplayVersion)) {
                $monthQueries.Add("$ym Cumulative Update $OsName $DisplayVersion x64")
            }
        } else {
            if (-not [string]::IsNullOrWhiteSpace($DisplayVersion)) {
                $monthQueries.Add("$ym Cumulative Update $OsName $DisplayVersion x64")
                if ($IncludePreview) { $monthQueries.Add("$ym Cumulative Update Preview $OsName $DisplayVersion x64") }
            }
            $monthQueries.Add("$ym $OsName $Build x64")
        }

        foreach ($q in $monthQueries) {
            & $QueryCatalogBlock $q
        }

        $monthHits = @($candidates | Where-Object { $_.DateScore -ge $ymInt })
        if ($monthHits.Count -gt 0) { break }
    }

    # Phase B: Fallback year-scoped queries for EOL branches older than 3 months
    if ($candidates.Count -eq 0 -and (-not $abortCatalog)) {
        $CurYear         = $Now.Year
        $PrevYear        = $CurYear - 1
        $fallbackQueries = New-Object System.Collections.Generic.List[string]
        if (-not [string]::IsNullOrWhiteSpace($DisplayVersion)) {
            $fallbackQueries.Add("$CurYear Cumulative Update for $OsName version $DisplayVersion x64")
            $fallbackQueries.Add("$PrevYear Cumulative Update for $OsName version $DisplayVersion x64")
        }
        $fallbackQueries.Add("$CurYear Security Update $Build")
        $fallbackQueries.Add("$PrevYear Security Update $Build")
        $fallbackQueries.Add("Cumulative Update $OsName $Build x64")

        foreach ($q in $fallbackQueries) {
            & $QueryCatalogBlock $q
        }
    }

    if ($candidates.Count -eq 0) {
        Write-StepWarn "No matching LCU found on Catalog for $EditionTag Build $Build. Skipping."
        return $false
    }

    # Rank candidates by release date first, then by UBR
    $rankedCandidates = @(
        $candidates | Sort-Object -Property @(
            @{ Expression = { $_.DateScore }; Descending = $true },
            @{ Expression = { $_.UBR };       Descending = $true }
        )
    )

    # Snapshot already-installed packages to avoid re-downloading current KB
    $installedPkgNames = @(
        Get-WindowsPackage -Path $MountPath -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue |
        Where-Object { $_.PackageState -eq "Installed" } |
        ForEach-Object { $_.PackageName }
    )

    Write-StepInfo "Resolving Microsoft CDN links for newest x64 candidate..."
    $latestLcu = $null
    $urls      = @()

    foreach ($cand in $rankedCandidates) {
        if ($cand.UBR -gt 0 -and $cand.UBR -le $UBR) {
            Write-StepInfo "Already at or above $($cand.Title) ($Build.$UBR >= $Build.$($cand.UBR))."
            break
        }

        if (-not [string]::IsNullOrWhiteSpace($cand.KB)) {
            $kbMatch = $installedPkgNames | Where-Object { $_ -like "*$($cand.KB)*" } | Select-Object -First 1
            if ($kbMatch) {
                Write-StepOk "Package $($cand.KB.ToUpperInvariant()) is already installed in image. Skipping."
                return $false
            }
        }

        $payload = ConvertTo-Json -InputObject @(@{ size = 0; updateID = $cand.Guid; uidInfo = $cand.Guid }) -Compress
        try {
            $dlg = Invoke-WebRequest -Uri "https://www.catalog.update.microsoft.com/DownloadDialog.aspx" -Method Post `
                                    -Body @{ updateIDs = $payload } `
                                    -ContentType "application/x-www-form-urlencoded" `
                                    -UseBasicParsing `
                                    -Headers @{ Referer = "https://www.catalog.update.microsoft.com/" } `
                                    -TimeoutSec 20
            $foundUrls = @(
                [regex]::Matches($dlg.Content, 'https?://[^\s<>''"]+?\.(?:msu|cab)') |
                ForEach-Object { $_.Value } |
                Where-Object { $_ -notmatch 'arm64' -and $_ -notmatch '[-_]x86[-_.]' } |
                Select-Object -Unique
            )
            if ($foundUrls.Count -gt 0) {
                $latestLcu = $cand
                $urls      = $foundUrls
                break
            }
        } catch {
            continue
        }
    }

    if (-not $latestLcu) {
        Write-StepOk "Image ($Build.$UBR) is already up to date or no newer x64 LCU matched. Skipping."
        return $false
    }

    Write-StepInfo "Matched x64 LCU: $($latestLcu.Title)"
    if ($latestLcu.UBR -gt 0) {
        Write-StepOk "Update available: $Build.$UBR -> $Build.$($latestLcu.UBR)"
    } else {
        Write-StepOk "Update available: $($latestLcu.KB.ToUpperInvariant()) ($($latestLcu.DateScore))"
    }

    $FolderTag    = if ($latestLcu.UBR -gt 0) { "${Build}_$($latestLcu.UBR)" } elseif ($latestLcu.KB) { "${Build}_$($latestLcu.KB)" } else { "${Build}_$($latestLcu.DateScore)" }
    $TargetFolder = Join-Path $CacheDir $FolderTag
    if (-not (Test-Path -LiteralPath $TargetFolder)) {
        New-Item -ItemType Directory -Force -Path $TargetFolder | Out-Null
    }

    $DownloadedCount = 0
    foreach ($url in $urls) {
        $fileName = [System.IO.Path]::GetFileName(([Uri]$url).LocalPath)
        $destPath = Join-Path $TargetFolder $fileName
        $tmpPath  = "$destPath.tmp"

        if ((Test-Path -LiteralPath $destPath) -and ((Get-Item -LiteralPath $destPath).Length -gt 102400)) {
            $sizeMb = [Math]::Round((Get-Item -LiteralPath $destPath).Length / 1MB, 1)
            Write-StepOk "[Cache] $fileName ($sizeMb MB)"
            $DownloadedCount++
            continue
        }

        if (Test-Path -LiteralPath $tmpPath) { Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue }
        Write-StepSub "Downloading $fileName..."

        $ok = $false
        if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
            & curl.exe -sS -L --fail --retry 3 --retry-delay 5 --connect-timeout 30 -o "$tmpPath" "$url" 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $tmpPath) -and ((Get-Item -LiteralPath $tmpPath).Length -gt 102400)) {
                $ok = $true
            }
        }
        if (-not $ok) {
            Write-StepInfo "curl unavailable or failed - falling back to BITS/WebClient..."
            try {
                if (Get-Command Start-BitsTransfer -ErrorAction SilentlyContinue) {
                    Start-BitsTransfer -Source $url -Destination $tmpPath -DisplayName "Nautilus Update: $fileName" -ErrorAction Stop | Out-Null
                } else {
                    $wc = New-Object System.Net.WebClient
                    $wc.DownloadFile($url, $tmpPath)
                }
                $ok = (Test-Path -LiteralPath $tmpPath) -and ((Get-Item -LiteralPath $tmpPath).Length -gt 102400)
            } catch {
                Write-StepErr "Download failed for ${fileName}: $($_.Exception.Message)"
            }
        }

        if ($ok) {
            Move-Item -LiteralPath $tmpPath -Destination $destPath -Force
            $sizeMb = [Math]::Round((Get-Item -LiteralPath $destPath).Length / 1MB, 1)
            Write-StepOk "Downloaded $fileName ($sizeMb MB)"
            $DownloadedCount++
        } else {
            if (Test-Path -LiteralPath $tmpPath) { Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue }
        }
    }

    if ($DownloadedCount -lt $urls.Count) {
        Write-StepWarn "Incomplete update download ($DownloadedCount/$($urls.Count)). Skipping integration."
        return $false
    }

    Write-StepSub "Integrating update package(s) into install.wim (this may take a few minutes)..."

    $allPkgs = @(Get-ChildItem -LiteralPath $TargetFolder -File | Where-Object { $_.Extension -in @('.msu', '.cab') })
    $ssuPkgs = @($allPkgs | Where-Object { $_.Name -match 'ssu' })
    $mainMsu = $null
    if (-not [string]::IsNullOrWhiteSpace($latestLcu.KB)) {
        $mainMsu = $allPkgs | Where-Object { $_.Name -like "*$($latestLcu.KB)*.msu" -and $_.Name -notmatch 'ssu' } |
            Sort-Object Length -Descending | Select-Object -First 1
    }

    $exitCode = 0
    foreach ($ssu in $ssuPkgs) {
        Write-StepInfo "Applying Servicing Stack Update: $($ssu.Name)"
        & $DismExe /Image:"$MountPath" /ScratchDir:"$ScratchDir" /Add-Package /PackagePath:"$($ssu.FullName)" /Quiet /NoRestart | Out-Null
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne 3010) { $exitCode = $LASTEXITCODE }
    }

    if ($mainMsu) {
        Write-StepInfo "Applying target LCU (checkpoints auto-resolved): $($mainMsu.Name)"
        & $DismExe /Image:"$MountPath" /ScratchDir:"$ScratchDir" /Add-Package /PackagePath:"$($mainMsu.FullName)" /Quiet /NoRestart | Out-Null
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne 3010) { $exitCode = $LASTEXITCODE }
    } else {
        $restPkgs = $allPkgs | Where-Object { $_.Name -notmatch 'ssu' } | Sort-Object {
            $m = [regex]::Match($_.Name, 'kb(\d+)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
            if ($m.Success) { [long]$m.Groups[1].Value } else { 0 }
        }
        foreach ($pkg in $restPkgs) {
            Write-StepInfo "Applying $($pkg.Name)..."
            & $DismExe /Image:"$MountPath" /ScratchDir:"$ScratchDir" /Add-Package /PackagePath:"$($pkg.FullName)" /Quiet /NoRestart | Out-Null
            if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne 3010) { $exitCode = $LASTEXITCODE }
        }
    }

    if ($exitCode -eq 0 -or $exitCode -eq 3010) {
        Write-StepOk "Windows Updates integrated cleanly."
        return $true
    } else {
        Write-StepWarn "DISM /Add-Package exited with code $exitCode. Continuing build."
        return $false
    }
}

# ==============================================================================
# Administrator Check & Build Configuration
# ==============================================================================
if (!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-StepErr "Please run PowerShell with Administrator privileges."
    if (-not $script:IsAutoRun) { Pause }
    Exit 1
}

# Resolve effective script version from parameter, adjacent VERSION file, or channel default
if ([string]::IsNullOrWhiteSpace($ScriptVersion)) {
    $verFilePath = if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) { Join-Path $PSScriptRoot "VERSION" } else { "" }
    if (-not [string]::IsNullOrWhiteSpace($verFilePath) -and (Test-Path -LiteralPath $verFilePath -PathType Leaf)) {
        $rawVer = (Get-Content -LiteralPath $verFilePath -Raw).Trim()
        $ScriptVersion = if (-not [string]::IsNullOrWhiteSpace($rawVer)) { $rawVer } else { $script:DefaultVersion }
    } else {
        $ScriptVersion = $script:DefaultVersion
    }
}
if ([string]::IsNullOrWhiteSpace($IsoSourceChoice)) { $IsoSourceChoice = $script:DefaultIsoSource }
if ([string]::IsNullOrWhiteSpace($FinalISO))        { $FinalISO        = $script:DefaultFinalIso }

if (-not $script:IsAutoRun) { Clear-Host }
Write-Banner "$script:ChannelName $ScriptVersion"

$DismExe            = Get-BestDismPath
$HostBuild          = Get-HostBuildNumber
$ScriptVersionLabel = $ScriptVersion

if (-not $script:IsAutoRun) {
    $Workspace = Read-Input "Workspace directory" $Workspace
}
$Workspace = [System.IO.Path]::GetFullPath($Workspace).TrimEnd('\')
if ($Workspace -match '^[A-Za-z]:$') {
    Write-StepErr "Workspace cannot be a drive root ('$Workspace\'). Use a dedicated subfolder (e.g. $Workspace\NautilusBuilder)."
    Exit 1
}
$MountDir        = Join-Path $Workspace "Mount"
$WindowsReDir    = Join-Path $Workspace "WindowsRemount"
$ScratchDir      = Join-Path $Workspace "Scratch"
$ExtractDir      = Join-Path $Workspace "Extract"
$WorkspaceParent = Split-Path ($Workspace.TrimEnd('\')) -Parent
if ([string]::IsNullOrWhiteSpace($WorkspaceParent)) { $WorkspaceParent = $Workspace }
$UpdateCacheDir  = Join-Path $WorkspaceParent "NautilusUpdatesCache"
$IsoCacheDir     = Join-Path $WorkspaceParent "NautilusIsoCache"

if (-not $script:IsAutoRun) {
    Write-Host ""
    Write-Host "$script:Pink$script:cArrow$script:Reset ${script:White}Select Windows 11 26H2 / LTSC ISO source$script:Reset"
    Write-Host "    $script:Muted[1] $script:UupOptionLabel$script:Reset"
    Write-Host "    $script:Muted[2] Auto-download Windows 11 26H2 Official ISO from Microsoft$script:Reset"
    Write-Host "    $script:Muted[3] Use local ISO file on this PC$script:Reset"
    $IsoSourceChoice = Read-Input "Select ISO source [1-3]" $IsoSourceChoice
}

$IsoSourceLabel = switch ($IsoSourceChoice) {
    "1"     { $script:UupSummaryLabel }
    "2"     { "Microsoft Official (Windows 11 26H2)" }
    default { $IsoSourceChoice = "3"; "Local ISO File" }
}

if ($IsoSourceChoice -eq "3") {
    if (-not $script:IsAutoRun) {
        $IsoPath = Read-Input "Windows 10/11 or LTSC ISO path (e.g. C:\Windows.iso)" $IsoPath
    }
    if ([string]::IsNullOrWhiteSpace($IsoPath) -or -not (Test-Path -LiteralPath $IsoPath -PathType Leaf)) {
        Write-StepErr "ISO file not found at '$IsoPath'."
        Exit 1
    }
    $IsoPath = [System.IO.Path]::GetFullPath($IsoPath)
    if (Test-IsSubPath $IsoPath $Workspace) {
        Write-StepErr "Source ISO cannot be inside Workspace '$Workspace' (Phase 01 wipes Workspace). Move it outside."
        Exit 1
    }
}

if (-not $script:IsAutoRun) {
    $FinalISO          = Read-Input "Output ISO path" $FinalISO
    $CompressionChoice = Read-Input "Image compression [1] WIM (Fast)  [2] ESD (Compact)" $CompressionChoice
}
$FinalISO = [System.IO.Path]::GetFullPath($FinalISO)
if (Test-IsSubPath $FinalISO $Workspace) {
    Write-StepErr "Output ISO cannot be inside Workspace '$Workspace' (it would be wiped during cleanup). Choose another path."
    Exit 1
}
$CompressionLabel = if ($CompressionChoice -eq "2") { "ESD (Recovery)" } else { "WIM (Max)" }

$UseDriverInjection   = [bool]$InjectDrivers
$AutoScanDrivers      = $false
$AllowUnsignedDrivers = [bool]$AllowUnsignedDrivers

if (-not $script:IsAutoRun) {
    $UseDriverInjection = (Read-Input "Inject hardware drivers? [Y/N]" "N").ToUpperInvariant() -eq "Y"
}
if ($UseDriverInjection) {
    $DriverInput = if (-not $script:IsAutoRun) {
        Read-Input "Driver folder (leave blank to export from current host)"
    } else {
        $DriverFolder
    }

    if ([string]::IsNullOrWhiteSpace($DriverInput)) {
        $AutoScanDrivers = $true
        $DriverFolder    = Join-Path $Workspace "AutoDrivers"
    } elseif (Test-Path -LiteralPath $DriverInput -PathType Container) {
        if (Test-IsSubPath $DriverInput $Workspace) {
            Write-StepErr "Driver folder cannot be inside Workspace (it would be wiped during cleanup). Move it outside '$Workspace'."
            Exit 1
        }
        $DriverFolder = [System.IO.Path]::GetFullPath($DriverInput)
    } else {
        Write-StepWarn "Driver folder not found - driver injection disabled."
        $UseDriverInjection = $false
    }

    if ($UseDriverInjection -and (-not $script:IsAutoRun)) {
        $AllowUnsignedDrivers = (Read-Input "  Allow unsigned drivers (/ForceUnsigned - not recommended for Secure Boot)? [Y/N]" "N").ToUpperInvariant() -eq "Y"
    }
}

if (-not $script:IsAutoRun) {
    $UseNetFx3           = (Read-Input "Integrate .NET Framework 3.5 (offline SxS)? [Y/N]" "N").ToUpperInvariant() -eq "Y"
    $UseHardwareBypass   = (Read-Input "Enable Windows 11 hardware bypass (TPM/CPU/Secure Boot)? [Y/N]" "N").ToUpperInvariant() -eq "Y"
    $UseCompactWindowsRE = (Read-Input "Safely compact Windows Recovery Environment image (ResetBase + max compression)? [Y/N]" "Y").ToUpperInvariant() -eq "Y"
    $UseAutoUpdate       = (Read-Input "Auto-download & integrate latest Windows Updates (LCU)? [Y/N]" "N").ToUpperInvariant() -eq "Y"
    $IncludePreview      = $false
    $AllowWindows10ESU   = $false
    if ($UseAutoUpdate) {
        $IncludePreview    = (Read-Input "  Include optional Preview updates (newest C-week build)? [Y/N]" "N").ToUpperInvariant() -eq "Y"
        $AllowWindows10ESU = (Read-Input "  Allow Windows 10 22H2 ESU updates (post-Oct 2025)? (Answer if building Windows 10) [Y/N]" "N").ToUpperInvariant() -eq "Y"
    }

    $UseCustomWallpaper = (Read-Input "Apply PastelPink Nautilus wallpapers? [Y/N]" "Y").ToUpperInvariant() -eq "Y"
    $UseVcRedist        = (Read-Input "Bundle Visual C++ Redistributable (2015-2022 x64 & x86)? [Y/N]" "Y").ToUpperInvariant() -eq "Y"

    Write-Host ""
    Write-Host "$script:Pink$script:cArrow$script:Reset ${script:White}Post-install offline browser$script:Reset $script:Muted(Edge is removed)$script:Reset"
    Write-Host "    $script:Muted[0] None   [1] Brave   [2] Firefox   [3] Chrome$script:Reset"
    $BrowserChoice = Read-Input "Select browser [0-3]" $BrowserChoice
} else {
    $UseNetFx3           = [bool]$NetFx3
    $UseHardwareBypass   = [bool]$HardwareBypass
    $UseCompactWindowsRE = (-not [bool]$SkipCompactWindowsRE)
    $UseAutoUpdate       = [bool]$AutoUpdate
    $IncludePreview      = [bool]$IncludePreview
    $AllowWindows10ESU   = [bool]$AllowWindows10ESU
    $UseCustomWallpaper  = (-not [bool]$NoCustomWallpaper)
    $UseVcRedist         = (-not [bool]$NoVcRedist)
}

$BrowserLabel = switch ($BrowserChoice) {
    "1"     { "Brave (Standalone Machine-Scope)" }
    "2"     { "Firefox (Offline)" }
    "3"     { "Chrome (Enterprise MSI)" }
    default { $BrowserChoice = "0"; "None" }
}

$DriverDisplay = if (-not $UseDriverInjection) {
    "Disabled"
} else {
    $baseDrv = if ($AutoScanDrivers) { "Auto-export from host" } else { $DriverFolder }
    if ($AllowUnsignedDrivers) { "$baseDrv (+ForceUnsigned)" } else { "$baseDrv (Signed only)" }
}
$UpdateDisplay = if (-not $UseAutoUpdate) {
    "Disabled"
} else {
    $flags = @()
    $flags += if ($IncludePreview) { "Stable+Preview" } else { "Stable" }
    if ($AllowWindows10ESU) { $flags += "ESU" }
    "Auto-LCU (" + ($flags -join ", ") + ")"
}

$cfgLine = ([string]$script:cH) * 58
Write-Host ""
Write-Host "$script:Pink  $script:cTL$cfgLine$script:cTR$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  ${script:Lav}Build Configuration Summary ($script:ChannelName $ScriptVersionLabel)$script:Reset"
Write-Host "$script:Pink  $script:cLM$cfgLine$script:cRM$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  DISM Binary      : $script:White$DismExe$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  Workspace        : $script:White$Workspace$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  ISO Source       : $script:White$IsoSourceLabel$script:Reset"
if ($IsoSourceChoice -eq "3") {
    Write-Host "$script:Pink  $script:cV$script:Reset  Source ISO       : $script:White$IsoPath$script:Reset"
}
Write-Host "$script:Pink  $script:cV$script:Reset  Output ISO       : $script:White$FinalISO$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  Compression      : $script:White$CompressionLabel$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  Drivers          : $script:White$DriverDisplay$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  .NET 3.5 (SxS)   : $script:White$(if ($UseNetFx3) {'Enabled'} else {'Disabled'})$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  Hardware Bypass  : $script:White$(if ($UseHardwareBypass) {'Enabled (Windows 11 only)'} else {'Disabled'})$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  Compact Recovery : $script:White$(if ($UseCompactWindowsRE) {'Enabled (Safe ResetBase)'} else {'Disabled'})$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  Windows Updates  : $script:White$UpdateDisplay$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  Wallpapers       : $script:White$(if ($UseCustomWallpaper) {'Nautilus Custom'} else {'Windows Default'})$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  Offline Browser  : $script:White$BrowserLabel$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  VC++ Redist      : $script:White$(if ($UseVcRedist) {'Enabled'} else {'Disabled'})$script:Reset"
Write-Host "$script:Pink  $script:cBL$cfgLine$script:cBR$script:Reset"
Write-Host ""

if (-not $script:IsAutoRun) {
    if ((Read-Input "Start build now? [Y/N]" "Y").ToUpperInvariant() -ne "Y") {
        Write-StepWarn "Build cancelled."
        Exit 0
    }
}

# Choosing preferred ISO source upto users
if ($IsoSourceChoice -eq "1") {
    Write-Host ""
    Write-StepSub "Preparing base ISO via $script:UupSummaryLabel..."
    $IsoResult = Invoke-FetchUupDumpIso -CacheRoot $IsoCacheDir `
        -SearchQuery $script:UupSearchQuery -BuildRegex $script:UupBuildRegex `
        -AllowInsider $script:UupAllowInsider -Language "en-us" -Edition "professional"
    $IsoPath = [string](@($IsoResult) | Where-Object { $_ -is [string] -and $_ -like "*.iso" } | Select-Object -Last 1)
    if ([string]::IsNullOrWhiteSpace($IsoPath) -or -not (Test-Path -LiteralPath $IsoPath -PathType Leaf)) {
        Write-StepErr "Failed to obtain base ISO from UUP dump."
        Exit 1
    }
} elseif ($IsoSourceChoice -eq "2") {
    Write-Host ""
    Write-StepSub "Preparing lastest Windows 11 Official ISO from Microsoft..."
    $IsoResult = Invoke-FetchMicrosoftOfficialIso -CacheRoot $IsoCacheDir -Language "English (United States)"
    $IsoPath = [string](@($IsoResult) | Where-Object { $_ -is [string] -and $_ -like "*.iso" } | Select-Object -Last 1)
    if ([string]::IsNullOrWhiteSpace($IsoPath) -or -not (Test-Path -LiteralPath $IsoPath -PathType Leaf)) {
        Write-StepErr "Failed to obtain official Windows 11 26H2 ISO from Microsoft."
        Exit 1
    }
}

$OriginalIsoBytes = (Get-Item -LiteralPath $IsoPath).Length

$DefenderExclusions = New-Object System.Collections.Generic.List[string]
$OrigTemp           = $env:TEMP
$OrigTmp            = $env:TMP
Set-ConsoleQuickEdit $false
try {
# ==============================================================================
# [01/15] Workspace Cleanup & Driver Preparation
# ==============================================================================
Write-Phase 1 "Preparing workspace & driver staging"

foreach ($h in @("zCOMPONENTS", "zDEFAULT", "zNTUSER", "zSOFTWARE", "zUSRCLASS", "zSYSTEM")) {
    reg unload "HKLM\$h" 2>$null | Out-Null
}
foreach ($mDir in @($WindowsReDir, $MountDir)) {
    if (Test-Path "$mDir\Windows") {
        & $DismExe /Unmount-Image /MountDir:"$mDir" /Discard /Quiet | Out-Null
    }
}
& $DismExe /Cleanup-Wim /Quiet | Out-Null
& $DismExe /Cleanup-Mountpoints /Quiet | Out-Null

if (Test-Path -LiteralPath $Workspace) {
    attrib.exe -R -H -S "$Workspace\*.*" /S /D 2>$null | Out-Null
    Remove-Item -LiteralPath $Workspace -Recurse -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
}

New-Item -ItemType Directory -Force -Path $MountDir     | Out-Null
New-Item -ItemType Directory -Force -Path $WindowsReDir | Out-Null
New-Item -ItemType Directory -Force -Path $ScratchDir   | Out-Null
New-Item -ItemType Directory -Force -Path $ExtractDir   | Out-Null

foreach ($mDir in @($MountDir, $WindowsReDir)) {
    $leftover = @(Get-ChildItem -LiteralPath $mDir -Force -ErrorAction SilentlyContinue)
    if ($leftover.Count -gt 0) {
        Write-StepErr "Mount directory '$mDir' is not empty (likely locked by a previous failed mount). Reboot or choose a fresh Workspace."
        Exit 1
    }
}

$pathsToExclude = @($Workspace)
if ($UseAutoUpdate) { $pathsToExclude += $UpdateCacheDir }
foreach ($exPath in $pathsToExclude) {
    try {
        Add-MpPreference -ExclusionPath "$exPath" -ErrorAction Stop | Out-Null
        $DefenderExclusions.Add($exPath)
    } catch {
        # Defender may be disabled or unavailable on stripped host installations
    }
}
$env:TEMP = $ScratchDir
$env:TMP  = $ScratchDir
Write-StepOk "Workspace & isolated DISM scratch directory ready."

$BootDriverFolder = Join-Path $Workspace "BootDrivers"
if ($UseDriverInjection) {
    if ($AutoScanDrivers) {
        Write-StepInfo "Exporting third-party drivers from host system (Host Build $HostBuild)..."
        New-Item -ItemType Directory -Force -Path $DriverFolder | Out-Null
        try {
            Export-WindowsDriver -Online -Destination $DriverFolder -ErrorAction Stop | Out-Null
            Write-StepOk "Host drivers exported to $DriverFolder"
        } catch {
            Write-StepWarn "Driver export failed ($($_.Exception.Message)) - skipping driver injection."
            $UseDriverInjection = $false
        }
    }

    if ($UseDriverInjection) {
        New-Item -ItemType Directory -Force -Path $BootDriverFolder | Out-Null
        $BootCriticalClasses = @('SCSIAdapter', 'HDC', 'Volume', 'USB', 'USBDevice', 'HIDClass', 'Mouse', 'Keyboard')
        Write-StepInfo "Filtering boot-critical drivers (NVMe/Storage/USB/HID) for boot.wim..."

        $NormDriverRoot = [System.IO.Path]::GetFullPath($DriverFolder).TrimEnd('\')
        $CopiedDirs     = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $StagedDirIdx   = 0
        $AllInfs        = Get-ChildItem -LiteralPath $DriverFolder -Recurse -Filter "*.inf" -File -ErrorAction SilentlyContinue

        foreach ($Inf in $AllInfs) {
            $Header = Get-Content -LiteralPath $Inf.FullName -TotalCount 300 -ErrorAction SilentlyContinue
            $ClassMatch = $Header | Select-String -Pattern '^\s*Class\s*=\s*"?([a-zA-Z0-9_\-]+)"?' |
                Where-Object { $_.Line -notmatch 'ClassGuid' } | Select-Object -First 1
            if ($ClassMatch) {
                $DriverClass = $ClassMatch.Matches[0].Groups[1].Value.Trim()
                if ($BootCriticalClasses -contains $DriverClass) {
                    $SrcDir = [System.IO.Path]::GetFullPath($Inf.Directory.FullName).TrimEnd('\')
                    if ($CopiedDirs.Contains($SrcDir)) { continue }
                    [void]$CopiedDirs.Add($SrcDir)

                    $StagedDirIdx++
                    $DestSubDir = Join-Path $BootDriverFolder ("drv_{0:D4}_{1}" -f $StagedDirIdx, $DriverClass)
                    New-Item -ItemType Directory -Force -Path $DestSubDir | Out-Null

                    if ($SrcDir.Equals($NormDriverRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
                        Get-ChildItem -LiteralPath $SrcDir -File -ErrorAction SilentlyContinue | ForEach-Object {
                            Copy-Item -LiteralPath $_.FullName -Destination $DestSubDir -Force -ErrorAction SilentlyContinue
                        }
                    } else {
                        # Use LiteralPath so folders containing square brackets are copied safely
                        Get-ChildItem -LiteralPath $SrcDir -ErrorAction SilentlyContinue | ForEach-Object {
                            Copy-Item -LiteralPath $_.FullName -Destination $DestSubDir -Recurse -Force -ErrorAction SilentlyContinue
                        }
                    }
                }
            }
        }
        Write-StepOk "Boot-critical drivers staged ($StagedDirIdx unique package folder(s))."
    }
}

# ==============================================================================
# [02/15] Mounting Source ISO & Selecting Edition
# ==============================================================================
Write-Phase 2 "Extracting source ISO & selecting Windows edition"

$IsoImage    = Mount-DiskImage -ImagePath $IsoPath -PassThru -ErrorAction Stop
$DriveLetter = $null
for ($attempt = 0; $attempt -lt 6; $attempt++) {
    $vol = $IsoImage | Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } | Select-Object -First 1
    if ($vol -and $vol.DriveLetter) {
        $DriveLetter = $vol.DriveLetter
        break
    }
    Start-Sleep -Milliseconds 500
}
if (-not $DriveLetter) {
    Dismount-DiskImage -ImagePath $IsoPath -ErrorAction SilentlyContinue | Out-Null
    Write-StepErr "Failed to resolve drive letter from mounted ISO."
    Exit 1
}

Write-StepInfo "Copying ISO contents from ${DriveLetter}:\ to workspace..."
robocopy "${DriveLetter}:\" "$ExtractDir" /E /MT:8 /A-:R /NFL /NDL /NJH /NJS /nc /ns /np
$RoboCode = $LASTEXITCODE
Dismount-DiskImage -ImagePath $IsoPath | Out-Null

if ($RoboCode -ge 8) {
    Write-StepErr "robocopy failed (Exit code: $RoboCode)."
    Exit 1
}
Write-StepOk "Source ISO extracted."

$InstallSystem = if (Test-Path -LiteralPath "$ExtractDir\sources\install.esd") { "esd" } else { "wim" }
$InstallPath   = "$ExtractDir\sources\install.$InstallSystem"
if (-not (Test-Path -LiteralPath $InstallPath)) {
    Write-StepErr "Neither install.wim nor install.esd found in extracted ISO."
    Exit 1
}
Set-ItemProperty -LiteralPath $InstallPath -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue
Set-ItemProperty -LiteralPath "$ExtractDir\sources\boot.wim" -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue

$AvailableImages = @(Get-WindowsImage -ImagePath $InstallPath -ErrorAction SilentlyContinue)
$ValidIndexes    = @($AvailableImages | ForEach-Object { [string]$_.ImageIndex })

Write-Host ""
& $DismExe /Get-WimInfo /WimFile:"$InstallPath"
Write-Host ""

$DefaultIdx = if ($script:IsAutoRun) { $WimIndex } elseif ($ValidIndexes.Count -gt 0) { $ValidIndexes[0] } else { "1" }
$WimIndex   = ""
while ($true) {
    $WimIndex = Read-Input "Enter edition index to build" $DefaultIdx
    if ($WimIndex -match '^\d+$' -and ($ValidIndexes.Count -eq 0 -or ($ValidIndexes -contains $WimIndex))) { break }
    if ($script:IsAutoRun) {
        $fallbackIdx = if ($ValidIndexes.Count -gt 0) { $ValidIndexes[0] } else { "1" }
        Write-StepWarn "Requested CLI index '$WimIndex' not found in image - falling back to index '$fallbackIdx'."
        $WimIndex = $fallbackIdx
        break
    }
    $validMsg = if ($ValidIndexes.Count -gt 0) { "Valid indexes: $($ValidIndexes -join ', ')" } else { "Please enter a positive integer." }
    Write-StepWarn "Invalid index '$WimIndex'. $validMsg"
}

if ($InstallSystem -eq "esd") {
    Write-StepSub "Converting install.esd (Index $WimIndex) to writable install.wim..."
    $TempWim = "$ExtractDir\sources\install.wim"
    & $DismExe /Export-Image /SourceImageFile:"$ExtractDir\sources\install.esd" /SourceIndex:$WimIndex /DestinationImageFile:"$TempWim" /Compress:fast
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $TempWim)) {
        Write-StepErr "Failed to convert install.esd to install.wim (Exit code: $LASTEXITCODE)."
        Exit 1
    }
    Remove-Item -LiteralPath "$ExtractDir\sources\install.esd" -Force
    $InstallSystem = "wim"
    $WimIndex      = "1"
    Write-StepOk "Converted to install.wim."
}

# ==============================================================================
# [03/15] Mounting install.wim & Detecting Windows Version (Clean Base State)
# ==============================================================================
Write-Phase 3 "Mounting install.wim (Index $WimIndex) & inspecting image"

# Full hydration mount (no /Optimize) prevents random sparse-mount pauses on some Insider builds
& $DismExe /Mount-Image /ImageFile:"$ExtractDir\sources\install.wim" /Index:$WimIndex /MountDir:"$MountDir"
if ($LASTEXITCODE -ne 0) {
    Write-StepErr "Failed to mount install.wim (Exit code: $LASTEXITCODE)."
    Exit 1
}

# Read Windows family, edition, build, UBR, and release tag (supports LTSC 2019 ReleaseId fallback)
$CurBuild = 0; $CurUBR = 0; $CurDisp = ""; $CurEdition = ""
Ensure-HiveUnloaded "zSOFTWARE"
try {
    reg load HKLM\zSOFTWARE "$MountDir\Windows\System32\config\SOFTWARE" 2>$null | Out-Null
    $CurProp = Get-ItemProperty -Path "HKLM:\zSOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction SilentlyContinue
    if ($CurProp.CurrentBuild)   { $CurBuild   = [int]$CurProp.CurrentBuild }
    if ($null -ne $CurProp.UBR)  { $CurUBR     = [int]$CurProp.UBR }
    if ($CurProp.DisplayVersion) { $CurDisp    = [string]$CurProp.DisplayVersion }
    elseif ($CurProp.ReleaseId)  { $CurDisp    = [string]$CurProp.ReleaseId }
    if ($CurProp.EditionID)      { $CurEdition = [string]$CurProp.EditionID }
} finally {
    Ensure-HiveUnloaded "zSOFTWARE"
}

$IsWindows11 = ($CurBuild -ge 22000)
$IsLTSC      = ($CurEdition -like "*EnterpriseS*")
$OsFamily    = if ($IsWindows11) { "Windows 11" } else { "Windows 10" }
$EditionDesc = if ([string]::IsNullOrWhiteSpace($CurEdition)) { $OsFamily } else { "$OsFamily $CurEdition" }
$OsVersionId = "$EditionDesc $CurDisp (Build $CurBuild.$CurUBR)"
Write-StepOk "Image mounted: $OsVersionId"

# Warn when host DISM is older than an Insider target image
$ActiveDismBuild = (Get-FileVersionObj $DismExe).Build
if ($CurBuild -gt 0 -and $ActiveDismBuild -gt 0 -and $CurBuild -gt ($ActiveDismBuild + 50)) {
    Write-StepWarn "Target build ($CurBuild) is newer than host DISM ($ActiveDismBuild) - Insider servicing steps may pause briefly while resolving newer manifests."
}

# Guard against injecting cross-generation host drivers
if ($UseDriverInjection -and $AutoScanDrivers -and $CurBuild -gt 0) {
    $HostIsWindows11 = ($HostBuild -ge 22000)
    if ($HostIsWindows11 -ne $IsWindows11) {
        $HostName = if ($HostIsWindows11) { "Windows 11" } else { "Windows 10" }
        Write-StepWarn "Host OS ($HostName, Build $HostBuild) differs from target ISO ($OsFamily, Build $CurBuild)."
        Write-StepWarn "Injecting cross-generation drivers can cause INACCESSIBLE_BOOT_DEVICE blue screens."
        if ((Read-Input "Continue injecting host drivers anyway? [Y/N]" "N").ToUpperInvariant() -ne "Y") {
            $UseDriverInjection = $false
            Write-StepInfo "Auto-exported driver injection disabled for safety."
        }
    }
}

Write-StepInfo "Saving pre-debloat inventory (clean base state before .NET 3.5 and LCU)..."
$InstalledCapabilities = @(Get-WindowsCapability -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue | Where-Object { $_.State -eq "Installed" })
$InstalledFeatures     = @(Get-WindowsOptionalFeature -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue | Where-Object { $_.State -eq "Enabled" })
$PackageScan           = & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Get-Packages /English
$PkgNames              = @($PackageScan | Select-String "Package Identity : " | ForEach-Object { $_.Line.Replace("Package Identity : ", "").Trim() })
$AppxScan              = @(Get-AppxProvisionedPackage -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue)

if ($InstalledCapabilities.Count -gt 0) { $InstalledCapabilities.Name | Out-File (Join-Path $Workspace "capabilities-before.txt") -Encoding UTF8 }
if ($InstalledFeatures.Count -gt 0)     { $InstalledFeatures.FeatureName | Out-File (Join-Path $Workspace "features-before.txt") -Encoding UTF8 }
$PackageScan | Out-File (Join-Path $Workspace "packages-before.txt") -Encoding UTF8
if ($AppxScan.Count -gt 0) {
    $AppxScan | ForEach-Object {
        $Fam = if ($_.PublisherId) { "$($_.DisplayName)_$($_.PublisherId)" } else { $_.DisplayName }
        "$($_.DisplayName) | $Fam | $($_.PackageName)"
    } | Out-File (Join-Path $Workspace "appx-before.txt") -Encoding UTF8
}

Ensure-HiveUnloaded "zSOFTWARE"
reg load HKLM\zSOFTWARE "$MountDir\Windows\System32\config\SOFTWARE" 2>$null | Out-Null
try {
    $BaseHive = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("zSOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages", $false)
    if ($BaseHive) {
        try {
            $FilteredPkgs = @($BaseHive.GetSubKeyNames() | Where-Object {
                $_ -notlike "Package_for_RollupFix*" -and
                $_ -notlike "Package_for_ServicingStack*" -and
                $_ -notlike "Package_for_KB*" -and
                $_ -notlike "Package_*_for_KB*"
            })
            $FilteredPkgs | Out-File (Join-Path $Workspace "hidden-packages-before.txt") -Encoding UTF8
        } finally {
            $BaseHive.Close()
            $BaseHive.Dispose()
        }
    }
} finally {
    Ensure-HiveUnloaded "zSOFTWARE"
}
Write-StepInfo "Inventory: $($AppxScan.Count) AppX $script:cDot $($InstalledFeatures.Count) Features $script:cDot $($InstalledCapabilities.Count) FOD $script:cDot $($PkgNames.Count) CBS"

# ==============================================================================
# [04/15] Removing Provisioned UWP/AppX Packages
# ==============================================================================
Write-Phase 4 "Debloating provisioned UWP/AppX apps (keeps StorePurchaseApp)"

$KeepApps = @(
    "Microsoft.DesktopAppInstaller",
    "Microsoft.NET.Native",
    "SecHealthUI",
    "Microsoft.StorePurchaseApp",
    "Microsoft.UI.Xaml",
    "Microsoft.VCLibs",
    "Microsoft.WindowsAppRuntime",
    "Microsoft.AV1VideoExtension",
    "Microsoft.AVCEncoderVideoExtension",
    "Microsoft.HEIFImageExtension",
    "Microsoft.HEVCVideoExtension",
    "Microsoft.MPEG2VideoExtension",
    "Microsoft.VP9VideoExtensions",
    "Microsoft.WebMediaExtensions",
    "Microsoft.WebpImageExtension"
)

$RemovedAppxCount = 0
foreach ($App in $AppxScan) {
    $IsKept = $false
    foreach ($Keep in $KeepApps) {
        if ($App.DisplayName -like "*$Keep*" -or $App.PackageName -like "*$Keep*") {
            $IsKept = $true
            break
        }
    }
    if (-not $IsKept) {
        Write-StepInfo "Removing $($App.DisplayName)"
        try {
            Remove-AppxProvisionedPackage -Path $MountDir -PackageName $App.PackageName -ScratchDirectory $ScratchDir -ErrorAction Stop | Out-Null
            $RemovedAppxCount++
        } catch {
            Write-StepWarn "Skipped AppX $($App.DisplayName): $($_.Exception.Message)"
        }
    } else {
        Write-StepOk "Keeping  $($App.DisplayName)"
    }
}
Write-StepOk "Removed $RemovedAppxCount provisioned AppX packages."

# ==============================================================================
# [05/15] Removing Optional Features & Capabilities (FOD) Before ResetBase
# ==============================================================================
Write-Phase 5 "Removing Optional Features & Capabilities (FOD)"

$OptionalFeatures = @(
    "Recall",
    "Internet-Explorer-Optional-amd64",
    "Printing-Foundation-InternetPrinting-Client",
    "Printing-XPSServices-Features",
    "Printing-PrintToPDFServices-Features",
    "WorkFolders-Client",
    "SMB1Protocol",
    "SMB1Protocol-Client",
    "SMB1Protocol-Server",
    "SMB1Protocol-Deprecation",
    "SmbDirect",
    "WCF-Services45",
    "WCF-TCP-PortSharing45",
    "MicrosoftWindowsPowerShellV2",
    "MicrosoftWindowsPowerShellV2Root",
    "MSRDC-Infrastructure",
    "WindowsMediaPlayer",
    "MediaPlayback",
    "IIS-WebServerRole",
    "IIS-WebServer",
    "MSMQ-Container",
    "MSMQ-Server",
    "TFTP",
    "TelnetClient",
    "SimpleTCP",
    "ServicesForNFS-ClientOnly",
    "DataCenterBridging",
    "DirectoryServices-ADAM-Client",
    "Windows-Defender-ApplicationGuard"
)

$AvailableFeatures = @(Get-WindowsOptionalFeature -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue |
    Where-Object { $_.State -ne "DisabledWithPayloadRemoved" })
$AvailFeatSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($f in $AvailableFeatures) { [void]$AvailFeatSet.Add($f.FeatureName) }

$PurgedFeatCount = 0
foreach ($FeatName in $OptionalFeatures) {
    if ($AvailFeatSet.Contains($FeatName)) {
        Write-StepInfo "Removing feature payload: $FeatName"
        try {
            Disable-WindowsOptionalFeature -Path $MountDir -FeatureName $FeatName -Remove -NoRestart -ScratchDirectory $ScratchDir -ErrorAction Stop | Out-Null
            $PurgedFeatCount++
        } catch {
            Write-StepWarn "Skipped permanent/protected feature: $FeatName"
        }
    }
}

$CapabilityPatterns = @(
    "App.StepsRecorder*",
    "App.Support.QuickAssist*",
    "App.WirelessDisplay.Connect*",
    "Browser.InternetExplorer*",
    "Hello.Face*",
    "MathRecognizer*",
    "Media.WindowsMediaPlayer*",
    "Microsoft.Wallpapers.Extended*",
    "Microsoft.Windows.PowerShell.ISE*",
    "Microsoft.Windows.WordPad*",
    "OneCoreUAP.OneSync*",
    "Print.Fax.Scan*",
    "Print.Management.Console*",
    "WMI-SNMP-Provider*",
    "Language.Handwriting*",
    "Language.OCR*",
    "Language.Speech*",
    "Language.TextToSpeech*",
    "Rsat.*",
    "VBSCRIPT*"
)

$CurrentCapabilities = Get-WindowsCapability -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue |
    Where-Object { $_.State -eq "Installed" -and $_.Name -notlike "*Language.Basic*" }

$PurgedCapCount = 0
foreach ($Cap in $CurrentCapabilities) {
    foreach ($Pat in $CapabilityPatterns) {
        if ($Cap.Name -like $Pat) {
            Write-StepInfo "Removing capability: $($Cap.Name)"
            try {
                Remove-WindowsCapability -Path $MountDir -Name $Cap.Name -ScratchDirectory $ScratchDir -ErrorAction Stop | Out-Null
                $PurgedCapCount++
            } catch {
                Write-StepWarn "Skipped permanent capability: $($Cap.Name)"
            }
            break
        }
    }
}
Write-StepOk "Optional Features ($PurgedFeatCount) & FOD ($PurgedCapCount) cleanup finished."

# ==============================================================================
# [06/15] Component Store Cleanup & ResetBase
# ==============================================================================
Write-Phase 6 "Running Component Store cleanup (ResetBase)"

if ($CurBuild -ge 18362) {
    Write-StepInfo "Disabling Reserved Storage..."
    & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Set-ReservedStorageState /State:Disabled /Quiet | Out-Null
}

$CleanupLog = Join-Path $Workspace "dism-cleanup.log"
Write-StepSub "Executing DISM /StartComponentCleanup /ResetBase (clean WinSxS state)..."
& $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Cleanup-Image /StartComponentCleanup /ResetBase /LogPath:"$CleanupLog"
if ($LASTEXITCODE -eq 0) {
    Write-StepOk "Component Store compacted with ResetBase."
} else {
    Write-StepInfo "ResetBase skipped by CBS (Code $LASTEXITCODE - checkpoint or pending state) - running standard cleanup..."
    & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Cleanup-Image /StartComponentCleanup /LogPath:"$CleanupLog"
    if ($LASTEXITCODE -eq 0) {
        Write-StepOk "Standard Component Cleanup succeeded."
    } else {
        Write-StepWarn "Component Cleanup exited with code $LASTEXITCODE (see $CleanupLog). Image remains intact."
    }
}

# ==============================================================================
# [07/15] Unlocking & Removing Hidden CBS Packages
# ==============================================================================
Write-Phase 7 "Unlocking & removing hidden CBS packages"

$CbsTargetPatterns = @(
    # Core bloat (Windows 10 & Windows 11)
    "*OneDrive-Setup*",
    "*Internet-Browser-Package*",
    "*Windows-Browser-Package*",
    "*Edge-WebView-FOD*",
    "*NewTabPageHost*",
    "*InternetExplorer*",
    "*QuickAssist*",
    "*StepsRecorder*",
    "*TabletPCMath*",
    "*Wallpaper-Content-Extended*",
    "*WordPad*",
    "*RemoteAssistance*",
    "*Printing-XPSServices*",
    "*Printing-XpsDocumentWriter*",
    "*FaxServices*",
    "*ContactSupport*",
    "*WorkFolders*",
    "*RetailDemo*",
    "*Windows-AI-Copilot*",
    "*Microsoft-Copilot-Package*",
    "*UserExperience-AIX-Package*",
    "*UserExperience-Recall-Package*",
    "*FlipGridPWA*",
    "*OutlookPWA*",
    "*CEIPEnable*",
    "*Recall*",
    "*LanguageFeatures-Handwriting*",
    "*LanguageFeatures-OCR*",
    "*LanguageFeatures-Speech*",
    "*LanguageFeatures-TextToSpeech*",
    "*PowerShell-ISE*",
    "*OpenSSH-Server*",
    "*Customer-Experience-Improvement*",
    "*MicrosoftEdgeDevToolsClient*",
    "*ScreenSavers-3D*",
    "*WinSATMediaFiles*",
    "*MultiPoint*",
    "*Windows-Embedded-*",
    "*Client-AssignedAccess*",
    "*Windows-PAW*",

    # Deep clean
    "*Holographic-Desktop*",
    "*ApplicationGuard*",
    "*Windows-HVSI*",
    "*WMPNetworkSharingService*",
    "*WindowsMediaPlayer-Troubleshooters*",
    "*MediaPlayer-Payload*",
    "*AppManagement-AppV*",
    "*AppManagement-UEV*",
    "*DirectoryServices-ADAM*",
    "*MSMQ*",
    "*IIS-WebServer*",
    "*DataCenterBridging*",
    "*PeerDist*",
    "*EnterpriseClientSync*",
    "*OfflineFiles*",
    "*Host-Guardian*",
    "*HgsClient*",
    "*Shielded-VM*",
    "*SimpleTCP*",
    "*Telnet-Client*",
    "*TFTP-Client*",
    "*NFS-*",
    "*ClientForNFS*",
    "*Client-ShellLauncher*",
    "*Client-EmbeddedExp*",
    "*Management-SecureAssessment*",
    "*IoTUAP*",
    "*WindowsIoT*",
    "*Help-ClientOOBE*",
    "*Help-ClientUA*",
    "*Server-Help-Package*"
)

Write-StepSub "Unlocking CBS visibility & ownership for Installed target packages..."
$CbsBackupMap = Unlock-OfflineCbsPackages -MountPath $MountDir -TargetPatterns $CbsTargetPatterns

$ProtectedCbs  = Get-ProtectedCbsPatterns
$TargetPkgList = New-Object System.Collections.Generic.List[string]

# Only target Installed packages
$UnlockedPackages = Get-WindowsPackage -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue |
    Where-Object { $_.PackageState -eq "Installed" }

foreach ($Pkg in $UnlockedPackages) {
    $isProt = $false
    foreach ($p in $ProtectedCbs) {
        if ($Pkg.PackageName -like $p) { $isProt = $true; break }
    }
    if ($isProt) { continue }

    foreach ($Pattern in $CbsTargetPatterns) {
        if ($Pkg.PackageName -like $Pattern) {
            $TargetPkgList.Add($Pkg.PackageName)
            break
        }
    }
}

$CbsRemoved    = 0
$RemovedCbsSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$FailedCodes   = New-Object System.Collections.Generic.HashSet[int]
$BatchSize     = 10

for ($i = 0; $i -lt $TargetPkgList.Count; $i += $BatchSize) {
    $end   = [Math]::Min($i + $BatchSize - 1, $TargetPkgList.Count - 1)
    $chunk = @($TargetPkgList[$i..$end])

    $dismArgs = @("/Image:$MountDir", "/ScratchDir:$ScratchDir", "/Remove-Package")
    foreach ($pkgName in $chunk) {
        $dismArgs += "/PackageName:$pkgName"
    }
    $dismArgs += @("/Quiet", "/NoRestart")

    Write-StepInfo "Removing CBS batch ($([int]($i / $BatchSize) + 1)): $($chunk.Count) package(s)..."
    & $DismExe @dismArgs | Out-Null

    if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq 3010) {
        foreach ($pkgName in $chunk) { [void]$RemovedCbsSet.Add($pkgName) }
        $CbsRemoved += $chunk.Count
    } else {
        Write-StepInfo "Batch encountered protected/permanent package (Code $LASTEXITCODE) - retrying individually..."
        foreach ($pkgName in $chunk) {
            & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Remove-Package /PackageName:"$pkgName" /Quiet /NoRestart | Out-Null
            if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq 3010) {
                Write-StepInfo "  Removed $pkgName"
                [void]$RemovedCbsSet.Add($pkgName)
                $CbsRemoved++
            } else {
                [void]$FailedCodes.Add($LASTEXITCODE)
            }
        }
    }
}

# Roll back metadata for every unlocked package that was not actually removed
$UnremovedCbs = @($CbsBackupMap.Keys | Where-Object { -not $RemovedCbsSet.Contains($_) })
if ($UnremovedCbs.Count -gt 0) {
    $codeNote = if ($FailedCodes.Count -gt 0) { " (Codes: $(($FailedCodes | Sort-Object) -join ', '))" } else { "" }
    Write-StepInfo "Restoring CBS metadata for $($UnremovedCbs.Count) permanent/unremoved package(s)$codeNote..."
    Restore-FailedCbsUnlocks -MountPath $MountDir -BackupMap $CbsBackupMap -FailedPackages $UnremovedCbs
}

# Clean orphaned Default App Associations via XML DOM
Write-StepInfo "Cleaning orphaned Default App Associations..."
$AssocFile = Join-Path $Workspace "appassoc.xml"
& $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Export-DefaultAppAssociations:"$AssocFile" | Out-Null
if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $AssocFile)) {
    try {
        [xml]$XmlDoc = Get-Content -LiteralPath $AssocFile -Raw -Encoding UTF8
        $RemovedNodes = 0
        if ($XmlDoc.DefaultAssociations -and $XmlDoc.DefaultAssociations.Association) {
            $Nodes = @($XmlDoc.DefaultAssociations.Association)
            foreach ($Node in $Nodes) {
                $progId  = [string]$Node.ProgId
                $appName = [string]$Node.ApplicationName
                if (($progId -match 'MicrosoftEdge|Zune|Bing|Xbox') -or ($appName -match 'MicrosoftEdge|Zune|Bing|Xbox')) {
                    [void]$Node.ParentNode.RemoveChild($Node)
                    $RemovedNodes++
                }
            }
        }
        $XmlSettings = New-Object System.Xml.XmlWriterSettings
        $XmlSettings.Encoding = New-Object System.Text.UTF8Encoding($false)
        $XmlSettings.Indent   = $true
        $Writer = [System.Xml.XmlWriter]::Create($AssocFile, $XmlSettings)
        try {
            $XmlDoc.Save($Writer)
        } finally {
            $Writer.Close()
        }
        & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Import-DefaultAppAssociations:"$AssocFile" | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-StepOk "Cleaned $RemovedNodes orphaned default app association(s)."
        } else {
            Write-StepWarn "DISM /Import-DefaultAppAssociations exited with code $LASTEXITCODE."
        }
    } catch {
        Write-StepWarn "Failed to sanitize appassoc.xml: $($_.Exception.Message)"
    }
} else {
    Write-StepInfo "No custom default app associations present (Code $LASTEXITCODE) - skipped."
}

# Capture accurate post-debloat inventory right here
$AfterCapabilities = @(Get-WindowsCapability -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue | Where-Object { $_.State -eq "Installed" })
$AfterFeatures     = @(Get-WindowsOptionalFeature -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue | Where-Object { $_.State -eq "Enabled" })
$AfterPkgScan      = & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Get-Packages /English
$AfterPkgNames     = @($AfterPkgScan | Select-String "Package Identity : " | ForEach-Object { $_.Line.Replace("Package Identity : ", "").Trim() })
$AfterAppx         = @(Get-AppxProvisionedPackage -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue)
Write-StepOk "Removed $CbsRemoved CBS package(s) cleanly."
Write-StepInfo "Post-debloat: $($AfterAppx.Count) AppX $script:cDot $($AfterFeatures.Count) Features $script:cDot $($AfterCapabilities.Count) FOD $script:cDot $($AfterPkgNames.Count) CBS"

# ==============================================================================
# [08/15] .NET 3.5, Auto-LCU, Purging Edge/EdgeCore/WebView2, OneDrive & SystemApps
# ==============================================================================
Write-Phase 8 "Integrating .NET 3.5/Updates (if enabled), purging Edge/WebView2/OneDrive & unlocking DMA"

$NetFx3Succeeded = $false
if ($UseNetFx3) {
    $SxsDir    = "$ExtractDir\sources\sxs"
    $NetFx3Cab = Get-ChildItem -LiteralPath $SxsDir -Filter "*netfx3*.cab" -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($NetFx3Cab) {
        $NetFx3State = (Get-WindowsOptionalFeature -Path $MountDir -FeatureName "NetFx3" -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue).State
        if ($NetFx3State -eq "Enabled") {
            Write-StepInfo ".NET Framework 3.5 is already enabled."
            $NetFx3Succeeded = $true
        } else {
            Write-StepSub "Integrating .NET Framework 3.5 from SxS..."
            & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Enable-Feature /FeatureName:NetFx3 /All /LimitAccess /Source:"$SxsDir" /Quiet /NoRestart
            if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq 3010) {
                Write-StepOk ".NET Framework 3.5 integrated."
                $NetFx3Succeeded = $true
            } else {
                Write-StepWarn ".NET 3.5 integration exited with code $LASTEXITCODE."
            }
        }
    } else {
        Write-StepWarn "NetFx3 .cab not found in '$SxsDir' - skipping."
    }
}

$UpdatesApplied = $false
if ($UseAutoUpdate) {
    if ($CurBuild -gt 0) {
        $UpdatesApplied = [bool](Invoke-AutoWindowsUpdate -MountPath $MountDir `
            -Build $CurBuild -UBR $CurUBR -DisplayVersion $CurDisp `
            -IsLTSC $IsLTSC -IncludePreview $IncludePreview -AllowWindows10ESU $AllowWindows10ESU `
            -CacheDir $UpdateCacheDir -ScratchDir $ScratchDir -DismExe $DismExe)

        if ($UpdatesApplied) {
            Ensure-HiveUnloaded "zSOFTWARE"
            try {
                reg load HKLM\zSOFTWARE "$MountDir\Windows\System32\config\SOFTWARE" 2>$null | Out-Null
                $NewProp = Get-ItemProperty -Path "HKLM:\zSOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction SilentlyContinue
                if ($null -ne $NewProp.UBR)  { $CurUBR  = [int]$NewProp.UBR }
                if ($NewProp.DisplayVersion) { $CurDisp = [string]$NewProp.DisplayVersion }
            } finally {
                Ensure-HiveUnloaded "zSOFTWARE"
            }
            $OsVersionId = "$EditionDesc $CurDisp (Build $CurBuild.$CurUBR)"
            Write-StepOk "Updated OS version: $OsVersionId"
        }
    } else {
        Write-StepWarn "Could not read OS build from mounted hive - skipping updates."
    }
}

# Full Edge, EdgeCore, WebView2, and OneDrive
$ManualDeletePaths = @(
    "$MountDir\Program Files (x86)\Microsoft\Edge",
    "$MountDir\Program Files (x86)\Microsoft\EdgeUpdate",
    "$MountDir\Program Files (x86)\Microsoft\EdgeCore",
    "$MountDir\Program Files (x86)\Microsoft\EdgeWebView",
    "$MountDir\Windows\System32\Microsoft-Edge-Webview",
    "$MountDir\Windows\System32\OneDriveSetup.exe",
    "$MountDir\Windows\SysWOW64\OneDriveSetup.exe"
)

foreach ($Target in $ManualDeletePaths) {
    if (Test-Path -LiteralPath $Target) {
        if (Remove-PathForce $Target) {
            Write-StepInfo "Removed $($Target.Replace($MountDir, ''))"
        } else {
            Write-StepWarn "Could not fully remove $($Target.Replace($MountDir, ''))"
        }
    }
}

# Remove obsolete SystemApps
$SystemAppPatterns = @(
    "Microsoft.Windows.PeopleExperienceHost_*",
    "Microsoft.Windows.ParentalControls_*",
    "Microsoft.Windows.NarratorQuickStart_*",
    "Microsoft.Windows.CallingShellApp_*",
    "Microsoft.ECApp_*"
)
$SysAppsRoot = "$MountDir\Windows\SystemApps"
if (Test-Path -LiteralPath $SysAppsRoot) {
    foreach ($Pat in $SystemAppPatterns) {
        Get-ChildItem -LiteralPath $SysAppsRoot -Directory -Filter $Pat -ErrorAction SilentlyContinue | ForEach-Object {
            if (Remove-PathForce $_.FullName) {
                Write-StepInfo "Removed SystemApp: $($_.Name)"
            }
        }
    }
}

$DmaPolicyJson = "$MountDir\Windows\System32\IntegratedServicesRegionPolicySet.json"
if (Test-Path -LiteralPath $DmaPolicyJson) {
    takeown.exe /F "$DmaPolicyJson" /A 2>$null | Out-Null
    icacls.exe "$DmaPolicyJson" /grant "*S-1-5-32-544:(F)" /C /Q 2>$null | Out-Null
    $JsonRaw = Get-Content -LiteralPath $DmaPolicyJson -Raw -Encoding UTF8
    $JsonRaw = $JsonRaw -replace '"defaultState"\s*:\s*"disabled"', '"defaultState": "enabled"'
    [System.IO.File]::WriteAllText($DmaPolicyJson, $JsonRaw, (New-Object System.Text.UTF8Encoding $false))
    Write-StepOk "DMA Region Policy unlocked."
}

# ==============================================================================
# [09/15] Registry
# ==============================================================================
Write-Phase 9 "Applying registry tweaks, IFEO blocks & scheduled task cleanup"

foreach ($h in @("zUSRCLASS", "zDEFAULT", "zNTUSER", "zSOFTWARE", "zSYSTEM")) {
    Ensure-HiveUnloaded $h
}

try {
    $HiveMap = @(
        @{ Name = "zDEFAULT";  Path = "$MountDir\Windows\System32\config\default" },
        @{ Name = "zNTUSER";   Path = "$MountDir\Users\Default\ntuser.dat" },
        @{ Name = "zSOFTWARE"; Path = "$MountDir\Windows\System32\config\SOFTWARE" },
        @{ Name = "zSYSTEM";   Path = "$MountDir\Windows\System32\config\SYSTEM" }
    )
    foreach ($hv in $HiveMap) {
        reg load "HKLM\$($hv.Name)" "$($hv.Path)" 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Write-StepWarn "Failed to load offline hive $($hv.Name) ($($hv.Path))."
        }
    }

    if ($UseHardwareBypass -and $IsWindows11) {
        Set-RegistryValue 'HKLM\zDEFAULT\Control Panel\UnsupportedHardwareNotificationCache' 'SV1' 'REG_DWORD' '0'
        Set-RegistryValue 'HKLM\zDEFAULT\Control Panel\UnsupportedHardwareNotificationCache' 'SV2' 'REG_DWORD' '0'
        Set-RegistryValue 'HKLM\zNTUSER\Control Panel\UnsupportedHardwareNotificationCache'  'SV1' 'REG_DWORD' '0'
        Set-RegistryValue 'HKLM\zNTUSER\Control Panel\UnsupportedHardwareNotificationCache'  'SV2' 'REG_DWORD' '0'
        Set-RegistryValue 'HKLM\zSYSTEM\Setup\LabConfig' 'BypassCPUCheck'        'REG_DWORD' '1'
        Set-RegistryValue 'HKLM\zSYSTEM\Setup\LabConfig' 'BypassRAMCheck'        'REG_DWORD' '1'
        Set-RegistryValue 'HKLM\zSYSTEM\Setup\LabConfig' 'BypassSecureBootCheck' 'REG_DWORD' '1'
        Set-RegistryValue 'HKLM\zSYSTEM\Setup\LabConfig' 'BypassStorageCheck'    'REG_DWORD' '1'
        Set-RegistryValue 'HKLM\zSYSTEM\Setup\LabConfig' 'BypassTPMCheck'        'REG_DWORD' '1'
        Set-RegistryValue 'HKLM\zSYSTEM\Setup\MoSetup'   'AllowUpgradesWithUnsupportedTPMOrCPU' 'REG_DWORD' '1'
    }

    # Content Delivery & Start Menu
    $cdm = 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
    foreach ($val in @(
        'OemPreInstalledAppsEnabled', 'PreInstalledAppsEnabled', 'PreInstalledAppsEverEnabled',
        'SilentInstalledAppsEnabled', 'ContentDeliveryAllowed', 'FeatureManagementEnabled',
        'SoftLandingEnabled', 'SubscribedContentEnabled', 'SubscribedContent-310093Enabled',
        'SubscribedContent-338387Enabled', 'SubscribedContent-338388Enabled', 'SubscribedContent-338389Enabled',
        'SubscribedContent-338393Enabled', 'SubscribedContent-353694Enabled', 'SubscribedContent-353696Enabled',
        'RotatingLockScreenEnabled', 'RotatingLockScreenOverlayEnabled', 'SystemPaneSuggestionsEnabled'
    )) {
        Set-RegistryValue $cdm $val 'REG_DWORD' '0'
    }
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsConsumerFeatures'     'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableConsumerAccountStateContent' 'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableCloudOptimizedContent'       'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\PushToInstall'        'DisablePushToInstall'               'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\MRT'                  'DontOfferThroughWUAU'               'REG_DWORD' '1'
    Remove-RegistryValue "$cdm\Subscriptions"
    Remove-RegistryValue "$cdm\SuggestedApps"

    if ($IsWindows11) {
        [Microsoft.Win32.Registry]::SetValue(
            'HKEY_LOCAL_MACHINE\zSOFTWARE\Microsoft\PolicyManager\current\device\Start',
            'ConfigureStartPins',
            '{"pinnedList": []}',
            [Microsoft.Win32.RegistryValueKind]::String
        )
    }

    # Local accounts, Reserved Storage, and BitLocker
    Set-RegistryValue 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\OOBE'           'BypassNRO'               'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\ReserveManager' 'ShippedWithReserves'     'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zSYSTEM\ControlSet001\Control\BitLocker'                   'PreventDeviceEncryption' 'REG_DWORD' '1'

    # Disable unnecessary background services
    foreach ($svc in @(
        'SysMain', 'DiagTrack', 'TrkWks', 'MapsBroker', 'SDRSVC', 'wbengine', 'fhsvc',
        'wisvc', 'RemoteRegistry', 'PhoneSvc', 'RetailDemo', 'shpamsvc', 'dmwappushservice',
        'BcastDVRUserService', 'UCPD', 'Sense'
    )) {
        $svcKey = "HKLM\zSYSTEM\ControlSet001\Services\$svc"
        reg query "$svcKey" 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Set-RegistryValue "$svcKey" 'Start' 'REG_DWORD' '4'
        }
    }

    # Silent IFEO redirection using systray.exe (exits cleanly with code 0 without unexpanded env-var lookups)
    foreach ($exe in @('CompatTelRunner.exe', 'DeviceCensus.exe', 'wermgr.exe', 'GameBarPresenceWriter.exe')) {
        Set-RegistryValue "HKLM\zSOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\$exe" 'Debugger' 'REG_SZ' 'systray.exe'
    }

    # Taskbar, Chat, Widgets, Background Apps, and QOL
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Windows Chat'                   'ChatIcon'                  'REG_DWORD' '3'
    Set-RegistryValue 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarMn'                 'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarDa'                 'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'Start_IrisRecommendations' 'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' 'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zNTUSER\Control Panel\Accessibility\StickyKeys'                      'Flags'                     'REG_SZ'    '506'

    # Windows 10 taskbar cleanup (harmless on Windows 11)
    Set-RegistryValue 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\Feeds'             'ShellFeedsTaskbarViewMode' 'REG_DWORD' '2'
    Set-RegistryValue 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\Search'            'SearchboxTaskbarMode'      'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ShowCortanaButton'         'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer'        'HideSCAMeetNow'            'REG_DWORD' '1'

    # Telemetry & Privacy
    Set-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\Privacy' 'TailoredExperiencesWithDiagnosticDataEnabled' 'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy' 'HasAccepted' 'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\Input\TIPC' 'Enabled' 'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\InputPersonalization' 'RestrictImplicitInkCollection'  'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\InputPersonalization' 'RestrictImplicitTextCollection' 'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\InputPersonalization\TrainedDataStore' 'HarvestContacts' 'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\Personalization\Settings' 'AcceptedPrivacyPolicy' 'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' 'REG_DWORD' '0'

    # Block forced inbox apps
    Set-RegistryValue 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Orchestrator\UScheduler_Oobe\OutlookUpdate' 'workCompleted' 'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Orchestrator\UScheduler\OutlookUpdate'      'workCompleted' 'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Orchestrator\UScheduler\DevHomeUpdate'      'workCompleted' 'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Teams'                'DisableInstallation' 'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Windows Mail' 'PreventRun'          'REG_DWORD' '1'

    # Disable folder auto-discovery reliably via NTUSER Software\Classes (plus UsrClass.dat when present)
    Set-RegistryValue 'HKLM\zNTUSER\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags\AllFolders\Shell' 'FolderType' 'REG_SZ' 'NotSpecified'
    $UsrClassPath = "$MountDir\Users\Default\AppData\Local\Microsoft\Windows\UsrClass.dat"
    if (Test-Path -LiteralPath $UsrClassPath) {
        reg load HKLM\zUSRCLASS "$UsrClassPath" 2>$null | Out-Null
        Set-RegistryValue 'HKLM\zUSRCLASS\Local Settings\Software\Microsoft\Windows\Shell\Bags\AllFolders\Shell' 'FolderType' 'REG_SZ' 'NotSpecified'
    }

    # Search, Bing, Copilot, Recall, Delivery Optimization, OneDrive, GameDVR, Edge leftovers, and Hibernation
    Set-RegistryValue 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\SearchSettings' 'IsDynamicSearchBoxEnabled' 'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Windows Search'       'ConnectedSearchUseWeb'     'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Windows Search'       'DisableWebSearch'          'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\Search'  'BingSearchEnabled'         'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\Search'  'CortanaConsent'            'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Dsh'                          'AllowNewsAndInterests'     'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Windows Feeds'        'EnableFeeds'               'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\WindowsCopilot'       'TurnOffWindowsCopilot'     'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Edge'                         'HubsSidebarEnabled'        'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Explorer'             'DisableSearchBoxSuggestions' 'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\WindowsAI'            'DisableAIDataAnalysis'     'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\WindowsAI'            'TurnOffSavingSnapshots'    'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode'            'REG_DWORD' '0'
    Remove-RegistryValue 'HKLM\zSOFTWARE\Microsoft\Active Setup\Installed Components\{8A69D345-D564-463c-AFF1-A69D9E530F96}'
    Remove-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\Run' 'OneDriveSetup'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\OneDrive'           'DisableFileSyncNGSC'           'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled'           'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\GameDVR'            'AllowGameDVR'                  'REG_DWORD' '0'
    Remove-RegistryValue 'HKLM\zSOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge'
    Remove-RegistryValue 'HKLM\zSOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft Edge Update'
    Remove-RegistryValue 'HKLM\zSOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Microsoft EdgeWebView'
    Set-RegistryValue 'HKLM\zSOFTWARE\Microsoft\EdgeUpdate'                          'DoNotUpdateToEdgeWithChromium' 'REG_DWORD' '1'
    Set-RegistryValue 'HKLM\zSYSTEM\ControlSet001\Control\Power'                     'HibernateEnabledDefault'       'REG_DWORD' '0'
    Set-RegistryValue 'HKLM\zSYSTEM\ControlSet001\Control\Power'                     'HibernateEnabled'              'REG_DWORD' '0'

    # Remove telemetry, UCPD, and background maintenance scheduled tasks
    $tasksPath = "$MountDir\Windows\System32\Tasks\Microsoft\Windows"
    $TasksToRemove = @(
        "Application Experience\Microsoft Compatibility Appraiser",
        "Application Experience\ProgramDataUpdater",
        "AppxDeploymentClient\UCPD velocity",
        "Autochk\Proxy",
        "Chkdsk\Proxy",
        "Customer Experience Improvement Program",
        "DiskDiagnostic",
        "Feedback\Siuf",
        "Maintenance\WinSAT",
        "Maps",
        "PI",
        "Power Efficiency Diagnostics",
        "Shell\FamilySafetyMonitor",
        "Shell\FamilySafetyRefreshTask",
        "Windows Error Reporting\QueueReporting"
    )
    foreach ($t in $TasksToRemove) {
        Remove-Item -Path (Join-Path $tasksPath $t) -Recurse -Force -ErrorAction SilentlyContinue
    }

    Write-StepOk "Offline registry tweaks, IFEO blocks & task cleanup applied."
} finally {
    foreach ($h in @("zUSRCLASS", "zDEFAULT", "zNTUSER", "zSOFTWARE", "zSYSTEM")) {
        Ensure-HiveUnloaded $h
    }
}

# ==============================================================================
# [10/15] Driver Injection, Safe Windows RE Compaction & Servicing Cleanup
# ==============================================================================
Write-Phase 10 "Injecting OS drivers, compacting Windows Recovery Environment & clearing caches"

if ($UseDriverInjection) {
    $InfCount = (Get-ChildItem -LiteralPath $DriverFolder -Recurse -Filter "*.inf" -File -ErrorAction SilentlyContinue | Measure-Object).Count
    if ($InfCount -gt 0) {
        Write-StepSub "Injecting $InfCount driver package(s) into offline OS..."
        $drvArgs = @("/Image:$MountDir", "/ScratchDir:$ScratchDir", "/Add-Driver", "/Driver:$DriverFolder", "/Recurse")
        if ($AllowUnsignedDrivers) { $drvArgs += "/ForceUnsigned" }
        & $DismExe @drvArgs | Out-Null
        if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq 3010) {
            Write-StepOk "OS driver injection completed cleanly."
        } else {
            Write-StepWarn "DISM /Add-Driver exited with code $LASTEXITCODE (some packages may have been skipped)."
        }
    }
} else {
    Write-StepInfo "Driver injection skipped."
}

# Safe Windows Recovery Environment compaction
$WindowsReCompacted = $false
$WindowsReSavedMb   = 0
if ($UseCompactWindowsRE) {
    $WindowsRePath = "$MountDir\Windows\System32\Recovery\Winre.wim"
    if (Test-Path -LiteralPath $WindowsRePath) {
        Write-StepSub "Safely compacting Winre.wim (preserving recovery environment)..."
        $WindowsReBeforeBytes = (Get-Item -LiteralPath $WindowsRePath -Force).Length
        $WindowsReWork        = Join-Path $Workspace "WindowsRe_work.wim"
        $WindowsReOpt         = Join-Path $Workspace "WindowsRe_optimized.wim"
        if (Test-Path -LiteralPath $WindowsReWork) { Remove-Item -LiteralPath $WindowsReWork -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $WindowsReOpt)  { Remove-Item -LiteralPath $WindowsReOpt  -Force -ErrorAction SilentlyContinue }

        attrib.exe -H -S -R "$WindowsRePath" 2>$null | Out-Null
        takeown.exe /F "$WindowsRePath" /A 2>$null | Out-Null
        icacls.exe "$WindowsRePath" /grant "*S-1-5-32-544:(F)" /C /Q 2>$null | Out-Null

        Copy-Item -LiteralPath $WindowsRePath -Destination $WindowsReWork -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -LiteralPath $WindowsReWork -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue

        if (Test-Path -LiteralPath $WindowsReWork) {
            & $DismExe /Mount-Image /ImageFile:"$WindowsReWork" /Index:1 /MountDir:"$WindowsReDir" | Out-Null
            if ($LASTEXITCODE -eq 0) {
                & $DismExe /Image:"$WindowsReDir" /ScratchDir:"$ScratchDir" /Cleanup-Image /StartComponentCleanup /ResetBase /Quiet | Out-Null
                if ($LASTEXITCODE -ne 0) {
                    & $DismExe /Image:"$WindowsReDir" /ScratchDir:"$ScratchDir" /Cleanup-Image /StartComponentCleanup /Quiet | Out-Null
                }

                & $DismExe /Unmount-Image /MountDir:"$WindowsReDir" /Commit | Out-Null
                if ($LASTEXITCODE -eq 0) {
                    & $DismExe /Export-Image /SourceImageFile:"$WindowsReWork" /SourceIndex:1 /DestinationImageFile:"$WindowsReOpt" /Compress:max | Out-Null
                    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $WindowsReOpt) -and ((Get-Item -LiteralPath $WindowsReOpt).Length -gt 50MB)) {
                        $WindowsReAfterBytes = (Get-Item -LiteralPath $WindowsReOpt).Length
                        if ($WindowsReAfterBytes -lt $WindowsReBeforeBytes) {
                            Move-Item -LiteralPath $WindowsReOpt -Destination $WindowsRePath -Force
                            $WindowsReSavedMb   = [Math]::Round(($WindowsReBeforeBytes - $WindowsReAfterBytes) / 1MB, 1)
                            $WindowsReCompacted = $true
                            Write-StepOk "Winre.wim compacted cleanly (Saved $WindowsReSavedMb MB)."
                        } else {
                            Remove-Item -LiteralPath $WindowsReOpt -Force -ErrorAction SilentlyContinue
                            Write-StepInfo "Winre.wim already optimal - kept original image."
                        }
                    } else {
                        if (Test-Path -LiteralPath $WindowsReOpt) { Remove-Item -LiteralPath $WindowsReOpt -Force -ErrorAction SilentlyContinue }
                        Write-StepWarn "Winre.wim re-export skipped - keeping original recovery image."
                    }
                } else {
                    Write-StepWarn "Failed to commit Winre.wim (Code $LASTEXITCODE) - discarding changes to keep original intact."
                    & $DismExe /Unmount-Image /MountDir:"$WindowsReDir" /Discard /Quiet | Out-Null
                }
            } else {
                Write-StepWarn "Could not mount Winre.wim (Code $LASTEXITCODE) - skipping recovery compaction."
            }
            if (Test-Path -LiteralPath $WindowsReWork) { Remove-Item -LiteralPath $WindowsReWork -Force -ErrorAction SilentlyContinue }
        }
        attrib.exe +H +S "$WindowsRePath" 2>$null | Out-Null
    } else {
        Write-StepInfo "Winre.wim not present in this image - skipped."
    }
}

if (-not $UpdatesApplied -and -not $NetFx3Succeeded) {
    Remove-Item -Path "$MountDir\Windows\WinSxS\Temp\*"        -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -Path "$MountDir\Windows\WinSxS\InstallTemp\*" -Recurse -Force -ErrorAction SilentlyContinue
}
Remove-Item -Path "$MountDir\Windows\SoftwareDistribution\Download\*"  -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -Path "$MountDir\Windows\SoftwareDistribution\DataStore\*" -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -Path "$MountDir\Windows\Logs\*"                           -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -Path "$MountDir\Windows\Panther\*"                        -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -Path "$MountDir\Windows\Temp\*"                           -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -Path "$MountDir\Windows\INF\setupapi.*.log"               -Force          -ErrorAction SilentlyContinue
Write-StepOk "Temporary servicing caches & build logs cleared."

# ==============================================================================
# [11/15] Applying Custom Wallpapers
# ==============================================================================
Write-Phase 11 "Applying wallpapers & verifying image state"

if ($UseCustomWallpaper) {
    $HomeWallUrl = "https://raw.githubusercontent.com/epiphany-sudo/Nautilus_NZZT_Experimental/refs/heads/NZZT_Open/Wallpaper/NZZTHomeScreen.jpg"
    $LockWallUrl = "https://raw.githubusercontent.com/epiphany-sudo/Nautilus_NZZT_Experimental/refs/heads/NZZT_Open/Wallpaper/NZZTLockScreen.jpg"
    $TempHome    = Join-Path $Workspace "NZZTHomeScreen.jpg"
    $TempLock    = Join-Path $Workspace "NZZTLockScreen.jpg"
    $Wall4KDir   = "$MountDir\Windows\Web\4K\Wallpaper\Windows"
    $WallStdDir  = "$MountDir\Windows\Web\Wallpaper\Windows"
    $ScreenDir   = "$MountDir\Windows\Web\Screen"

    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13

    try {
        Invoke-WebRequest -Uri $HomeWallUrl -OutFile $TempHome -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
        if ((Test-Path -LiteralPath $TempHome) -and ((Get-Item -LiteralPath $TempHome).Length -gt 10240)) {
            foreach ($Dir in @($Wall4KDir, $WallStdDir)) {
                if (Test-Path -LiteralPath $Dir) {
                    takeown.exe /F "$Dir" /R /A /D Y 2>$null | Out-Null
                    icacls.exe "$Dir" /grant "*S-1-5-32-544:(F)" /T /C /Q 2>$null | Out-Null
                }
            }
            if (Test-Path -LiteralPath $Wall4KDir) {
                Get-ChildItem -LiteralPath $Wall4KDir -Filter "*.jpg" -File | ForEach-Object {
                    Set-ItemProperty -LiteralPath $_.FullName -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue
                    Copy-Item -LiteralPath $TempHome -Destination $_.FullName -Force
                }
            }
            if (Test-Path -LiteralPath $WallStdDir) {
                foreach ($FileName in @("img0.jpg", "img19.jpg")) {
                    $TargetFile = Join-Path $WallStdDir $FileName
                    if (Test-Path -LiteralPath $TargetFile) { Set-ItemProperty -LiteralPath $TargetFile -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue }
                    Copy-Item -LiteralPath $TempHome -Destination $TargetFile -Force
                }
            }
            Write-StepOk "Applied Nautilus desktop wallpapers (4K & standard)."
        }
    } catch {
        Write-StepWarn "Desktop wallpaper download failed ($($_.Exception.Message)) - keeping defaults."
    }

    try {
        Invoke-WebRequest -Uri $LockWallUrl -OutFile $TempLock -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
        if ((Test-Path -LiteralPath $TempLock) -and ((Get-Item -LiteralPath $TempLock).Length -gt 10240) -and (Test-Path -LiteralPath $ScreenDir)) {
            takeown.exe /F "$ScreenDir" /R /A /D Y 2>$null | Out-Null
            icacls.exe "$ScreenDir" /grant "*S-1-5-32-544:(F)" /T /C /Q 2>$null | Out-Null
            $LockTarget = Join-Path $ScreenDir "img100.jpg"
            if (Test-Path -LiteralPath $LockTarget) { Set-ItemProperty -LiteralPath $LockTarget -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue }
            Copy-Item -LiteralPath $TempLock -Destination $LockTarget -Force
            Write-StepOk "Applied Nautilus lock screen wallpaper."
        }
    } catch {
        Write-StepWarn "Lock screen download failed ($($_.Exception.Message)) - keeping defaults."
    }
} else {
    Write-StepInfo "Keeping Windows default wallpapers."
}

Write-StepInfo "Debloated baseline: $($AfterAppx.Count) AppX $script:cDot $($AfterFeatures.Count) Features $script:cDot $($AfterCapabilities.Count) FOD $script:cDot $($AfterPkgNames.Count) CBS"

# ==============================================================================
# [12/15] Committing & Optimizing install.wim
# ==============================================================================
Write-Phase 12 "Committing & compressing install image ($CompressionLabel)"

foreach ($h in @("zUSRCLASS", "zCOMPONENTS", "zDEFAULT", "zNTUSER", "zSOFTWARE", "zSYSTEM")) {
    Ensure-HiveUnloaded $h
}
Set-Location -Path $env:SystemRoot
[GC]::Collect()
[GC]::WaitForPendingFinalizers()
Start-Sleep -Seconds 3

$UnmountSuccess = $false
for ($try = 1; $try -le 3; $try++) {
    & $DismExe /Unmount-Image /MountDir:"$MountDir" /Commit
    if ($LASTEXITCODE -eq 0) { $UnmountSuccess = $true; break }
    Write-StepWarn "Unmount attempt $try failed (Code: $LASTEXITCODE) - waiting for handles to release and retrying..."
    foreach ($h in @("zUSRCLASS", "zCOMPONENTS", "zDEFAULT", "zNTUSER", "zSOFTWARE", "zSYSTEM")) {
        Ensure-HiveUnloaded $h
    }
    [GC]::Collect()
    [GC]::WaitForPendingFinalizers()
    Start-Sleep -Seconds 8
}
if (-not $UnmountSuccess) {
    Write-StepErr "Failed to commit install.wim after 3 attempts."
    Exit 1
}

$DestExt       = if ($CompressionChoice -eq '2') { "esd" } else { "wim" }
$CompressType  = if ($CompressionChoice -eq '2') { "recovery" } else { "max" }
$SourceFile    = "$ExtractDir\sources\install.$InstallSystem"
$OptimizedFile = "$ExtractDir\sources\install_optimized.$DestExt"

Write-StepSub "Exporting to install.$DestExt ($CompressType)..."
& $DismExe /Export-Image /SourceImageFile:"$SourceFile" /SourceIndex:$WimIndex /DestinationImageFile:"$OptimizedFile" /Compress:$CompressType | Out-Null
if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $OptimizedFile)) {
    Write-StepErr "Failed to export optimized image (Exit code: $LASTEXITCODE)."
    Exit 1
}

Remove-Item -LiteralPath $SourceFile -Force
Rename-Item -LiteralPath $OptimizedFile -NewName "install.$DestExt"
$InstallSystem = $DestExt
Write-StepOk "Exported optimized install.$DestExt."

# ==============================================================================
# [13/15] Patching & Re-exporting boot.wim
# ==============================================================================
Write-Phase 13 "Patching & compacting boot.wim (Windows PE drivers & bypass)"

$NeedBootPatch = $UseDriverInjection -or ($UseHardwareBypass -and $IsWindows11)
if ($NeedBootPatch) {
    Ensure-HiveUnloaded "zSYSTEM"
    & $DismExe /Mount-Image /ImageFile:"$ExtractDir\sources\boot.wim" /Index:2 /MountDir:"$MountDir"
    if ($LASTEXITCODE -ne 0) {
        Write-StepErr "Failed to mount boot.wim (Exit code: $LASTEXITCODE)."
        Exit 1
    }

    if ($UseDriverInjection -and (Test-Path -LiteralPath $BootDriverFolder)) {
        $BootInfCount = (Get-ChildItem -LiteralPath $BootDriverFolder -Recurse -Filter "*.inf" -File -ErrorAction SilentlyContinue | Measure-Object).Count
        if ($BootInfCount -gt 0) {
            Write-StepSub "Injecting $BootInfCount boot-critical driver(s) into Windows PE..."
            $bootDrvArgs = @("/Image:$MountDir", "/ScratchDir:$ScratchDir", "/Add-Driver", "/Driver:$BootDriverFolder", "/Recurse")
            if ($AllowUnsignedDrivers) { $bootDrvArgs += "/ForceUnsigned" }
            & $DismExe @bootDrvArgs | Out-Null
            if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq 3010) { Write-StepOk "Windows PE drivers injected." }
            else { Write-StepWarn "Some Windows PE drivers failed to inject (Code: $LASTEXITCODE)." }
        }
    }

    if ($UseHardwareBypass -and $IsWindows11) {
        try {
            reg load HKLM\zSYSTEM "$MountDir\Windows\System32\config\SYSTEM" | Out-Null
            Set-RegistryValue 'HKLM\zSYSTEM\Setup\LabConfig' 'BypassCPUCheck'        'REG_DWORD' '1'
            Set-RegistryValue 'HKLM\zSYSTEM\Setup\LabConfig' 'BypassRAMCheck'        'REG_DWORD' '1'
            Set-RegistryValue 'HKLM\zSYSTEM\Setup\LabConfig' 'BypassSecureBootCheck' 'REG_DWORD' '1'
            Set-RegistryValue 'HKLM\zSYSTEM\Setup\LabConfig' 'BypassStorageCheck'    'REG_DWORD' '1'
            Set-RegistryValue 'HKLM\zSYSTEM\Setup\LabConfig' 'BypassTPMCheck'        'REG_DWORD' '1'
            Set-RegistryValue 'HKLM\zSYSTEM\Setup\MoSetup'   'AllowUpgradesWithUnsupportedTPMOrCPU' 'REG_DWORD' '1'

            $AppraiserDll = "$ExtractDir\sources\appraiserres.dll"
            if (Test-Path -LiteralPath $AppraiserDll) {
                Set-ItemProperty -LiteralPath $AppraiserDll -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue
                Clear-Content -LiteralPath $AppraiserDll -Force -ErrorAction SilentlyContinue
            }
            Write-StepOk "Hardware bypass patched in Windows PE."
        } finally {
            Ensure-HiveUnloaded "zSYSTEM"
        }
    }

    & $DismExe /Unmount-Image /MountDir:"$MountDir" /Commit
    if ($LASTEXITCODE -ne 0) {
        Write-StepErr "Failed to commit boot.wim (Exit code: $LASTEXITCODE)."
        Exit 1
    }

    Write-StepSub "Compacting boot.wim (max compression)..."
    $BootSrc     = "$ExtractDir\sources\boot.wim"
    $BootOpt     = "$ExtractDir\sources\boot_optimized.wim"
    $BootIndexes = @((Get-WindowsImage -ImagePath $BootSrc -ErrorAction SilentlyContinue).ImageIndex)
    if ($BootIndexes.Count -eq 0) { $BootIndexes = @(1, 2) }

    $BootExportOk = $true
    foreach ($idx in $BootIndexes) {
        & $DismExe /Export-Image /SourceImageFile:"$BootSrc" /SourceIndex:$idx /DestinationImageFile:"$BootOpt" /Compress:max | Out-Null
        if ($LASTEXITCODE -ne 0) { $BootExportOk = $false; break }
    }
    if ($BootExportOk -and (Test-Path -LiteralPath $BootOpt)) {
        Remove-Item -LiteralPath $BootSrc -Force
        Rename-Item -LiteralPath $BootOpt -NewName "boot.wim"
        Write-StepOk "boot.wim compacted."
    } else {
        if (Test-Path -LiteralPath $BootOpt) { Remove-Item -LiteralPath $BootOpt -Force -ErrorAction SilentlyContinue }
        Write-StepWarn "boot.wim re-export skipped - keeping committed boot.wim."
    }
} else {
    Write-StepInfo "No boot.wim modifications required for $OsFamily - skipped."
}

# ==============================================================================
# [14/15] Integrating ei.cfg, OS-Specific autounattend.xml & Post-Install ($OEM$)
# ==============================================================================
Write-Phase 14 "Generating ei.cfg, $OsFamily autounattend.xml & post-install bundle"

# Prevent OEM UEFI BIOS product key mismatches when installing a single-index edition
$EiCfgPath    = "$ExtractDir\sources\ei.cfg"
$EiCfgContent = "[Channel]`r`n_Default`r`n[VL]`r`n0`r`n"
[System.IO.File]::WriteAllText($EiCfgPath, $EiCfgContent, (New-Object System.Text.UTF8Encoding $false))
Write-StepOk "Generated sources\ei.cfg (OEM BIOS key mismatch protection)."

$XmlWindows11 = @'
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
    <settings pass="oobeSystem">
        <component xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <OOBE>
                <HideEULAPage>true</HideEULAPage>
                <HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
                <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
                <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
                <ProtectYourPC>3</ProtectYourPC>
            </OOBE>
            <FirstLogonCommands>
                <SynchronousCommand wcm:action="add">
                    <Order>1</Order>
                    <Description>Re-register Windows Security UI (SecHealthUI)</Description>
                    <CommandLine>powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$pkgs = Get-AppxPackage -AllUsers *SecHealthUI*; if ($pkgs) { $pkgs | ForEach-Object { Add-AppxPackage -DisableDevelopmentMode -Register ($_.InstallLocation + '\AppXManifest.xml') -ErrorAction SilentlyContinue } } else { $appx = Get-ChildItem 'C:\Windows\System32\SecurityHealth' -Recurse -Filter '*SecHealthUI*.appx*' -ErrorAction SilentlyContinue | Select-Object -First 1; if ($appx) { Add-AppxPackage -Path $appx.FullName -ErrorAction SilentlyContinue } }; Start-Service SecurityHealthService -ErrorAction SilentlyContinue"</CommandLine>
                </SynchronousCommand>
                <SynchronousCommand wcm:action="add">
                    <Order>2</Order>
                    <Description>Run Nautilus Post-Install fallback (for OEM BIOS key devices)</Description>
                    <CommandLine>cmd.exe /c if not exist "C:\Windows\Setup\Scripts\nautilus.done" if exist "C:\Windows\Setup\Scripts\SetupComplete.cmd" call "C:\Windows\Setup\Scripts\SetupComplete.cmd"</CommandLine>
                </SynchronousCommand>
            </FirstLogonCommands>
            <ConfigureChatAutoInstall>false</ConfigureChatAutoInstall>
        </component>
    </settings>
    <settings pass="windowsPE">
        <component xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <DynamicUpdate>
                <WillShowUI>OnError</WillShowUI>
            </DynamicUpdate>
            <ImageInstall>
                <OSImage>
                    <Compact>false</Compact>
                    <WillShowUI>OnError</WillShowUI>
                    <InstallFrom>
                        <MetaData wcm:action="add">
                            <Key>/IMAGE/INDEX</Key>
                            <Value>1</Value>
                        </MetaData>
                    </InstallFrom>
                </OSImage>
            </ImageInstall>
            <UserData>
                <AcceptEula>true</AcceptEula>
                <ProductKey>
                    <Key/>
                    <WillShowUI>OnError</WillShowUI>
                </ProductKey>
            </UserData>
        </component>
    </settings>
</unattend>
'@

$XmlWindows10 = @'
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
    <settings pass="oobeSystem">
        <component
            xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State"
            xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
            name="Microsoft-Windows-Shell-Setup"
            processorArchitecture="amd64"
            publicKeyToken="31bf3856ad364e35"
            language="neutral"
            versionScope="nonSxS">
            <OOBE>
                <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
                <HideEULAPage>true</HideEULAPage>
                <ProtectYourPC>3</ProtectYourPC>
            </OOBE>
            <FirstLogonCommands>
                <SynchronousCommand wcm:action="add">
                    <Order>1</Order>
                    <Description>Run Nautilus Post-Install fallback (for OEM BIOS key devices)</Description>
                    <CommandLine>cmd.exe /c if not exist "C:\Windows\Setup\Scripts\nautilus.done" if exist "C:\Windows\Setup\Scripts\SetupComplete.cmd" call "C:\Windows\Setup\Scripts\SetupComplete.cmd"</CommandLine>
                </SynchronousCommand>
            </FirstLogonCommands>
        </component>
    </settings>
    <settings pass="windowsPE">
        <component
            xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State"
            xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
            name="Microsoft-Windows-Setup"
            processorArchitecture="amd64"
            publicKeyToken="31bf3856ad364e35"
            language="neutral"
            versionScope="nonSxS">
            <DynamicUpdate>
                <WillShowUI>OnError</WillShowUI>
                <Enable>false</Enable>
            </DynamicUpdate>
            <ImageInstall>
                <OSImage>
                    <Compact>true</Compact>
                    <WillShowUI>OnError</WillShowUI>
                    <InstallFrom>
                        <MetaData wcm:action="add">
                            <Key>/IMAGE/INDEX</Key>
                            <Value>1</Value>
                        </MetaData>
                    </InstallFrom>
                </OSImage>
            </ImageInstall>
            <UserData>
                <ProductKey>
                    <Key/>
                    <WillShowUI>OnError</WillShowUI>
                </ProductKey>
                <AcceptEula>true</AcceptEula>
            </UserData>
        </component>
    </settings>
</unattend>
'@

$SelectedXml  = if ($IsWindows11) { $XmlWindows11 } else { $XmlWindows10 }
$UnattendPath = "$ExtractDir\autounattend.xml"
if (Test-Path -LiteralPath $UnattendPath) {
    attrib.exe -R -H -S "$UnattendPath" 2>$null | Out-Null
    Set-ItemProperty -LiteralPath $UnattendPath -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue
}
[System.IO.File]::WriteAllText($UnattendPath, $SelectedXml, (New-Object System.Text.UTF8Encoding $false))
Write-StepOk "Generated autounattend.xml ($OsFamily profile)."

if ($BrowserChoice -ne "0" -or $UseVcRedist) {
    $OemScriptsDir = Join-Path $ExtractDir 'sources\$OEM$\$$\Setup\Scripts'
    New-Item -ItemType Directory -Force -Path $OemScriptsDir | Out-Null
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13

    $SetupCmdLines = @(
        '@echo off',
        'setlocal EnableDelayedExpansion',
        'title PastelPink Nautilus Post-Install',
        'cd /d "%~dp0"',
        'if exist "%~dp0nautilus.done" exit /b 0'
    )

    if ($UseVcRedist) {
        Write-StepSub "Downloading Visual C++ Redistributable (x64 & x86)..."
        $VcPackages = @(
            @{ Name = "vc_redist.x64.exe"; Url = "https://aka.ms/vs/17/release/vc_redist.x64.exe" },
            @{ Name = "vc_redist.x86.exe"; Url = "https://aka.ms/vs/17/release/vc_redist.x86.exe" }
        )
        foreach ($Vc in $VcPackages) {
            $VcDest = Join-Path $OemScriptsDir $Vc.Name
            try {
                Invoke-WebRequest -Uri $Vc.Url -OutFile $VcDest -UseBasicParsing -TimeoutSec 90 -ErrorAction Stop
                if ((Test-Path -LiteralPath $VcDest) -and ((Get-Item -LiteralPath $VcDest).Length -gt 1MB)) {
                    $SetupCmdLines += "if exist `"%~dp0$($Vc.Name)`" ("
                    $SetupCmdLines += "    start /wait `"`" `"%~dp0$($Vc.Name)`" /install /quiet /norestart"
                    $SetupCmdLines += "    del /f /q `"%~dp0$($Vc.Name)`" >nul 2>&1"
                    $SetupCmdLines += ")"
                    Write-StepOk "Bundled $($Vc.Name)"
                }
            } catch {
                Write-StepWarn "Failed to download $($Vc.Name): $($_.Exception.Message)"
            }
        }
    }

    if ($BrowserChoice -in @("1", "2", "3")) {
        $BrowserPkg = $null
        switch ($BrowserChoice) {
            "1" {
                try {
                    $Asset  = $null
                    $Latest = Invoke-RestMethod -Uri "https://api.github.com/repos/brave/brave-browser/releases/latest" -Headers @{ "User-Agent" = "NautilusBuilder" } -TimeoutSec 30
                    $Asset  = $Latest.assets | Where-Object { $_.name -eq "BraveBrowserStandaloneSetup.exe" } | Select-Object -First 1

                    if (-not $Asset) {
                        $Rels  = Invoke-RestMethod -Uri "https://api.github.com/repos/brave/brave-browser/releases?per_page=50" -Headers @{ "User-Agent" = "NautilusBuilder" } -TimeoutSec 30
                        $Asset = $Rels | Where-Object { -not $_.prerelease } |
                            ForEach-Object { $_.assets } |
                            Where-Object { $_.name -eq "BraveBrowserStandaloneSetup.exe" } |
                            Select-Object -First 1
                    }

                    if ($Asset) {
                        $BrowserPkg = @{
                            Name = $Asset.name
                            Url  = $Asset.browser_download_url
                            Cmd  = "start /wait `"`" `"%~dp0$($Asset.name)`" /silent /install"
                        }
                    } else {
                        Write-StepWarn "Could not find BraveBrowserStandaloneSetup.exe in recent GitHub releases."
                    }
                } catch {
                    Write-StepWarn "Could not resolve Brave offline release from GitHub: $($_.Exception.Message)"
                }
            }
            "2" {
                $BrowserPkg = @{
                    Name = "FirefoxSetup.exe"
                    Url  = "https://download.mozilla.org/?product=firefox-latest-ssl&os=win64&lang=en-US"
                    Cmd  = "start /wait `"`" `"%~dp0FirefoxSetup.exe`" -ms"
                }
            }
            "3" {
                $BrowserPkg = @{
                    Name = "ChromeStandalone64.msi"
                    Url  = "https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi"
                    Cmd  = "start /wait msiexec.exe /i `"%~dp0ChromeStandalone64.msi`" /qn /norestart"
                }
            }
        }

        if ($BrowserPkg) {
            Write-StepSub "Downloading $BrowserLabel ($($BrowserPkg.Name))..."
            $BrowserDest = Join-Path $OemScriptsDir $BrowserPkg.Name
            $BrowserOk   = $false

            if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
                & curl.exe -sS -L --fail --retry 3 --connect-timeout 30 -o "$BrowserDest" "$($BrowserPkg.Url)" 2>$null | Out-Null
                if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $BrowserDest) -and ((Get-Item -LiteralPath $BrowserDest).Length -gt 20MB)) {
                    $BrowserOk = $true
                }
            }
            if (-not $BrowserOk) {
                Write-StepInfo "curl unavailable or failed - falling back to Invoke-WebRequest..."
                if (Test-Path -LiteralPath $BrowserDest) { Remove-Item -LiteralPath $BrowserDest -Force -ErrorAction SilentlyContinue }
                try {
                    Invoke-WebRequest -Uri $BrowserPkg.Url -OutFile $BrowserDest -UseBasicParsing -TimeoutSec 180 -ErrorAction Stop
                    if ((Test-Path -LiteralPath $BrowserDest) -and ((Get-Item -LiteralPath $BrowserDest).Length -gt 20MB)) {
                        $BrowserOk = $true
                    }
                } catch {
                    Write-StepWarn "Failed to download ${BrowserLabel}: $($_.Exception.Message)"
                }
            }

            if ($BrowserOk) {
                $sizeMb = [Math]::Round((Get-Item -LiteralPath $BrowserDest).Length / 1MB, 1)
                # Clean up the offline installer on both exit code 0 (success) and 3010 (success, reboot pending)
                $SetupCmdLines += "if exist `"%~dp0$($BrowserPkg.Name)`" ("
                $SetupCmdLines += "    $($BrowserPkg.Cmd)"
                $SetupCmdLines += "    if `"!errorlevel!`"==`"0`" del /f /q `"%~dp0$($BrowserPkg.Name)`" >nul 2>&1"
                $SetupCmdLines += "    if `"!errorlevel!`"==`"3010`" del /f /q `"%~dp0$($BrowserPkg.Name)`" >nul 2>&1"
                $SetupCmdLines += ")"
                Write-StepOk "Bundled $($BrowserPkg.Name) ($sizeMb MB - 100% offline)"
            } else {
                if (Test-Path -LiteralPath $BrowserDest) { Remove-Item -LiteralPath $BrowserDest -Force -ErrorAction SilentlyContinue }
                Write-StepWarn "Downloaded browser file looks incomplete - skipped."
            }
        }
    }

    $SetupCmdLines += 'echo done>"%~dp0nautilus.done"'
    $SetupCmdLines += 'exit /b 0'
    $SetupCompletePath = Join-Path $OemScriptsDir "SetupComplete.cmd"
    if (Test-Path -LiteralPath $SetupCompletePath) {
        attrib.exe -R -H -S "$SetupCompletePath" 2>$null | Out-Null
        Set-ItemProperty -LiteralPath $SetupCompletePath -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue
    }
    [System.IO.File]::WriteAllLines($SetupCompletePath, $SetupCmdLines, (New-Object System.Text.UTF8Encoding $false))
    Write-StepOk "SetupComplete.cmd staged in `$OEM`$ (with FirstLogon OEM-key fallback)."
}

# ==============================================================================
# [15/15] Trimming Standard ISO Folders, Building Bootable ISO & Generating Report
# ==============================================================================
Write-Phase 15 "Packaging bootable ISO & generating summary report"

$IsoTrimFolders = @(
    "$ExtractDir\support",
    "$ExtractDir\sources\migwiz"
)
if ($NetFx3Succeeded) {
    $IsoTrimFolders += "$ExtractDir\sources\sxs"
}
foreach ($Dir in $IsoTrimFolders) {
    if (Test-Path -LiteralPath $Dir) {
        Remove-Item -LiteralPath $Dir -Recurse -Force -ErrorAction SilentlyContinue
        Write-StepInfo "Trimmed ISO folder: $($Dir.Replace($ExtractDir, ''))"
    }
}

$OscdimgPath  = Get-OscdimgPath
$MicrosoftUrl = "https://msdl.microsoft.com/download/symbols/oscdimg.exe/3D44737265000/oscdimg.exe"

if (-not $OscdimgPath) {
    $OscdimgPath = Join-Path $Workspace "oscdimg.exe"
    Write-StepInfo "oscdimg.exe not found locally - fetching from Microsoft Symbol Server..."
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
        Invoke-WebRequest -Uri $MicrosoftUrl -OutFile $OscdimgPath -UseBasicParsing `
                          -Headers @{ "User-Agent" = "Microsoft-Symbol-Server/10.0.0.0" } -ErrorAction Stop
        Write-StepOk "Downloaded oscdimg.exe."
    } catch {
        Write-StepErr "Could not download oscdimg.exe. Please install Windows ADK or check your connection."
        Exit 1
    }
} else {
    Write-StepInfo "Using oscdimg.exe at $OscdimgPath"
}

$FinalIsoDir = Split-Path -Path $FinalISO -Parent
if (-not [string]::IsNullOrWhiteSpace($FinalIsoDir) -and -not (Test-Path -LiteralPath $FinalIsoDir)) {
    New-Item -ItemType Directory -Force -Path $FinalIsoDir | Out-Null
}

$BiosBoot = Join-Path $ExtractDir "boot\etfsboot.com"
$UefiBoot = Join-Path $ExtractDir "efi\microsoft\boot\efisys.bin"
if (-not (Test-Path -LiteralPath $BiosBoot -PathType Leaf) -or -not (Test-Path -LiteralPath $UefiBoot -PathType Leaf)) {
    Write-StepErr "Required ISO boot sector files (etfsboot.com / efisys.bin) are missing in '$ExtractDir'."
    Exit 1
}

if (Test-Path -LiteralPath $FinalISO -PathType Leaf) {
    attrib.exe -R -H -S "$FinalISO" 2>$null | Out-Null
    Remove-Item -LiteralPath $FinalISO -Force -ErrorAction SilentlyContinue
}

Write-StepSub "Building ISO image..."
$BuildArgs = "-m -o -u2 -udfver102 -bootdata:2#p0,e,bboot\etfsboot.com#pEF,e,befi\microsoft\boot\efisys.bin `"$ExtractDir`" `"$FinalISO`""
$Proc      = Start-Process -FilePath $OscdimgPath -ArgumentList $BuildArgs -WorkingDirectory $ExtractDir -Wait -NoNewWindow -PassThru

if ($Proc.ExitCode -eq 0 -and (Test-Path -LiteralPath $FinalISO)) {
    $FinalIsoBytes = (Get-Item -LiteralPath $FinalISO).Length
    $OrigGb        = [Math]::Round($OriginalIsoBytes / 1GB, 2)
    $FinalGb       = [Math]::Round($FinalIsoBytes / 1GB, 2)
    $DeltaGb       = [Math]::Round(($FinalIsoBytes - $OriginalIsoBytes) / 1GB, 2)
    $DeltaLabel    = if ($DeltaGb -le 0) { "Saved $([Math]::Abs($DeltaGb)) GB" } else { "+$DeltaGb GB" }
    $ReportDelta   = if ($DeltaGb -le 0) { "$DeltaGb GB" } else { "+$DeltaGb GB" }
    $Sha256Hash    = (Get-FileHash -LiteralPath $FinalISO -Algorithm SHA256).Hash.ToLowerInvariant()
    $IsoFileName   = Split-Path -Path $FinalISO -Leaf

    "$Sha256Hash  $IsoFileName" | Out-File -LiteralPath "$FinalISO.sha256" -Encoding ASCII -Force

    $RemovedAppx = [Math]::Max(0, $AppxScan.Count - $AfterAppx.Count)
    $RemovedFeat = [Math]::Max(0, $InstalledFeatures.Count - $AfterFeatures.Count)
    $RemovedCaps = [Math]::Max(0, $InstalledCapabilities.Count - $AfterCapabilities.Count)

    $WindowsReReportText = if ($WindowsReCompacted) { "Compacted (Saved $WindowsReSavedMb MB)" } elseif ($UseCompactWindowsRE) { "Preserved (Already optimal/skipped)" } else { "Disabled (Untouched)" }

    $ReportLines = @(
        "====================================================",
        "  PastelPink Nautilus ($ScriptVersionLabel) - Build Summary Report",
        "====================================================",
        "Build Date       : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
        "Builder Channel  : $script:ChannelName ($ScriptVersionLabel)",
        "Target OS        : $OsVersionId",
        "Output ISO       : $FinalISO",
        "SHA256           : $Sha256Hash",
        "Original Size    : $OrigGb GB",
        "Final Size       : $FinalGb GB (Delta: $ReportDelta)",
        "Image Format     : $($InstallSystem.ToUpperInvariant())",
        "----------------------------------------------------",
        "Debloat Statistics (Pre-Update Baseline):",
        "  - Provisioned AppX Removed   : $RemovedAppx ($($AppxScan.Count) -> $($AfterAppx.Count))",
        "  - Optional Features Purged   : $RemovedFeat ($($InstalledFeatures.Count) -> $($AfterFeatures.Count))",
        "  - Capabilities (FOD) Removed : $RemovedCaps ($($InstalledCapabilities.Count) -> $($AfterCapabilities.Count))",
        "  - CBS Packages Removed       : $CbsRemoved (Store count: $($PkgNames.Count) -> $($AfterPkgNames.Count))",
        "----------------------------------------------------",
        "Included Features:",
        "  - .NET Framework 3.5 (SxS)   : $NetFx3Succeeded",
        "  - Windows Updates            : $UpdatesApplied ($UpdateDisplay)",
        "  - Hardware Bypass            : $($UseHardwareBypass -and $IsWindows11)",
        "  - Windows Recovery Image     : $WindowsReReportText",
        "  - Post-Install Browser       : $BrowserLabel",
        "  - Visual C++ Redistributable : $UseVcRedist",
        "===================================================="
    )
    $ReportPath = "$FinalISO.report.txt"
    $ReportLines | Out-File -LiteralPath $ReportPath -Encoding UTF8 -Force

    $doneLine = ([string]$script:cH) * 48
    Write-Host ""
    Write-Host "$script:Mint  $script:cTL$doneLine$script:cTR$script:Reset"
    Write-Host "$script:Mint  $script:cV   Build complete! Your Nautilus ISO is ready   $script:cV$script:Reset"
    Write-Host "$script:Mint  $script:cBL$doneLine$script:cBR$script:Reset"
    Write-StepOk   "OS     : $OsVersionId"
    Write-StepOk   "ISO    : $FinalISO"
    Write-StepInfo "Size   : $OrigGb GB -> $FinalGb GB ($DeltaLabel)"
    Write-StepInfo "SHA256 : $Sha256Hash"
    Write-StepInfo "Report : $ReportPath"
} else {
    Write-StepErr "oscdimg failed (Exit code: $($Proc.ExitCode)). Extracted files preserved at: $ExtractDir"
    Exit 1
}

} finally {
    $env:TEMP = $OrigTemp
    $env:TMP  = $OrigTmp
    Set-ConsoleQuickEdit $true
    foreach ($exPath in $DefenderExclusions) {
        Remove-MpPreference -ExclusionPath "$exPath" -ErrorAction SilentlyContinue | Out-Null
    }
}

Write-Host ""
$ShouldDeleteWorkspace = if ($script:IsAutoRun) { (-not [bool]$KeepWorkspace) } else { ((Read-Input "Delete workspace '$Workspace'? [Y/N]" "Y").ToUpperInvariant() -eq "Y") }
if ($ShouldDeleteWorkspace) {
    attrib.exe -R -H -S "$Workspace\*.*" /S /D 2>$null | Out-Null
    Remove-Item -LiteralPath $Workspace -Recurse -Force -ErrorAction SilentlyContinue
    Write-StepOk "Workspace cleaned up."
}

Write-Host ""

if (-not $script:IsAutoRun) {
    Write-Host ""
    Read-Host "Press Enter to exit"
}
