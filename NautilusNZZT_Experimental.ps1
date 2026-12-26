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
    [switch]$KeepWorkspace,
    [string]$LocalAccountName   = "",
    [switch]$SkipInventory
)

# Self-elevate to Administrator before heavy init (no #Requires so non-admin PS can trigger UAC)
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    if ([string]::IsNullOrWhiteSpace($PSCommandPath)) {
        Write-Host "Please save this script as a .ps1 file or run it from an elevated PowerShell." -ForegroundColor Red
        exit 1
    }
    if ($env:NAUTILUS_ELEVATING -eq '1') {
        $env:NAUTILUS_ELEVATING = $null
        Write-Host "Administrator elevation failed. Please run PowerShell as Administrator." -ForegroundColor Red
        exit 1
    }
    $psExe = (Get-Process -Id $PID -ErrorAction SilentlyContinue).Path
    if ([string]::IsNullOrWhiteSpace($psExe)) { $psExe = 'powershell.exe' }
    $quoteArg = {
        param([string]$s)
        '"' + ($s -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
    }
    $elevArgs = New-Object System.Collections.Generic.List[string]
    $elevArgs.AddRange([string[]]@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (& $quoteArg $PSCommandPath)))
    foreach ($kv in $PSBoundParameters.GetEnumerator()) {
        if ($kv.Value -is [System.Management.Automation.SwitchParameter]) {
            if ($kv.Value.IsPresent) { $elevArgs.Add("-$($kv.Key)") }
        } else {
            $elevArgs.Add("-$($kv.Key)")
            $elevArgs.Add((& $quoteArg ([string]$kv.Value)))
        }
    }
    foreach ($extraArg in $args) { $elevArgs.Add((& $quoteArg ([string]$extraArg))) }
    try {
        $env:NAUTILUS_ELEVATING = '1'
        $elevProc = Start-Process -FilePath $psExe -ArgumentList ($elevArgs -join ' ') -Verb RunAs -Wait -PassThru -ErrorAction Stop
        $elevCode = if ($elevProc) { $c = $elevProc.ExitCode; $elevProc.Dispose(); $c } else { 1 }
        $env:NAUTILUS_ELEVATING = $null
        exit $elevCode
    } catch {
        $env:NAUTILUS_ELEVATING = $null
        Write-Host "UAC elevation was cancelled or failed: $($_.Exception.Message)" -ForegroundColor Red
        exit 1
    }
}
$env:NAUTILUS_ELEVATING = $null

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13
} catch {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
}
# ==============================================================================
# Channel Profile
# ==============================================================================
$script:ChannelName      = "Experimental"
$script:DefaultVersion   = "2.2.0-Experimental"
$script:DefaultIsoSource = "1"
$script:DefaultFinalIso  = "C:\Nautilus_Experimental.iso"
$script:UupSearchQuery   = "26300"
$script:UupBuildRegex    = "^26300\."
$script:UupAllowInsider  = $true
$script:UupOptionLabel   = "Auto-fetch Windows 11 26H2 Build 26300.xxxxx via UUP dump (via aria2c)"
$script:UupSummaryLabel  = "UUPdump (Windows 11 26H2 Build 26300.xxxxx)"

$script:IsAutoRun = [bool]$AutoRun
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:HasCurl   = [bool](Get-Command curl.exe -ErrorAction SilentlyContinue)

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

# Build glyphs at runtime so this file stays pure ASCII (PS 5.1 UTF-8 BOM quirk)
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

function Write-Phase([int]$Step, [string]$Title) {
    $tag = "{0:D2}/{1:D2}" -f $Step, $script:TotalPhases
    Write-Host ""
    Write-Host "$script:Pink[$tag]$script:Reset $script:Lav$Title$script:Reset"
}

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

function Read-YesNo([string]$Label, [bool]$Default = $false) {
    if ($script:IsAutoRun) { return $Default }
    $defTag = if ($Default) { "Y" } else { "N" }
    return ((Read-Input "$Label [Y/N]" $defTag).ToUpperInvariant() -eq "Y")
}

function Read-Choice([string]$Label, [string]$Default, [string[]]$Valid) {
    if ($script:IsAutoRun) { return $Default }
    $val = Read-Input $Label $Default
    if ($Valid -contains $val) { return $val }
    Write-StepWarn "Invalid choice '$val' - using '$Default'."
    return $Default
}

function New-WildcardRegex([string[]]$Patterns) {
    $body = ($Patterns | ForEach-Object { [regex]::Escape($_).Replace('\*', '.*').Replace('\?', '.') }) -join '|'
    return (New-Object System.Text.RegularExpressions.Regex("^(?:$body)$", [System.Text.RegularExpressions.RegexOptions]'IgnoreCase, Compiled'))
}

function Test-IsSubPath([string]$CandidatePath, [string]$BasePath) {
    $fullBase = [System.IO.Path]::GetFullPath($BasePath).TrimEnd('\')
    $fullCand = [System.IO.Path]::GetFullPath($CandidatePath).TrimEnd('\')
    return ($fullCand.Equals($fullBase, [System.StringComparison]::OrdinalIgnoreCase) -or
            $fullCand.StartsWith("$fullBase\", [System.StringComparison]::OrdinalIgnoreCase))
}

$script:WorkspaceMarkerName = ".nautilus-workspace"
$script:KnownWorkspaceItems = @("Mount","WindowsRemount","Scratch","Extract","AutoDrivers","BootDrivers",".nautilus-workspace","oscdimg.exe","appassoc.xml","dism-cleanup.log","capabilities-before.txt","features-before.txt","packages-before.txt","appx-before.txt","hidden-packages-before.txt","capabilities-after.txt","features-after.txt","packages-after.txt","appx-after.txt","hidden-packages-after.txt","systemapps-after.txt","NZZTHomeScreen.jpg","NZZTLockScreen.jpg","NZZTCrystalLightWallpaper.jpg","NZZTCrystalDarkWallpaper.jpg","NZZTCrystalLightLock.jpg","NZZTCrystalDarkLock.jpg","WindowsRe_work.wim","WindowsRe_optimized.wim")
$script:IsoMountedByUs = $false

function Resolve-UserPath([string]$InputPath) {
    if ([string]::IsNullOrWhiteSpace($InputPath)) { return "" }
    $p = $InputPath.Trim().Trim('"')
    # Block drive-relative paths like "C:" or "C:foo"
    if ($p -match '^[A-Za-z]:(?![\\/])') { return "" }
    try {
        $p = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($p)
        return [System.IO.Path]::GetFullPath($p).TrimEnd('\')
    } catch { return "" }
}

function Test-WorkspaceSafe([string]$Path) {
    # Empty string = safe, anything else = reason to bail
    if ([string]::IsNullOrWhiteSpace($Path)) { return "Workspace path is empty or drive-relative. Use a full path such as C:\NautilusBuilder." }
    if ($Path -notmatch '^[A-Za-z]:\\[^\\]+') { return "Workspace must be a full local path in a subfolder (e.g. C:\NautilusBuilder), not a drive root or UNC path." }
    $shellProtected = @(
        $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData,
        $env:USERPROFILE, (Split-Path $env:USERPROFILE -Parent), $env:PUBLIC, $env:TEMP,
        [Environment]::GetFolderPath('Desktop'),
        [Environment]::GetFolderPath('MyDocuments'),
        (Join-Path $env:USERPROFILE 'Downloads')
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    foreach ($pp in $shellProtected) {
        if (Test-IsSubPath $pp $Path) { return "Workspace '$Path' equals or contains protected folder '$pp'." }
    }
    $mustNotBeInside = @($env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData) | Where-Object { $_ }
    foreach ($pp in $mustNotBeInside) {
        if (Test-IsSubPath $Path $pp) { return "Workspace cannot be inside protected folder '$pp'." }
    }
    if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot) -and (Test-IsSubPath $PSScriptRoot $Path)) { return "Workspace '$Path' contains this script's folder." }
    if (Test-Path -LiteralPath $Path) {
        if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return "Workspace '$Path' is a file." }
        $items = @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue)
        if ($items.Count -gt 0 -and -not (Test-Path -LiteralPath (Join-Path $Path $script:WorkspaceMarkerName))) {
            $unknown = @($items | Where-Object { $script:KnownWorkspaceItems -notcontains $_.Name })
            if ($unknown.Count -gt 0) {
                return "Workspace '$Path' is not empty and was not created by Nautilus (found: $((@($unknown | Select-Object -First 3 -ExpandProperty Name)) -join ', ')). Choose an empty or new folder."
            }
        }
    }
    return ""
}

function Clear-WorkspaceMounts([string]$WorkspacePath, [string]$DismPath, [switch]$CleanupIfNeeded) {
    if ([string]::IsNullOrWhiteSpace($WorkspacePath)) { return $true }
    $allMounts          = @(Get-WindowsImage -Mounted -ErrorAction SilentlyContinue)
    $hadWorkspaceMounts = $false
    $needsCleanupWim    = $false
    foreach ($m in $allMounts) {
        if ($m.MountStatus -and ([string]$m.MountStatus -ne "Ok")) { $needsCleanupWim = $true }
        if ([string]::IsNullOrWhiteSpace($m.Path) -or (-not (Test-IsSubPath $m.Path $WorkspacePath))) { continue }
        $hadWorkspaceMounts = $true
        if ([string]$m.MountStatus -eq "NeedsRemount") {
            & $DismPath /Remount-Image /MountDir:"$($m.Path)" /Quiet | Out-Null
        }
        & $DismPath /Unmount-Image /MountDir:"$($m.Path)" /Discard /Quiet | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-StepWarn "Could not discard mounted image at $($m.Path) (Code $LASTEXITCODE)." }
    }
    if ($CleanupIfNeeded -and ($hadWorkspaceMounts -or $needsCleanupWim)) {
        & $DismPath /Cleanup-Mountpoints /Quiet | Out-Null
        if ($LASTEXITCODE -ne 0) {
            & $DismPath /Cleanup-Wim /Quiet | Out-Null
        }
    }
    if (-not $hadWorkspaceMounts) { return $true }
    $remaining = @(Get-WindowsImage -Mounted -ErrorAction SilentlyContinue | Where-Object { $_.Path -and (Test-IsSubPath $_.Path $WorkspacePath) })
    return ($remaining.Count -eq 0)
}

function Dismount-WimWithRetry {
    param(
        [string]$DismPath,
        [string]$MountPath,
        [string[]]$HivesToUnload = $script:OfflineHives,
        [int]$MaxAttempts = 3,
        [int]$DelaySeconds = 5,
        [switch]$QuietRetry
    )
    if ($HivesToUnload -and $HivesToUnload.Count -gt 0) {
        Ensure-HiveUnloaded $HivesToUnload
        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
        Start-Sleep -Milliseconds 300
    }
    try { Set-Location -Path $env:SystemRoot } catch {}
    $lastCode = 0
    for ($try = 1; $try -le $MaxAttempts; $try++) {
        & $DismPath /Unmount-Image /MountDir:"$MountPath" /Commit /Quiet | Out-Null
        $lastCode = $LASTEXITCODE
        if ($lastCode -eq 0) { return [PSCustomObject]@{ Succeeded = $true; ExitCode = 0 } }
        if ($try -lt $MaxAttempts) {
            if (-not $QuietRetry) {
                Write-StepWarn "Unmount attempt $try failed (Code: $lastCode) - waiting for handles to release and retrying..."
            }
            if ($HivesToUnload -and $HivesToUnload.Count -gt 0) { Ensure-HiveUnloaded $HivesToUnload }
            [GC]::Collect()
            [GC]::WaitForPendingFinalizers()
            Start-Sleep -Seconds $DelaySeconds
        }
    }
    return [PSCustomObject]@{ Succeeded = $false; ExitCode = $lastCode }
}

# ==============================================================================
# Console, Registry, Privilege & Tool Helpers
# ==============================================================================
function Initialize-NautilusNative {
    if (([System.Management.Automation.PSTypeName]'NautilusNative').Type) { return }
    $def = @"
    using System;
    using System.Runtime.InteropServices;
    public static class NautilusNative {
        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern IntPtr GetStdHandle(int nStdHandle);
        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
        [DllImport("advapi32.dll", ExactSpelling = true, SetLastError = true)]
        internal static extern bool AdjustTokenPrivileges(IntPtr htok, bool disall, ref TokPriv1Luid newst, int len, IntPtr prev, IntPtr relen);
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        internal static extern IntPtr GetCurrentProcess();
        [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
        internal static extern bool CloseHandle(IntPtr h);
        [DllImport("advapi32.dll", ExactSpelling = true, SetLastError = true)]
        internal static extern bool OpenProcessToken(IntPtr h, int acc, ref IntPtr phtok);
        [DllImport("advapi32.dll", SetLastError = true)]
        internal static extern bool LookupPrivilegeValue(string host, string name, ref long pluid);
        [StructLayout(LayoutKind.Sequential, Pack = 1)]
        internal struct TokPriv1Luid { public int Count; public long Luid; public int Attr; }
        public static void AddPrivilege(string privilege) {
            IntPtr htok = IntPtr.Zero;
            if (!OpenProcessToken(GetCurrentProcess(), 0x0028, ref htok)) return;
            try {
                TokPriv1Luid tp = new TokPriv1Luid { Count = 1, Luid = 0, Attr = 0x00000002 };
                LookupPrivilegeValue(null, privilege, ref tp.Luid);
                AdjustTokenPrivileges(htok, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);
            } finally {
                if (htok != IntPtr.Zero) CloseHandle(htok);
            }
        }
    }
"@
    Add-Type -TypeDefinition $def
}

$script:OrigConsoleMode = $null
function Set-ConsoleQuickEdit([bool]$Enable) {
    # Stop legacy conhost from pausing the script if you click the window
    try {
        Initialize-NautilusNative
        $handle = [NautilusNative]::GetStdHandle(-10)
        [uint32]$mode = 0
        if ([NautilusNative]::GetConsoleMode($handle, [ref]$mode)) {
            $quickEditFlag = [uint32]0x0040
            $extendedFlag  = [uint32]0x0080
            if ($Enable) {
                $newMode = if ($null -ne $script:OrigConsoleMode) { [uint32]$script:OrigConsoleMode } else { ($mode -bor $quickEditFlag -bor $extendedFlag) }
            } else {
                if ($null -eq $script:OrigConsoleMode) { $script:OrigConsoleMode = $mode }
                $newMode = (($mode -band (-bnot $quickEditFlag)) -bor $extendedFlag)
            }
            [void][NautilusNative]::SetConsoleMode($handle, $newMode)
        }
    } catch {
        # Headless / redirected host, nothing to toggle
    }
}

$script:PrivilegesEnabled = $false
$script:AdminSid          = New-Object System.Security.Principal.SecurityIdentifier("S-1-5-32-544")
$script:AdminRegRule      = New-Object System.Security.AccessControl.RegistryAccessRule(
    $script:AdminSid, "FullControl", "ContainerInherit,ObjectInherit", "None", "Allow"
)
$script:AdminFileRule     = New-Object System.Security.AccessControl.FileSystemAccessRule(
    $script:AdminSid, "FullControl", "None", "None", "Allow"
)
$script:AdminDirRule      = New-Object System.Security.AccessControl.FileSystemAccessRule(
    $script:AdminSid, "FullControl", "ContainerInherit,ObjectInherit", "None", "Allow"
)
$script:AdminFileOwnerSec = New-Object System.Security.AccessControl.FileSecurity
$script:AdminFileOwnerSec.SetOwner($script:AdminSid)
$script:AdminDirOwnerSec  = New-Object System.Security.AccessControl.DirectorySecurity
$script:AdminDirOwnerSec.SetOwner($script:AdminSid)
$script:OfflineHives      = @("zUSRCLASS", "zCOMPONENTS", "zDEFAULT", "zNTUSER", "zSOFTWARE", "zSYSTEM")
$script:CbsPackagesRel    = "zSOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\Packages"

function Test-HiveLoaded([string]$HiveName) {
    $probe = $null
    try {
        $probe = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($HiveName, $false)
        return ($null -ne $probe)
    } catch {
        return ($_.Exception -is [System.Security.SecurityException] -or $_.Exception -is [System.UnauthorizedAccessException])
    } finally {
        if ($probe) { $probe.Dispose() }
    }
}

function Ensure-HiveUnloaded([string[]]$HiveNames) {
    if (-not $HiveNames -or $HiveNames.Count -eq 0) { return }
    foreach ($hiveName in $HiveNames) {
        if ([string]::IsNullOrWhiteSpace($hiveName) -or (-not (Test-HiveLoaded $hiveName))) { continue }
        $maxRetry = 5
        $unloaded = $false
        for ($i = 0; $i -lt $maxRetry; $i++) {
            if ($i -gt 0) {
                if (-not (Test-HiveLoaded $hiveName)) {
                    $unloaded = $true
                    break
                }
                [GC]::Collect()
                [GC]::WaitForPendingFinalizers()
                Start-Sleep -Milliseconds 400
            }
            reg.exe unload "HKLM\$hiveName" 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) {
                $unloaded = $true
                break
            }
        }
        if (-not $unloaded -and (Test-HiveLoaded $hiveName)) {
            Write-StepWarn "Failed to unload HKLM\$hiveName after $maxRetry retries."
        }
    }
}

function Invoke-WithOfflineHive {
    param(
        [string]$HiveName,
        [string]$HivePath,
        [scriptblock]$Body
    )
    Ensure-HiveUnloaded $HiveName
    reg.exe load "HKLM\$HiveName" "$HivePath" 2>$null | Out-Null
    $rc = $LASTEXITCODE
    if ($rc -ne 0) {
        return [PSCustomObject]@{ Loaded = $false; ExitCode = $rc; Result = $null }
    }
    try {
        $res = & $Body
        return [PSCustomObject]@{ Loaded = $true; ExitCode = 0; Result = $res }
    } finally {
        Ensure-HiveUnloaded $HiveName
    }
}

function Write-RegistryKeyHashtable([Microsoft.Win32.RegistryKey]$Key, [hashtable]$Values) {
    foreach ($entry in $Values.GetEnumerator()) {
        $v = $entry.Value
        if ($v -is [string[]]) {
            $Key.SetValue([string]$entry.Key, [string[]]$v, [Microsoft.Win32.RegistryValueKind]::MultiString)
        } elseif ($v -is [int] -or $v -is [long]) {
            $u  = ([long]$v) -band 0xFFFFFFFFL
            $dw = if ($u -gt 0x7FFFFFFFL) { [int]($u - 0x100000000L) } else { [int]$u }
            $Key.SetValue([string]$entry.Key, $dw, [Microsoft.Win32.RegistryValueKind]::DWord)
        } else {
            $Key.SetValue([string]$entry.Key, [string]$v, [Microsoft.Win32.RegistryValueKind]::String)
        }
    }
}

function Set-RegistryKeyValues([string]$Path, [hashtable]$Values, [Microsoft.Win32.RegistryKey]$BaseHive = [Microsoft.Win32.Registry]::LocalMachine) {
    $rel = ($Path -replace '^(?i)HK(?:EY_LOCAL_MACHINE|LM|EY_CURRENT_USER|CU)\\', '').Trim('\')
    if ([string]::IsNullOrWhiteSpace($rel) -or -not $Values -or $Values.Count -eq 0) { return }
    $k = $null
    try {
        $k = $BaseHive.CreateSubKey($rel)
        if ($k) { Write-RegistryKeyHashtable $k $Values }
    } catch {
        if ($k) { $k.Dispose(); $k = $null }
        if ($BaseHive -eq [Microsoft.Win32.Registry]::LocalMachine) {
            $parts = $rel.Split('\')
            for ($idx = $parts.Count - 1; $idx -ge 1; $idx--) {
                $cand = ($parts[0..$idx]) -join '\'
                if (Test-LocalMachineSubKeyExists $cand) {
                    Grant-LocalMachineSubKeyAdmin -RelPath $cand -Recurse $false
                    break
                }
            }
            $k2 = $null
            try {
                $k2 = $BaseHive.CreateSubKey($rel)
                if ($k2) { Write-RegistryKeyHashtable $k2 $Values }
            } catch {} finally {
                if ($k2) { $k2.Dispose() }
            }
        }
    } finally {
        if ($k) { $k.Dispose() }
    }
}

function Remove-RegistryValue([string]$Path, [string]$Name = "", [Microsoft.Win32.RegistryKey]$BaseHive = [Microsoft.Win32.Registry]::LocalMachine) {
    $rel = ($Path -replace '^(?i)HK(?:EY_LOCAL_MACHINE|LM|EY_CURRENT_USER|CU)\\', '').Trim('\')
    if ([string]::IsNullOrWhiteSpace($rel)) { return }
    if ([string]::IsNullOrWhiteSpace($Name)) {
        if ($BaseHive -eq [Microsoft.Win32.Registry]::LocalMachine) {
            Remove-LocalMachineSubKeyForce $rel
        } else {
            $BaseHive.DeleteSubKeyTree($rel, $false)
        }
        return
    }
    $k = $null
    try {
        $k = $BaseHive.OpenSubKey($rel, $true)
        if ($k) { $k.DeleteValue($Name, $false) }
    } catch {
        if ($k) { $k.Dispose(); $k = $null }
        if ($BaseHive -eq [Microsoft.Win32.Registry]::LocalMachine) {
            Grant-LocalMachineSubKeyAdmin -RelPath $rel -Recurse $false
            $k2 = $null
            try {
                $k2 = $BaseHive.OpenSubKey($rel, $true)
                if ($k2) { $k2.DeleteValue($Name, $false) }
            } catch {} finally {
                if ($k2) { $k2.Dispose() }
            }
        }
    } finally {
        if ($k) { $k.Dispose() }
    }
}

function Grant-LocalMachineSubKeyAdmin {
    param(
        [string]$RelPath,
        [bool]$Recurse = $true
    )
    Enable-ProcessPrivileges

    $rk = $null
    try {
        $rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($RelPath, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]::TakeOwnership)
        if ($rk) {
            $acl = $rk.GetAccessControl([System.Security.AccessControl.AccessControlSections]::None)
            $acl.SetOwner($script:AdminSid)
            $rk.SetAccessControl($acl)
        }
    } catch {} finally { if ($rk) { $rk.Dispose() } }

    $rk = $null
    try {
        $rk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($RelPath, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [System.Security.AccessControl.RegistryRights]'ChangePermissions, ReadPermissions')
        if ($rk) {
            $acl = $rk.GetAccessControl([System.Security.AccessControl.AccessControlSections]::Access)
            $acl.AddAccessRule($script:AdminRegRule)
            $rk.SetAccessControl($acl)
        }
    } catch {} finally { if ($rk) { $rk.Dispose() } }

    if (-not $Recurse) { return }

    $subNames = @()
    $ro = $null
    try {
        $ro = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($RelPath, $false)
        if ($ro) { $subNames = @($ro.GetSubKeyNames()) }
    } catch {} finally { if ($ro) { $ro.Dispose() } }
    foreach ($sub in $subNames) {
        Grant-LocalMachineSubKeyAdmin -RelPath "$RelPath\$sub" -Recurse $true
    }
}

function Test-LocalMachineSubKeyExists([string]$RelPath) {
    $cleanRel = $RelPath.Trim('\')
    if ([string]::IsNullOrWhiteSpace($cleanRel)) { return $false }
    $k = $null
    try {
        $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($cleanRel, $false)
        return ($null -ne $k)
    } catch {
        # Key may exist with ReadKey denied - check via parent instead
        if (-not ($_.Exception -is [System.Security.SecurityException] -or $_.Exception -is [System.UnauthorizedAccessException])) {
            return $false
        }
    } finally {
        if ($k) { $k.Dispose() }
    }

    $lastIdx = $cleanRel.LastIndexOf('\')
    if ($lastIdx -le 0) { return $false }
    $parentRel = $cleanRel.Substring(0, $lastIdx)
    $leafName  = $cleanRel.Substring($lastIdx + 1)
    $pk = $null
    try {
        try {
            $pk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($parentRel, $false)
        } catch {
            Grant-LocalMachineSubKeyAdmin -RelPath $parentRel -Recurse $false
            $pk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($parentRel, $false)
        }
        if ($pk) { return (@($pk.GetSubKeyNames()) -contains $leafName) }
    } catch {} finally {
        if ($pk) { $pk.Dispose() }
    }
    return $false
}

function Remove-LocalMachineSubKeyForce([string]$RelPath) {
    $cleanRel = $RelPath.Trim('\')
    if (-not (Test-LocalMachineSubKeyExists $cleanRel)) { return }
    $lastIdx = $cleanRel.LastIndexOf('\')
    if ($lastIdx -le 0) { return }
    $parentRel = $cleanRel.Substring(0, $lastIdx)
    $leafName  = $cleanRel.Substring($lastIdx + 1)

    $deleted = $false
    $pk = $null
    try {
        $pk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($parentRel, $true)
        if ($pk) {
            $pk.DeleteSubKeyTree($leafName, $false)
            $deleted = $true
        }
    } catch {} finally {
        if ($pk) { $pk.Dispose(); $pk = $null }
    }
    if ($deleted -and (-not (Test-LocalMachineSubKeyExists $cleanRel))) { return }

    Grant-LocalMachineSubKeyAdmin -RelPath $parentRel -Recurse $false
    Grant-LocalMachineSubKeyAdmin -RelPath $cleanRel -Recurse $true

    try {
        $pk = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($parentRel, $true)
        if ($pk) { $pk.DeleteSubKeyTree($leafName, $false) }
    } catch {
        reg.exe delete "HKLM\$cleanRel" /f 2>$null | Out-Null
    } finally {
        if ($pk) { $pk.Dispose() }
    }
}

function Get-OfflineTaskCacheIds([string]$TreeRelPath) {
    $ids = New-Object System.Collections.Generic.List[string]
    $key = $null
    try {
        try {
            $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($TreeRelPath, $false)
        } catch {
            if ($_.Exception -is [System.Security.SecurityException] -or $_.Exception -is [System.UnauthorizedAccessException]) {
                Grant-LocalMachineSubKeyAdmin -RelPath $TreeRelPath -Recurse $false
                $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($TreeRelPath, $false)
            } else { throw }
        }
        if (-not $key) { return @() }
        $id = $key.GetValue("Id")
        if ($id) { $ids.Add([string]$id) }
        foreach ($sub in $key.GetSubKeyNames()) {
            foreach ($childId in @(Get-OfflineTaskCacheIds "$TreeRelPath\$sub")) { $ids.Add([string]$childId) }
        }
    } catch {} finally {
        if ($key) { $key.Dispose() }
    }
    return $ids.ToArray()
}

function Remove-OfflineScheduledTask([string]$MountPath, [string]$TaskPath) {
    # Expects offline SOFTWARE at HKLM\zSOFTWARE (TaskPath relative to Tasks\, e.g. "Microsoft\Windows\Maps")
    $rel       = $TaskPath.Trim('\')
    $cacheRoot = 'zSOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache'
    $treeRel   = "$cacheRoot\Tree\$rel"
    if (Test-LocalMachineSubKeyExists $treeRel) {
        $bucketKeys = @{}
        try {
            foreach ($bucket in @('Tasks', 'Plain', 'Logon', 'Boot', 'Maintenance')) {
                try { $bucketKeys[$bucket] = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$cacheRoot\$bucket", $true) } catch { $bucketKeys[$bucket] = $null }
            }
            foreach ($id in @(Get-OfflineTaskCacheIds $treeRel)) {
                foreach ($bucket in @('Tasks', 'Plain', 'Logon', 'Boot', 'Maintenance')) {
                    $bk = $bucketKeys[$bucket]
                    if ($bk) {
                        try { $bk.DeleteSubKeyTree($id, $false) } catch { Remove-LocalMachineSubKeyForce "$cacheRoot\$bucket\$id" }
                    } else {
                        Remove-LocalMachineSubKeyForce "$cacheRoot\$bucket\$id"
                    }
                }
            }
        } finally {
            foreach ($bk in $bucketKeys.Values) { if ($bk) { $bk.Dispose() } }
        }
        Remove-LocalMachineSubKeyForce $treeRel
    }
    $fsPath = Join-Path (Join-Path $MountPath 'Windows\System32\Tasks') $rel
    if (Test-Path -LiteralPath $fsPath) { [void](Remove-PathForce $fsPath) }
}

function Grant-PathAdminControl([string]$TargetPath) {
    if (-not (Test-Path -LiteralPath $TargetPath)) { return }
    Enable-ProcessPrivileges

    $unlockItem = {
        param([string]$p, [bool]$isDir)
        $ok = $false
        try {
            if ($isDir) {
                [System.IO.Directory]::SetAccessControl($p, $script:AdminDirOwnerSec)
                $acl = [System.IO.Directory]::GetAccessControl($p)
                $acl.AddAccessRule($script:AdminDirRule)
                [System.IO.Directory]::SetAccessControl($p, $acl)
            } else {
                [System.IO.File]::SetAccessControl($p, $script:AdminFileOwnerSec)
                $acl = [System.IO.File]::GetAccessControl($p)
                $acl.AddAccessRule($script:AdminFileRule)
                [System.IO.File]::SetAccessControl($p, $acl)
            }
            $ok = $true
        } catch {}
        if (-not $ok) {
            $perm = if ($isDir) { "*S-1-5-32-544:(OI)(CI)(F)" } else { "*S-1-5-32-544:(F)" }
            try {
                takeown.exe /F "$p" /A 2>$null | Out-Null
                icacls.exe "$p" /grant $perm /C /Q 2>$null | Out-Null
            } catch {}
        }
        if (-not $isDir) {
            try {
                $attrs = [System.IO.File]::GetAttributes($p)
                if (($attrs -band [System.IO.FileAttributes]'ReadOnly, Hidden, System') -ne 0) {
                    [System.IO.File]::SetAttributes($p, [System.IO.FileAttributes]::Normal)
                }
            } catch {
                try { attrib.exe -H -S -R "$p" 2>$null | Out-Null } catch {}
            }
        }
    }

    $item = Get-Item -LiteralPath $TargetPath -Force -ErrorAction SilentlyContinue
    if (-not $item) { return }
    $isDir = ($item -is [System.IO.DirectoryInfo])
    if (-not $isDir -or (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        & $unlockItem $TargetPath $isDir
        return
    }

    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($TargetPath)
    while ($stack.Count -gt 0) {
        $curDir = $stack.Pop()
        & $unlockItem $curDir $true
        try {
            foreach ($f in [System.IO.Directory]::GetFiles($curDir)) {
                & $unlockItem $f $false
            }
            foreach ($sub in [System.IO.Directory]::GetDirectories($curDir)) {
                if (([System.IO.File]::GetAttributes($sub) -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
                    $stack.Push($sub)
                }
            }
        } catch {}
    }
}

function Remove-PathForce([string]$TargetPath) {
    if (-not (Test-Path -LiteralPath $TargetPath)) { return $false }
    Remove-Item -LiteralPath $TargetPath -Recurse -Force -ErrorAction SilentlyContinue
    if (-not (Test-Path -LiteralPath $TargetPath)) { return $true }
    Grant-PathAdminControl $TargetPath
    Remove-Item -LiteralPath $TargetPath -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $TargetPath) {
        attrib.exe -H -S -R "$TargetPath" 2>$null | Out-Null
        attrib.exe -H -S -R "$TargetPath\*.*" /S /D 2>$null | Out-Null
        Remove-Item -LiteralPath $TargetPath -Recurse -Force -ErrorAction SilentlyContinue
    }
    return (-not (Test-Path -LiteralPath $TargetPath))
}

function Clear-FileAttributes([string]$FilePath) {
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) { return }
    try {
        [System.IO.File]::SetAttributes($FilePath, [System.IO.FileAttributes]::Normal)
    } catch {
        attrib.exe -R -H -S "$FilePath" 2>$null | Out-Null
        Set-ItemProperty -LiteralPath $FilePath -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue
    }
}

function Enable-ProcessPrivileges {
    if ($script:PrivilegesEnabled) { return }
    Initialize-NautilusNative
    [NautilusNative]::AddPrivilege("SeTakeOwnershipPrivilege")
    [NautilusNative]::AddPrivilege("SeRestorePrivilege")
    [NautilusNative]::AddPrivilege("SeBackupPrivilege")
    $script:PrivilegesEnabled = $true
}

function Get-FileVersionObj([string]$FilePath) {
    if (-not (Test-Path -LiteralPath $FilePath)) { return (New-Object System.Version(0, 0, 0, 0)) }
    $vi = (Get-Item -LiteralPath $FilePath).VersionInfo
    return (New-Object System.Version($vi.FileMajorPart, $vi.FileMinorPart, $vi.FileBuildPart, $vi.FilePrivatePart))
}

function Get-WindowsKitRoots {
    $roots = New-Object System.Collections.Generic.List[string]
    $seen  = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($regPath in @(
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots',
        'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots'
    )) {
        try {
            $kr = (Get-ItemProperty -Path $regPath -Name KitsRoot10 -ErrorAction Stop).KitsRoot10
            if (-not [string]::IsNullOrWhiteSpace($kr)) {
                $norm = $kr.TrimEnd('\')
                if ($seen.Add($norm)) { $roots.Add($norm) }
            }
        } catch {}
    }
    foreach ($fb in @("$env:ProgramFiles\Windows Kits\10", "${env:ProgramFiles(x86)}\Windows Kits\10")) {
        if (-not [string]::IsNullOrWhiteSpace($fb)) {
            $norm = $fb.TrimEnd('\')
            if ($seen.Add($norm)) { $roots.Add($norm) }
        }
    }
    return $roots.ToArray()
}

function Get-BestDismPath {
    $sysDism = "$env:SystemRoot\System32\dism.exe"
    $best    = $sysDism
    $bestVer = Get-FileVersionObj $sysDism

    foreach ($kitRoot in (Get-WindowsKitRoots)) {
        $cand = Join-Path $kitRoot "Assessment and Deployment Kit\Deployment Tools\amd64\DISM\dism.exe"
        if (Test-Path -LiteralPath $cand -PathType Leaf) {
            $ver = Get-FileVersionObj $cand
            if ($ver -gt $bestVer) {
                $best    = $cand
                $bestVer = $ver
            }
        }
    }
    return $best
}

# ==============================================================================
# Automated ISO Helpers (UUPdump & Microsoft Official)
# ==============================================================================
function Test-IsZipArchive([string]$FilePath) {
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) { return $false }
    if ((Get-Item -LiteralPath $FilePath).Length -lt 4) { return $false }
    $fs = [System.IO.File]::OpenRead($FilePath)
    try {
        return ($fs.ReadByte() -eq 0x50 -and $fs.ReadByte() -eq 0x4B) # "PK"
    } finally {
        $fs.Dispose()
    }
}

function Invoke-HttpText {
    param(
        [string]$Url,
        [string]$Method = "GET",
        [string]$PostBody = "",
        [string]$Referer = "",
        [string]$UserAgent = "Mozilla/5.0",
        [int]$TimeoutSec = 25,
        [switch]$AllowHttpError
    )
    if ($script:HasCurl) {
        $cArgs = New-Object System.Collections.Generic.List[string]
        $cArgs.AddRange([string[]]@("-sS", "-L", "--max-time", "$TimeoutSec", "-A", $UserAgent))
        if (-not $AllowHttpError) { $cArgs.Add("--fail") }
        if ($Referer) { $cArgs.Add("-e"); $cArgs.Add($Referer) }
        if ($Method -eq "POST") {
            $cArgs.AddRange([string[]]@("-X", "POST", "-H", "Content-Type: application/x-www-form-urlencoded", "--data-raw", $PostBody))
        }
        $cArgs.Add($Url)
        $out = & curl.exe @($cArgs.ToArray()) 2>$null
        if ($LASTEXITCODE -eq 0) { return $(if ($out) { $out -join "`n" } else { "" }) }
    }
    $iwrParams = @{
        Uri             = $Url
        UseBasicParsing = $true
        UserAgent       = $UserAgent
        TimeoutSec      = $TimeoutSec
        ErrorAction     = "Stop"
    }
    if ($Referer) { $iwrParams.Headers = @{ Referer = $Referer } }
    if ($Method -eq "POST") {
        $iwrParams.Method      = "POST"
        $iwrParams.Body        = $PostBody
        $iwrParams.ContentType = "application/x-www-form-urlencoded"
    }
    return (Invoke-WebRequest @iwrParams).Content
}

function Invoke-DownloadFileRobust {
    param(
        [string]$Url,
        [string]$DestinationPath,
        [long]$MinBytes = 1048576,
        [int]$TimeoutSec = 600,
        [string]$PostBody = "",
        [string]$UserAgent = "Mozilla/5.0",
        [string]$CachePath = "",
        [int]$CacheMaxDays = 0
    )
    if (-not [string]::IsNullOrWhiteSpace($CachePath) -and (Test-Path -LiteralPath $CachePath -PathType Leaf)) {
        $cf = Get-Item -LiteralPath $CachePath -ErrorAction SilentlyContinue
        if ($cf -and $cf.Length -ge $MinBytes -and ($CacheMaxDays -le 0 -or $cf.LastWriteTime -gt (Get-Date).AddDays(-$CacheMaxDays))) {
            Clear-FileAttributes $DestinationPath
            Copy-Item -LiteralPath $CachePath -Destination $DestinationPath -Force
            return $true
        }
    }
    if ([string]::IsNullOrWhiteSpace($Url)) { return $false }

    $tmpPath = "$DestinationPath.tmp"
    Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue

    $ok = $false
    if ($script:HasCurl) {
        $curlArgs = New-Object System.Collections.Generic.List[string]
        $curlArgs.AddRange([string[]]@("-sS", "-L", "--fail", "--retry", "3", "--retry-delay", "5", "--connect-timeout", "30", "--max-time", "$TimeoutSec", "-A", $UserAgent))
        if (-not [string]::IsNullOrWhiteSpace($PostBody)) {
            $curlArgs.AddRange([string[]]@("-X", "POST", "-H", "Content-Type: application/x-www-form-urlencoded", "-d", $PostBody))
        }
        $curlArgs.AddRange([string[]]@("-o", $tmpPath, $Url))
        & curl.exe @($curlArgs.ToArray()) 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $tmpPath) -and ((Get-Item -LiteralPath $tmpPath).Length -ge $MinBytes)) {
            $ok = $true
        }
    }
    if (-not $ok) {
        Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        $origProg = $ProgressPreference
        $ProgressPreference = 'SilentlyContinue'
        try {
            if (-not [string]::IsNullOrWhiteSpace($PostBody)) {
                Invoke-WebRequest -Uri $Url -Method Post -Body $PostBody -ContentType "application/x-www-form-urlencoded" `
                    -UserAgent $UserAgent -OutFile $tmpPath -UseBasicParsing -TimeoutSec $TimeoutSec -ErrorAction Stop | Out-Null
            } else {
                $req = [System.Net.HttpWebRequest]::Create($Url)
                $req.UserAgent = $UserAgent
                $req.AllowAutoRedirect = $true
                $msTimeout = [Math]::Max(30, $TimeoutSec) * 1000
                $req.Timeout = $msTimeout
                $req.ReadWriteTimeout = $msTimeout
                $resp = $req.GetResponse()
                try {
                    $inStream  = $resp.GetResponseStream()
                    $outStream = [System.IO.File]::Create($tmpPath)
                    try {
                        $inStream.CopyTo($outStream, 65536)
                    } finally {
                        if ($outStream) { $outStream.Dispose() }
                        if ($inStream)  { $inStream.Dispose() }
                    }
                } finally {
                    $resp.Dispose()
                }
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
        Clear-FileAttributes $DestinationPath
        Move-Item -LiteralPath $tmpPath -Destination $DestinationPath -Force
        if (-not [string]::IsNullOrWhiteSpace($CachePath)) {
            try {
                $cacheDir = Split-Path -Path $CachePath -Parent
                if (-not [string]::IsNullOrWhiteSpace($cacheDir)) {
                    New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
                }
                Copy-Item -LiteralPath $DestinationPath -Destination $CachePath -Force -ErrorAction SilentlyContinue
            } catch {}
        }
        return $true
    }
    Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
    return $false
}

function Invoke-FetchUupDumpIso {
    param(
        [string]$CacheRoot,
        [string]$SearchQuery  = "Windows 11 26H2",
        [string]$BuildRegex   = "",
        [bool]$AllowInsider   = $false,
        [string]$Language     = "en-us",
        [string]$Edition      = "professional",
        [bool]$IntegrateNetFx3 = $false
    )
    Write-StepSub "Querying UUPdump API ($script:UupSummaryLabel)..."

    $resp = $null
    try {
        $encodedQuery = [Uri]::EscapeDataString($SearchQuery)
        $apiUrl       = "https://api.uupdump.net/listid.php?search=$encodedQuery&sortByDate=1"
        $resp         = (Invoke-HttpText -Url $apiUrl -TimeoutSec 30) | ConvertFrom-Json -ErrorAction Stop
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

    # Keep amd64 base OS builds for this channel (26300.xxxxx)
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
            $edResp = (Invoke-HttpText -Url $edUrl -TimeoutSec 20) | ConvertFrom-Json -ErrorAction Stop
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

    New-Item -ItemType Directory -Force -Path $CacheRoot | Out-Null
    $nfxTag = if ($IntegrateNetFx3) { "_NetFx3" } else { "" }
    $cachedIso = Join-Path $CacheRoot "UUP_Windows11_26H2_${uupBuildTag}_${Edition}_${Language}${nfxTag}.iso"
    $cachedIsoFi = Get-Item -LiteralPath $cachedIso -ErrorAction SilentlyContinue
    if ($cachedIsoFi -and $cachedIsoFi.Length -gt 3GB) {
        $sizeGb = [Math]::Round($cachedIsoFi.Length / 1GB, 2)
        Write-StepOk "[Cache] Reusing compiled UUP ISO: $cachedIso ($sizeGb GB)"
        return $cachedIso
    }

    Write-StepOk "Matched UUP build: $uupTitle (Build $uupBuildTag)"
    $workBase = if ($CacheRoot -match '[\s&()!^%=;+,~`]') {
        $rootDrive = [System.IO.Path]::GetPathRoot($CacheRoot)
        Write-StepInfo "Staging UUP work directory at '$rootDrive' (UUP converter forbids spaces/special chars)."
        $rootDrive
    } else {
        $CacheRoot
    }
    $workDir = Join-Path $workBase "NautilusUUP_$($uupId.Substring(0, 8))"
    Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $workDir | Out-Null

    $uupWorkExcluded = $false
    if ($workBase -ne $CacheRoot) {
        try {
            Add-MpPreference -ExclusionPath "$workDir" -ErrorAction Stop | Out-Null
            $uupWorkExcluded = $true
        } catch {}
    }

    try {
        $zipPath = Join-Path $workDir "uup_converter.zip"
        $dlUrl   = "https://uupdump.net/get.php?id=$uupId&pack=$Language&edition=$Edition"
        Write-StepSub "Downloading UUP dump converter & aria2c package..."
        $gotZip  = Invoke-DownloadFileRobust -Url $dlUrl -DestinationPath $zipPath -MinBytes 2048 -TimeoutSec 120 -PostBody "autodl=2&updates=1"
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
            $cfg = $cfg -replace '(?m)^AutoExit\s*=\s*\d+', 'AutoExit=1'
            $cfg = $cfg -replace '(?m)^SkipEdge\s*=\s*\d+', 'SkipEdge=1'
            $cfg = $cfg -replace '(?m)^Cleanup\s*=\s*\d+',  'Cleanup=0'
            if ($IntegrateNetFx3) { $cfg = $cfg -replace '(?m)^NetFx3\s*=\s*\d+', 'NetFx3=1' }
            [System.IO.File]::WriteAllText($cfgFile, $cfg, [System.Text.Encoding]::ASCII)
        }

        Get-ChildItem -LiteralPath $workDir -Filter "*.cmd" -File -ErrorAction SilentlyContinue | ForEach-Object {
            $cmdText = Get-Content -LiteralPath $_.FullName -Raw
            $updated = [regex]::Replace($cmdText, '(?im)^([ \t]*)pause\b', '$1rem pause')
            if ($updated -ne $cmdText) {
                [System.IO.File]::WriteAllText($_.FullName, $updated, [System.Text.Encoding]::ASCII)
            }
        }

        Write-StepSub "Running aria2c & UUP ISO compiler silently (typically 8-15 minutes)..."
        $uupLogPath = Join-Path $workDir "uup_build.log"
        $uupStages  = @(
            @{ Rx = 'Retrieving aria2|Downloading.*aria2|aria2_script';                                             Label = 'Fetching UUP download list' },
            @{ Rx = 'Attempting to download|\[#[0-9a-f]{6}\s|Download Progress Summary';                            Label = 'Downloading UUP files (aria2c)' },
            @{ Rx = '=== Running UUP Converter|=== Checking UUP Info';                                              Label = 'Inspecting UUP metadata' },
            @{ Rx = '=== Preparing Reference ESDs';                                                                 Label = 'Preparing reference ESDs' },
            @{ Rx = '=== Creating Setup Media Layout';                                                              Label = 'Creating setup media layout' },
            @{ Rx = '=== Creating winre\.wim';                                                                      Label = 'Building winre.wim' },
            @{ Rx = '=== Creating boot\.wim';                                                                       Label = 'Building boot.wim' },
            @{ Rx = '=== Creating (?:install\.wim|install\.esd)';                                                   Label = 'Building install.wim' },
            @{ Rx = '=== Adding winre\.wim';                                                                        Label = 'Adding winre.wim to install.wim' },
            @{ Rx = '=== Creating Cumulative Update MSU|=== Adding (?:updates|setup dynamic|Defender|LCU)|=== Updating '; Label = 'Integrating UUP updates' },
            @{ Rx = '=== Rebuilding (?:boot\.wim|winre\.wim|install\.wim)';                                         Label = 'Rebuilding WIM images' },
            @{ Rx = '=== Converting install\.wim to install\.esd';                                                  Label = 'Converting install.wim to ESD' },
            @{ Rx = '=== Creating ISO';                                                                             Label = 'Packing base ISO' },
            @{ Rx = '=== Removing temporary files';                                                                 Label = 'Cleaning temporary UUP files' }
        )
        $uupState   = @{ Offset = [long]0; Tail = ''; Stage = 'Starting UUP dump'; Printed = ''; Detail = '' }
        $uupReadBuf = New-Object byte[] 262144
        $ansiRx     = New-Object System.Text.RegularExpressions.Regex('\x1B\[[0-9;]*[A-Za-z]', [System.Text.RegularExpressions.RegexOptions]::Compiled)
        $processUupLine = {
            param([string]$ln)
            if ([string]::IsNullOrWhiteSpace($ln)) { return }
            foreach ($st in $uupStages) {
                if ($ln -match $st.Rx) {
                    if ($uupState.Stage -ne $st.Label) {
                        $uupState.Stage  = $st.Label
                        $uupState.Detail = ''
                        if ($uupState.Printed -ne $st.Label) {
                            Write-Host ("`r" + (" " * 78) + "`r") -NoNewline
                            Write-StepInfo "[UUP] $($st.Label)..."
                            $uupState.Printed = $st.Label
                        }
                    }
                    break
                }
            }
            if ($ln -match '\((\d{1,3}%)\).*?DL:([^\s\]]+)') {
                $uupState.Detail = " - $($Matches[1]), $($Matches[2])/s"
            } elseif ($ln -match '(\d{1,3}(?:\.\d)?%)') {
                $uupState.Detail = " - $($Matches[1])"
            }
        }
        $readUupLog = {
            param([bool]$FlushTail = $false)
            if (-not (Test-Path -LiteralPath $uupLogPath -PathType Leaf)) { return }
            $fs = $null
            try {
                $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
                $fs    = New-Object System.IO.FileStream($uupLogPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
                while ($uupState.Offset -lt $fs.Length) {
                    $len = [int][Math]::Min($uupReadBuf.Length, ($fs.Length - $uupState.Offset))
                    [void]$fs.Seek($uupState.Offset, [System.IO.SeekOrigin]::Begin)
                    $got = $fs.Read($uupReadBuf, 0, $len)
                    if ($got -le 0) { break }
                    $uupState.Offset += $got
                    $chunk = $uupState.Tail + $ansiRx.Replace([System.Text.Encoding]::UTF8.GetString($uupReadBuf, 0, $got), '')
                    $parts = $chunk -split "[\r\n]+"
                    if ($chunk -notmatch '[\r\n]$') {
                        $uupState.Tail = $parts[$parts.Count - 1]
                        $linesToScan   = if ($parts.Count -gt 1) { $parts[0..($parts.Count - 2)] } else { @() }
                    } else {
                        $uupState.Tail = ''
                        $linesToScan   = $parts
                    }
                    foreach ($ln in $linesToScan) { & $processUupLine $ln }
                }
                if ($FlushTail -and $uupState.Tail) {
                    & $processUupLine $uupState.Tail
                    $uupState.Tail = ''
                }
            } catch {} finally {
                if ($fs) { $fs.Dispose() }
            }
        }

        $uupProc = Start-Process -FilePath "cmd.exe" -ArgumentList '/c echo.| uup_download_windows.cmd > uup_build.log 2>&1' `
            -WorkingDirectory $workDir -WindowStyle Hidden -PassThru
        try {
            $uupStart = Get-Date
            while (-not $uupProc.HasExited) {
                & $readUupLog $false
                if ($uupState.Stage -ne $uupState.Printed) {
                    Write-Host ("`r" + (" " * 78) + "`r") -NoNewline
                    Write-StepInfo "[UUP] $($uupState.Stage)..."
                    $uupState.Printed = $uupState.Stage
                }
                $el      = (Get-Date) - $uupStart
                $elStr   = "{0:D2}:{1:D2}" -f [int]$el.TotalMinutes, $el.Seconds
                $status  = "$($uupState.Stage) ($elStr)$($uupState.Detail)"
                if ($status.Length -gt 72) { $status = $status.Substring(0, 72) }
                $pad     = " " * [Math]::Max(0, 73 - $status.Length)
                Write-Host ("`r  $script:Lav$script:cSub$script:Reset ${script:White}$status$pad$script:Reset") -NoNewline
                Start-Sleep -Seconds 2
            }
            & $readUupLog $true
            Write-Host ("`r" + (" " * 78) + "`r") -NoNewline
        } finally {
            if ($uupProc) { $uupProc.Dispose() }
        }

        $builtIso = Get-ChildItem -LiteralPath $workDir -Recurse -Filter "*.iso" -File -ErrorAction SilentlyContinue |
            Sort-Object Length -Descending | Select-Object -First 1
        if (-not $builtIso -or $builtIso.Length -lt 3GB) {
            $failLogSrc = Join-Path $workDir "uup_build.log"
            $failNote   = ""
            if (Test-Path -LiteralPath $failLogSrc) {
                $failLogDst = Join-Path $CacheRoot "uup_failed_$($uupId.Substring(0, 8)).log"
                Copy-Item -LiteralPath $failLogSrc -Destination $failLogDst -Force -ErrorAction SilentlyContinue
                $failNote = " (see $failLogDst)"
            }
            Write-StepErr "UUP dump failed to compile a valid base ISO$failNote."
            return $null
        }

        if (Test-Path -LiteralPath $cachedIso) {
            Clear-FileAttributes $cachedIso
            Remove-Item -LiteralPath $cachedIso -Force -ErrorAction SilentlyContinue
        }
        Move-Item -LiteralPath $builtIso.FullName -Destination $cachedIso -Force
        $sizeGb = [Math]::Round((Get-Item -LiteralPath $cachedIso).Length / 1GB, 2)
        Write-StepOk "Compiled base ISO ready: $cachedIso ($sizeGb GB)"
        return $cachedIso
    } finally {
        if ($uupWorkExcluded) {
            Remove-MpPreference -ExclusionPath "$workDir" -ErrorAction SilentlyContinue | Out-Null
        }
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-FetchMicrosoftOfficialIso {
    param(
        [string]$CacheRoot,
        [string]$Language = "English (United States)"
    )
    Write-StepSub "Resolving official Windows 11 26H2 x64 ISO URL from Microsoft..."

    New-Item -ItemType Directory -Force -Path $CacheRoot | Out-Null

    $existing = Get-ChildItem -LiteralPath $CacheRoot -Filter "*x64*.iso" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notlike "UUP_*" -and $_.Length -gt 4GB -and $_.LastWriteTime -gt (Get-Date).AddDays(-14) } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($existing) {
        $sizeGb = [Math]::Round($existing.Length / 1GB, 2)
        Write-StepOk "[Cache] Reusing official Microsoft ISO: $($existing.FullName) ($sizeGb GB)"
        return $existing.FullName
    }

    try {
        $ua      = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
        $pageUrl = "https://www.microsoft.com/en-us/software-download/windows11"
        $pageHtml = Invoke-HttpText -Url $pageUrl -UserAgent $ua -TimeoutSec 30
        # Grab the first non-ARM64/non-China Win11 product ID from the download page
        $prodMatches = [regex]::Matches($pageHtml, '<option\b[^>]*\bvalue=[''"](\d+)[''"][^>]*>([^<]*Windows 11[^<]*)</option>', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        $prodMatch   = $prodMatches | Where-Object { $_.Groups[2].Value -notmatch 'ARM64|China' } | Select-Object -First 1
        if (-not $prodMatch) {
            Write-StepErr "Could not parse Windows 11 Product ID from Microsoft download page."
            return $null
        }
        $productId = $prodMatch.Groups[1].Value
        $sessionId = [Guid]::NewGuid().ToString()
        $orgId     = "y6jn8c31"
        $profileId = "606624d44113"

        # Register session ID before calling the connector API
        try { [void](Invoke-HttpText -Url "https://vlscppe.microsoft.com/tags?org_id=$orgId&session_id=$sessionId" -UserAgent $ua -TimeoutSec 15) } catch {}

        $skuUrl  = "https://www.microsoft.com/software-download-connector/api/getskuinformationbyproductedition?profile=$profileId&ProductEditionId=$productId&SKU=undefined&friendlyFileName=undefined&Locale=en-US&sessionID=$sessionId"
        $skuResp = $null
        for ($try = 1; $try -le 2; $try++) {
            if ($try -gt 1) { Start-Sleep -Seconds 2 }
            try {
                $skuRaw = Invoke-HttpText -Url $skuUrl -Referer $pageUrl -UserAgent $ua -TimeoutSec 25 -AllowHttpError
                if (-not [string]::IsNullOrWhiteSpace($skuRaw) -and $skuRaw.TrimStart().StartsWith('{')) {
                    $skuResp = $skuRaw | ConvertFrom-Json
                    if ($skuResp -and $skuResp.Skus) { break }
                }
            } catch {}
        }
        if (-not $skuResp -or -not $skuResp.Skus) {
            $errMsg = if ($skuResp -and $skuResp.Errors) { ($skuResp.Errors | ForEach-Object { $_.Value }) -join '; ' } else { "empty or non-JSON response" }
            Write-StepErr "Microsoft SKU lookup failed ($errMsg)."
            return $null
        }

        $targetSku = $skuResp.Skus | Where-Object { $_.LocalizedLanguage -eq $Language -or $_.Language -eq $Language } | Select-Object -First 1
        if (-not $targetSku) {
            $targetSku = $skuResp.Skus | Where-Object { $_.LocalizedLanguage -like "*English*" -or $_.Language -like "*English*" } | Select-Object -First 1
        }
        if (-not $targetSku) {
            Write-StepErr "Could not match '$Language' SKU from Microsoft API."
            return $null
        }

        $dlApiUrl = "https://www.microsoft.com/software-download-connector/api/GetProductDownloadLinksBySku?profile=$profileId&ProductEditionId=$productId&SKU=$($targetSku.Id)&friendlyFileName=undefined&Locale=en-US&sessionID=$sessionId"
        $dlRaw    = Invoke-HttpText -Url $dlApiUrl -Referer $pageUrl -UserAgent $ua -TimeoutSec 25 -AllowHttpError
        $dlResp   = $null
        if (-not [string]::IsNullOrWhiteSpace($dlRaw) -and $dlRaw.TrimStart().StartsWith('{')) {
            try { $dlResp = $dlRaw | ConvertFrom-Json } catch {}
        }
        $dlErrs = New-Object System.Collections.Generic.List[object]
        if ($dlResp -and $dlResp.Errors) { foreach ($e in @($dlResp.Errors)) { $dlErrs.Add($e) } }
        if ($dlResp -and $dlResp.ValidationContainer -and $dlResp.ValidationContainer.Errors) { foreach ($e in @($dlResp.ValidationContainer.Errors)) { $dlErrs.Add($e) } }
        if ($dlErrs.Count -gt 0) {
            $errKey = ($dlErrs | ForEach-Object { $_.Key }) -join ', '
            $errVal = ($dlErrs | ForEach-Object { $_.Value }) -join '; '
            if ($errKey -match 'Sentinel') {
                Write-StepErr "Microsoft blocked automated link generation ($errKey). Download the ISO in your browser at $pageUrl (Option [3] Local ISO) or use Option [1] UUP dump."
            } else {
                Write-StepErr "Microsoft API returned an error: $errVal"
            }
            return $null
        }

        $x64Link = $dlResp.ProductDownloadOptions | Where-Object { $_.DownloadType -eq 1 } | Select-Object -First 1
        if (-not $x64Link) {
            $x64Link = $dlResp.ProductDownloadOptions | Where-Object { $_.Uri -match 'x64' -and $_.Uri -notmatch 'arm64' } | Select-Object -First 1
        }
        if (-not $x64Link -or [string]::IsNullOrWhiteSpace($x64Link.Uri)) {
            Write-StepErr "Microsoft API did not return an x64 ISO URL. Download directly at $pageUrl (Option [3]) or use Option [1] UUP dump."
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

function Get-OfflineCbsInventory {
    param(
        [string]$MountPath,
        [string[]]$FilterNames = $null,
        [switch]$IncludeNonUpdateList,
        [switch]$ReadOsVersion
    )
    $installed = New-Object System.Collections.Generic.List[string]
    $nonUpdate = New-Object System.Collections.Generic.List[string]
    $osVer     = @{ Found = $false; UBR = $null; DisplayVersion = $null }
    $hiveRes   = Invoke-WithOfflineHive -HiveName "zSOFTWARE" -HivePath "$MountPath\Windows\System32\config\SOFTWARE" -Body {
        if ($ReadOsVersion) {
            $cvKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("zSOFTWARE\Microsoft\Windows NT\CurrentVersion", $false)
            if ($cvKey) {
                try {
                    $osVer.Found          = $true
                    $osVer.UBR            = $cvKey.GetValue("UBR")
                    $osVer.DisplayVersion = $cvKey.GetValue("DisplayVersion")
                } finally {
                    $cvKey.Dispose()
                }
            }
        }
        $cbsKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($script:CbsPackagesRel, $false)
        if ($cbsKey) {
            try {
                $namesToCheck = if ($FilterNames) { $FilterNames } else { $cbsKey.GetSubKeyNames() }
                foreach ($n in $namesToCheck) {
                    if ($IncludeNonUpdateList -and
                        $n -notlike "Package_for_RollupFix*" -and
                        $n -notlike "Package_for_ServicingStack*" -and
                        $n -notlike "Package_for_KB*" -and
                        $n -notlike "Package_*_for_KB*") {
                        $nonUpdate.Add($n)
                    }
                    $pk = $cbsKey.OpenSubKey($n, $false)
                    if ($pk) {
                        try {
                            $cs = $pk.GetValue("CurrentState")
                            if ($null -ne $cs -and ([int]$cs -eq 112)) { $installed.Add($n) }
                        } finally {
                            $pk.Dispose()
                        }
                    }
                }
            } finally {
                $cbsKey.Dispose()
            }
        }
    }
    return [PSCustomObject]@{
        Loaded    = $hiveRes.Loaded
        Installed = $installed.ToArray()
        NonUpdate = $nonUpdate.ToArray()
        OsVersion = if ($osVer.Found) { [PSCustomObject]@{ UBR = $osVer.UBR; DisplayVersion = $osVer.DisplayVersion } } else { $null }
    }
}

function Save-InventorySnapshot {
    param(
        [string]$OutDir,
        [string]$Suffix,
        [string[]]$Packages = @(),
        [string[]]$HiddenPackages = @(),
        [string[]]$Capabilities = @(),
        [object[]]$Features = @(),
        [object[]]$Appx = @(),
        [string[]]$SystemApps = @()
    )
    if ($Packages.Count -gt 0)       { [System.IO.File]::WriteAllLines((Join-Path $OutDir "packages-$Suffix.txt"),        $Packages,       $script:Utf8NoBom) }
    if ($HiddenPackages.Count -gt 0) { [System.IO.File]::WriteAllLines((Join-Path $OutDir "hidden-packages-$Suffix.txt"), $HiddenPackages, $script:Utf8NoBom) }
    if ($Capabilities.Count -gt 0)   { [System.IO.File]::WriteAllLines((Join-Path $OutDir "capabilities-$Suffix.txt"),    $Capabilities,   $script:Utf8NoBom) }
    if ($Features.Count -gt 0) {
        $featLines = New-Object string[] $Features.Count
        for ($i = 0; $i -lt $Features.Count; $i++) { $featLines[$i] = "$($Features[$i].FeatureName) | $($Features[$i].State)" }
        [System.IO.File]::WriteAllLines((Join-Path $OutDir "features-$Suffix.txt"), $featLines, $script:Utf8NoBom)
    }
    if ($Appx.Count -gt 0) {
        $appxLines = New-Object string[] $Appx.Count
        for ($i = 0; $i -lt $Appx.Count; $i++) {
            $a   = $Appx[$i]
            $fam = if ($a.PublisherId) { "$($a.DisplayName)_$($a.PublisherId)" } else { $a.DisplayName }
            $appxLines[$i] = "$($a.DisplayName) | $fam | $($a.PackageName)"
        }
        [System.IO.File]::WriteAllLines((Join-Path $OutDir "appx-$Suffix.txt"), $appxLines, $script:Utf8NoBom)
    }
    if ($SystemApps.Count -gt 0) { [System.IO.File]::WriteAllLines((Join-Path $OutDir "systemapps-$Suffix.txt"), $SystemApps, $script:Utf8NoBom) }
}

function Unlock-OfflineCbsPackages {
    param (
        [string]$MountPath,
        [string[]]$TargetPatterns
    )
    Enable-ProcessPrivileges
    $BackupMap = @{}

    $hiveRes = Invoke-WithOfflineHive -HiveName "zSOFTWARE" -HivePath "$MountPath\Windows\System32\config\SOFTWARE" -Body {
        $CbsBaseKey = $script:CbsPackagesRel
        $BaseHive   = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($CbsBaseKey, $false)
        if (-not $BaseHive) { return }
        try {
            $AllPkgNames = $BaseHive.GetSubKeyNames()
            $ProtectedPrefixes = @(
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
                "*-Wrapper*",
                "*Holographic-Desktop-Merged-Package*"
            )
            $protRx = New-WildcardRegex $ProtectedPrefixes
            $targRx = New-WildcardRegex $TargetPatterns

            $MatchedSet = New-Object System.Collections.Generic.HashSet[string]
            foreach ($PkgName in $AllPkgNames) {
                if ((-not $protRx.IsMatch($PkgName)) -and $targRx.IsMatch($PkgName)) {
                    [void]$MatchedSet.Add($PkgName)
                }
            }

            $sddlSections = [System.Security.AccessControl.AccessControlSections]'Owner, Access'
            foreach ($PkgName in $MatchedSet) {
                try {
                    $PkgRelativePath = "$CbsBaseKey\$PkgName"
                    $entryBackup     = $null
                    $ProbeKey        = $BaseHive.OpenSubKey($PkgName, $false)
                    if ($ProbeKey) {
                        try {
                            $CurState = $ProbeKey.GetValue("CurrentState")
                            if ($null -ne $CurState -and ([int]$CurState -eq 112)) {
                                $HadOwners  = $false
                                $OwnersSddl = $null
                                $OwnersList = New-Object System.Collections.Generic.List[object]
                                $OkProbe    = try { $ProbeKey.OpenSubKey("Owners", $false) } catch { $null }
                                if ($OkProbe) {
                                    $HadOwners = $true
                                    try {
                                        $OwnersSddl = try { $OkProbe.GetAccessControl().GetSecurityDescriptorSddlForm($sddlSections) } catch { $null }
                                        foreach ($vn in $OkProbe.GetValueNames()) {
                                            $OwnersList.Add([PSCustomObject]@{ Name = $vn; Kind = $OkProbe.GetValueKind($vn); Val = $OkProbe.GetValue($vn) })
                                        }
                                    } finally { $OkProbe.Dispose() }
                                }
                                $visVal      = $ProbeKey.GetValue("Visibility")
                                $defVisVal   = $ProbeKey.GetValue("DefVis")
                                $needsUnlock = ($visVal -ne 1) -or ($null -ne $defVisVal) -or $HadOwners
                                $pkgSddl     = if ($needsUnlock) { try { $ProbeKey.GetAccessControl().GetSecurityDescriptorSddlForm($sddlSections) } catch { $null } } else { $null }
                                $entryBackup = [PSCustomObject]@{
                                    Visibility = $visVal
                                    DefVis     = $defVisVal
                                    HadOwners  = $HadOwners
                                    Owners     = $OwnersList.ToArray()
                                    OwnersSddl = $OwnersSddl
                                    Sddl       = $pkgSddl
                                    Modified   = $needsUnlock
                                }
                            }
                        } finally { $ProbeKey.Dispose() }
                    }
                    if (-not $entryBackup) { continue }

                    $BackupMap[$PkgName] = $entryBackup
                    if (-not $entryBackup.Modified) { continue }

                    Grant-LocalMachineSubKeyAdmin -RelPath $PkgRelativePath -Recurse $false

                    $RegKey = $null
                    try {
                        $RegKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($PkgRelativePath, $true)
                        if ($RegKey) {
                            $RegKey.SetValue("Visibility", 1, [Microsoft.Win32.RegistryValueKind]::DWord)
                            $RegKey.DeleteValue("DefVis", $false)

                            if ($entryBackup.HadOwners) {
                                Grant-LocalMachineSubKeyAdmin -RelPath "$PkgRelativePath\Owners" -Recurse $false
                                $RegKey.DeleteSubKeyTree("Owners", $false)
                            }
                        }
                    } finally {
                        if ($RegKey) { $RegKey.Dispose(); $RegKey = $null }
                    }
                } catch {
                    continue
                }
            }
        } finally {
            $BaseHive.Dispose()
        }
    }

    if (-not $hiveRes.Loaded) {
        Write-StepWarn "Could not load offline SOFTWARE hive for CBS unlock."
        return [PSCustomObject]@{ Loaded = $false; BackupMap = $BackupMap }
    }
    return [PSCustomObject]@{ Loaded = $true; BackupMap = $BackupMap }
}

function Complete-OfflineCbsCleanup {
    param (
        [string]$MountPath,
        [hashtable]$BackupMap,
        [System.Collections.Generic.HashSet[string]]$RemovedSet,
        [System.Collections.Generic.HashSet[int]]$FailedCodes
    )
    Enable-ProcessPrivileges
    $hiveRes = Invoke-WithOfflineHive -HiveName "zSOFTWARE" -HivePath "$MountPath\Windows\System32\config\SOFTWARE" -Body {
        $instCnt       = 0
        $CbsBaseKey    = $script:CbsPackagesRel
        $StillSet      = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $StillInstalled = New-Object System.Collections.Generic.List[string]
        $CbsRoot       = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($CbsBaseKey, $false)
        if ($CbsRoot) {
            try {
                foreach ($n in $CbsRoot.GetSubKeyNames()) {
                    $pk = $CbsRoot.OpenSubKey($n, $false)
                    if ($pk) {
                        try {
                            $cs = $pk.GetValue("CurrentState")
                            if ($null -ne $cs -and ([int]$cs -eq 112)) {
                                $instCnt++
                                if ($BackupMap.ContainsKey($n)) {
                                    [void]$StillSet.Add($n)
                                    [void]$RemovedSet.Remove($n)
                                    if ($BackupMap[$n].Modified) { $StillInstalled.Add($n) }
                                }
                            }
                        } finally {
                            $pk.Dispose()
                        }
                    }
                }
            } finally {
                $CbsRoot.Dispose()
            }
        }
        foreach ($k in @($BackupMap.Keys)) {
            if (-not $StillSet.Contains($k)) { [void]$RemovedSet.Add($k) }
        }

        if ($StillInstalled.Count -gt 0) {
            $codeNote = if ($FailedCodes -and $FailedCodes.Count -gt 0) { " (Codes: $(($FailedCodes | Sort-Object) -join ', '))" } else { "" }
            Write-StepInfo "Restoring CBS metadata for $($StillInstalled.Count) permanent/unremoved package(s)$codeNote..."
            $rwRights    = [System.Security.AccessControl.RegistryRights]'ReadKey, WriteKey, ChangePermissions, TakeOwnership'
            $sddlScope   = [System.Security.AccessControl.AccessControlSections]'Owner, Access'
            $applySddl   = {
                param($rk, [string]$sddl)
                if ([string]::IsNullOrEmpty($sddl)) { return }
                try {
                    $sec = New-Object System.Security.AccessControl.RegistrySecurity
                    $sec.SetSecurityDescriptorSddlForm($sddl, $sddlScope)
                    $rk.SetAccessControl($sec)
                } catch {}
            }
            foreach ($PkgName in $StillInstalled) {
                $Orig   = $BackupMap[$PkgName]
                $PkgRel = "$CbsBaseKey\$PkgName"
                $PkgKey = $null
                try {
                    try {
                        $PkgKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($PkgRel, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, $rwRights)
                    } catch {
                        Grant-LocalMachineSubKeyAdmin -RelPath $PkgRel -Recurse $false
                        $PkgKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($PkgRel, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, $rwRights)
                    }
                    if ($PkgKey) {
                        if ($null -ne $Orig.Visibility) { $PkgKey.SetValue("Visibility", [int]$Orig.Visibility, [Microsoft.Win32.RegistryValueKind]::DWord) }
                        else { $PkgKey.DeleteValue("Visibility", $false) }
                        if ($null -ne $Orig.DefVis) { $PkgKey.SetValue("DefVis", [int]$Orig.DefVis, [Microsoft.Win32.RegistryValueKind]::DWord) }
                        if ($Orig.HadOwners) {
                            $OkKey = $PkgKey.CreateSubKey("Owners")
                            if ($OkKey) {
                                try {
                                    foreach ($entry in $Orig.Owners) { $OkKey.SetValue($entry.Name, $entry.Val, $entry.Kind) }
                                    & $applySddl $OkKey $Orig.OwnersSddl
                                } finally { $OkKey.Dispose() }
                            }
                        }
                        & $applySddl $PkgKey $Orig.Sddl
                    }
                } catch {} finally { if ($PkgKey) { $PkgKey.Dispose() } }
            }
        }
        $instCnt
    }
    if (-not $hiveRes.Loaded) {
        return [PSCustomObject]@{ Loaded = $false; InstalledCount = -1; RemovedCount = $RemovedSet.Count }
    }
    return [PSCustomObject]@{ Loaded = $true; InstalledCount = [int]$hiveRes.Result; RemovedCount = $RemovedSet.Count }
}

function Get-OscdimgPath([string]$ExtraCacheDir = "") {
    $candidates = New-Object System.Collections.Generic.List[string]
    $candidates.Add("$env:SystemRoot\System32\oscdimg.exe")
    foreach ($kitRoot in (Get-WindowsKitRoots)) {
        $candidates.Add((Join-Path $kitRoot "Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe"))
        $candidates.Add((Join-Path $kitRoot "Assessment and Deployment Kit\Deployment Tools\x86\Oscdimg\oscdimg.exe"))
    }
    if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        $candidates.Add((Join-Path $PSScriptRoot "oscdimg.exe"))
    }
    if (-not [string]::IsNullOrWhiteSpace($ExtraCacheDir)) {
        $candidates.Add((Join-Path $ExtraCacheDir "oscdimg.exe"))
    }
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    $cmd = Get-Command oscdimg.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

function Test-OscdimgTrusted {
    param (
        [string]$Path,
        [string]$ExpectedSha256 = "F5129F313ED7EB46F2677CF522E64264A225F226307ED0DDB52BB14C46E7CFDD"
    )
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $false
    }
    try {
        $sig = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
        if ($sig -and $sig.Status -eq 'Valid' -and $sig.SignerCertificate -and ($sig.SignerCertificate.Subject -like '*Microsoft Corporation*')) {
            return $true
        }
    } catch {}
    try {
        $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
        if ($hash -and $hash.Equals($ExpectedSha256, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    } catch {}
    return $false
}

function Invoke-DismAddDrivers {
    param (
        [string]$DismPath,
        [string]$ImageMountDir,
        [string]$ScratchPath,
        [string]$SourceFolder,
        [bool]$ForceUnsigned = $false
    )
    $bulkArgs = @("/Image:$ImageMountDir", "/ScratchDir:$ScratchPath", "/Add-Driver", "/Driver:$SourceFolder", "/Recurse")
    if ($ForceUnsigned) { $bulkArgs += "/ForceUnsigned" }
    & $DismPath @bulkArgs | Out-Null
    $bulkCode = $LASTEXITCODE
    if ($bulkCode -eq 0 -or $bulkCode -eq 3010) {
        return [pscustomobject]@{
            Succeeded    = $true
            ExitCode     = $bulkCode
            Added        = -1
            Failed       = 0
            FallbackUsed = $false
        }
    }

    $added  = 0
    $failed = 0
    $infs   = @(Get-ChildItem -LiteralPath $SourceFolder -Recurse -Filter "*.inf" -File -ErrorAction SilentlyContinue)
    foreach ($inf in $infs) {
        $infArgs = @("/Image:$ImageMountDir", "/ScratchDir:$ScratchPath", "/Add-Driver", "/Driver:$($inf.FullName)")
        if ($ForceUnsigned) { $infArgs += "/ForceUnsigned" }
        & $DismPath @infArgs | Out-Null
        if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq 3010) {
            $added++
        } else {
            $failed++
        }
    }
    return [pscustomobject]@{
        Succeeded    = ($added -gt 0)
        ExitCode     = $bulkCode
        Added        = $added
        Failed       = $failed
        FallbackUsed = $true
    }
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

    if ($Build -ge 26100) {
        $dismBuild = (Get-FileVersionObj $DismExe).Build
        if ($dismBuild -gt 0 -and $dismBuild -lt 26100) {
            Write-StepWarn "Host DISM build ($dismBuild) is older than 26100 - Windows 11 24H2+ Checkpoint LCUs may fail (0x800f081e) unless Windows ADK 24H2+ is installed."
        }
    }

    Write-StepSub "Checking latest update for $EditionTag ($DisplayVersion) Build $Build.$UBR [$PreviewText]..."

    $BuildRegex = if ($Build -eq 26200) { "26200|26100" } else { "$Build" }
    $ExcludePat = if ($IncludePreview) {
        'Server|ARM64|x86|Dynamic Update|\.NET|Hotpatch|Safe OS'
    } else {
        'Preview|Server|ARM64|x86|Dynamic Update|\.NET|Hotpatch|Safe OS'
    }

    $candidates     = New-Object System.Collections.Generic.List[object]
    $seenGuids      = New-Object System.Collections.Generic.HashSet[string]
    $catalogState   = @{ Errors = 0; Abort = $false }
    $roIc           = [System.Text.RegularExpressions.RegexOptions]'IgnoreCase, Compiled'
    $roIs           = [System.Text.RegularExpressions.RegexOptions]'IgnoreCase, Singleline, Compiled'
    $rowRx          = New-Object System.Text.RegularExpressions.Regex("<a[^>]+id=['""]([0-9a-f\-]{36})_link['""][^>]*>(.*?)</a>", $roIs)
    $umRx           = New-Object System.Text.RegularExpressions.Regex("\(($BuildRegex)\.(\d+)\)", $roIc)
    $kmRx           = New-Object System.Text.RegularExpressions.Regex("(KB\d+)", $roIc)
    $dmRx           = New-Object System.Text.RegularExpressions.Regex("\b(\d{4})-(\d{2})\b", [System.Text.RegularExpressions.RegexOptions]::Compiled)
    $anyBuildRx     = New-Object System.Text.RegularExpressions.Regex('\((\d{5})\.(\d+)\)', [System.Text.RegularExpressions.RegexOptions]::Compiled)
    $tagRx          = New-Object System.Text.RegularExpressions.Regex('<[^>]+>', [System.Text.RegularExpressions.RegexOptions]::Compiled)
    $wsRx           = New-Object System.Text.RegularExpressions.Regex('\s+', [System.Text.RegularExpressions.RegexOptions]::Compiled)
    $osVerRx        = if (-not [string]::IsNullOrWhiteSpace($DisplayVersion)) {
        New-Object System.Text.RegularExpressions.Regex("$([regex]::Escape($OsName)).*version\s+$([regex]::Escape($DisplayVersion))\b", $roIc)
    } else { $null }

    $QueryCatalogBlock = {
        param([string]$SearchTerm)
        if ($catalogState.Abort) { return }
        $SearchUrl = "https://www.catalog.update.microsoft.com/Search.aspx?q=" + [Uri]::EscapeDataString($SearchTerm)
        Write-StepInfo "Querying Catalog: $SearchTerm"
        try {
            $html = Invoke-HttpText -Url $SearchUrl -TimeoutSec 15
        } catch {
            $catalogState.Errors++
            Write-StepWarn "Microsoft Update Catalog unreachable: $($_.Exception.Message)"
            if ($catalogState.Errors -ge 3) {
                Write-StepWarn "Catalog failed 3 consecutive requests - aborting update lookup."
                $catalogState.Abort = $true
            }
            return
        }
        $catalogState.Errors = 0

        $rows = $rowRx.Matches($html)
        foreach ($m in $rows) {
            $guid = $m.Groups[1].Value.ToLowerInvariant()
            if ($seenGuids.Contains($guid)) { continue }

            $title = $wsRx.Replace($tagRx.Replace($m.Groups[2].Value, ''), ' ').Trim()
            $um    = $umRx.Match($title)
            $km    = $kmRx.Match($title)
            $dm    = $dmRx.Match($title)

            $anyBuildMatch = $anyBuildRx.Match($title)
            if ($anyBuildMatch.Success -and ($anyBuildMatch.Groups[1].Value -notmatch "^(?:$BuildRegex)$")) {
                continue
            }

            $isEsu = ($title -match '\bESU\b|Extended Security')
            if ($isEsu -and (-not $IsWindows11) -and (-not $IsLTSC) -and (-not $AllowWindows10ESU)) { continue }

            $matchesTarget = $um.Success -or ((-not $anyBuildMatch.Success) -and $osVerRx -and $osVerRx.IsMatch($title))

            $isLcuTitle = ($title -match '(Cumulative|Security|Preview|Out-of-band) Update')
            if ($matchesTarget -and $isLcuTitle -and ($title -notmatch $ExcludePat)) {
                [void]$seenGuids.Add($guid)
                $dateScore = if ($dm.Success) { [int]"$($dm.Groups[1].Value)$($dm.Groups[2].Value)" } else { 0 }
                $candidates.Add([PSCustomObject]@{
                    Guid         = $guid
                    Title        = $title
                    MatchedBuild = if ($um.Success) { [int]$um.Groups[1].Value } else { 0 }
                    UBR          = if ($um.Success) { [int]$um.Groups[2].Value } else { -1 }
                    DateScore    = $dateScore
                    KB           = if ($km.Success) { $km.Groups[1].Value.ToLowerInvariant() } else { "" }
                })
            }
        }
    }

    $Now          = Get-Date
    $buildTargets = if ($Build -eq 26200) { @($Build, 26100) } else { @($Build) }
    for ($offset = 0; $offset -lt 3; $offset++) {
        if ($catalogState.Abort) { break }
        $dt    = $Now.AddMonths(-$offset)
        $ym    = $dt.ToString("yyyy-MM")
        $ymInt = [int]$dt.ToString("yyyyMM")

        $monthQueries = New-Object System.Collections.Generic.List[string]
        if ($IsWindows11) {
            foreach ($b in $buildTargets) {
                $monthQueries.Add("$ym Security Update $b")
                if ($IncludePreview) { $monthQueries.Add("$ym Preview Update $b") }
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

        foreach ($q in $monthQueries) { & $QueryCatalogBlock $q }
        if (@($candidates | Where-Object { $_.DateScore -ge $ymInt }).Count -gt 0) { break }
    }

    # Nothing in the last 3 months (older/EOL branch) - widen to year queries
    if ($candidates.Count -eq 0 -and (-not $catalogState.Abort)) {
        $CurYear         = $Now.Year
        $PrevYear        = $CurYear - 1
        $fallbackQueries = New-Object System.Collections.Generic.List[string]
        if (-not [string]::IsNullOrWhiteSpace($DisplayVersion)) {
            foreach ($yr in @($CurYear, $PrevYear)) {
                $fallbackQueries.Add("$yr Cumulative Update for $OsName version $DisplayVersion x64")
            }
        }
        foreach ($yr in @($CurYear, $PrevYear)) { $fallbackQueries.Add("$yr Security Update $Build") }
        $fallbackQueries.Add("Cumulative Update $OsName $Build x64")

        foreach ($q in $fallbackQueries) { & $QueryCatalogBlock $q }
    }

    if ($candidates.Count -eq 0) {
        Write-StepWarn "No matching LCU found on Catalog for $EditionTag Build $Build. Skipping."
        return $false
    }

    $rankedCandidates = @(
        $candidates | Sort-Object -Property @(
            @{ Expression = { $_.DateScore }; Descending = $true },
            @{ Expression = { $_.UBR };       Descending = $true }
        )
    )

    # Lazy-load installed CBS packages only if a newer candidate needs KB deduplication
    $installedPkgNames = $null
    $dlUrlRx           = New-Object System.Text.RegularExpressions.Regex('https?://[^\s<>''"]+?\.(?:msu|cab)', $roIc)

    Write-StepInfo "Resolving Microsoft CDN links for newest x64 candidate..."
    $latestLcu = $null
    $urls      = @()

    foreach ($cand in $rankedCandidates) {
        if (($cand.MatchedBuild -eq $Build -or ($Build -eq 26200 -and $cand.MatchedBuild -eq 26100)) -and $cand.UBR -gt 0 -and $cand.UBR -le $UBR) {
            Write-StepOk "Image ($Build.$UBR) is already at or above latest matching LCU ($($cand.Title)). Skipping."
            return $false
        }

        if (-not [string]::IsNullOrWhiteSpace($cand.KB)) {
            if ($null -eq $installedPkgNames) {
                $cbsSnap = Get-OfflineCbsInventory -MountPath $MountPath
                $installedPkgNames = if ($cbsSnap.Loaded) {
                    $cbsSnap.Installed
                } else {
                    @(Get-WindowsPackage -Path $MountPath -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue |
                        Where-Object { $_.PackageState -eq "Installed" } | ForEach-Object { $_.PackageName })
                }
            }
            $kbRx    = "(?i)$([regex]::Escape($cand.KB))(?!\d)"
            $kbMatch = $installedPkgNames | Where-Object { $_ -match $kbRx } | Select-Object -First 1
            if ($kbMatch) {
                Write-StepOk "Package $($cand.KB.ToUpperInvariant()) is already installed in image. Skipping."
                return $false
            }
        }

        $payload  = ConvertTo-Json -InputObject @(@{ size = 0; updateID = $cand.Guid; uidInfo = $cand.Guid }) -Compress
        $postBody = "updateIDs=" + [Uri]::EscapeDataString($payload)
        try {
            $dlgContent = Invoke-HttpText -Url "https://www.catalog.update.microsoft.com/DownloadDialog.aspx" `
                -Method "POST" -PostBody $postBody -Referer "https://www.catalog.update.microsoft.com/" -TimeoutSec 20
            $foundUrls = @(
                $dlUrlRx.Matches($dlgContent) |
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
    New-Item -ItemType Directory -Force -Path $TargetFolder | Out-Null

    $downloadedFiles = New-Object System.Collections.Generic.List[System.IO.FileInfo]
    foreach ($url in $urls) {
        $fileName = [System.IO.Path]::GetFileName(([Uri]$url).LocalPath)
        $destPath = Join-Path $TargetFolder $fileName
        $cachedFi = Get-Item -LiteralPath $destPath -ErrorAction SilentlyContinue
        if ($cachedFi -and ($cachedFi.Length -gt 102400)) {
            $sizeMb = [Math]::Round($cachedFi.Length / 1MB, 1)
            Write-StepOk "[Cache] $fileName ($sizeMb MB)"
            $downloadedFiles.Add($cachedFi)
            continue
        }

        Write-StepSub "Downloading $fileName..."
        if (Invoke-DownloadFileRobust -Url $url -DestinationPath $destPath -MinBytes 102400 -TimeoutSec 900) {
            $dlFi   = Get-Item -LiteralPath $destPath
            $sizeMb = [Math]::Round($dlFi.Length / 1MB, 1)
            Write-StepOk "Downloaded $fileName ($sizeMb MB)"
            $downloadedFiles.Add($dlFi)
        } else {
            Write-StepErr "Download failed for $fileName."
        }
    }

    if ($downloadedFiles.Count -lt $urls.Count) {
        Write-StepWarn "Incomplete update download ($($downloadedFiles.Count)/$($urls.Count)). Skipping integration."
        return $false
    }

    Write-StepSub "Integrating update package(s) into install.wim (this may take a few minutes)..."

    $allPkgs = @($downloadedFiles | Where-Object { $_.Extension -in @('.msu', '.cab') })
    $ssuPkgs = @($allPkgs | Where-Object { $_.Name -match 'ssu' })
    $mainMsu = $null
    # 24H2+ DISM auto-resolves sibling checkpoint MSUs from the same folder; older builds must apply every prerequisite
    if ($Build -ge 26100 -and -not [string]::IsNullOrWhiteSpace($latestLcu.KB)) {
        $kbFileRx = "(?i)$([regex]::Escape($latestLcu.KB))(?!\d).*\.msu$"
        $mainMsu  = $allPkgs | Where-Object { $_.Name -match $kbFileRx -and $_.Name -notmatch 'ssu' } |
            Sort-Object Length -Descending | Select-Object -First 1
    }

    $pkgsToApply = New-Object System.Collections.Generic.List[object]
    foreach ($ssu in $ssuPkgs) { $pkgsToApply.Add(@{ Label = "SSU: $($ssu.Name)"; Path = $ssu.FullName }) }
    if ($mainMsu) {
        $pkgsToApply.Add(@{ Label = "LCU (checkpoints auto-resolved): $($mainMsu.Name)"; Path = $mainMsu.FullName })
    } else {
        $restPkgs = $allPkgs | Where-Object { $_.Name -notmatch 'ssu' } | Sort-Object {
            $m = [regex]::Match($_.Name, 'kb(\d+)', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
            if ($m.Success) { [long]$m.Groups[1].Value } else { 0 }
        }
        foreach ($pkg in $restPkgs) { $pkgsToApply.Add(@{ Label = $pkg.Name; Path = $pkg.FullName }) }
    }

    $exitCode = 0
    foreach ($item in $pkgsToApply) {
        Write-StepInfo "Applying $($item.Label)"
        & $DismExe /Image:"$MountPath" /ScratchDir:"$ScratchDir" /Add-Package /PackagePath:"$($item.Path)" /Quiet /NoRestart | Out-Null
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne 3010) { $exitCode = $LASTEXITCODE }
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
# Build Configuration
# ==============================================================================
# Version priority: -ScriptVersion > local VERSION file > hardcoded default
if ([string]::IsNullOrWhiteSpace($ScriptVersion) -and $PSScriptRoot) {
    $verFile = Join-Path $PSScriptRoot "VERSION"
    if (Test-Path -LiteralPath $verFile -PathType Leaf) {
        $ScriptVersion = (Get-Content -LiteralPath $verFile -Raw).Trim()
    }
}
if ([string]::IsNullOrWhiteSpace($ScriptVersion)) { $ScriptVersion = $script:DefaultVersion }
if ([string]::IsNullOrWhiteSpace($IsoSourceChoice)) {
    $IsoSourceChoice = if (-not [string]::IsNullOrWhiteSpace($IsoPath)) { "3" } else { $script:DefaultIsoSource }
}
if ([string]::IsNullOrWhiteSpace($FinalISO))        { $FinalISO        = $script:DefaultFinalIso }

if (-not $script:IsAutoRun) { Clear-Host }
$bannerInner = "  PastelPink Nautilus ($script:ChannelName $ScriptVersion)  $script:cDot  Windows 10/11 & LTSC ISO  "
$bannerLine  = ([string]$script:cH) * $bannerInner.Length
Write-Host ""
Write-Host "$script:Pink  $script:cTL$bannerLine$script:cTR$script:Reset"
Write-Host "$script:Pink  $script:cV$bannerInner$script:cV$script:Reset"
Write-Host "$script:Pink  $script:cBL$bannerLine$script:cBR$script:Reset"
Write-Host ""

$DismExe   = Get-BestDismPath
$HostBuild = try {
    $hbProp = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction Stop
    if ($hbProp.CurrentBuild) { [int]$hbProp.CurrentBuild } else { [Environment]::OSVersion.Version.Build }
} catch { [Environment]::OSVersion.Version.Build }

$Workspace = Read-Input "Workspace directory" $Workspace
$Workspace = Resolve-UserPath $Workspace
$wsErr = Test-WorkspaceSafe $Workspace
if ($wsErr) {
    Write-StepErr $wsErr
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
}
$IsoSourceChoice = Read-Choice "Select ISO source [1-3]" $IsoSourceChoice @("1", "2", "3")

$IsoSourceLabel = switch ($IsoSourceChoice) {
    "1"     { $script:UupSummaryLabel }
    "2"     { "Microsoft Official (Windows 11 26H2)" }
    default { $IsoSourceChoice = "3"; "Local ISO File" }
}

if ($IsoSourceChoice -eq "3") {
    $IsoPath = Read-Input "Windows 10/11 or LTSC ISO path (e.g. C:\Windows.iso)" $IsoPath
    $IsoPath = Resolve-UserPath $IsoPath
    if ([string]::IsNullOrWhiteSpace($IsoPath) -or -not (Test-Path -LiteralPath $IsoPath -PathType Leaf)) {
        Write-StepErr "ISO file not found at '$IsoPath'."
        Exit 1
    }
    if (Test-IsSubPath $IsoPath $Workspace) {
        Write-StepErr "Source ISO cannot be inside Workspace '$Workspace' (Phase 01 wipes Workspace). Move it outside."
        Exit 1
    }
}

$FinalISO          = Read-Input "Output ISO path" $FinalISO
$CompressionChoice = Read-Choice "Image compression [1] WIM (Max)  [2] ESD (Compact)" $CompressionChoice @("1", "2")
$FinalISO = Resolve-UserPath $FinalISO
if ([string]::IsNullOrWhiteSpace($FinalISO) -or ($FinalISO -notmatch '^[A-Za-z]:\\.+\.iso$') -or (Test-Path -LiteralPath $FinalISO -PathType Container)) {
    Write-StepErr "Invalid output ISO path '$FinalISO'. Provide a full .iso file path (e.g. C:\Nautilus_Experimental.iso)."
    Exit 1
}
if (Test-IsSubPath $FinalISO $env:SystemRoot) {
    Write-StepErr "Output ISO cannot be inside Windows system folder '$env:SystemRoot'."
    Exit 1
}
if (Test-IsSubPath $FinalISO $Workspace) {
    Write-StepErr "Output ISO cannot be inside Workspace '$Workspace' (it would be wiped during cleanup). Choose another path."
    Exit 1
}
if ($IsoSourceChoice -eq "3" -and $FinalISO.Equals($IsoPath, [System.StringComparison]::OrdinalIgnoreCase)) {
    Write-StepErr "Output ISO cannot be the same file as source ISO '$IsoPath'."
    Exit 1
}
$CompressionLabel = if ($CompressionChoice -eq "2") { "ESD (Recovery)" } else { "WIM (Max)" }

$UseDriverInjection   = Read-YesNo "Inject hardware drivers?" ([bool]$InjectDrivers)
$AutoScanDrivers      = $false
$AllowUnsignedDrivers = [bool]$AllowUnsignedDrivers

if ($UseDriverInjection) {
    $DriverInput = Read-Input "Driver folder (leave blank to export from current host)" $DriverFolder

    if ([string]::IsNullOrWhiteSpace($DriverInput)) {
        $AutoScanDrivers = $true
        $DriverFolder    = Join-Path $Workspace "AutoDrivers"
    } else {
        $DriverResolved = Resolve-UserPath $DriverInput
        if (-not [string]::IsNullOrWhiteSpace($DriverResolved) -and (Test-Path -LiteralPath $DriverResolved -PathType Container)) {
            if (Test-IsSubPath $DriverResolved $Workspace) {
                Write-StepErr "Driver folder cannot be inside Workspace (it would be wiped during cleanup). Move it outside '$Workspace'."
                Exit 1
            }
            $DriverFolder = $DriverResolved
        } else {
            Write-StepWarn "Driver folder not found - driver injection disabled."
            $UseDriverInjection = $false
        }
    }

    if ($UseDriverInjection) {
        $AllowUnsignedDrivers = Read-YesNo "  Allow unsigned drivers (/ForceUnsigned - not recommended for Secure Boot)?" $AllowUnsignedDrivers
    }
}

$UseNetFx3           = Read-YesNo "Integrate .NET Framework 3.5 (offline SxS)?" ([bool]$NetFx3)
$UseHardwareBypass   = Read-YesNo "Enable Windows 11 hardware bypass (TPM/CPU/Secure Boot)?" ([bool]$HardwareBypass)
$LocalAccountName    = Read-Input "Local admin account to create in OOBE (blank = skip, empty password)" $LocalAccountName
$UseCompactWindowsRE = Read-YesNo "Compact WinRE recovery image (ResetBase + max compression)?" (-not [bool]$SkipCompactWindowsRE)
$UseAutoUpdate       = Read-YesNo "Auto-download & integrate latest Windows Updates (LCU)?" ([bool]$AutoUpdate)
if ($UseAutoUpdate) {
    $IncludePreview    = Read-YesNo "  Include optional Preview updates (newest C-week build)?" ([bool]$IncludePreview)
    $AllowWindows10ESU = Read-YesNo "  Allow Windows 10 22H2 ESU updates (post-Oct 2025)? (Answer if building Windows 10)" ([bool]$AllowWindows10ESU)
} else {
    $IncludePreview    = $false
    $AllowWindows10ESU = $false
}
$UseCustomWallpaper = Read-YesNo "Apply PastelPink Nautilus wallpapers?" (-not [bool]$NoCustomWallpaper)
$UseVcRedist        = Read-YesNo "Bundle Visual C++ Redistributable (2015-2022 x64 & x86)?" (-not [bool]$NoVcRedist)

if (-not $script:IsAutoRun) {
    Write-Host ""
    Write-Host "$script:Pink$script:cArrow$script:Reset ${script:White}Post-install offline browser$script:Reset $script:Muted(Edge is removed)$script:Reset"
    Write-Host "    $script:Muted[0] None   [1] Brave   [2] Firefox   [3] Chrome$script:Reset"
}
$BrowserChoice = Read-Choice "Select browser [0-3]" $BrowserChoice @("0", "1", "2", "3")

if (-not [string]::IsNullOrWhiteSpace($LocalAccountName)) {
    $LocalAccountName = $LocalAccountName.Trim()
    $reservedNames = @("Administrator","Guest","DefaultAccount","DefaultUser0","WDAGUtilityAccount","System","None","Users","Administrators")
    if ($LocalAccountName -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,19}$' -or $LocalAccountName.EndsWith('.') -or $reservedNames -contains $LocalAccountName) {
        Write-StepWarn "Invalid local account name '$LocalAccountName' - local account creation disabled."
        $LocalAccountName = ""
    }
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
    $flags = @(if ($IncludePreview) { "Stable+Preview" } else { "Stable" })
    if ($AllowWindows10ESU) { $flags += "ESU" }
    "Auto-LCU ($($flags -join ', '))"
}

$summaryRows = New-Object System.Collections.Generic.List[object]
$summaryRows.Add(@("DISM Binary     ", $DismExe))
$summaryRows.Add(@("Workspace       ", $Workspace))
$summaryRows.Add(@("ISO Source      ", $IsoSourceLabel))
if ($IsoSourceChoice -eq "3") { $summaryRows.Add(@("Source ISO      ", $IsoPath)) }
foreach ($r in @(
    @("Output ISO      ", $FinalISO),
    @("Compression     ", $CompressionLabel),
    @("Drivers         ", $DriverDisplay),
    @(".NET 3.5 (SxS)  ", $(if ($UseNetFx3) {'Enabled'} else {'Disabled'})),
    @("Hardware Bypass ", $(if ($UseHardwareBypass) {'Enabled (Windows 11 only)'} else {'Disabled'})),
    @("Local Account   ", $(if ($LocalAccountName) {"$LocalAccountName (empty password)"} else {'OOBE default'})),
    @("Compact Recovery", $(if ($UseCompactWindowsRE) {'Enabled (Safe ResetBase)'} else {'Disabled'})),
    @("Windows Updates ", $UpdateDisplay),
    @("Wallpapers      ", $(if ($UseCustomWallpaper) {'Nautilus Custom'} else {'Windows Default'})),
    @("Offline Browser ", $BrowserLabel),
    @("VC++ Redist     ", $(if ($UseVcRedist) {'Enabled'} else {'Disabled'}))
)) { $summaryRows.Add($r) }
$cfgLine = ([string]$script:cH) * 58
Write-Host ""
Write-Host "$script:Pink  $script:cTL$cfgLine$script:cTR$script:Reset"
Write-Host "$script:Pink  $script:cV$script:Reset  ${script:Lav}Build Configuration Summary ($script:ChannelName $ScriptVersion)$script:Reset"
Write-Host "$script:Pink  $script:cLM$cfgLine$script:cRM$script:Reset"
foreach ($row in $summaryRows) {
    Write-Host "$script:Pink  $script:cV$script:Reset  $($row[0]) : $script:White$($row[1])$script:Reset"
}
Write-Host "$script:Pink  $script:cBL$cfgLine$script:cBR$script:Reset"
Write-Host ""

if (-not (Read-YesNo "Start build now?" $true)) {
    Write-StepWarn "Build cancelled."
    Exit 0
}

$NautilusMutex     = $null
$NautilusMutexHeld = $false
try {
    $NautilusMutex     = New-Object System.Threading.Mutex($false, 'Global\NautilusBuilderLock')
    $NautilusMutexHeld = $NautilusMutex.WaitOne(0, $false)
} catch [System.Threading.AbandonedMutexException] {
    $NautilusMutexHeld = $true
} catch {
    Write-StepWarn "Could not initialize single-instance lock ($($_.Exception.Message)) - continuing."
    if ($NautilusMutex) { $NautilusMutex.Dispose(); $NautilusMutex = $null }
}
if ($NautilusMutex -and (-not $NautilusMutexHeld)) {
    Write-StepErr "Another Nautilus build is already running (offline HKLM\z* hives would collide). Wait for it to finish first."
    $NautilusMutex.Dispose()
    Exit 1
}

$DefenderExclusions = New-Object System.Collections.Generic.List[string]
$ExistingDefExcl    = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
try {
    foreach ($ep in @((Get-MpPreference -ErrorAction Stop).ExclusionPath)) {
        if (-not [string]::IsNullOrWhiteSpace($ep)) { [void]$ExistingDefExcl.Add($ep.TrimEnd('\')) }
    }
} catch {}
function Add-TempDefenderExclusion([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    $norm = $Path.TrimEnd('\')
    if ($ExistingDefExcl.Contains($norm)) { return }
    try {
        Add-MpPreference -ExclusionPath "$Path" -ErrorAction Stop | Out-Null
        $DefenderExclusions.Add($Path)
        [void]$ExistingDefExcl.Add($norm)
    } catch {}
}
$OrigTemp           = $env:TEMP
$OrigTmp            = $env:TMP
$OrigProgress       = $ProgressPreference
$ProgressPreference = 'SilentlyContinue'
$WorkspaceMountsClean = $false
Set-ConsoleQuickEdit $false
try {
if ($IsoSourceChoice -in @("1", "2")) {
    try {
        New-Item -ItemType Directory -Force -Path $IsoCacheDir | Out-Null
        Add-TempDefenderExclusion $IsoCacheDir
    } catch {}
}

# Choosing preferred ISO source upto users
if ($IsoSourceChoice -eq "1") {
    Write-Host ""
    Write-StepSub "Preparing base ISO via $script:UupSummaryLabel..."
    $IsoResult = Invoke-FetchUupDumpIso -CacheRoot $IsoCacheDir `
        -SearchQuery $script:UupSearchQuery -BuildRegex $script:UupBuildRegex `
        -AllowInsider $script:UupAllowInsider -Language "en-us" -Edition "professional" -IntegrateNetFx3 $UseNetFx3
    $IsoPath = [string](@($IsoResult) | Where-Object { $_ -is [string] -and $_ -like "*.iso" } | Select-Object -Last 1)
    if ([string]::IsNullOrWhiteSpace($IsoPath) -or -not (Test-Path -LiteralPath $IsoPath -PathType Leaf)) {
        Write-StepErr "Failed to obtain base ISO from UUP dump."
        Exit 1
    }
} elseif ($IsoSourceChoice -eq "2") {
    Write-Host ""
    Write-StepSub "Preparing latest Windows 11 Official ISO from Microsoft..."
    $IsoResult = Invoke-FetchMicrosoftOfficialIso -CacheRoot $IsoCacheDir -Language "English (United States)"
    $IsoPath = [string](@($IsoResult) | Where-Object { $_ -is [string] -and $_ -like "*.iso" } | Select-Object -Last 1)
    if ([string]::IsNullOrWhiteSpace($IsoPath) -or -not (Test-Path -LiteralPath $IsoPath -PathType Leaf)) {
        Write-StepErr "Failed to obtain official Windows 11 26H2 ISO from Microsoft."
        Exit 1
    }
}

if ($FinalISO.Equals([System.IO.Path]::GetFullPath($IsoPath), [System.StringComparison]::OrdinalIgnoreCase)) {
    Write-StepErr "Output ISO cannot be the same file as source ISO '$IsoPath'."
    Exit 1
}

$OriginalIsoBytes = (Get-Item -LiteralPath $IsoPath).Length
$WsDriveRoot      = [System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($Workspace))
$OutDriveRoot     = [System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($FinalISO))
[long]$WsFreeBytes = 0
if ($WsDriveRoot -match '^[A-Za-z]:\\') {
    $sameDrive   = $OutDriveRoot.Equals($WsDriveRoot, [System.StringComparison]::OrdinalIgnoreCase)
    $spaceChecks = if ($sameDrive) {
        @( @{ Root = $WsDriveRoot; Label = "Workspace + Output ISO"; Need = [Math]::Max(20GB, [long]([Math]::Ceiling($OriginalIsoBytes * 3.0))); IsWs = $true } )
    } else {
        $list = @( @{ Root = $WsDriveRoot; Label = "Workspace"; Need = [Math]::Max(15GB, [long]([Math]::Ceiling($OriginalIsoBytes * 2.5))); IsWs = $true } )
        if ($OutDriveRoot -match '^[A-Za-z]:\\') {
            $list += @{ Root = $OutDriveRoot; Label = "Output ISO"; Need = [Math]::Max(6GB, [long]$OriginalIsoBytes); IsWs = $false }
        }
        $list
    }
    foreach ($sc in $spaceChecks) {
        $di = New-Object System.IO.DriveInfo($sc.Root)
        if (-not $di.IsReady) {
            Write-StepErr "Drive $($sc.Root) ($($sc.Label)) is not ready or does not exist."
            Exit 1
        }
        $avail = $di.AvailableFreeSpace
        if ($sc.IsWs) { $WsFreeBytes = $avail }
        if ($avail -lt $sc.Need) {
            Write-StepErr "Insufficient free disk space on $($sc.Root) ($($sc.Label)): need $([Math]::Round($sc.Need / 1GB, 1)) GB, available $([Math]::Round($avail / 1GB, 1)) GB."
            Exit 1
        }
    }
}
# ==============================================================================
# [01/15] Workspace & DISM Scratch
# ==============================================================================
Write-Phase 1 "Preparing workspace & DISM scratch"

Ensure-HiveUnloaded $script:OfflineHives
Set-Location -Path $env:SystemRoot
if (-not (Clear-WorkspaceMounts -WorkspacePath $Workspace -DismPath $DismExe -CleanupIfNeeded)) {
    Write-StepErr "Active mount(s) under '$Workspace' could not be discarded. Reboot or choose another Workspace."
    Exit 1
}
if (Test-Path -LiteralPath $Workspace) {
    Remove-Item -LiteralPath $Workspace -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $Workspace) {
        attrib.exe -R -H -S "$Workspace\*.*" /S /D 2>$null | Out-Null
        Remove-Item -LiteralPath $Workspace -Recurse -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 500
    }
}

New-Item -ItemType Directory -Force -Path $MountDir, $WindowsReDir, $ScratchDir, $ExtractDir | Out-Null
Set-Content -LiteralPath (Join-Path $Workspace $script:WorkspaceMarkerName) -Value "PastelPink Nautilus workspace" -Encoding ASCII

foreach ($mDir in @($MountDir, $WindowsReDir)) {
    $leftover = @(Get-ChildItem -LiteralPath $mDir -Force -ErrorAction SilentlyContinue)
    if ($leftover.Count -gt 0) {
        Write-StepErr "Mount directory '$mDir' is not empty (likely locked by a previous failed mount). Reboot or choose a fresh Workspace."
        Exit 1
    }
}

Add-TempDefenderExclusion $Workspace
if ($UseAutoUpdate) { Add-TempDefenderExclusion $UpdateCacheDir }
$env:TEMP = $ScratchDir
$env:TMP  = $ScratchDir
Write-StepOk "Workspace and DISM scratch ready."

$BootDriverFolder      = Join-Path $Workspace "BootDrivers"
$StagedBootDriverCount = 0

# ==============================================================================
# [02/15] Mount ISO & Pick Edition
# ==============================================================================
Write-Phase 2 "Extracting source ISO & selecting Windows edition"

$DriveLetter = $null
try {
    $IsoImage = Get-DiskImage -ImagePath $IsoPath -ErrorAction SilentlyContinue
    if ($IsoImage -and $IsoImage.Attached) {
        Write-StepInfo "Source ISO is already mounted - reusing its drive letter."
    } else {
        $IsoImage = Mount-DiskImage -ImagePath $IsoPath -PassThru -ErrorAction Stop
        $script:IsoMountedByUs = $true
    }
    for ($attempt = 0; $attempt -lt 6; $attempt++) {
        $vol = $IsoImage | Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } | Select-Object -First 1
        if ($vol -and $vol.DriveLetter) {
            $DriveLetter = $vol.DriveLetter
            break
        }
        Start-Sleep -Milliseconds 500
    }
    if (-not $DriveLetter) {
        Write-StepErr "Failed to resolve drive letter from mounted ISO."
        Exit 1
    }

    $SrcEsd    = "${DriveLetter}:\sources\install.esd"
    $SrcWim    = "${DriveLetter}:\sources\install.wim"
    $HasSrcEsd = Test-Path -LiteralPath $SrcEsd -PathType Leaf
    if ((-not $HasSrcEsd) -and (-not (Test-Path -LiteralPath $SrcWim -PathType Leaf))) {
        Write-StepErr "Neither install.wim nor install.esd found in source ISO."
        Exit 1
    }

    $SrcImgPath       = if ($HasSrcEsd) { $SrcEsd } else { $SrcWim }
    $AvailableImages  = @(Get-WindowsImage -ImagePath $SrcImgPath -ErrorAction SilentlyContinue)
    $NeedDirectExport = $HasSrcEsd -or ($AvailableImages.Count -gt 1)

    Write-StepInfo "Copying ISO contents from ${DriveLetter}:\ to workspace..."
    $RoboThreads = [Math]::Min(16, [Math]::Max(4, [Environment]::ProcessorCount))
    $roboArgs = @("${DriveLetter}:\", "$ExtractDir", "/E", "/MT:$RoboThreads", "/A-:R", "/NFL", "/NDL", "/NJH", "/NJS", "/nc", "/ns", "/np")
    if ($NeedDirectExport) { $roboArgs += @("/XF", "install.esd", "install.wim") }
    & robocopy @roboArgs | Out-Null
    if ($LASTEXITCODE -ge 8) {
        Write-StepErr "robocopy failed (Exit code: $LASTEXITCODE)."
        Exit 1
    }
    Write-StepOk "Source ISO extracted."

    $ValidIndexes = @($AvailableImages | ForEach-Object { [string]$_.ImageIndex })

    Write-Host ""
    if ($AvailableImages.Count -gt 0) {
        foreach ($img in $AvailableImages) {
            Write-StepInfo ("Index {0} : {1} ({2} GB)" -f $img.ImageIndex, $img.ImageName, [Math]::Round($img.ImageSize / 1GB, 2))
        }
    } else {
        & $DismExe /Get-WimInfo /WimFile:"$SrcImgPath" /English
    }
    Write-Host ""

    $DefaultIdx = if ($script:IsAutoRun -or ($ValidIndexes -contains $WimIndex)) { $WimIndex } elseif ($ValidIndexes.Count -gt 0) { $ValidIndexes[0] } else { "1" }
    $WimIndex   = ""
    while ($true) {
        $WimIndex = Read-Input "Enter edition index to build" $DefaultIdx
        if ($WimIndex -match '^[1-9]\d*$' -and ($ValidIndexes.Count -eq 0 -or ($ValidIndexes -contains $WimIndex))) { break }
        if ($script:IsAutoRun) {
            $fallbackIdx = if ($ValidIndexes.Count -gt 0) { $ValidIndexes[0] } else { "1" }
            Write-StepWarn "Requested CLI index '$WimIndex' not found in image - falling back to index '$fallbackIdx'."
            $WimIndex = $fallbackIdx
            break
        }
        $validMsg = if ($ValidIndexes.Count -gt 0) { "Valid indexes: $($ValidIndexes -join ', ')" } else { "Please enter a positive integer." }
        Write-StepWarn "Invalid index '$WimIndex'. $validMsg"
    }

    if ($NeedDirectExport) {
        $expComp = if ($WsFreeBytes -ge 30GB) { "none" } else { "fast" }
        $srcFile = if ($HasSrcEsd) { "install.esd" } else { "install.wim" }
        Write-StepSub "Exporting $srcFile (Index $WimIndex, $expComp) directly to single-index install.wim..."
        $TempWim = "$ExtractDir\sources\install.wim"
        & $DismExe /Export-Image /SourceImageFile:"$SrcImgPath" /SourceIndex:$WimIndex /DestinationImageFile:"$TempWim" /Compress:$expComp /CheckIntegrity /Quiet | Out-Null
        if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $TempWim)) {
            Write-StepErr "Failed to export $srcFile to install.wim (Exit code: $LASTEXITCODE)."
            Exit 1
        }
        $WimIndex = "1"
        Write-StepOk "Exported single-index install.wim."
    }
} finally {
    if ($script:IsoMountedByUs) {
        Dismount-DiskImage -ImagePath $IsoPath -ErrorAction SilentlyContinue | Out-Null
        $script:IsoMountedByUs = $false
    }
}

$InstallSystem = "wim"
Clear-FileAttributes "$ExtractDir\sources\install.wim"
Clear-FileAttributes "$ExtractDir\sources\boot.wim"

# ==============================================================================
# [03/15] Mount install.wim & Detect OS
# ==============================================================================
Write-Phase 3 "Mounting install.wim (Index $WimIndex) & inspecting image"

# Skip /Optimize - sparse mounts randomly stall on some Insider builds
& $DismExe /Mount-Image /ImageFile:"$ExtractDir\sources\install.wim" /Index:$WimIndex /MountDir:"$MountDir" /Quiet | Out-Null
if ($LASTEXITCODE -ne 0) {
    Write-StepErr "Failed to mount install.wim (Exit code: $LASTEXITCODE)."
    Exit 1
}

# Pull build/edition from offline SOFTWARE (LTSC 2019 uses ReleaseId instead of DisplayVersion)
$CurBuild = 0; $CurUBR = 0; $CurDisp = ""; $CurEdition = ""; $DefaultInstallKey = ""
$osHiveRes = Invoke-WithOfflineHive -HiveName "zSOFTWARE" -HivePath "$MountDir\Windows\System32\config\SOFTWARE" -Body {
    [PSCustomObject]@{
        Cur = Get-ItemProperty -Path "HKLM:\zSOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction SilentlyContinue
        Spp = Get-ItemProperty -Path "HKLM:\zSOFTWARE\Microsoft\Windows NT\CurrentVersion\SoftwareProtectionPlatform" -ErrorAction SilentlyContinue
    }
}
if ($osHiveRes.Loaded) {
    $CurProp = $osHiveRes.Result.Cur
    if ($CurProp.CurrentBuild)   { $CurBuild   = [int]$CurProp.CurrentBuild }
    if ($null -ne $CurProp.UBR)  { $CurUBR     = [int]$CurProp.UBR }
    if ($CurProp.DisplayVersion) { $CurDisp    = [string]$CurProp.DisplayVersion }
    elseif ($CurProp.ReleaseId)  { $CurDisp    = [string]$CurProp.ReleaseId }
    if ($CurProp.EditionID)      { $CurEdition = [string]$CurProp.EditionID }

    $SppProp = $osHiveRes.Result.Spp
    if ($SppProp -and ($SppProp.BackupProductKeyDefault -match '^[A-Za-z0-9]{5}(-[A-Za-z0-9]{5}){4}$')) {
        $DefaultInstallKey = ([string]$SppProp.BackupProductKeyDefault).ToUpperInvariant()
    }
} else {
    Write-StepWarn "Could not load offline SOFTWARE hive (Code $($osHiveRes.ExitCode)) - falling back to WIM metadata."
}

if ($CurBuild -eq 0 -or [string]::IsNullOrWhiteSpace($CurEdition)) {
    try {
        $ImgMeta = Get-WindowsImage -ImagePath "$ExtractDir\sources\install.wim" -Index $WimIndex -ErrorAction Stop
        if ($CurBuild -eq 0 -and $ImgMeta.Version) {
            $v = [version]$ImgMeta.Version
            $CurBuild = $v.Build
            if ($v.Revision -gt 0) { $CurUBR = $v.Revision }
        }
        if ([string]::IsNullOrWhiteSpace($CurEdition) -and $ImgMeta.EditionId) {
            $CurEdition = [string]$ImgMeta.EditionId
        }
    } catch {
        Write-StepWarn "Could not read WIM metadata: $($_.Exception.Message)"
    }
}

$IsWindows11 = ($CurBuild -ge 22000)
$IsLTSC      = ($CurEdition -like "*EnterpriseS*")
$OsFamily    = if ($IsWindows11) { "Windows 11" } else { "Windows 10" }
$EditionDesc = if ([string]::IsNullOrWhiteSpace($CurEdition)) { $OsFamily } else { "$OsFamily $CurEdition" }
$OsVersionId = "$EditionDesc $CurDisp (Build $CurBuild.$CurUBR)"
Write-StepOk "Image mounted: $OsVersionId"

$ActiveDismBuild = (Get-FileVersionObj $DismExe).Build
if ($CurBuild -gt 0 -and $ActiveDismBuild -gt 0 -and $CurBuild -gt ($ActiveDismBuild + 50)) {
    Write-StepWarn "Target build ($CurBuild) is newer than host DISM ($ActiveDismBuild) - servicing may pause briefly on Insider builds."
}

# Don't silently mix Win 10 and Win 11 host drivers
if ($UseDriverInjection -and $AutoScanDrivers -and $CurBuild -gt 0) {
    $HostIsWindows11 = ($HostBuild -ge 22000)
    if ($HostIsWindows11 -ne $IsWindows11) {
        $HostName = if ($HostIsWindows11) { "Windows 11" } else { "Windows 10" }
        Write-StepWarn "Host OS ($HostName, Build $HostBuild) differs from target ISO ($OsFamily, Build $CurBuild)."
        Write-StepWarn "Injecting cross-generation drivers can cause INACCESSIBLE_BOOT_DEVICE blue screens."
        if (-not (Read-YesNo "Continue injecting host drivers anyway?" $false)) {
            $UseDriverInjection = $false
            Write-StepInfo "Auto-exported driver injection disabled for safety."
        }
    }
}

# ==============================================================================
# [04/15] Updates & Pre-Debloat Snapshot
# ==============================================================================
Write-Phase 4 "Integrating Windows Updates & saving pre-debloat inventory"

$NetFx3Succeeded = $false
$UpdatesApplied  = $false
if ($UseAutoUpdate) {
    if ($CurBuild -gt 0) {
        if ($CurBuild -gt 26200) {
            Write-StepWarn "Build $CurBuild is an Insider build - Update Catalog rarely lists Insider LCUs, so Auto-LCU may come up empty."
        }
        $UpdatesApplied = [bool](Invoke-AutoWindowsUpdate -MountPath $MountDir `
            -Build $CurBuild -UBR $CurUBR -DisplayVersion $CurDisp `
            -IsLTSC $IsLTSC -IncludePreview $IncludePreview -AllowWindows10ESU $AllowWindows10ESU `
            -CacheDir $UpdateCacheDir -ScratchDir $ScratchDir -DismExe $DismExe)
    } else {
        Write-StepWarn "Could not read OS build from mounted hive - skipping updates."
    }
}

Write-StepInfo "Scanning pre-debloat state (after LCU integration)..."
$InstalledCapabilities = @(Get-WindowsCapability -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue | Where-Object { $_.State -eq "Installed" })
$AllFeatures           = @(Get-WindowsOptionalFeature -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue)
$AvailableFeatures     = @($AllFeatures | Where-Object { $_.State -ne "DisabledWithPayloadRemoved" })
$AppxScan              = @(Get-AppxProvisionedPackage -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue)

# Single SOFTWARE hive mount reads both post-LCU OS version and CBS inventory
$CbsBefore = Get-OfflineCbsInventory -MountPath $MountDir -IncludeNonUpdateList:$(-not $SkipInventory) -ReadOsVersion:$UpdatesApplied
if ($UpdatesApplied) {
    if ($CbsBefore.Loaded -and $CbsBefore.OsVersion) {
        if ($null -ne $CbsBefore.OsVersion.UBR)  { $CurUBR  = [int]$CbsBefore.OsVersion.UBR }
        if ($CbsBefore.OsVersion.DisplayVersion) { $CurDisp = [string]$CbsBefore.OsVersion.DisplayVersion }
    } elseif (-not $CbsBefore.Loaded) {
        Write-StepWarn "Could not reload SOFTWARE hive to refresh UBR."
    }
    $OsVersionId = "$EditionDesc $CurDisp (Build $CurBuild.$CurUBR)"
    Write-StepOk "Updated OS version: $OsVersionId"
}
if ($CbsBefore.Loaded) {
    $PkgNames = $CbsBefore.Installed
} else {
    $PackageScan = & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Get-Packages /English
    $PkgNames    = @($PackageScan | Select-String "Package Identity : " | ForEach-Object { $_.Line.Replace("Package Identity : ", "").Trim() })
}

$BeforeAppxCount = $AppxScan.Count
$BeforeCapCount  = $InstalledCapabilities.Count
if (-not $SkipInventory) {
    Save-InventorySnapshot -OutDir $Workspace -Suffix "before" `
        -Packages $PkgNames `
        -HiddenPackages $(if ($CbsBefore.Loaded) { $CbsBefore.NonUpdate } else { @() }) `
        -Capabilities @($InstalledCapabilities.Name) `
        -Features $AvailableFeatures `
        -Appx $AppxScan
}
$EnabledFeatCount = (@($AllFeatures | Where-Object { $_.State -eq "Enabled" })).Count
Write-StepInfo "Inventory: $BeforeAppxCount AppX $script:cDot $EnabledFeatCount Features $script:cDot $BeforeCapCount FOD $script:cDot $($PkgNames.Count) CBS"

# ==============================================================================
# [05/15] Provisioned AppX Debloat
# ==============================================================================
Write-Phase 5 "Debloating provisioned UWP/AppX apps (keeps StorePurchaseApp)"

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

$KeepAppsRx       = ($KeepApps | ForEach-Object { [regex]::Escape($_) }) -join '|'
$RemovedAppxCount = 0
foreach ($App in $AppxScan) {
    if ($App.DisplayName -match $KeepAppsRx -or $App.PackageName -match $KeepAppsRx) {
        Write-StepOk "Keeping  $($App.DisplayName)"
        continue
    }
    Write-StepInfo "Removing $($App.DisplayName)"
    try {
        Remove-AppxProvisionedPackage -Path $MountDir -PackageName $App.PackageName -ScratchDirectory $ScratchDir -ErrorAction Stop | Out-Null
        $RemovedAppxCount++
    } catch {
        Write-StepWarn "Skipped AppX $($App.DisplayName): $($_.Exception.Message)"
    }
}
Write-StepOk "Removed $RemovedAppxCount provisioned AppX packages."

# ==============================================================================
# [06/15] Optional Features & Capabilities
# ==============================================================================
Write-Phase 6 "Removing Optional Features & Capabilities (FOD)"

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
    "Windows-Defender-ApplicationGuard",
    "Client-ProjFS",
    "HostGuardian",
    "MultiPoint-Connector",
    "MultiPoint-Connector-Services",
    "MultiPoint-Tools",
    "RasCMAK",
    "RasRip",
    "SNMP",
    "WMISnmpProvider",
    "IIS-HostableWebCore",
    "WCF-HTTP-Activation",
    "WCF-NonHTTP-Activation",
    "WCF-HTTP-Activation45",
    "WCF-TCP-Activation45",
    "WCF-Pipe-Activation45",
    "WCF-MSMQ-Activation45",
    "NetFx4Extended-ASPNET45",
    "AppServerClient",
    "Sysmon",
    "Sysmon-Service",
    "Windows-Identity-Foundation",
    "Printing-Foundation-LPDPrintService",
    "Printing-Foundation-LPRPortMonitor"
)

$AvailFeatMap = @{}
foreach ($f in $AvailableFeatures) { $AvailFeatMap[$f.FeatureName] = [string]$f.FeatureName }
[string[]]$MatchedFeatures = @($OptionalFeatures | Where-Object { $AvailFeatMap.ContainsKey($_) } | ForEach-Object { $AvailFeatMap[$_] } | Select-Object -Unique)

$PurgedFeatCount = 0
if ($MatchedFeatures.Count -gt 0) {
    Write-StepInfo "Removing $($MatchedFeatures.Count) optional feature payload(s) in batch..."
    try {
        Disable-WindowsOptionalFeature -Path $MountDir -FeatureName $MatchedFeatures -Remove -NoRestart -ScratchDirectory $ScratchDir -ErrorAction Stop | Out-Null
        $PurgedFeatCount = $MatchedFeatures.Count
    } catch {
        Write-StepInfo "Batch hit a protected feature - retrying one by one..."
        $StillAvailSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($rf in @(Get-WindowsOptionalFeature -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue | Where-Object { $_.State -ne "DisabledWithPayloadRemoved" })) {
            [void]$StillAvailSet.Add($rf.FeatureName)
        }
        foreach ($fn in $MatchedFeatures) {
            if (-not $StillAvailSet.Contains($fn)) {
                $PurgedFeatCount++
                continue
            }
            try {
                Disable-WindowsOptionalFeature -Path $MountDir -FeatureName $fn -Remove -NoRestart -ScratchDirectory $ScratchDir -ErrorAction Stop | Out-Null
                $PurgedFeatCount++
            } catch {
                Write-StepWarn "Skipped permanent/protected feature: $fn"
            }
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
    "Microsoft.Windows.Wallpaper.Extended*",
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
    "VBSCRIPT*",
    "XPS.Viewer*",
    "Print.EnterpriseCloudPrint*",
    "Windows.Kernel.LA57*",
    "Microsoft.Windows.Sense.Client*",
    "WMIC*"
)

$capRx       = New-WildcardRegex $CapabilityPatterns
$MatchedCaps = @($InstalledCapabilities | Where-Object { $_.Name -notlike "*Language.Basic*" -and $capRx.IsMatch($_.Name) } | ForEach-Object { [string]$_.Name } | Select-Object -Unique)

$PurgedCapCount = 0
if ($MatchedCaps.Count -gt 0) {
    Write-StepInfo "Removing $($MatchedCaps.Count) capability package(s) in batch..."
    $capArgs = New-Object System.Collections.Generic.List[string]
    $capArgs.AddRange([string[]]@("/Image:$MountDir", "/ScratchDir:$ScratchDir", "/Remove-Capability"))
    foreach ($capName in $MatchedCaps) { $capArgs.Add("/CapabilityName:$capName") }
    $capArgs.AddRange([string[]]@("/Quiet", "/NoRestart"))
    $capArr = $capArgs.ToArray()
    & $DismExe @capArr | Out-Null

    if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq 3010) {
        $PurgedCapCount = $MatchedCaps.Count
    } elseif ($MatchedCaps.Count -eq 1) {
        Write-StepWarn "Skipped permanent capability: $($MatchedCaps[0])"
    } else {
        Write-StepInfo "Batch hit a protected capability (Code $LASTEXITCODE) - retrying one by one..."
        $StillCapSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($rc in @(Get-WindowsCapability -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue | Where-Object { $_.State -eq "Installed" })) {
            [void]$StillCapSet.Add($rc.Name)
        }
        foreach ($capName in $MatchedCaps) {
            if (-not $StillCapSet.Contains($capName)) {
                $PurgedCapCount++
                continue
            }
            try {
                Remove-WindowsCapability -Path $MountDir -Name $capName -ScratchDirectory $ScratchDir -ErrorAction Stop | Out-Null
                $PurgedCapCount++
            } catch {
                Write-StepWarn "Skipped permanent capability: $capName"
            }
        }
    }
}
Write-StepOk "Optional Features ($PurgedFeatCount) & FOD ($PurgedCapCount) cleanup finished."

# ==============================================================================
# [07/15] Hidden CBS Packages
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
    "*-NFS-*",
    "*ClientForNFS*",
    "*Client-ShellLauncher*",
    "*Client-EmbeddedExp*",
    "*Management-SecureAssessment*",
    "*IoTUAP*",
    "*WindowsIoT*",
    "*Help-ClientOOBE*",
    "*Help-ClientUA*",
    "*Server-Help-Package*",
    "*XPS-Viewer*",
    "*OneCore-ApplicationModel-Sync*",
    "*ProjFS*",
    "*RasCMAK*",
    "*RasRip*",
    "*SNMP*",
    "*MixedReality*",
    "*Windows-Holographic*",
    "*Cortana*",
    "*ClickToDo*",
    "*WinOcr*",
    "*SenseClient*",
    "*PointOfService*",
    "*Printing-PMCPPC*",
    "*Media-Streaming*",
    "*Multimedia-WMPDMC*",
    "*Accessories-Migration*",
    "*NetworkDiagnostics-DirectAccessEntry*",
    "*RemoteFX-VM-Setup*",
    "*Printing-PremiumTools*",
    "*Printing-LocalPrinting-Enterprise*",
    "*MediaPlayback-OC*",
    "*Printing-PrintToPDFServices*",
    "*RDC-Package*",
    "*SmbDirect*",
    "*SMB1-Package*",
    "*SMB1Deprecation-Package*",
    "*Identity-Foundation*",
    "*TerminalServices-AppServer-Client*",
    "*TerminalServices-CommandLineTools*",
    "*TerminalServices-Publishing-WMIProvider*",
    "*TerminalServices-RemoteApplications-Client*",
    "*TerminalServices-UsbRedirector*",
    "*TerminalServices-WMIProvider*",
    "*Base-Tools-Sysmon*",
    "*ZTDNS*",
    "*PowerShell-V2-Client*",
    "*FCI-Client*",
    "*Network-Connectivity-Assistant*",
    "*Kernel-LA57*",
    "*SMB1Client*",
    "*SMB1Server*",
    "*Printing-PrintToPDF-Opt-Package*",
    "*Printing-InternetPrinting-Client-Opt-Package*",
    "*Printing-LPDPrintService-Opt-Package*",
    "*Printing-LPRPortMonitor-Opt-Package*",
    "*WMIC-FoD-Package*"
)

Write-StepSub "Unlocking CBS visibility & ownership for Installed target packages..."
$UnlockRes     = Unlock-OfflineCbsPackages -MountPath $MountDir -TargetPatterns $CbsTargetPatterns
$CbsBackupMap  = $UnlockRes.BackupMap
$TargetPkgList = @($CbsBackupMap.Keys | Sort-Object)

$RemovedCbsSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$FailedCodes   = New-Object System.Collections.Generic.HashSet[int]
$BatchSize     = 40

for ($i = 0; $i -lt $TargetPkgList.Count; $i += $BatchSize) {
    $end   = [Math]::Min($i + $BatchSize - 1, $TargetPkgList.Count - 1)
    $chunk = @($TargetPkgList[$i..$end])

    $dismArgs = New-Object System.Collections.Generic.List[string]
    $dismArgs.AddRange([string[]]@("/Image:$MountDir", "/ScratchDir:$ScratchDir", "/Remove-Package"))
    foreach ($pkgName in $chunk) { $dismArgs.Add("/PackageName:$pkgName") }
    $dismArgs.AddRange([string[]]@("/Quiet", "/NoRestart"))

    Write-StepInfo "Removing CBS batch ($([int]($i / $BatchSize) + 1)): $($chunk.Count) package(s)..."
    $dismArr = $dismArgs.ToArray()
    & $DismExe @dismArr | Out-Null

    if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq 3010) {
        foreach ($pkgName in $chunk) { [void]$RemovedCbsSet.Add($pkgName) }
    } elseif ($chunk.Count -eq 1) {
        [void]$FailedCodes.Add($LASTEXITCODE)
    } else {
        Write-StepInfo "Batch hit a protected package (Code $LASTEXITCODE) - retrying one by one..."
        $batchCheck = Get-OfflineCbsInventory -MountPath $MountDir -FilterNames $chunk
        if ($batchCheck.Loaded) {
            $stillInChunk = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($n in $batchCheck.Installed) { [void]$stillInChunk.Add($n) }
            foreach ($pkgName in $chunk) {
                if (-not $stillInChunk.Contains($pkgName)) { [void]$RemovedCbsSet.Add($pkgName) }
            }
            $toRetry = $batchCheck.Installed
        } else {
            $toRetry = $chunk
        }
        foreach ($pkgName in $toRetry) {
            & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Remove-Package /PackageName:"$pkgName" /Quiet /NoRestart | Out-Null
            $rc = $LASTEXITCODE
            if ($rc -eq 0 -or $rc -eq 3010) {
                Write-StepInfo "  Removed $pkgName"
                [void]$RemovedCbsSet.Add($pkgName)
            } else {
                [void]$FailedCodes.Add($rc)
            }
        }
    }
}

$CbsFinal = Complete-OfflineCbsCleanup -MountPath $MountDir -BackupMap $CbsBackupMap -RemovedSet $RemovedCbsSet -FailedCodes $FailedCodes
$CbsRemoved     = $RemovedCbsSet.Count
$BeforeCbsCount = $PkgNames.Count
$AfterCbsCount  = if ($CbsFinal.Loaded) { $CbsFinal.InstalledCount } else { [Math]::Max(0, $BeforeCbsCount - $CbsRemoved) }

# Strip dead Edge/Xbox/Bing entries from Default App Associations (skip DISM if clean)
$OemAssocXml = "$MountDir\Windows\System32\OEMDefaultAssociations.xml"
$SkipAssocDism = $true
if (Test-Path -LiteralPath $OemAssocXml -PathType Leaf) {
    $assocRaw = try { [System.IO.File]::ReadAllText($OemAssocXml) } catch { "" }
    if ($assocRaw -match 'MicrosoftEdge|Zune|Bing|Xbox') { $SkipAssocDism = $false }
}
if ($SkipAssocDism) {
    Write-StepInfo "Default app associations already clean - skipped."
} else {
    Write-StepInfo "Cleaning orphaned Default App Associations..."
    $AssocFile = Join-Path $Workspace "appassoc.xml"
    & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Export-DefaultAppAssociations:"$AssocFile" | Out-Null
    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $AssocFile)) {
        try {
            [xml]$XmlDoc = Get-Content -LiteralPath $AssocFile -Raw -Encoding UTF8
            $RemovedNodes = 0
            if ($XmlDoc.DefaultAssociations -and $XmlDoc.DefaultAssociations.Association) {
                foreach ($Node in @($XmlDoc.DefaultAssociations.Association)) {
                    if (([string]$Node.ProgId -match 'MicrosoftEdge|Zune|Bing|Xbox') -or ([string]$Node.ApplicationName -match 'MicrosoftEdge|Zune|Bing|Xbox')) {
                        [void]$Node.ParentNode.RemoveChild($Node)
                        $RemovedNodes++
                    }
                }
            }
            $RemainingNodes = if ($XmlDoc.DefaultAssociations -and $XmlDoc.DefaultAssociations.Association) { @($XmlDoc.DefaultAssociations.Association).Count } else { 0 }
            if ($RemovedNodes -eq 0) {
                Write-StepInfo "Default app associations already clean - skipped re-import."
            } elseif ($RemainingNodes -eq 0) {
                & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Remove-DefaultAppAssociations | Out-Null
                if ($LASTEXITCODE -eq 0) { Write-StepOk "Cleared all $RemovedNodes orphaned default app association(s)." }
                else { Write-StepWarn "DISM /Remove-DefaultAppAssociations exited with code $LASTEXITCODE." }
            } else {
                $XmlSettings = New-Object System.Xml.XmlWriterSettings
                $XmlSettings.Encoding = $script:Utf8NoBom
                $XmlSettings.Indent   = $true
                $Writer = [System.Xml.XmlWriter]::Create($AssocFile, $XmlSettings)
                try { $XmlDoc.Save($Writer) } finally { $Writer.Close() }
                & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Import-DefaultAppAssociations:"$AssocFile" | Out-Null
                if ($LASTEXITCODE -eq 0) { Write-StepOk "Cleaned $RemovedNodes orphaned default app association(s)." }
                else { Write-StepWarn "DISM /Import-DefaultAppAssociations exited with code $LASTEXITCODE." }
            }
        } catch {
            Write-StepWarn "Failed to sanitize appassoc.xml: $($_.Exception.Message)"
        }
    } else {
        Write-StepInfo "No custom default app associations present (Code $LASTEXITCODE) - skipped."
    }
}

$AfterAppxCount  = [Math]::Max(0, $AppxScan.Count - $RemovedAppxCount)
$BeforeFeatCount = $AvailableFeatures.Count
$AfterFeatCount  = [Math]::Max(0, $BeforeFeatCount - $PurgedFeatCount)
$AfterCapCount   = [Math]::Max(0, $InstalledCapabilities.Count - $PurgedCapCount)
Write-StepOk "Removed $CbsRemoved CBS package(s) cleanly."
Write-StepInfo "Post-debloat: $AfterAppxCount AppX $script:cDot $AfterFeatCount Features $script:cDot $AfterCapCount FOD $script:cDot $AfterCbsCount CBS"

# ==============================================================================
# [08/15] Edge, OneDrive, SystemApps & DMA
# ==============================================================================
Write-Phase 8 "Purging Edge/WebView2/OneDrive, SystemApps & unlocking DMA"

# Edge, WebView2 & OneDrive leftovers
$ManualDeletePaths = @(
    "$MountDir\Program Files\Microsoft\Edge",
    "$MountDir\Program Files\Microsoft\EdgeUpdate",
    "$MountDir\Program Files\Microsoft\EdgeCore",
    "$MountDir\Program Files\Microsoft\EdgeWebView",
    "$MountDir\Program Files (x86)\Microsoft\Edge",
    "$MountDir\Program Files (x86)\Microsoft\EdgeUpdate",
    "$MountDir\Program Files (x86)\Microsoft\EdgeCore",
    "$MountDir\Program Files (x86)\Microsoft\EdgeWebView",
    "$MountDir\Windows\System32\Microsoft-Edge-Webview",
    "$MountDir\Program Files\Microsoft OneDrive",
    "$MountDir\Program Files (x86)\Microsoft OneDrive",
    "$MountDir\Windows\System32\OneDriveSetup.exe",
    "$MountDir\Windows\SysWOW64\OneDriveSetup.exe",
    "$MountDir\ProgramData\Microsoft\Windows\Start Menu\Programs\Microsoft Edge.lnk",
    "$MountDir\ProgramData\Microsoft\Windows\Start Menu\Programs\OneDrive.lnk",
    "$MountDir\Users\Default\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\OneDrive.lnk"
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

# Leftover SystemApps
$SystemAppPatterns = @(
    "Microsoft.Windows.PeopleExperienceHost_*",
    "Microsoft.Windows.ParentalControls_*",
    "ParentalControls_*",
    "Microsoft.Windows.NarratorQuickStart_*",
    "Microsoft.Windows.CallingShellApp_*",
    "Microsoft.ECApp_*",
    "Microsoft.AsyncTextService_*",
    "Microsoft.XboxGameCallableUI_*",
    "Microsoft.MicrosoftEdge_*",
    "Microsoft.MicrosoftEdgeDevToolsClient_*",
    "Microsoft.Windows.SecureAssessmentBrowser_*",
    "Microsoft.Windows.AddSuggestedFoldersToLibraryDialog_*"
)
$SysAppsRoot = "$MountDir\Windows\SystemApps"
if (Test-Path -LiteralPath $SysAppsRoot) {
    $sysAppRx = New-WildcardRegex $SystemAppPatterns
    Get-ChildItem -LiteralPath $SysAppsRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $sysAppRx.IsMatch($_.Name) } | ForEach-Object {
        if (Remove-PathForce $_.FullName) {
            Write-StepInfo "Removed SystemApp: $($_.Name)"
        }
    }
}

$writeProtectedJson = {
    param([string]$TargetFile, [string]$JsonText)
    $tmp = "$TargetFile.new"
    try {
        $origAcl = try { Get-Acl -LiteralPath $TargetFile -ErrorAction Stop } catch { $null }
        Grant-PathAdminControl $TargetFile
        [System.IO.File]::WriteAllText($tmp, $JsonText, $script:Utf8NoBom)
        # Unlink from WinSxS before replacing
        Remove-Item -LiteralPath $TargetFile -Force
        Move-Item -LiteralPath $tmp -Destination $TargetFile -Force
        $tiSid       = "*S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464"
        $aclRestored = $false
        if ($origAcl) {
            try {
                Set-Acl -LiteralPath $TargetFile -AclObject $origAcl -ErrorAction Stop
                $aclRestored = $true
            } catch {}
        }
        if (-not $aclRestored) {
            icacls.exe "$TargetFile" /grant "${tiSid}:(F)" /C /Q 2>$null | Out-Null
        }
        icacls.exe "$TargetFile" /setowner "$tiSid" /C /Q 2>$null | Out-Null
    } catch {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        throw
    }
}

$DmaPolicyJson = "$MountDir\Windows\System32\IntegratedServicesRegionPolicySet.json"
if (Test-Path -LiteralPath $DmaPolicyJson) {
    try {
        $JsonObj    = Get-Content -LiteralPath $DmaPolicyJson -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        $dmaUpdated = 0
        foreach ($pol in @($JsonObj.policies)) {
            if ($null -eq $pol -or -not $pol.conditions -or -not $pol.conditions.region) { continue }
            $enRegions  = if ($pol.conditions.region.enabled)  { @($pol.conditions.region.enabled) }  else { @() }
            $disRegions = if ($pol.conditions.region.disabled) { @($pol.conditions.region.disabled) } else { @() }
            $comment    = [string]$pol.'$comment'
            if ([string]$pol.defaultState -eq "disabled" -and (($enRegions -contains "FR") -or ($enRegions -contains "DE"))) {
                $pol.defaultState = "enabled"
                $dmaUpdated++
            } elseif ([string]$pol.defaultState -eq "enabled" -and (($disRegions -contains "FR") -or ($disRegions -contains "DE")) -and
                      ($comment -notmatch 'First party File Explorer Search|^Restrict |is restricted in')) {
                $pol.defaultState = "disabled"
                $dmaUpdated++
            }
        }
        if ($dmaUpdated -gt 0) {
            & $writeProtectedJson $DmaPolicyJson ($JsonObj | ConvertTo-Json -Depth 32)
            Write-StepOk "DMA Region Policy unlocked ($dmaUpdated policies updated)."
        } else {
            Write-StepInfo "DMA Region Policy already unlocked - nothing to change."
        }
    } catch {
        Write-StepWarn "Failed to update DMA Region Policy JSON: $($_.Exception.Message)"
    }
}

$VisualAssistJson = "$MountDir\Windows\SystemApps\MicrosoftWindows.Client.CBS_cw5n1h2txyewy\VisualAssist\VisualAssistActions.json"
if (Test-Path -LiteralPath $VisualAssistJson) {
    try {
        $vaObj     = Get-Content -LiteralPath $VisualAssistJson -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
        $vaChanged = 0
        foreach ($act in @($vaObj.actions)) {
            if ($null -eq $act) { continue }
            if ($act.usesGenerativeAI -eq $true -or $act.isAvailable -eq $true) {
                $act.usesGenerativeAI = $false
                $act.isAvailable      = $false
                $vaChanged++
            }
        }
        if ($vaChanged -gt 0) {
            & $writeProtectedJson $VisualAssistJson ($vaObj | ConvertTo-Json -Depth 16)
            Write-StepOk "Disabled Generative AI in Visual Assist ($vaChanged action(s))."
        }
    } catch {
        Write-StepWarn "Failed to update VisualAssistActions.json: $($_.Exception.Message)"
    }
}

# ==============================================================================
# [09/15] Registry
# ==============================================================================
Write-Phase 9 "Applying registry tweaks, IFEO blocks & scheduled task cleanup"

Ensure-HiveUnloaded $script:OfflineHives

try {
    $HiveMap = @(
        @{ Name = "zDEFAULT";  Path = "$MountDir\Windows\System32\config\default" },
        @{ Name = "zNTUSER";   Path = "$MountDir\Users\Default\ntuser.dat" },
        @{ Name = "zSOFTWARE"; Path = "$MountDir\Windows\System32\config\SOFTWARE" },
        @{ Name = "zSYSTEM";   Path = "$MountDir\Windows\System32\config\SYSTEM" }
    )
    foreach ($hv in $HiveMap) {
        reg.exe load "HKLM\$($hv.Name)" "$($hv.Path)" 2>$null | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Write-StepErr "Critical offline registry hive $($hv.Name) failed to load (Code $LASTEXITCODE). Aborting build."
            Exit 1
        }
    }

    $SysCtrlSet = "ControlSet001"
    $selectKey  = $null
    try {
        $selectKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('zSYSTEM\Select', $false)
        if ($selectKey) {
            $csNum = 0
            if ([int]::TryParse([string]$selectKey.GetValue('Default', ''), [ref]$csNum) -and $csNum -ge 1 -and $csNum -le 999) {
                $SysCtrlSet = "ControlSet{0:D3}" -f $csNum
            }
        }
    } catch {} finally {
        if ($selectKey) { $selectKey.Dispose() }
    }

    if ($UseHardwareBypass -and $IsWindows11) {
        Set-RegistryKeyValues 'HKLM\zDEFAULT\Control Panel\UnsupportedHardwareNotificationCache' @{ SV1 = 0; SV2 = 0 }
        Set-RegistryKeyValues 'HKLM\zNTUSER\Control Panel\UnsupportedHardwareNotificationCache'  @{ SV1 = 0; SV2 = 0 }
        Set-RegistryKeyValues 'HKLM\zSYSTEM\Setup\LabConfig' @{ BypassCPUCheck = 1; BypassRAMCheck = 1; BypassSecureBootCheck = 1; BypassStorageCheck = 1; BypassTPMCheck = 1 }
        Set-RegistryKeyValues 'HKLM\zSYSTEM\Setup\MoSetup' @{ AllowUpgradesWithUnsupportedTPMOrCPU = 1 }
        if ($CurBuild -ge 26100) {
            Set-RegistryKeyValues 'HKLM\zSOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\HwReqChk' @{
                HwReqChkVars = [string[]]@('SQ_SecureBootCapable=TRUE', 'SQ_SecureBootEnabled=TRUE', 'SQ_TpmVersion=2', 'SQ_RamMB=8192')
            }
        }
    }

    # Content Delivery Manager
    $cdm = 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
    $cdmVals = @{}
    foreach ($val in @(
        'OemPreInstalledAppsEnabled', 'PreInstalledAppsEnabled', 'PreInstalledAppsEverEnabled',
        'SilentInstalledAppsEnabled', 'ContentDeliveryAllowed', 'FeatureManagementEnabled',
        'SoftLandingEnabled', 'SubscribedContentEnabled', 'SubscribedContent-310093Enabled',
        'SubscribedContent-338380Enabled', 'SubscribedContent-338387Enabled', 'SubscribedContent-338388Enabled',
        'SubscribedContent-338389Enabled', 'SubscribedContent-338391Enabled', 'SubscribedContent-338393Enabled',
        'SubscribedContent-353694Enabled', 'SubscribedContent-353696Enabled', 'SubscribedContent-353698Enabled',
        'RotatingLockScreenEnabled', 'RotatingLockScreenOverlayEnabled', 'SystemPaneSuggestionsEnabled'
    )) { $cdmVals[$val] = 0 }
    Set-RegistryKeyValues $cdm $cdmVals
    Remove-RegistryValue "$cdm\Subscriptions"
    Remove-RegistryValue "$cdm\SuggestedApps"

    if ($IsWindows11) {
        Set-RegistryKeyValues 'HKLM\zSOFTWARE\Microsoft\PolicyManager\current\device\Start' @{
            ConfigureStartPins             = '{"pinnedList": []}'
            ConfigureStartPins_ProviderSet = 1
        }
    }

    # Privacy, Search, Copilot/AI, OneDrive, GameDVR & QoL tweaks
    $regGroups = @(
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\CloudContent'; Values = @{
            DisableWindowsConsumerFeatures = 1; DisableConsumerAccountStateContent = 1; DisableCloudOptimizedContent = 1
            DisableSoftLanding = 1; DisableThirdPartySuggestions = 1; DisableCopilotPinScreen = 1; DisableGetStarted = 1
        } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\PushToInstall';                           Values = @{ DisablePushToInstall = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\MRT';                                     Values = @{ DontOfferThroughWUAU = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\OOBE';                      Values = @{ BypassNRO = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\ReserveManager';            Values = @{ ShippedWithReserves = 0 } },
        @{ Path = "HKLM\zSYSTEM\$SysCtrlSet\Control\BitLocker";                              Values = @{ PreventDeviceEncryption = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Windows Chat';                    Values = @{ ChatIcon = 3 } },
        @{ Path = 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced';  Values = @{
            TaskbarMn = 0; TaskbarDa = 0; Start_IrisRecommendations = 0; ShowCortanaButton = 0
            ShowSyncProviderNotifications = 0; Start_AccountNotifications = 0
            ShowCopilotButton = 0; HideFileExt = 0; LaunchTo = 1; Start_TrackProgs = 0; Start_TrackDocs = 0
            RecallPin = 0; CopilotPWAPin = 0; TaskbarCompanion = 0; ShowCopilotNudges = 0
        } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications'; Values = @{ GlobalUserDisabled = 1 } },
        @{ Path = 'HKLM\zNTUSER\Control Panel\Accessibility\StickyKeys';                       Values = @{ Flags = '506' } },
        @{ Path = 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\Feeds';              Values = @{ ShellFeedsTaskbarViewMode = 2 } },
        @{ Path = 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\UserProfileEngagement'; Values = @{ ScoobeSystemSettingEnabled = 0 } },
        @{ Path = 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\Search';             Values = @{ SearchboxTaskbarMode = 1; BingSearchEnabled = 0; CortanaConsent = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer';         Values = @{ HideSCAMeetNow = 1; AllowOnlineTips = 0 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\Privacy';            Values = @{ TailoredExperiencesWithDiagnosticDataEnabled = 0 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy'; Values = @{ HasAccepted = 0 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Input\TIPC';                                Values = @{ Enabled = 0 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\InputPersonalization';                      Values = @{ RestrictImplicitInkCollection = 1; RestrictImplicitTextCollection = 1 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\InputPersonalization\TrainedDataStore';     Values = @{ HarvestContacts = 0 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Personalization\Settings';                  Values = @{ AcceptedPrivacyPolicy = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\DataCollection';                  Values = @{ AllowTelemetry = 0; DoNotShowFeedbackNotifications = 1; AllowDeviceNameInTelemetry = 0; DisableOneSettingsDownloads = 1; LimitDiagnosticLogCollection = 1; LimitDumpCollection = 1; DisableDiagnosticDataViewer = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection';   Values = @{ AllowTelemetry = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\AppCompat';                       Values = @{ AITEnable = 0; DisableInventory = 1; DisableUAR = 1; DisablePCA = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\SQMClient\Windows';                       Values = @{ CEIPEnable = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\System';                          Values = @{ PublishUserActivities = 0; UploadUserActivities = 0; EnableActivityFeed = 0; AllowCrossDeviceClipboard = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System';           Values = @{ EnableFirstLogonAnimation = 0 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\PersonalDataExport';  Values = @{ PDEShown = 2 } },
        @{ Path = 'HKLM\zDEFAULT\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\PersonalDataExport'; Values = @{ PDEShown = 2 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo';    Values = @{ Enabled = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Orchestrator\UScheduler\OutlookUpdate';          Values = @{ workCompleted = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Orchestrator\UScheduler\DevHomeUpdate';          Values = @{ workCompleted = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Orchestrator\UScheduler\CrossDeviceUpdate';      Values = @{ workCompleted = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\Communications';            Values = @{ ConfigureChatAutoInstall = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Teams';                                   Values = @{ DisableInstallation = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Windows Mail';                    Values = @{ PreventRun = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\SearchSettings';            Values = @{ IsDynamicSearchBoxEnabled = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\OOBE';                            Values = @{ DisablePrivacyExperience = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo';                 Values = @{ DisabledByGroupPolicy = 1 } },
        @{ Path = 'HKLM\zNTUSER\Software\Policies\Microsoft\Windows\CloudContent';             Values = @{ DisableWindowsSpotlightFeatures = 1; DisableThirdPartySuggestions = 1; DisableTailoredExperiencesWithDiagnosticData = 1; DisableSpotlightCollectionOnDesktop = 1; DisableWindowsSpotlightOnActionCenter = 1; DisableWindowsSpotlightOnSettings = 1 } },
        @{ Path = 'HKLM\zNTUSER\Software\Policies\Microsoft\Windows\Explorer';                 Values = @{ DisableSearchBoxSuggestions = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Windows Search';                  Values = @{ ConnectedSearchUseWeb = 0; DisableWebSearch = 1; AllowCloudSearch = 0; EnableDynamicContentInWSB = 0; AllowCortana = 0; AllowSearchToUseLocation = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Dsh';                                     Values = @{ AllowNewsAndInterests = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Windows Feeds';                   Values = @{ EnableFeeds = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\WindowsCopilot';                  Values = @{ TurnOffWindowsCopilot = 1 } },
        @{ Path = 'HKLM\zNTUSER\Software\Policies\Microsoft\Windows\WindowsCopilot';             Values = @{ TurnOffWindowsCopilot = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Edge';                                    Values = @{ HubsSidebarEnabled = 0; HideFirstRunExperience = 1; ShowRecommendationsEnabled = 0; UserFeedbackAllowed = 0; SpotlightExperiencesAndRecommendationsEnabled = 0; PersonalizationReportingEnabled = 0; DiagnosticData = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Explorer';                        Values = @{ DisableSearchBoxSuggestions = 1; HideRecommendedPersonalizedSites = 1; DisableGraphRecentItems = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\WindowsAI';                       Values = @{ DisableAIDataAnalysis = 1; TurnOffSavingSnapshots = 1; AllowRecallEnablement = 0; DisableClickToDo = 1; DisableSettingsAgent = 1; TurnOffWindowsAI = 1; DisableRecallDataProviders = 1; DisableAgentConnectors = 1; DisableRemoteAgentConnectors = 1; DisableAgentWorkspaces = 1 } },
        @{ Path = 'HKLM\zNTUSER\Software\Policies\Microsoft\Windows\WindowsAI';                Values = @{ DisableAIDataAnalysis = 1; DisableClickToDo = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\AppPrivacy';                      Values = @{ LetAppsAccessGenerativeAI = 2; LetAppsAccessSystemAIModels = 2; LetAppsRunInBackground = 2 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\WindowsNotepad';                                  Values = @{ DisableAIFeatures = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint';            Values = @{ DisableCocreator = 1; DisableGenerativeErase = 1; DisableGenerativeFill = 1; DisableImageCreator = 1; DisableRemoveBackground = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization';            Values = @{ DODownloadMode = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows Defender\Scan';                   Values = @{ AvgCPULoadFactor = 25 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\OneDrive';                        Values = @{ DisableFileSyncNGSC = 1; KFMBlockOptIn = 1 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\GameDVR';            Values = @{ AppCaptureEnabled = 0 } },
        @{ Path = 'HKLM\zNTUSER\System\GameConfigStore';                                       Values = @{ GameDVR_Enabled = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\GameDVR';                         Values = @{ AllowGameDVR = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\EdgeUpdate';                                       Values = @{ DoNotUpdateToEdgeWithChromium = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\EdgeUpdate';                              Values = @{ DoNotUpdateToEdgeWithChromium = 1; InstallDefault = 0; UpdateDefault = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\WOW6432Node\Microsoft\EdgeUpdate';                           Values = @{ DoNotUpdateToEdgeWithChromium = 1 } },
        @{ Path = "HKLM\zSYSTEM\$SysCtrlSet\Control\Power";                                    Values = @{ HibernateEnabledDefault = 0; HibernateEnabled = 0 } },
        @{ Path = "HKLM\zSYSTEM\$SysCtrlSet\Control\Session Manager\Power";                    Values = @{ HiberbootEnabled = 0 } },
        @{ Path = "HKLM\zSYSTEM\$SysCtrlSet\Control\Session Manager\Environment";              Values = @{ DOTNET_CLI_TELEMETRY_OPTOUT = '1'; POWERSHELL_TELEMETRY_OPTOUT = '1' } },
        @{ Path = 'HKLM\zNTUSER\Control Panel\Mouse';                                          Values = @{ MouseSpeed = '0'; MouseThreshold1 = '0'; MouseThreshold2 = '0' } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting';         Values = @{ Disabled = 1; DontSendAdditionalData = 1; LoggingDisabled = 1 } },
        @{ Path = 'HKLM\zNTUSER\SOFTWARE\Microsoft\Siuf\Rules';                                Values = @{ NumberOfSIUFInPeriod = 0 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\GameBar';                                   Values = @{ ShowStartupPanel = 0; UseNexusForGameBarEnabled = 0 } },
        @{ Path = "HKLM\zSYSTEM\$SysCtrlSet\Control\Session Manager";                          Values = @{ DisableWpbtExecution = 1 } },
        @{ Path = "HKLM\zSYSTEM\$SysCtrlSet\Control\FileSystem";                               Values = @{ LongPathsEnabled = 1; NtfsDisableLastAccessUpdate = 1; NtfsDisable8dot3NameCreation = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Device Metadata';                 Values = @{ PreventDeviceMetadataFromNetwork = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked';  Values = @{ '{CB3B0003-8088-4EDE-8769-8B354AB2FF8C}' = '' } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced\TaskbarDeveloperSettings'; Values = @{ TaskbarEndTask = 1 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\SystemSettings\AccountNotifications'; Values = @{ EnableAccountNotifications = 0 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\CDP';                Values = @{ EnablePromotionalAppsForShare = 0 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.Suggested'; Values = @{ Enabled = 0 } },
        @{ Path = 'HKLM\zNTUSER\SOFTWARE\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.BackupReminder'; Values = @{ Enabled = 0 } },
        @{ Path = 'HKLM\zNTUSER\Control Panel\International\User Profile';                     Values = @{ HttpAcceptLanguageOptOut = 1 } },
        @{ Path = 'HKLM\zSYSTEM\Maps';                                                         Values = @{ AutoUpdateEnabled = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\WindowsUpdate\Orchestrator\UScheduler_Oobe';       Values = @{ BlockedOobeUpdaters = '["MS_Outlook"]' } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Appx';                            Values = @{ PreventDeviceCompanionAppInstall = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\Diagnostics\DiagTrack\EventTranscriptKey'; Values = @{ EnableEventTranscript = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\DeviceInstall\Settings';          Values = @{ DisableSendGenericDriverNotFoundToWER = 1; DisableSendRequestAdditionalSoftwareToWER = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\ScriptedDiagnostics';             Values = @{ EnableDiagnostics = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\WDI';                             Values = @{ ScenarioExecutionEnabled = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\SettingSync';                     Values = @{ DisableSettingSync = 2; DisableSettingSyncUserOverride = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';                Values = @{ NoAutoRebootWithLoggedOnUsers = 1 } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Windows\Shell\Copilot';                     Values = @{ IsCopilotAvailable = 0; CopilotDisabledReason = 'FeatureIsDisabled' } },
        @{ Path = 'HKLM\zNTUSER\Software\Microsoft\Windows\Shell\Copilot\BingChat';            Values = @{ IsUserEligible = 0 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Appx\RemoveDefaultMicrosoftStorePackages'; Values = @{ Enabled = 1; DynamicRemovalList = [string[]]@('aimgr_8wekyb3d8bbwe', 'Microsoft.Edge.GameAssist_8wekyb3d8bbwe') } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Appx\RemoveDefaultMicrosoftStorePackages\Microsoft.Copilot_8wekyb3d8bbwe'; Values = @{ RemovePackage = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Appx\RemoveDefaultMicrosoftStorePackages\Microsoft.MicrosoftOfficeHub_8wekyb3d8bbwe'; Values = @{ RemovePackage = 1 } },
        @{ Path = 'HKLM\zSOFTWARE\Policies\Microsoft\Windows\Appx\RemoveDefaultMicrosoftStorePackages\Clipchamp.Clipchamp_yxz26nhyzhsrt'; Values = @{ RemovePackage = 1 } },
        @{ Path = 'HKLM\zNTUSER\Control Panel\Accessibility\Keyboard Response';                Values = @{ Flags = '122' } },
        @{ Path = 'HKLM\zNTUSER\Control Panel\Accessibility\ToggleKeys';                       Values = @{ Flags = '58' } },
        @{ Path = "HKLM\zSYSTEM\$SysCtrlSet\Control\Session Manager\Memory Management\PrefetchParameters"; Values = @{ EnablePrefetcher = 0; EnableSuperfetch = 0 } }
    )
    foreach ($rg in $regGroups) { Set-RegistryKeyValues $rg.Path $rg.Values }

    # Services to disable (Start = 4)
    $svcList = @(
        'SysMain', 'DiagTrack', 'TrkWks', 'MapsBroker', 'SDRSVC', 'wbengine', 'fhsvc',
        'RemoteRegistry', 'PhoneSvc', 'RetailDemo', 'shpamsvc', 'dmwappushservice',
        'BcastDVRUserService', 'UCPD', 'Sense', 'WerSvc', 'AJRouter', 'WMPNetworkSvc', 'workfolderssvc', 'WSAIFabricSvc',
        'Fax', 'WpcMonSvc', 'WalletService', 'MessagingService', 'diagsvc', 'CscService',
        'MicrosoftCopilotElevationService', 'wercplsupport', 'diagnosticshub.standardcollector.service',
        'InventorySvc', 'troubleshootingsvc', 'SEMgrSvc', 'SNMPTRAP', 'PcaSvc'
    )
    if ($CurBuild -le 26200) { $svcList += 'wisvc' }
    $existingSvcs = $null
    $svcRootKey   = $null
    try {
        $svcRootKey = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("zSYSTEM\$SysCtrlSet\Services", $false)
        if ($svcRootKey) {
            $existingSvcs = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($sn in $svcRootKey.GetSubKeyNames()) { [void]$existingSvcs.Add($sn) }
        }
    } catch {} finally {
        if ($svcRootKey) { $svcRootKey.Dispose() }
    }
    foreach ($svc in $svcList) {
        $svcRel = "zSYSTEM\$SysCtrlSet\Services\$svc"
        $exists = if ($existingSvcs) { $existingSvcs.Contains($svc) } else { Test-LocalMachineSubKeyExists $svcRel }
        if ($exists) {
            Set-RegistryKeyValues "HKLM\$svcRel" @{ Start = 4 }
        }
    }
    foreach ($logger in @('AutoLogger-Diagtrack-Listener', 'SQMLogger')) {
        $logRel = "zSYSTEM\$SysCtrlSet\Control\WMI\Autologger\$logger"
        if (Test-LocalMachineSubKeyExists $logRel) {
            Set-RegistryKeyValues "HKLM\$logRel" @{ Start = 0 }
        }
    }

    # Redirect noisy telemetry/GameBar exes to systray.exe (exits 0 cleanly)
    foreach ($exe in @('CompatTelRunner.exe', 'DeviceCensus.exe', 'wermgr.exe', 'GameBarPresenceWriter.exe')) {
        Set-RegistryKeyValues "HKLM\zSOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\$exe" @{ Debugger = 'systray.exe' }
    }

    # Turn off Explorer auto folder-type sniffing (needs RunOnce + UsrClass.dat)
    $FolderTypeCmd = 'reg.exe add "HKCU\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags\AllFolders\Shell" /v FolderType /t REG_SZ /d NotSpecified /f'
    Set-RegistryKeyValues 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\RunOnce' @{ NautilusFolderType = $FolderTypeCmd }
    $UsrClassPath = "$MountDir\Users\Default\AppData\Local\Microsoft\Windows\UsrClass.dat"
    if (Test-Path -LiteralPath $UsrClassPath) {
        reg.exe load HKLM\zUSRCLASS "$UsrClassPath" 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Set-RegistryKeyValues 'HKLM\zUSRCLASS\Local Settings\Software\Microsoft\Windows\Shell\Bags\AllFolders\Shell' @{ FolderType = 'NotSpecified' }
        }
    }

    Remove-RegistryValue 'HKLM\zSOFTWARE\Microsoft\Active Setup\Installed Components\{9459C573-B17A-45AE-9F64-1857B5D58CEE}'
    Remove-RegistryValue 'HKLM\zSOFTWARE\WOW6432Node\Microsoft\Active Setup\Installed Components\{9459C573-B17A-45AE-9F64-1857B5D58CEE}'
    Remove-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\Run' 'OneDriveSetup'
    Remove-RegistryValue 'HKLM\zDEFAULT\Software\Microsoft\Windows\CurrentVersion\Run' 'OneDriveSetup'
    Remove-RegistryValue 'HKLM\zNTUSER\Software\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace\{018D5C66-4533-4307-9B53-224DE2ED1FE6}'
    foreach ($oobeUpd in @('OutlookUpdate', 'DevHomeUpdate', 'CrossDeviceUpdate')) {
        Remove-RegistryValue "HKLM\zSOFTWARE\Microsoft\WindowsUpdate\Orchestrator\UScheduler_Oobe\$oobeUpd"
    }
    foreach ($uninstRoot in @('HKLM\zSOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM\zSOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')) {
        foreach ($edgeApp in @('Microsoft Edge', 'Microsoft Edge Update', 'Microsoft EdgeWebView')) {
            Remove-RegistryValue "$uninstRoot\$edgeApp"
        }
    }
    foreach ($edgeSvc in @('edgeupdate', 'edgeupdatem', 'MicrosoftEdgeElevationService')) {
        Remove-RegistryValue "HKLM\zSYSTEM\$SysCtrlSet\Services\$edgeSvc"
    }

    # Remove telemetry, UCPD, Edge Update & maintenance tasks
    $TasksToRemove = @(
        "Application Experience\Microsoft Compatibility Appraiser",
        "Application Experience\ProgramDataUpdater",
        "Application Experience\MareBackup",
        "Application Experience\AitAgent",
        "AppxDeploymentClient\UCPD velocity",
        "Autochk\Proxy",
        "Chkdsk\Proxy",
        "Customer Experience Improvement Program",
        "DiskDiagnostic",
        "Feedback\Siuf",
        "Flighting\FeatureConfig\UsageDataFlushing",
        "Flighting\FeatureConfig\UsageDataReporting",
        "Maintenance\WinSAT",
        "Maps",
        "PI",
        "Power Efficiency Diagnostics",
        "PushToInstall\LoginCheck",
        "PushToInstall\Registration",
        "RetailDemo\CleanupOfflineContent",
        "Shell\FamilySafetyMonitor",
        "Shell\FamilySafetyRefreshTask",
        "Speech\SpeechModelDownloadTask",
        "Windows Error Reporting\QueueReporting",
        "Diagnosis\RecommendedTroubleshootingScanner",
        "Diagnosis\Scheduled",
        "Diagnosis\UnexpectedCodepath",
        "DiskFootprint\Diagnostics",
        "FileHistory\File History (maintenance mode)",
        "Flighting\OneSettings\RefreshCache",
        "Location\WindowsActionDialog",
        "Management\Autopilot\DetectHardwareChange",
        "Management\Autopilot\RemediateHardwareChange",
        "PerformanceTrace\ShowFeedbackToast",
        "Shell\ThemeAssetTask_SyncFODState",
        "Shell\ThemesSyncedImageDownload",
        "Sysmain\HybridDriveCachePrepopulate",
        "NetTrace\GatherNetworkInfo",
        "Device Information\Device",
        "Device Information\Device User",
        "WindowsAI"
    )
    foreach ($t in $TasksToRemove) {
        Remove-OfflineScheduledTask -MountPath $MountDir -TaskPath "Microsoft\Windows\$t"
    }
    $edgeTaskSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    Get-ChildItem -LiteralPath "$MountDir\Windows\System32\Tasks" -Filter "MicrosoftEdgeUpdate*" -File -ErrorAction SilentlyContinue | ForEach-Object {
        [void]$edgeTaskSet.Add($_.Name)
    }
    $tcTree = $null
    try {
        $tcTree = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('zSOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule\TaskCache\Tree', $false)
        if ($tcTree) {
            foreach ($sub in $tcTree.GetSubKeyNames()) {
                if ($sub -like 'MicrosoftEdgeUpdate*') { [void]$edgeTaskSet.Add($sub) }
            }
        }
    } catch {} finally {
        if ($tcTree) { $tcTree.Dispose() }
    }
    foreach ($edgeTask in $edgeTaskSet) {
        Remove-OfflineScheduledTask -MountPath $MountDir -TaskPath $edgeTask
    }

    Write-StepOk "Offline registry tweaks, IFEO blocks & task cleanup applied."
} finally {
    Ensure-HiveUnloaded $script:OfflineHives
}

# ==============================================================================
# [10/15] Drivers, WinRE, ResetBase & .NET 3.5
# ==============================================================================
Write-Phase 10 "Injecting drivers, compacting WinRE, ResetBase & .NET 3.5"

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
        $AllInfs = @(Get-ChildItem -LiteralPath $DriverFolder -Recurse -Filter "*.inf" -File -ErrorAction SilentlyContinue)
        if ($AllInfs.Count -eq 0) {
            Write-StepWarn "No .inf driver files found in '$DriverFolder' - skipped."
        } else {
            New-Item -ItemType Directory -Force -Path $BootDriverFolder | Out-Null
            $BootCriticalClasses = @('SCSIAdapter', 'HDC', 'Volume', 'USB', 'USBDevice', 'HIDClass', 'Mouse', 'Keyboard')
            Write-StepInfo "Filtering boot-critical drivers (NVMe/Storage/USB/HID)..."

            $NormDriverRoot = [System.IO.Path]::GetFullPath($DriverFolder).TrimEnd('\')
            $CopiedDirs     = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            $StagedDirIdx   = 0

            foreach ($Inf in $AllInfs) {
                $SrcDir = [System.IO.Path]::GetFullPath($Inf.Directory.FullName).TrimEnd('\')
                if ((-not $SrcDir.Equals($NormDriverRoot, [System.StringComparison]::OrdinalIgnoreCase)) -and $CopiedDirs.Contains($SrcDir)) {
                    continue
                }
                $DriverClass = ""
                try {
                    $lineNo = 0
                    foreach ($line in [System.IO.File]::ReadLines($Inf.FullName)) {
                        $lineNo++
                        if ($line -match '^\s*Class\s*=\s*"?([a-zA-Z0-9_\-]+)"?' -and ($line -notmatch 'ClassGuid')) {
                            $DriverClass = $Matches[1].Trim()
                            break
                        }
                        if ($lineNo -ge 200) { break }
                    }
                } catch { continue }

                if ($DriverClass -and ($BootCriticalClasses -contains $DriverClass) -and $CopiedDirs.Add($SrcDir)) {
                    $StagedDirIdx++
                    $DestSubDir = Join-Path $BootDriverFolder ("drv_{0:D4}_{1}" -f $StagedDirIdx, $DriverClass)
                    New-Item -ItemType Directory -Force -Path $DestSubDir | Out-Null

                    if ($SrcDir.Equals($NormDriverRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
                        Get-ChildItem -LiteralPath $SrcDir -File -ErrorAction SilentlyContinue | ForEach-Object {
                            Copy-Item -LiteralPath $_.FullName -Destination $DestSubDir -Force -ErrorAction SilentlyContinue
                        }
                    } else {
                        # LiteralPath so driver folders with [brackets] don't break Copy-Item
                        Get-ChildItem -LiteralPath $SrcDir -ErrorAction SilentlyContinue | ForEach-Object {
                            Copy-Item -LiteralPath $_.FullName -Destination $DestSubDir -Recurse -Force -ErrorAction SilentlyContinue
                        }
                    }
                }
            }
            $StagedBootDriverCount = $StagedDirIdx
            Write-StepOk "Boot-critical drivers staged ($StagedBootDriverCount unique package folder(s))."

            Write-StepSub "Injecting $($AllInfs.Count) driver package(s) into offline OS..."
            $drvRes = Invoke-DismAddDrivers -DismPath $DismExe -ImageMountDir $MountDir -ScratchPath $ScratchDir -SourceFolder $DriverFolder -ForceUnsigned ([bool]$AllowUnsignedDrivers)
            if (-not $drvRes.FallbackUsed) {
                Write-StepOk "OS driver injection completed cleanly."
            } else {
                Write-StepWarn "Bulk DISM /Add-Driver exited with code $($drvRes.ExitCode); per-INF fallback injected $($drvRes.Added) package(s), skipped $($drvRes.Failed)."
            }
        }
    }
} else {
    Write-StepInfo "Driver injection skipped."
}

# Shrink Winre.wim without breaking recovery
$WindowsReCompacted = $false
$WindowsReSavedMb   = 0
if ($UseCompactWindowsRE) {
    $WindowsRePath = "$MountDir\Windows\System32\Recovery\Winre.wim"
    if (Test-Path -LiteralPath $WindowsRePath) {
        Write-StepSub "Compacting Winre.wim..."
        $WindowsReBeforeBytes = (Get-Item -LiteralPath $WindowsRePath -Force).Length
        $WindowsReWork        = Join-Path $Workspace "WindowsRe_work.wim"
        $WindowsReOpt         = Join-Path $Workspace "WindowsRe_optimized.wim"
        $WinReDriversInjected = $false
        Remove-Item -LiteralPath $WindowsReWork, $WindowsReOpt -Force -ErrorAction SilentlyContinue

        Copy-Item -LiteralPath $WindowsRePath -Destination $WindowsReWork -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $WindowsReWork) {
            Clear-FileAttributes $WindowsReWork
            & $DismExe /Mount-Image /ImageFile:"$WindowsReWork" /Index:1 /MountDir:"$WindowsReDir" /Quiet | Out-Null
            if ($LASTEXITCODE -eq 0) {
                if ($UseDriverInjection -and ($StagedBootDriverCount -gt 0) -and (Test-Path -LiteralPath $BootDriverFolder)) {
                    Write-StepInfo "Injecting $StagedBootDriverCount boot-critical driver package(s) into WinRE..."
                    $winReDrvRes = Invoke-DismAddDrivers -DismPath $DismExe -ImageMountDir $WindowsReDir -ScratchPath $ScratchDir -SourceFolder $BootDriverFolder -ForceUnsigned ([bool]$AllowUnsignedDrivers)
                    $WinReDriversInjected = $winReDrvRes.Succeeded
                    if ($winReDrvRes.FallbackUsed) {
                        Write-StepWarn "WinRE bulk /Add-Driver exited with code $($winReDrvRes.ExitCode); per-INF fallback injected $($winReDrvRes.Added), skipped $($winReDrvRes.Failed)."
                    }
                }

                & $DismExe /Image:"$WindowsReDir" /ScratchDir:"$ScratchDir" /Cleanup-Image /StartComponentCleanup /ResetBase /Quiet | Out-Null
                if ($LASTEXITCODE -ne 0) {
                    & $DismExe /Image:"$WindowsReDir" /ScratchDir:"$ScratchDir" /Cleanup-Image /StartComponentCleanup /Quiet | Out-Null
                }

                $winReCommit = Dismount-WimWithRetry -DismPath $DismExe -MountPath $WindowsReDir -HivesToUnload @() -MaxAttempts 2 -DelaySeconds 3 -QuietRetry
                if ($winReCommit.Succeeded) {
                    & $DismExe /Export-Image /SourceImageFile:"$WindowsReWork" /SourceIndex:1 /DestinationImageFile:"$WindowsReOpt" /Compress:max /Bootable /CheckIntegrity /Quiet | Out-Null
                    if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $WindowsReOpt) -and ((Get-Item -LiteralPath $WindowsReOpt).Length -gt 50MB)) {
                        $WindowsReAfterBytes = (Get-Item -LiteralPath $WindowsReOpt).Length
                        if (($WindowsReAfterBytes -lt $WindowsReBeforeBytes) -or $WinReDriversInjected) {
                            $origWinReAcl = try { Get-Acl -LiteralPath $WindowsRePath -ErrorAction Stop } catch { $null }
                            try {
                                Grant-PathAdminControl $WindowsRePath
                                Move-Item -LiteralPath $WindowsReOpt -Destination $WindowsRePath -Force -ErrorAction Stop
                                if ($origWinReAcl) {
                                    try { Set-Acl -LiteralPath $WindowsRePath -AclObject $origWinReAcl -ErrorAction Stop } catch {}
                                }
                                try { [System.IO.File]::SetAttributes($WindowsRePath, [System.IO.FileAttributes]'Hidden, System') } catch { attrib.exe +H +S "$WindowsRePath" 2>$null | Out-Null }
                                $WindowsReSavedMb   = [Math]::Round(($WindowsReBeforeBytes - $WindowsReAfterBytes) / 1MB, 1)
                                $WindowsReCompacted = $true
                                if ($WindowsReSavedMb -ge 0) {
                                    Write-StepOk "Winre.wim compacted cleanly (Saved $WindowsReSavedMb MB)."
                                } else {
                                    Write-StepOk "Winre.wim updated with boot drivers and compacted (Size delta: +$([Math]::Abs($WindowsReSavedMb)) MB)."
                                }
                            } catch {
                                if (Test-Path -LiteralPath $WindowsRePath) {
                                    if ($origWinReAcl) { try { Set-Acl -LiteralPath $WindowsRePath -AclObject $origWinReAcl -ErrorAction Stop } catch {} }
                                    try { [System.IO.File]::SetAttributes($WindowsRePath, [System.IO.FileAttributes]'Hidden, System') } catch { attrib.exe +H +S "$WindowsRePath" 2>$null | Out-Null }
                                }
                                Remove-Item -LiteralPath $WindowsReOpt -Force -ErrorAction SilentlyContinue
                                Write-StepWarn "Could not replace Winre.wim ($($_.Exception.Message)) - keeping original recovery image."
                            }
                        } else {
                            Remove-Item -LiteralPath $WindowsReOpt -Force -ErrorAction SilentlyContinue
                            Write-StepInfo "Winre.wim already optimal - kept original image."
                        }
                    } else {
                        Remove-Item -LiteralPath $WindowsReOpt -Force -ErrorAction SilentlyContinue
                        Write-StepWarn "Winre.wim re-export skipped - keeping original recovery image."
                    }
                } else {
                    Write-StepWarn "Failed to commit Winre.wim (Code $($winReCommit.ExitCode)) - discarding changes to keep original intact."
                    & $DismExe /Unmount-Image /MountDir:"$WindowsReDir" /Discard /Quiet | Out-Null
                }
            } else {
                Write-StepWarn "Could not mount Winre.wim (Code $LASTEXITCODE) - skipping recovery compaction."
            }
            Remove-Item -LiteralPath $WindowsReWork -Force -ErrorAction SilentlyContinue
        }
    } else {
        Write-StepInfo "Winre.wim not present in this image - skipped."
    }
}

$CleanupLog    = Join-Path $Workspace "dism-cleanup.log"
$PendingXml    = "$MountDir\Windows\WinSxS\pending.xml"
$HasPendingXml = Test-Path -LiteralPath $PendingXml -PathType Leaf
if ($HasPendingXml) {
    Write-StepInfo "Pending CBS transaction detected (pending.xml) - running standard component cleanup..."
    & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Cleanup-Image /StartComponentCleanup /Quiet /LogPath:"$CleanupLog" | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-StepOk "Standard Component Cleanup succeeded."
    } else {
        Write-StepWarn "Component Cleanup exited with code $LASTEXITCODE (see $CleanupLog). Image remains intact."
    }
} else {
    Write-StepSub "Running DISM /StartComponentCleanup /ResetBase..."
    & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Cleanup-Image /StartComponentCleanup /ResetBase /Quiet /LogPath:"$CleanupLog" | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-StepOk "Component Store compacted with ResetBase."
    } else {
        Write-StepInfo "ResetBase skipped by CBS (Code $LASTEXITCODE - checkpoint or pending state) - running standard cleanup..."
        & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Cleanup-Image /StartComponentCleanup /Quiet /LogPath:"$CleanupLog" | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-StepOk "Standard Component Cleanup succeeded."
        } else {
            Write-StepWarn "Component Cleanup exited with code $LASTEXITCODE (see $CleanupLog). Image remains intact."
        }
    }
}

# Add .NET 3.5 after ResetBase - doing it before triggers CBS 0x800F0806
if ($UseNetFx3) {
    $NetFx3Feat = $AllFeatures | Where-Object { $_.FeatureName -eq "NetFx3" } | Select-Object -First 1
    if (-not $NetFx3Feat) {
        $NetFx3Feat = Get-WindowsOptionalFeature -Path $MountDir -FeatureName "NetFx3" -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue
    }
    if ($NetFx3Feat -and $NetFx3Feat.State -eq "Enabled") {
        Write-StepInfo ".NET Framework 3.5 is already enabled."
        $NetFx3Succeeded = $true
    } elseif (-not $NetFx3Feat) {
        Write-StepWarn "NetFx3 optional feature is not present in this OS build - skipping."
    } else {
        $SxsDir    = "$ExtractDir\sources\sxs"
        $NetFx3Cab = Get-ChildItem -LiteralPath $SxsDir -Filter "*netfx3*.cab" -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($NetFx3Cab) {
            Write-StepSub "Integrating .NET Framework 3.5 from SxS..."
            & $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Enable-Feature /FeatureName:NetFx3 /All /LimitAccess /Source:"$SxsDir" /Quiet /NoRestart | Out-Null
            if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq 3010) {
                Write-StepOk ".NET Framework 3.5 integrated."
                $NetFx3Succeeded = $true
            } else {
                Write-StepWarn ".NET 3.5 integration exited with code $LASTEXITCODE."
            }
        } else {
            Write-StepWarn "NetFx3 .cab not found in '$SxsDir' - skipping."
        }
    }
}

$EscMountDir = [System.Management.Automation.WildcardPattern]::Escape($MountDir)
$TempPurgePaths = New-Object System.Collections.Generic.List[string]
$TempPurgePaths.AddRange([string[]]@(
    "$EscMountDir\Windows\SoftwareDistribution\Download\*",
    "$EscMountDir\Windows\SoftwareDistribution\DataStore\*",
    "$EscMountDir\Windows\CbsTemp\*",
    "$EscMountDir\Windows\Logs\*",
    "$EscMountDir\Windows\Panther\*",
    "$EscMountDir\Windows\Temp\*",
    "$EscMountDir\Windows\INF\*.log",
    "$EscMountDir\ProgramData\Microsoft\Windows\WER\*",
    "$EscMountDir\Users\Default\AppData\Local\Temp\*",
    "$EscMountDir\Windows\Help\*",
    "$EscMountDir\PerfLogs\*",
    (Join-Path $EscMountDir '$Recycle.Bin\*')
))
foreach ($tmpPath in $TempPurgePaths) {
    Remove-Item -Path $tmpPath -Recurse -Force -ErrorAction SilentlyContinue
}
Write-StepOk "Temporary servicing caches & build logs cleared."

# ==============================================================================
# [11/15] Wallpapers & Post-Debloat Snapshot
# ==============================================================================
Write-Phase 11 "Applying wallpapers & verifying image state"

if ($UseCustomWallpaper) {
    $WallBaseUrl   = "https://raw.githubusercontent.com/epiphany-sudo/Nautilus_NZZT_Experimental/refs/heads/NZZT_Open/Wallpaper"
    $AssetCacheDir = Join-Path $IsoCacheDir "Assets"
    $LightWallName = "NZZTCrystalLightWallpaper.jpg"
    $DarkWallName  = "NZZTCrystalDarkWallpaper.jpg"
    $LightLockName = "NZZTCrystalLightLock.jpg"
    $DarkLockName  = "NZZTCrystalDarkLock.jpg"
    $TempLightWall = Join-Path $Workspace $LightWallName
    $TempDarkWall  = Join-Path $Workspace $DarkWallName
    $TempLightLock = Join-Path $Workspace $LightLockName
    $TempDarkLock  = Join-Path $Workspace $DarkLockName
    $Wall4KDir     = "$MountDir\Windows\Web\4K\Wallpaper\Windows"
    $WallStdDir    = "$MountDir\Windows\Web\Wallpaper\Windows"
    $ScreenDir     = "$MountDir\Windows\Web\Screen"

    $replaceWallpaper = {
        param([string]$Src, [string]$Dst)
        if (Test-Path -LiteralPath $Dst) {
            # Delete first to break WinSxS hardlinks before copying over
            Remove-Item -LiteralPath $Dst -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $Dst) {
                Grant-PathAdminControl $Dst
                Remove-Item -LiteralPath $Dst -Force -ErrorAction SilentlyContinue
            }
        }
        Copy-Item -LiteralPath $Src -Destination $Dst -Force -ErrorAction Stop
    }

    $gotLightWall = Invoke-DownloadFileRobust -Url "$WallBaseUrl/$LightWallName" -DestinationPath $TempLightWall -MinBytes 10240 -TimeoutSec 30 -CachePath (Join-Path $AssetCacheDir $LightWallName) -CacheMaxDays 30
    $gotDarkWall  = Invoke-DownloadFileRobust -Url "$WallBaseUrl/$DarkWallName"  -DestinationPath $TempDarkWall  -MinBytes 10240 -TimeoutSec 30 -CachePath (Join-Path $AssetCacheDir $DarkWallName)  -CacheMaxDays 30
    if ($gotLightWall -or $gotDarkWall) {
        try {
            Grant-PathAdminControl $Wall4KDir
            Grant-PathAdminControl $WallStdDir
            if (Test-Path -LiteralPath $Wall4KDir) {
                Get-ChildItem -LiteralPath $Wall4KDir -Filter "*.jpg" -File | ForEach-Object {
                    if ($_.Name -like "img19*") {
                        if ($gotDarkWall) { & $replaceWallpaper $TempDarkWall $_.FullName }
                    } else {
                        if ($gotLightWall) { & $replaceWallpaper $TempLightWall $_.FullName }
                    }
                }
            }
            if (Test-Path -LiteralPath $WallStdDir) {
                if ($gotLightWall) { & $replaceWallpaper $TempLightWall (Join-Path $WallStdDir "img0.jpg") }
                if ($gotDarkWall)  { & $replaceWallpaper $TempDarkWall  (Join-Path $WallStdDir "img19.jpg") }
            }
            if ($gotLightWall -and $gotDarkWall) {
                Write-StepOk "Applied Nautilus light & dark desktop wallpapers (4K & standard)."
            } else {
                $appliedWall = if ($gotLightWall) { "light" } else { "dark" }
                Write-StepWarn "Applied only $appliedWall desktop wallpaper (other download failed)."
            }
        } catch {
            Write-StepWarn "Desktop wallpaper apply error ($($_.Exception.Message)) - partial or default kept."
        }
    } else {
        Write-StepWarn "Desktop wallpaper downloads failed - keeping defaults."
    }

    if (Test-Path -LiteralPath $ScreenDir) {
        $gotLightLock = Invoke-DownloadFileRobust -Url "$WallBaseUrl/$LightLockName" -DestinationPath $TempLightLock -MinBytes 10240 -TimeoutSec 30 -CachePath (Join-Path $AssetCacheDir $LightLockName) -CacheMaxDays 30
        $gotDarkLock  = Invoke-DownloadFileRobust -Url "$WallBaseUrl/$DarkLockName"  -DestinationPath $TempDarkLock  -MinBytes 10240 -TimeoutSec 30 -CachePath (Join-Path $AssetCacheDir $DarkLockName)  -CacheMaxDays 30
        if ($gotLightLock -or $gotDarkLock) {
            try {
                Grant-PathAdminControl $ScreenDir
                $primaryLock = if ($gotLightLock) { $TempLightLock } else { $TempDarkLock }
                & $replaceWallpaper $primaryLock (Join-Path $ScreenDir "img100.jpg")
                if ($gotDarkLock) { & $replaceWallpaper $TempDarkLock (Join-Path $ScreenDir "img101.jpg") }
                if ($gotLightLock -and $gotDarkLock) {
                    Write-StepOk "Applied Nautilus light & dark lock screen wallpapers (img100 & img101)."
                } else {
                    $appliedLock = if ($gotLightLock) { "light" } else { "dark" }
                    Write-StepWarn "Applied only $appliedLock lock screen wallpaper (other download failed)."
                }
            } catch {
                Write-StepWarn "Lock screen wallpaper apply error ($($_.Exception.Message)) - keeping default."
            }
        } else {
            Write-StepWarn "Lock screen wallpaper downloads failed - keeping defaults."
        }
    } else {
        Write-StepWarn "Lock screen folder missing - keeping defaults."
    }
} else {
    Write-StepInfo "Keeping Windows default wallpapers."
}

if (-not $SkipInventory) {
    Write-StepInfo "Scanning post-debloat state & saving *-after.txt inventory..."
    $AfterCapabilities  = @(Get-WindowsCapability -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue | Where-Object { $_.State -eq "Installed" })
    $AfterAvailFeatures = @(Get-WindowsOptionalFeature -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue | Where-Object { $_.State -ne "DisabledWithPayloadRemoved" })
    $AfterAppx          = @(Get-AppxProvisionedPackage -Path $MountDir -ScratchDirectory $ScratchDir -ErrorAction SilentlyContinue)
    $CbsAfter           = Get-OfflineCbsInventory -MountPath $MountDir -IncludeNonUpdateList
    $AfterPkgNames      = if ($CbsAfter.Loaded) {
        $CbsAfter.Installed
    } else {
        @(& $DismExe /Image:"$MountDir" /ScratchDir:"$ScratchDir" /Get-Packages /English | Select-String "Package Identity : " | ForEach-Object { $_.Line.Replace("Package Identity : ", "").Trim() })
    }
    $AfterSysApps = @(Get-ChildItem -LiteralPath "$MountDir\Windows\SystemApps" -Directory -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name | Sort-Object)

    $AfterAppxCount = $AfterAppx.Count
    $AfterFeatCount = $AfterAvailFeatures.Count
    $AfterCapCount  = $AfterCapabilities.Count
    $AfterCbsCount  = $AfterPkgNames.Count

    Save-InventorySnapshot -OutDir $Workspace -Suffix "after" `
        -Packages $AfterPkgNames `
        -HiddenPackages $(if ($CbsAfter.Loaded) { $CbsAfter.NonUpdate } else { @() }) `
        -Capabilities @($AfterCapabilities.Name) `
        -Features $AfterAvailFeatures `
        -Appx $AfterAppx `
        -SystemApps $AfterSysApps

    Write-StepInfo "Debloated baseline: $AfterAppxCount AppX $script:cDot $AfterFeatCount Features $script:cDot $AfterCapCount FOD $script:cDot $AfterCbsCount CBS"
} else {
    Write-StepInfo "Skipped post-debloat inventory rescan (-SkipInventory)."
}

# Sync UEFI CA 2023 (*_EX) boot files from serviced image to ISO layout
if ($UpdatesApplied) {
    $EfiExDir = "$MountDir\Windows\Boot\EFI_EX"
    $MgfwEx   = Join-Path $EfiExDir "bootmgfw_EX.efi"
    if (Test-Path -LiteralPath $MgfwEx -PathType Leaf) {
        $copyBootFile = {
            param([string]$Src, [string]$Dst)
            if (-not (Test-Path -LiteralPath $Src -PathType Leaf)) { return $false }
            $dstDir = Split-Path -Path $Dst -Parent
            if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
            Clear-FileAttributes $Dst
            Copy-Item -LiteralPath $Src -Destination $Dst -Force
            return $true
        }
        try {
            [void](& $copyBootFile $MgfwEx "$ExtractDir\efi\boot\bootx64.efi")
            $efiBootMgfw = "$ExtractDir\efi\boot\bootmgfw.efi"
            if (Test-Path -LiteralPath $efiBootMgfw -PathType Leaf) {
                [void](& $copyBootFile $MgfwEx $efiBootMgfw)
            }
            $bootMgrEx  = Join-Path $EfiExDir "bootmgr_EX.efi"
            $isoBootMgr = "$ExtractDir\bootmgr.efi"
            if ((Test-Path -LiteralPath $bootMgrEx -PathType Leaf) -and (Test-Path -LiteralPath $isoBootMgr -PathType Leaf)) {
                [void](& $copyBootFile $bootMgrEx $isoBootMgr)
            }
            $dvdExRoot = "$MountDir\Windows\Boot\DVD_EX\EFI"
            if (Test-Path -LiteralPath $dvdExRoot -PathType Container) {
                $dvdExLoc = Join-Path $dvdExRoot "en-US"
                if (-not (Test-Path -LiteralPath $dvdExLoc -PathType Container)) {
                    $dvdExLoc = (Get-ChildItem -LiteralPath $dvdExRoot -Directory -ErrorAction SilentlyContinue |
                        Where-Object {
                            (Test-Path -LiteralPath (Join-Path $_.FullName "efisys_EX.bin") -PathType Leaf) -or
                            (Test-Path -LiteralPath (Join-Path $_.FullName "efisys_noprompt_EX.bin") -PathType Leaf)
                        } | Select-Object -First 1).FullName
                }
                if ($dvdExLoc) {
                    [void](& $copyBootFile (Join-Path $dvdExLoc "efisys_EX.bin") "$ExtractDir\efi\microsoft\boot\efisys.bin")
                    [void](& $copyBootFile (Join-Path $dvdExLoc "efisys_noprompt_EX.bin") "$ExtractDir\efi\microsoft\boot\efisys_noprompt.bin")
                }
            }
            $fontsExDir = "$MountDir\Windows\Boot\FONTS_EX"
            $isoFontDir = "$ExtractDir\efi\microsoft\boot\fonts"
            if ((Test-Path -LiteralPath $fontsExDir -PathType Container) -and (Test-Path -LiteralPath $isoFontDir -PathType Container)) {
                foreach ($f in @(Get-ChildItem -LiteralPath $fontsExDir -Filter "*_EX.ttf" -File -ErrorAction SilentlyContinue)) {
                    $dstName = $f.Name -replace '_EX\.ttf$', '.ttf'
                    [void](& $copyBootFile $f.FullName (Join-Path $isoFontDir $dstName))
                }
            }
            Write-StepOk "Synced UEFI CA 2023 boot files to ISO layout."
        } catch {
            Write-StepWarn "Could not sync UEFI CA 2023 boot files ($($_.Exception.Message)) - keeping original ISO boot files."
        }
    }
}

# ==============================================================================
# [12/15] Commit & Export install.wim
# ==============================================================================
Write-Phase 12 "Committing & compressing install image ($CompressionLabel)"

# Release large inventory snapshots before heavy WIM/ESD compression
$AllFeatures = $AvailableFeatures = $InstalledCapabilities = $AppxScan = $null
$PkgNames = $CbsBefore = $CbsAfter = $CbsBackupMap = $TargetPkgList = $null
$AfterCapabilities = $AfterAvailFeatures = $AfterAppx = $AfterPkgNames = $AfterSysApps = $regGroups = $null

$unmountRes = Dismount-WimWithRetry -DismPath $DismExe -MountPath $MountDir -MaxAttempts 3 -DelaySeconds 5
if (-not $unmountRes.Succeeded) {
    Write-StepErr "Failed to commit install.wim after 3 attempts (Code $($unmountRes.ExitCode))."
    Exit 1
}

$DestExt       = if ($CompressionChoice -eq '2') { "esd" } else { "wim" }
$CompressType  = if ($CompressionChoice -eq '2') { "recovery" } else { "max" }
$SourceFile    = "$ExtractDir\sources\install.$InstallSystem"
$OptimizedFile = "$ExtractDir\sources\install_optimized.$DestExt"

Write-StepSub "Exporting to install.$DestExt ($CompressType)..."
& $DismExe /Export-Image /SourceImageFile:"$SourceFile" /SourceIndex:$WimIndex /DestinationImageFile:"$OptimizedFile" /Compress:$CompressType /CheckIntegrity /Quiet | Out-Null
if (($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $OptimizedFile)) -and $CompressionChoice -eq '2') {
    Remove-Item -LiteralPath $OptimizedFile -Force -ErrorAction SilentlyContinue
    Write-StepWarn "ESD recovery compression failed (Code $LASTEXITCODE, often caused by <8 GB RAM) - falling back to WIM (max)..."
    $DestExt       = "wim"
    $CompressType  = "max"
    $OptimizedFile = "$ExtractDir\sources\install_optimized.wim"
    & $DismExe /Export-Image /SourceImageFile:"$SourceFile" /SourceIndex:$WimIndex /DestinationImageFile:"$OptimizedFile" /Compress:max /CheckIntegrity /Quiet | Out-Null
}
if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $OptimizedFile)) {
    Write-StepErr "Failed to export optimized image (Exit code: $LASTEXITCODE)."
    Exit 1
}

Remove-Item -LiteralPath $SourceFile -Force
Rename-Item -LiteralPath $OptimizedFile -NewName "install.$DestExt"
$InstallSystem = $DestExt
Write-StepOk "Exported optimized install.$DestExt."

# ==============================================================================
# [13/15] Patch & Compact boot.wim
# ==============================================================================
Write-Phase 13 "Patching & compacting boot.wim (Windows PE drivers & bypass)"

$NeedBootDrivers = $UseDriverInjection -and ($StagedBootDriverCount -gt 0) -and (Test-Path -LiteralPath $BootDriverFolder)
$NeedBootPatch   = $NeedBootDrivers -or ($UseHardwareBypass -and $IsWindows11)
if ($NeedBootPatch) {
    $BootSrc        = "$ExtractDir\sources\boot.wim"
    $BootImagesInfo = @(Get-WindowsImage -ImagePath $BootSrc -ErrorAction SilentlyContinue)
    $SetupBootIdx   = ($BootImagesInfo | Where-Object { $_.ImageName -like "*Setup*" } | Select-Object -Last 1).ImageIndex
    if (-not $SetupBootIdx) {
        $SetupBootIdx = if ($BootImagesInfo.Count -gt 0) { ($BootImagesInfo | Select-Object -Last 1).ImageIndex } else { 2 }
    }
    Ensure-HiveUnloaded "zSYSTEM"
    & $DismExe /Mount-Image /ImageFile:"$BootSrc" /Index:$SetupBootIdx /MountDir:"$MountDir" /Quiet | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-StepErr "Failed to mount boot.wim (Exit code: $LASTEXITCODE)."
        Exit 1
    }

    if ($NeedBootDrivers) {
        Write-StepSub "Injecting $StagedBootDriverCount boot-critical driver package(s) into Windows PE..."
        $bootDrvRes = Invoke-DismAddDrivers -DismPath $DismExe -ImageMountDir $MountDir -ScratchPath $ScratchDir -SourceFolder $BootDriverFolder -ForceUnsigned ([bool]$AllowUnsignedDrivers)
        if (-not $bootDrvRes.FallbackUsed) {
            Write-StepOk "Windows PE drivers injected."
        } else {
            Write-StepWarn "Windows PE bulk /Add-Driver exited with code $($bootDrvRes.ExitCode); per-INF fallback injected $($bootDrvRes.Added), skipped $($bootDrvRes.Failed)."
        }
    }

    if ($UseHardwareBypass -and $IsWindows11) {
        $peHiveRes = Invoke-WithOfflineHive -HiveName "zSYSTEM" -HivePath "$MountDir\Windows\System32\config\SYSTEM" -Body {
            Set-RegistryKeyValues 'HKLM\zSYSTEM\Setup\LabConfig' @{ BypassCPUCheck = 1; BypassRAMCheck = 1; BypassSecureBootCheck = 1; BypassStorageCheck = 1; BypassTPMCheck = 1 }
            Set-RegistryKeyValues 'HKLM\zSYSTEM\Setup\MoSetup' @{ AllowUpgradesWithUnsupportedTPMOrCPU = 1 }
        }
        if ($peHiveRes.Loaded) {
            Write-StepOk "Hardware bypass patched in Windows PE."
        } else {
            Write-StepWarn "Could not load Windows PE SYSTEM hive (Code $($peHiveRes.ExitCode)) - registry bypass skipped."
        }

        if ($CurBuild -gt 0 -and $CurBuild -lt 26100) {
            $AppraiserDll = "$ExtractDir\sources\appraiserres.dll"
            if (Test-Path -LiteralPath $AppraiserDll) {
                Clear-FileAttributes $AppraiserDll
                Clear-Content -LiteralPath $AppraiserDll -Force -ErrorAction SilentlyContinue
            }
        }
    }

    $bootCommit = Dismount-WimWithRetry -DismPath $DismExe -MountPath $MountDir -HivesToUnload @("zSYSTEM") -MaxAttempts 2 -DelaySeconds 3 -QuietRetry
    if (-not $bootCommit.Succeeded) {
        Write-StepErr "Failed to commit boot.wim (Exit code: $($bootCommit.ExitCode))."
        Exit 1
    }

    Write-StepSub "Compacting boot.wim (max compression)..."
    $BootOpt     = "$ExtractDir\sources\boot_optimized.wim"
    $BootIndexes = @($BootImagesInfo | ForEach-Object { $_.ImageIndex })
    if ($BootIndexes.Count -eq 0) { $BootIndexes = @(1, 2) }

    $BootExportOk = $true
    foreach ($idx in $BootIndexes) {
        $expArgs = New-Object System.Collections.Generic.List[string]
        $expArgs.AddRange([string[]]@("/Export-Image", "/SourceImageFile:$BootSrc", "/SourceIndex:$idx", "/DestinationImageFile:$BootOpt", "/Compress:max", "/CheckIntegrity", "/Quiet"))
        if ([int]$idx -eq [int]$SetupBootIdx) { $expArgs.Add("/Bootable") }
        & $DismExe @($expArgs.ToArray()) | Out-Null
        if ($LASTEXITCODE -ne 0) { $BootExportOk = $false; break }
    }
    if ($BootExportOk -and (Test-Path -LiteralPath $BootOpt)) {
        Remove-Item -LiteralPath $BootSrc -Force
        Rename-Item -LiteralPath $BootOpt -NewName "boot.wim"
        Write-StepOk "boot.wim compacted."
    } else {
        Remove-Item -LiteralPath $BootOpt -Force -ErrorAction SilentlyContinue
        Write-StepWarn "boot.wim re-export skipped - keeping committed boot.wim."
    }
} else {
    Write-StepInfo "No boot.wim changes needed for $OsFamily - skipped."
}

# ==============================================================================
# [14/15] ei.cfg, Unattend & $OEM$
# ==============================================================================
Write-Phase 14 "Generating ei.cfg, $OsFamily autounattend.xml & post-install bundle"

# Stop Setup from auto-picking the wrong edition from an OEM UEFI key
$EiCfgPath    = "$ExtractDir\sources\ei.cfg"
Clear-FileAttributes $EiCfgPath
$VlFlag       = if ($IsLTSC -or $CurEdition -like "*Enterprise*") { "1" } else { "0" }
$EiCfgContent = "[Channel]`r`n_Default`r`n[VL]`r`n$VlFlag`r`n"
[System.IO.File]::WriteAllText($EiCfgPath, $EiCfgContent, $script:Utf8NoBom)
Write-StepOk "Generated sources\ei.cfg (OEM BIOS key mismatch protection)."

$UnattendTemplate = @'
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
                <!--NAUTILUS_HIDELOCAL-->
            </OOBE>
            <!--NAUTILUS_USERACCOUNTS-->
            <FirstLogonCommands>
                <!--NAUTILUS_SECHEALTH-->
                <SynchronousCommand wcm:action="add">
                    <Order>__FALLBACK_ORDER__</Order>
                    <Description>Run Nautilus Post-Install fallback (for OEM BIOS key devices)</Description>
                    <CommandLine>cmd.exe /c if not exist "%SystemRoot%\Setup\Scripts\nautilus.done" if exist "%SystemRoot%\Setup\Scripts\SetupComplete.cmd" call "%SystemRoot%\Setup\Scripts\SetupComplete.cmd"</CommandLine>
                </SynchronousCommand>
            </FirstLogonCommands>
            <!--NAUTILUS_WIN11_SHELL-->
        </component>
    </settings>
    <settings pass="windowsPE">
        <component xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <DynamicUpdate>
                <WillShowUI>OnError</WillShowUI>
                <Enable>false</Enable>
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
                <!--NAUTILUS_PRODUCTKEY-->
            </UserData>
        </component>
    </settings>
</unattend>
'@

$SelectedXml = $UnattendTemplate
if ($IsWindows11) {
    $secHealthCmd = @'
<SynchronousCommand wcm:action="add">
                    <Order>1</Order>
                    <Description>Re-register Windows Security UI (SecHealthUI)</Description>
                    <CommandLine>powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$pkgs = Get-AppxPackage -AllUsers *SecHealthUI*; if ($pkgs) { $pkgs | Where-Object { $_.InstallLocation } | ForEach-Object { Add-AppxPackage -DisableDevelopmentMode -Register ($_.InstallLocation + '\AppXManifest.xml') -ErrorAction SilentlyContinue } } else { $appx = Get-ChildItem (Join-Path $env:SystemRoot 'System32\SecurityHealth') -Recurse -Filter '*SecHealthUI*' -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(appx|msix)' } | Select-Object -First 1; if ($appx) { Add-AppxPackage -Path $appx.FullName -ErrorAction SilentlyContinue } }; Start-Service SecurityHealthService -ErrorAction SilentlyContinue"</CommandLine>
                </SynchronousCommand>
'@
    $SelectedXml = $SelectedXml.Replace('<!--NAUTILUS_SECHEALTH-->', $secHealthCmd)
    $SelectedXml = $SelectedXml.Replace('__FALLBACK_ORDER__', '2')
    $SelectedXml = $SelectedXml.Replace('<!--NAUTILUS_WIN11_SHELL-->', '<ConfigureChatAutoInstall>false</ConfigureChatAutoInstall>')
} else {
    $SelectedXml = [regex]::Replace($SelectedXml, '(?m)^[ \t]*<!--NAUTILUS_(?:SECHEALTH|WIN11_SHELL)-->\r?\n?', '')
    $SelectedXml = $SelectedXml.Replace('__FALLBACK_ORDER__', '1')
}
$productKeyXml = if (-not [string]::IsNullOrWhiteSpace($DefaultInstallKey)) {
@"
<ProductKey>
                    <Key>$DefaultInstallKey</Key>
                    <WillShowUI>OnError</WillShowUI>
                </ProductKey>
"@
} else {
@"
<ProductKey>
                    <WillShowUI>OnError</WillShowUI>
                </ProductKey>
"@
}
$SelectedXml = $SelectedXml.Replace('<!--NAUTILUS_PRODUCTKEY-->', $productKeyXml)
if (-not [string]::IsNullOrWhiteSpace($LocalAccountName)) {
    $SafeLocalAccount = [System.Security.SecurityElement]::Escape($LocalAccountName)
    $userAccountsXml = @"
<UserAccounts>
                <LocalAccounts>
                    <LocalAccount wcm:action="add">
                        <Name>$SafeLocalAccount</Name>
                        <DisplayName>$SafeLocalAccount</DisplayName>
                        <Group>Administrators</Group>
                        <Password>
                            <Value></Value>
                            <PlainText>true</PlainText>
                        </Password>
                    </LocalAccount>
                </LocalAccounts>
            </UserAccounts>
"@
    $SelectedXml = $SelectedXml.Replace('<!--NAUTILUS_HIDELOCAL-->', '<HideLocalAccountScreen>true</HideLocalAccountScreen>')
    $SelectedXml = $SelectedXml.Replace('<!--NAUTILUS_USERACCOUNTS-->', $userAccountsXml)
} else {
    $SelectedXml = [regex]::Replace($SelectedXml, '(?m)^[ \t]*<!--NAUTILUS_HIDELOCAL-->\r?\n?', '')
    $SelectedXml = [regex]::Replace($SelectedXml, '(?m)^[ \t]*<!--NAUTILUS_USERACCOUNTS-->\r?\n?', '')
}
$UnattendPath = "$ExtractDir\autounattend.xml"
Clear-FileAttributes $UnattendPath
[System.IO.File]::WriteAllText($UnattendPath, $SelectedXml, $script:Utf8NoBom)
Write-StepOk "Generated autounattend.xml ($OsFamily profile)."

$NeedDisableReservedStorage = ($CurBuild -ge 18362)
$OemScriptsDir = Join-Path $ExtractDir 'sources\$OEM$\$$\Setup\Scripts'
$AssetCacheDir = Join-Path $IsoCacheDir "Assets"
New-Item -ItemType Directory -Force -Path $OemScriptsDir | Out-Null

$SetupCmdLines = New-Object System.Collections.Generic.List[string]
$SetupCmdLines.AddRange([string[]]@(
    '@echo off',
    'setlocal EnableDelayedExpansion',
    'title PastelPink Nautilus Post-Install',
    'cd /d "%~dp0"',
    'if exist "%~dp0nautilus.done" exit /b 0',
    'powercfg /h off >nul 2>&1'
))
if ($NeedDisableReservedStorage) {
    $SetupCmdLines.Add('dism.exe /Online /Set-ReservedStorageState /State:Disabled >nul 2>&1')
}

function Add-SetupCompleteInstaller([System.Collections.Generic.List[string]]$Lines, [string]$FileName, [string]$RunCmd, [int[]]$CleanExitCodes = @(0, 3010)) {
    $Lines.Add("if exist `"%~dp0$FileName`" (")
    $Lines.Add("    $RunCmd")
    foreach ($ec in $CleanExitCodes) {
        $Lines.Add("    if `"!errorlevel!`"==`"$ec`" del /f /q `"%~dp0$FileName`" >nul 2>&1")
    }
    $Lines.Add(")")
}

if ($UseVcRedist) {
    Write-StepSub "Downloading Visual C++ Redistributable (x64 & x86)..."
    $VcPackages = @(
        @{ Name = "vc_redist.x64.exe"; Url = "https://aka.ms/vs/17/release/vc_redist.x64.exe" },
        @{ Name = "vc_redist.x86.exe"; Url = "https://aka.ms/vs/17/release/vc_redist.x86.exe" }
    )
    foreach ($Vc in $VcPackages) {
        $VcDest = Join-Path $OemScriptsDir $Vc.Name
        if (Invoke-DownloadFileRobust -Url $Vc.Url -DestinationPath $VcDest -MinBytes 1MB -TimeoutSec 120 -CachePath (Join-Path $AssetCacheDir $Vc.Name) -CacheMaxDays 7) {
            Add-SetupCompleteInstaller $SetupCmdLines $Vc.Name "start /wait `"`" `"%~dp0$($Vc.Name)`" /install /quiet /norestart" @(0, 3010, 1638)
            Write-StepOk "Bundled $($Vc.Name)"
        } else {
            Write-StepWarn "Failed to download $($Vc.Name)"
        }
    }
}

if ($BrowserChoice -in @("1", "2", "3")) {
    $BrowserPkg = $null
    switch ($BrowserChoice) {
        "1" {
            $braveCache = Join-Path $AssetCacheDir "BraveBrowserStandaloneSetup.exe"
            $braveFi    = Get-Item -LiteralPath $braveCache -ErrorAction SilentlyContinue
            if ($braveFi -and $braveFi.Length -ge 20MB -and $braveFi.LastWriteTime -gt (Get-Date).AddDays(-7)) {
                $BrowserPkg = @{ Name = "BraveBrowserStandaloneSetup.exe"; Url = ""; Cmd = 'start /wait "" "%~dp0BraveBrowserStandaloneSetup.exe" /silent /install' }
            } else {
                try {
                    $Asset  = $null
                    $Latest = (Invoke-HttpText -Url "https://api.github.com/repos/brave/brave-browser/releases/latest" -UserAgent "NautilusBuilder" -TimeoutSec 30) | ConvertFrom-Json -ErrorAction Stop
                    $Asset  = $Latest.assets | Where-Object { $_.name -eq "BraveBrowserStandaloneSetup.exe" } | Select-Object -First 1

                    if (-not $Asset) {
                        $Rels  = (Invoke-HttpText -Url "https://api.github.com/repos/brave/brave-browser/releases?per_page=50" -UserAgent "NautilusBuilder" -TimeoutSec 30) | ConvertFrom-Json -ErrorAction Stop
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
                Cmd  = "start /wait `"`" msiexec.exe /i `"%~dp0ChromeStandalone64.msi`" /qn /norestart"
            }
        }
    }

    if ($BrowserPkg) {
        Write-StepSub "Bundling $BrowserLabel ($($BrowserPkg.Name))..."
        $BrowserDest  = Join-Path $OemScriptsDir $BrowserPkg.Name
        $BrowserCache = Join-Path $AssetCacheDir $BrowserPkg.Name
        if (Invoke-DownloadFileRobust -Url $BrowserPkg.Url -DestinationPath $BrowserDest -MinBytes 20MB -TimeoutSec 300 -CachePath $BrowserCache -CacheMaxDays 7) {
            $sizeMb = [Math]::Round((Get-Item -LiteralPath $BrowserDest).Length / 1MB, 1)
            Add-SetupCompleteInstaller $SetupCmdLines $BrowserPkg.Name $BrowserPkg.Cmd @(0, 3010)
            Write-StepOk "Bundled $($BrowserPkg.Name) ($sizeMb MB - 100% offline)"
        } else {
            Write-StepWarn "Failed to download ${BrowserLabel} or file looks incomplete - skipped."
        }
    }
}

$SetupCmdLines.AddRange([string[]]@('echo done>"%~dp0nautilus.done"', 'exit /b 0'))
$SetupCompletePath = Join-Path $OemScriptsDir "SetupComplete.cmd"
Clear-FileAttributes $SetupCompletePath
[System.IO.File]::WriteAllLines($SetupCompletePath, $SetupCmdLines.ToArray(), $script:Utf8NoBom)
Write-StepOk "SetupComplete.cmd staged in `$OEM`$ (with FirstLogon OEM-key fallback)."

# ==============================================================================
# [15/15] Trim, Pack ISO & Report
# ==============================================================================
Write-Phase 15 "Packaging bootable ISO & generating summary report"

$IsoTrimFolders = New-Object System.Collections.Generic.List[string]
$IsoTrimFolders.Add("$ExtractDir\support")
$IsoTrimFolders.Add("$ExtractDir\sources\migwiz")
if ($NetFx3Succeeded) {
    $IsoTrimFolders.Add("$ExtractDir\sources\sxs")
}
foreach ($Dir in $IsoTrimFolders) {
    if (Test-Path -LiteralPath $Dir) {
        Remove-Item -LiteralPath $Dir -Recurse -Force -ErrorAction SilentlyContinue
        Write-StepInfo "Trimmed ISO folder: $($Dir.Replace($ExtractDir, ''))"
    }
}

$OscdimgPath         = Get-OscdimgPath $IsoCacheDir
$MicrosoftUrl        = "https://msdl.microsoft.com/download/symbols/oscdimg.exe/3D44737265000/oscdimg.exe"
$OscdimgPinnedSha256 = "F5129F313ED7EB46F2677CF522E64264A225F226307ED0DDB52BB14C46E7CFDD"

if (-not $OscdimgPath) {
    New-Item -ItemType Directory -Force -Path $IsoCacheDir | Out-Null
    $OscdimgPath = Join-Path $IsoCacheDir "oscdimg.exe"
    Write-StepInfo "oscdimg.exe not found locally - fetching from Microsoft Symbol Server..."
    if (Invoke-DownloadFileRobust -Url $MicrosoftUrl -DestinationPath $OscdimgPath -MinBytes 32768 -TimeoutSec 60 -UserAgent "Microsoft-Symbol-Server/10.0.0.0") {
        if (-not (Test-OscdimgTrusted -Path $OscdimgPath -ExpectedSha256 $OscdimgPinnedSha256)) {
            Remove-Item -LiteralPath $OscdimgPath -Force -ErrorAction SilentlyContinue
            Write-StepErr "Downloaded oscdimg.exe failed signature/SHA256 check - removed."
            Exit 1
        }
        Write-StepOk "Downloaded and verified oscdimg.exe."
    } else {
        Write-StepErr "Could not download oscdimg.exe. Please install Windows ADK or check your connection."
        Exit 1
    }
} else {
    Write-StepInfo "Using oscdimg.exe at $OscdimgPath"
    if (-not (Test-OscdimgTrusted -Path $OscdimgPath -ExpectedSha256 $OscdimgPinnedSha256)) {
        Write-StepWarn "Local oscdimg.exe is unsigned and didn't match the pinned SHA256 - using it anyway."
    }
}

$FinalIsoDir = Split-Path -Path $FinalISO -Parent
if (-not [string]::IsNullOrWhiteSpace($FinalIsoDir) -and -not (Test-Path -LiteralPath $FinalIsoDir)) {
    New-Item -ItemType Directory -Force -Path $FinalIsoDir | Out-Null
}

$BiosBoot    = Join-Path $ExtractDir "boot\etfsboot.com"
$UefiBootRel = if (Test-Path -LiteralPath (Join-Path $ExtractDir "efi\microsoft\boot\efisys_noprompt.bin") -PathType Leaf) {
    "efi\microsoft\boot\efisys_noprompt.bin"
} else {
    "efi\microsoft\boot\efisys.bin"
}
$UefiBoot    = Join-Path $ExtractDir $UefiBootRel
$HasBiosBoot = Test-Path -LiteralPath $BiosBoot -PathType Leaf
$HasUefiBoot = Test-Path -LiteralPath $UefiBoot -PathType Leaf
$BootData    = if ($HasBiosBoot -and $HasUefiBoot) {
    "2#p0,e,bboot\etfsboot.com#pEF,e,b$UefiBootRel"
} elseif ($HasUefiBoot) {
    "1#pEF,e,b$UefiBootRel"
} elseif ($HasBiosBoot) {
    "1#p0,e,bboot\etfsboot.com"
} else {
    ""
}
if (-not $BootData) {
    Write-StepErr "Required ISO boot sector files (etfsboot.com / efisys.bin) are missing in '$ExtractDir'."
    Exit 1
}

if (Test-Path -LiteralPath $FinalISO -PathType Leaf) {
    Clear-FileAttributes $FinalISO
    Remove-Item -LiteralPath $FinalISO -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $FinalISO -PathType Leaf) {
        Write-StepErr "Existing output ISO '$FinalISO' is locked (mounted or in use by a VM). Close/unmount it and retry."
        Exit 1
    }
}

$IsoLabel = ("NAUTILUS_" + $(if ($IsWindows11) { "W11" } else { "W10" }) + $(if ($CurDisp) { "_$CurDisp" } else { "" })) -replace '[^A-Za-z0-9_]', ''
if ($IsoLabel.Length -gt 32) { $IsoLabel = $IsoLabel.Substring(0, 32) }

Add-TempDefenderExclusion $FinalISO
Write-StepSub "Building ISO image..."
$BuildArgs = "-m -o -u2 -udfver102 -l$IsoLabel -bootdata:$BootData `"$ExtractDir`" `"$FinalISO`""
$Proc        = Start-Process -FilePath $OscdimgPath -ArgumentList $BuildArgs -WorkingDirectory $ExtractDir -Wait -NoNewWindow -PassThru
$oscdimgExit = $Proc.ExitCode
$Proc.Dispose()

if ($oscdimgExit -eq 0 -and (Test-Path -LiteralPath $FinalISO)) {
    $FinalIsoBytes = (Get-Item -LiteralPath $FinalISO).Length
    $OrigGb        = [Math]::Round($OriginalIsoBytes / 1GB, 2)
    $FinalGb       = [Math]::Round($FinalIsoBytes / 1GB, 2)
    $DeltaGb       = [Math]::Round(($FinalIsoBytes - $OriginalIsoBytes) / 1GB, 2)
    $DeltaLabel    = if ($DeltaGb -le 0) { "Saved $([Math]::Abs($DeltaGb)) GB" } else { "+$DeltaGb GB" }
    $ReportDelta   = if ($DeltaGb -le 0) { "$DeltaGb GB" } else { "+$DeltaGb GB" }
    $Sha256Hash    = (Get-FileHash -LiteralPath $FinalISO -Algorithm SHA256).Hash.ToLowerInvariant()
    $IsoFileName   = Split-Path -Path $FinalISO -Leaf

    [System.IO.File]::WriteAllText("$FinalISO.sha256", "$Sha256Hash  $IsoFileName`r`n", [System.Text.Encoding]::ASCII)

    $WindowsReReportText = if ($WindowsReCompacted) {
        if ($WindowsReSavedMb -ge 0) { "Compacted (Saved $WindowsReSavedMb MB)" } else { "Drivers injected & compacted (+$([Math]::Abs($WindowsReSavedMb)) MB)" }
    } elseif ($UseCompactWindowsRE) {
        "Preserved (Already optimal/skipped)"
    } else {
        "Disabled (Untouched)"
    }

    $ReportLines = @(
        "====================================================",
        "  PastelPink Nautilus ($ScriptVersion) - Build Summary Report",
        "====================================================",
        "Build Date       : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
        "Builder Channel  : $script:ChannelName ($ScriptVersion)",
        "Target OS        : $OsVersionId",
        "Output ISO       : $FinalISO",
        "SHA256           : $Sha256Hash",
        "Original Size    : $OrigGb GB",
        "Final Size       : $FinalGb GB (Delta: $ReportDelta)",
        "Image Format     : $($InstallSystem.ToUpperInvariant())",
        "----------------------------------------------------",
        "Debloat Statistics:",
        "  - Provisioned AppX Removed   : $RemovedAppxCount ($BeforeAppxCount -> $AfterAppxCount)",
        "  - Optional Features Purged   : $PurgedFeatCount ($BeforeFeatCount -> $AfterFeatCount)",
        "  - Capabilities (FOD) Removed : $PurgedCapCount ($BeforeCapCount -> $AfterCapCount)",
        "  - CBS Packages Removed       : $CbsRemoved (Store count: $BeforeCbsCount -> $AfterCbsCount)",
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
    [System.IO.File]::WriteAllLines($ReportPath, [string[]]$ReportLines, $script:Utf8NoBom)

    if (-not $SkipInventory) {
        $InventoryOutDir = "$FinalISO.inventory"
        New-Item -ItemType Directory -Force -Path $InventoryOutDir | Out-Null
        foreach ($invFile in @(
            "packages-before.txt", "hidden-packages-before.txt", "capabilities-before.txt", "features-before.txt", "appx-before.txt",
            "packages-after.txt", "hidden-packages-after.txt", "capabilities-after.txt", "features-after.txt", "appx-after.txt", "systemapps-after.txt"
        )) {
            $invSrc = Join-Path $Workspace $invFile
            if (Test-Path -LiteralPath $invSrc -PathType Leaf) {
                Copy-Item -LiteralPath $invSrc -Destination (Join-Path $InventoryOutDir $invFile) -Force -ErrorAction SilentlyContinue
            }
        }
    }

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
    if (-not $SkipInventory) {
        Write-StepInfo "Lists  : $InventoryOutDir"
    }
} else {
    Write-StepErr "oscdimg failed (Exit code: $oscdimgExit). Extracted files preserved at: $ExtractDir"
    Exit 1
}

} finally {
    Ensure-HiveUnloaded $script:OfflineHives
    try { Set-Location -Path $env:SystemRoot } catch {}
    [GC]::Collect()
    [GC]::WaitForPendingFinalizers()
    $WorkspaceMountsClean = Clear-WorkspaceMounts -WorkspacePath $Workspace -DismPath $DismExe
    if ($script:IsoMountedByUs) {
        Dismount-DiskImage -ImagePath $IsoPath -ErrorAction SilentlyContinue | Out-Null
        $script:IsoMountedByUs = $false
    }
    $env:TEMP           = $OrigTemp
    $env:TMP            = $OrigTmp
    $ProgressPreference = $OrigProgress
    Set-ConsoleQuickEdit $true
    foreach ($exPath in $DefenderExclusions) {
        Remove-MpPreference -ExclusionPath "$exPath" -ErrorAction SilentlyContinue | Out-Null
    }
    if ($NautilusMutex) {
        if ($NautilusMutexHeld) {
            try { $NautilusMutex.ReleaseMutex() } catch {}
            $NautilusMutexHeld = $false
        }
        $NautilusMutex.Dispose()
    }
}

Write-Host ""
$ShouldDeleteWorkspace = Read-YesNo "Delete workspace '$Workspace'?" (-not [bool]$KeepWorkspace)
if ($ShouldDeleteWorkspace) {
    if (-not $WorkspaceMountsClean) {
        Write-StepWarn "Skipped workspace deletion (active WIM mount still present in '$Workspace')."
    } elseif (Test-Path -LiteralPath (Join-Path $Workspace $script:WorkspaceMarkerName)) {
        Remove-Item -LiteralPath $Workspace -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $Workspace) {
            attrib.exe -R -H -S "$Workspace\*.*" /S /D 2>$null | Out-Null
            Remove-Item -LiteralPath $Workspace -Recurse -Force -ErrorAction SilentlyContinue
        }
        if (-not (Test-Path -LiteralPath $Workspace)) {
            Write-StepOk "Workspace cleaned up."
        } else {
            Write-StepWarn "Could not completely remove '$Workspace' (some files may still be in use)."
        }
    } else {
        Write-StepWarn "Skipped workspace deletion (missing Nautilus marker in '$Workspace')."
    }
}

Write-Host ""

if (-not $script:IsAutoRun) {
    Write-Host ""
    Read-Host "Press Enter to exit"
}
