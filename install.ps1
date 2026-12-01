# ============================================================================
# Antigravity Agent Rules - One-Click Installer (install.ps1)
# ----------------------------------------------------------------------------
# Deploys the 5-layer governance rules, hooks, skills, and tone
# plugins into ~/.gemini.
#
# Key safety guarantees:
#   1. Pre-validates existing config.json and hooks.json BEFORE modifying any
#      files; aborts immediately on parse failure (no half-installed state).
#   2. Lists all existing files/directories that will be merged or overwritten
#      and prompts for 'y' confirmation (default: No). Use -Force to skip.
#   3. Merges GEMINI.md using <!-- antigravity-agent-rules:begin/end -->
#      markers and merges hooks.json by top-level keys (hard-gate,
#      read-loop-efficiency, read-loop-enforcement).
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Force
#   pwsh -NoProfile -File .\install.ps1 -WorkspacePath "D:\MyProject"
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -HookOnly
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -HookPlugin
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -HookOnly -HookPlugin
#
# -HookOnly installs only the PreToolUse/PostToolUse hook layer. GEMINI.md,
# rules, skills and tone plugins are left untouched.
# -HookPlugin deploys hooks as the native Antigravity plugin
# (~/.gemini/config/plugins/antigravity-hard-gate, requires Node.js >= 18) and
# removes duplicate hard-gate/read-loop keys from global config/hooks.json.
# ============================================================================

param(
    [string]$TargetHome = $env:USERPROFILE,
    [string]$WorkspacePath = "",
    [switch]$Force,
    [switch]$SkipHookVerify,
    [switch]$HookOnly,
    [switch]$HookPlugin
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($TargetHome)) {
    throw "TargetHome cannot be empty."
}

$RepoRoot    = Split-Path -Parent $MyInvocation.MyCommand.Path
$TargetHome  = [System.IO.Path]::GetFullPath($TargetHome)
$ForwardHome = ($TargetHome.TrimEnd('\', '/')) -replace '\\', '/'
$ForwardWs   = ""
if (-not [string]::IsNullOrWhiteSpace($WorkspacePath)) {
    $WorkspacePath = [System.IO.Path]::GetFullPath($WorkspacePath)
    $ForwardWs     = ($WorkspacePath.TrimEnd('\', '/')) -replace '\\', '/'
}

$GeminiDir   = Join-Path $TargetHome '.gemini'
$ConfigDir   = Join-Path $GeminiDir 'config'
$ScriptsDir  = Join-Path $ConfigDir 'scripts'
$PluginsDir  = Join-Path $ConfigDir 'plugins'
$GlobalSkillDir = Join-Path $ConfigDir 'skills'

$Utf8NoBom   = New-Object System.Text.UTF8Encoding($false)
$ManagedMarkerFile = '.antigravity-rules-managed'

function Ensure-Dir([string]$DirPath) {
    if (-not (Test-Path -LiteralPath $DirPath)) {
        New-Item -ItemType Directory -Path $DirPath -Force | Out-Null
    }
}

function Test-IsManagedDir([string]$DirPath) {
    if (-not (Test-Path -LiteralPath $DirPath)) {
        return $true
    }
    $markerPath = Join-Path $DirPath $ManagedMarkerFile
    return (Test-Path -LiteralPath $markerPath)
}

function Write-ManagedMarker([string]$DirPath) {
    Ensure-Dir $DirPath
    $markerPath = Join-Path $DirPath $ManagedMarkerFile
    $markerText = "Managed by antigravity-agent-rules. Do not remove this file if you want install/uninstall scripts to manage this directory.`r`n"
    [System.IO.File]::WriteAllText($markerPath, $markerText, $Utf8NoBom)
}

Write-Host "======================================================================"
Write-Host "Antigravity Agent Rules Installer"
Write-Host "  Source Repo : $RepoRoot"
Write-Host "  Target Home : $TargetHome ($ForwardHome)"
if (-not [string]::IsNullOrWhiteSpace($ForwardWs)) {
    Write-Host "  Workspace   : $WorkspacePath ($ForwardWs)"
}
if ($HookOnly -and $HookPlugin) {
    Write-Host "  Mode        : HOOK ONLY + PLUGIN (plugins/antigravity-hard-gate; global hooks.json deduplicated)"
} elseif ($HookPlugin) {
    Write-Host "  Mode        : FULL + HOOK PLUGIN (plugins/antigravity-hard-gate; global hooks.json deduplicated)"
} elseif ($HookOnly) {
    Write-Host "  Mode        : HOOK ONLY (hooks.json + scripts/; rules/skills/tone skipped)"
}
Write-Host "======================================================================"

if ($HookPlugin) {
    $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
    if ($null -eq $nodeCmd) {
        Write-Error "Node.js (>= 18) is required for -HookPlugin mode because antigravity-hard-gate runs pretool_guard.cjs via node. Install Node.js or re-run without -HookPlugin to use pretool_guard.ps1."
        exit 1
    }
}

# ----------------------------------------------------------------------------
# 0. Pre-parse config.json and hooks.json BEFORE touching any files
# ----------------------------------------------------------------------------
$ConfigJsonPath   = Join-Path $ConfigDir 'config.json'
$TargetHooksPath  = Join-Path $ConfigDir 'hooks.json'
$RepoHooksPath    = Join-Path $RepoRoot 'hooks\hooks.json'
$TargetGeminiPath = Join-Path $GeminiDir 'GEMINI.md'
$RepoGeminiPath   = Join-Path $RepoRoot 'global\GEMINI.md'

$cfgObj = $null
if (Test-Path -LiteralPath $ConfigJsonPath) {
    $rawCfg = [System.IO.File]::ReadAllText($ConfigJsonPath, $Utf8NoBom)
    if (-not [string]::IsNullOrWhiteSpace($rawCfg)) {
        try {
            $cfgObj = $rawCfg | ConvertFrom-Json
        } catch {
            Write-Error "Failed to parse existing config.json at '$ConfigJsonPath': $($_.Exception.Message). Please fix syntax/remove comments first. Aborting with no changes."
            exit 1
        }
    }
}

$existingHooksObj = $null
if (Test-Path -LiteralPath $TargetHooksPath) {
    $rawHooks = [System.IO.File]::ReadAllText($TargetHooksPath, $Utf8NoBom)
    if (-not [string]::IsNullOrWhiteSpace($rawHooks)) {
        try {
            $existingHooksObj = $rawHooks | ConvertFrom-Json
        } catch {
            Write-Error "Failed to parse existing hooks.json at '$TargetHooksPath': $($_.Exception.Message). Please fix syntax/remove comments first. Aborting with no changes."
            exit 1
        }
    }
}

$repoHooksRaw = [System.IO.File]::ReadAllText($RepoHooksPath, $Utf8NoBom)
$repoHooksObj = $repoHooksRaw | ConvertFrom-Json

# ----------------------------------------------------------------------------
# 1. Inspect existing targets and ask for user confirmation ('y')
# ----------------------------------------------------------------------------
$HookTopKeys = @('hard-gate', 'read-loop-efficiency', 'read-loop-enforcement')
$HasGlobalHookOverlap = $false
if ($null -ne $existingHooksObj) {
    foreach ($hk in $HookTopKeys) {
        if ($null -ne $existingHooksObj.PSObject.Properties[$hk]) {
            $HasGlobalHookOverlap = $true
            break
        }
    }
}

$ManagedTargets = @()
if ($HookPlugin) {
    if (-not $HookOnly) {
        $ManagedTargets += @{ Rel = 'GEMINI.md';                                Mode = 'MERGE (marker block)';     IsDir = $false }
    }
    if ($HasGlobalHookOverlap) {
        $ManagedTargets += @{ Rel = 'config\hooks.json';                        Mode = 'DEDUP (remove old hook keys)'; IsDir = $false }
    }
    $ManagedTargets += @{ Rel = 'config\config.json';                           Mode = $(if ($HookOnly) { 'MERGE (enable antigravity-hard-gate)' } else { 'MERGE (enable 6 plugins)' }); IsDir = $false }
    $ManagedTargets += @{ Rel = 'config\plugins\antigravity-hard-gate';         Mode = 'OVERWRITE (managed)';      IsDir = $true }
    if (-not $HookOnly) {
        $ManagedTargets += @(
            @{ Rel = 'config\plugins\antigravity-core-rules';                   Mode = 'OVERWRITE (managed)';      IsDir = $true },
            @{ Rel = 'config\plugins\search-routing';                           Mode = 'OVERWRITE (managed)';      IsDir = $true },
            @{ Rel = 'config\plugins\docx-delivery';                            Mode = 'OVERWRITE (managed)';      IsDir = $true },
            @{ Rel = 'config\plugins\lieflat-less-ai-tone';                     Mode = 'OVERWRITE (managed)';      IsDir = $true },
            @{ Rel = 'config\plugins\humanizer-zh';                             Mode = 'OVERWRITE (managed)';      IsDir = $true },
            @{ Rel = 'config\skills\client-maintenance';                        Mode = 'OVERWRITE (managed)';      IsDir = $true },
            @{ Rel = 'config\skills\chinese-novelist';                          Mode = 'OVERWRITE (managed)';      IsDir = $true }
        )
    }
} else {
    $ManagedTargets = @(
        @{ Rel = 'GEMINI.md';                                 Mode = 'MERGE (marker block)';      IsDir = $false },
        @{ Rel = 'config\hooks.json';                         Mode = 'MERGE (top-level keys)';    IsDir = $false },
        @{ Rel = 'config\config.json';                        Mode = 'MERGE (enable 5 plugins)';  IsDir = $false },
        @{ Rel = 'config\scripts\pretool_guard.ps1';          Mode = 'OVERWRITE';                 IsDir = $false },
        @{ Rel = 'config\scripts\pretool_guard.cjs';          Mode = 'OVERWRITE';                 IsDir = $false },
        @{ Rel = 'config\scripts\read_loop_guard.cjs';        Mode = 'OVERWRITE';                 IsDir = $false },
        @{ Rel = 'config\scripts\read_loop_settings.json';    Mode = 'OVERWRITE';                 IsDir = $false },
        @{ Rel = 'config\scripts\test-cases.txt';             Mode = 'OVERWRITE';                 IsDir = $false },
        @{ Rel = 'config\scripts\verify-hook.py';             Mode = 'OVERWRITE';                 IsDir = $false },
        @{ Rel = 'config\plugins\antigravity-core-rules';     Mode = 'OVERWRITE (managed)';       IsDir = $true },
        @{ Rel = 'config\plugins\search-routing';             Mode = 'OVERWRITE (managed)';       IsDir = $true },
        @{ Rel = 'config\plugins\docx-delivery';              Mode = 'OVERWRITE (managed)';       IsDir = $true },
        @{ Rel = 'config\plugins\lieflat-less-ai-tone';       Mode = 'OVERWRITE (managed)';       IsDir = $true },
        @{ Rel = 'config\plugins\humanizer-zh';               Mode = 'OVERWRITE (managed)';       IsDir = $true },
        @{ Rel = 'config\skills\client-maintenance';          Mode = 'OVERWRITE (managed)';       IsDir = $true },
        @{ Rel = 'config\skills\chinese-novelist';            Mode = 'OVERWRITE (managed)';       IsDir = $true }
    )
    if ($HookOnly) {
        $ManagedTargets = @($ManagedTargets | Where-Object { $_.Rel -like 'config\hooks.json' -or $_.Rel -like 'config\scripts\*' })
    }
}

$ExistingItems    = @()
$SkippedUnmanaged = @()
foreach ($item in $ManagedTargets) {
    $full = Join-Path $GeminiDir $item.Rel
    if (Test-Path -LiteralPath $full) {
        if ($item.IsDir -and $item.Rel -ne 'config\plugins\antigravity-core-rules' -and (-not (Test-IsManagedDir $full))) {
            $SkippedUnmanaged += [PSCustomObject]@{
                Rel  = $item.Rel
                Full = $full
                Mode = 'SKIP (unmanaged)'
            }
        } else {
            $ExistingItems += [PSCustomObject]@{
                Rel  = $item.Rel
                Full = $full
                Mode = $item.Mode
            }
        }
    }
}

$LegacyAnyiRel  = 'config\plugins\anyi-global-rules'
$LegacyAnyiFull = Join-Path $GeminiDir $LegacyAnyiRel
if ((-not $HookOnly) -and (Test-Path -LiteralPath $LegacyAnyiFull)) {
    $ExistingItems += [PSCustomObject]@{
        Rel  = $LegacyAnyiRel
        Full = $LegacyAnyiFull
        Mode = 'MIGRATE -> config\plugins\antigravity-core-rules'
    }
}

$LegacySkillRels = @(
    'antigravity\skills\client-maintenance',
    'antigravity\skills\chinese-novelist'
)
$LegacyManagedSkills = @()
if (-not $HookOnly) {
    foreach ($lsRel in $LegacySkillRels) {
        $lsFull = Join-Path $GeminiDir $lsRel
        if ((Test-Path -LiteralPath $lsFull) -and (Test-IsManagedDir $lsFull)) {
            $newRel = $lsRel -replace '^antigravity\\', 'config\'
            $ExistingItems += [PSCustomObject]@{
                Rel  = $lsRel
                Full = $lsFull
                Mode = ('MIGRATE -> ' + $newRel)
            }
            $LegacyManagedSkills += [PSCustomObject]@{
                Rel  = $lsRel
                Full = $lsFull
                New  = (Join-Path $GeminiDir $newRel)
            }
        }
    }
}

if ($ExistingItems.Count -gt 0) {
    Write-Host ""
    Write-Host "The following existing files/directories in '$GeminiDir' will be modified:"
    foreach ($ex in $ExistingItems) {
        Write-Host ("  [{0}] {1}" -f $ex.Mode, $ex.Full)
    }
} else {
    Write-Host ""
    Write-Host "No existing target files found in '$GeminiDir' (clean install)."
}

if ($SkippedUnmanaged.Count -gt 0) {
    Write-Host ""
    Write-Host "The following existing directories do NOT have '$ManagedMarkerFile' and will be SKIPPED (preserving user/upstream files):"
    foreach ($sk in $SkippedUnmanaged) {
        Write-Host ("  [{0}] {1}" -f $sk.Mode, $sk.Full)
    }
}

if (-not $Force) {
    Write-Host ""
    $ans = Read-Host "Proceed with installation? [y/N]"
    if ($ans -notmatch '^[yY]([eE][sS])?$') {
        Write-Host "Aborted by user. No files were modified."
        exit 0
    }
}

# ----------------------------------------------------------------------------
# 2. Backup existing files into ~/.gemini/backup_antigravity_rules_<timestamp>
# ----------------------------------------------------------------------------
$stamp     = (Get-Date).ToString('yyyyMMdd_HHmmss')
$backupDir = Join-Path $GeminiDir ("backup_antigravity_rules_" + $stamp)
Ensure-Dir $backupDir

foreach ($ex in $ExistingItems) {
    $dst = Join-Path $backupDir $ex.Rel
    Ensure-Dir (Split-Path -Parent $dst)
    Copy-Item -LiteralPath $ex.Full -Destination $dst -Recurse -Force
}

$manifestObj = [ordered]@{
    timestamp        = $stamp
    targetHome       = $TargetHome
    workspacePath    = $WorkspacePath
    mode             = $(if ($HookOnly) { 'hook-only' } else { 'full' })
    hookMode         = $(if ($HookPlugin) { 'plugin' } else { 'global' })
    preExisting      = @($ExistingItems | ForEach-Object { $_.Rel })
    skippedUnmanaged = @($SkippedUnmanaged | ForEach-Object { $_.Rel })
}
$manifestJson = $manifestObj | ConvertTo-Json -Depth 5
[System.IO.File]::WriteAllText((Join-Path $backupDir 'manifest.json'), ($manifestJson + "`r`n"), $Utf8NoBom)
Write-Host "[1/5] Created backup snapshot ($($ExistingItems.Count) pre-existing item(s)): $backupDir"

# ----------------------------------------------------------------------------
# Helper functions for file deployment with placeholder replacement
# ----------------------------------------------------------------------------
function Format-MarkdownContent([string]$RawText) {
    $out = $RawText.Replace('<YOUR_PATH>', $ForwardHome)
    if (-not [string]::IsNullOrWhiteSpace($ForwardWs)) {
        $out = $out.Replace('<YOUR_PROJECT_PATH>', $ForwardWs)
    }
    return $out
}

function Copy-WithPlaceholderReplacement([string]$SrcFile, [string]$DstFile) {
    Ensure-Dir (Split-Path -Parent $DstFile)
    $ext = [System.IO.Path]::GetExtension($SrcFile).ToLowerInvariant()
    if ($ext -eq '.md') {
        $content = [System.IO.File]::ReadAllText($SrcFile, $Utf8NoBom)
        $content = Format-MarkdownContent $content
        [System.IO.File]::WriteAllText($DstFile, $content, $Utf8NoBom)
    } else {
        Copy-Item -LiteralPath $SrcFile -Destination $DstFile -Force
    }
}

function Copy-TreeWithReplacement([string]$SrcDir, [string]$DstDir) {
    Ensure-Dir $DstDir
    $items = Get-ChildItem -LiteralPath $SrcDir -Force
    foreach ($item in $items) {
        $targetPath = Join-Path $DstDir $item.Name
        if ($item.PSIsContainer) {
            Copy-TreeWithReplacement -SrcDir $item.FullName -DstDir $targetPath
        } else {
            Copy-WithPlaceholderReplacement -SrcFile $item.FullName -DstFile $targetPath
        }
    }
}

# ----------------------------------------------------------------------------
# 3. Deploy Layer 1: hooks/ -> plugin mode OR global hooks.json + scripts/
# ----------------------------------------------------------------------------
Ensure-Dir $ConfigDir
if ($HookPlugin) {
    $HookPluginDst = Join-Path $PluginsDir 'antigravity-hard-gate'
    if (Test-IsManagedDir $HookPluginDst) {
        Copy-TreeWithReplacement `
            -SrcDir (Join-Path $RepoRoot 'plugins\antigravity-hard-gate') `
            -DstDir $HookPluginDst
        Write-ManagedMarker $HookPluginDst
    } else {
        Write-Host "  [SKIP (unmanaged)] $HookPluginDst"
    }

    if ($HasGlobalHookOverlap -and ($null -ne $existingHooksObj)) {
        foreach ($hk in $HookTopKeys) {
            if ($null -ne $existingHooksObj.PSObject.Properties[$hk]) {
                $existingHooksObj.PSObject.Properties.Remove($hk)
            }
        }
        $hooksOut = $existingHooksObj | ConvertTo-Json -Depth 20
        [System.IO.File]::WriteAllText($TargetHooksPath, ($hooksOut + "`r`n"), $Utf8NoBom)
        Write-Host "  [DEDUP] Removed migrated hook keys ($($HookTopKeys -join ', ')) from global: $TargetHooksPath"
    }
    Write-Host "[2/5] Deployed native hook plugin: $HookPluginDst"
} else {
    if ($null -eq $existingHooksObj) {
        $mergedHooksObj = New-Object PSObject
    } else {
        $mergedHooksObj = $existingHooksObj
    }
    foreach ($hk in $HookTopKeys) {
        $val = $repoHooksObj.$hk
        if ($null -eq $mergedHooksObj.PSObject.Properties[$hk]) {
            $mergedHooksObj | Add-Member -MemberType NoteProperty -Name $hk -Value $val
        } else {
            $mergedHooksObj.$hk = $val
        }
    }
    $hooksOut = $mergedHooksObj | ConvertTo-Json -Depth 20
    [System.IO.File]::WriteAllText($TargetHooksPath, ($hooksOut + "`r`n"), $Utf8NoBom)

    Copy-TreeWithReplacement `
        -SrcDir (Join-Path $RepoRoot 'hooks\scripts') `
        -DstDir $ScriptsDir

    Write-Host "[2/5] Merged hooks.json (top-level keys) & deployed scripts/."
    $existingHookPlugin = Join-Path $PluginsDir 'antigravity-hard-gate'
    if (Test-Path -LiteralPath $existingHookPlugin) {
        Write-Host "  [WARNING] Detected '$existingHookPlugin' alongside global hooks.json. Disable the plugin or re-run with -HookPlugin to avoid running hard-gate twice."
    }
}

$SkippedUnmanagedPlugins = @(
    $SkippedUnmanaged |
    Where-Object { $_.Rel -like 'config\plugins\*' } |
    ForEach-Object { Split-Path -Leaf $_.Rel }
)

if ($HookOnly) {
    if ($HookPlugin) {
        if ($SkippedUnmanagedPlugins -contains 'antigravity-hard-gate') {
            Write-Host "[3-5/5] Skipped (-HookOnly): unmanaged antigravity-hard-gate preserved; config.json untouched."
        } else {
            if ($null -eq $cfgObj) {
                $cfgObj = New-Object PSObject
            }
            if ($null -eq $cfgObj.PSObject.Properties['plugins']) {
                $cfgObj | Add-Member -MemberType NoteProperty -Name 'plugins' -Value (New-Object PSObject)
            }
            if ($null -eq $cfgObj.plugins.PSObject.Properties['antigravity-hard-gate']) {
                $pEntry = New-Object PSObject
                $pEntry | Add-Member -MemberType NoteProperty -Name 'enabled' -Value $true
                $cfgObj.plugins | Add-Member -MemberType NoteProperty -Name 'antigravity-hard-gate' -Value $pEntry
            } else {
                $cfgObj.plugins.'antigravity-hard-gate'.enabled = $true
            }
            $jsonOut = $cfgObj | ConvertTo-Json -Depth 20
            [System.IO.File]::WriteAllText($ConfigJsonPath, ($jsonOut + "`r`n"), $Utf8NoBom)
            Write-Host "[3-4/5] Skipped (-HookOnly): GEMINI.md, rules/, skills/, tone/ untouched."
            Write-Host "[5/5] Enabled antigravity-hard-gate plugin in: $ConfigJsonPath"
        }
    } else {
        Write-Host "[3-5/5] Skipped (-HookOnly): GEMINI.md, config.json, rules/, skills/, tone/ untouched."
    }
} else {

# ----------------------------------------------------------------------------
# 4. Deploy Layer 2 & 3: merge GEMINI.md & deploy global/ + rules/
# ----------------------------------------------------------------------------
Ensure-Dir $GeminiDir
$BeginMarker = '<!-- antigravity-agent-rules:begin -->'
$EndMarker   = '<!-- antigravity-agent-rules:end -->'

$repoGeminiRaw = [System.IO.File]::ReadAllText($RepoGeminiPath, $Utf8NoBom)
$repoGeminiFmt = (Format-MarkdownContent $repoGeminiRaw).TrimEnd("`r", "`n")
$wrappedBlock  = $BeginMarker + "`r`n" + $repoGeminiFmt + "`r`n" + $EndMarker

if (Test-Path -LiteralPath $TargetGeminiPath) {
    $existingGemini = [System.IO.File]::ReadAllText($TargetGeminiPath, $Utf8NoBom)
    $idxBegin = $existingGemini.IndexOf($BeginMarker, [System.StringComparison]::Ordinal)
    $idxEnd   = $existingGemini.IndexOf($EndMarker, [System.StringComparison]::Ordinal)
    if ($idxBegin -ge 0 -and $idxEnd -gt $idxBegin) {
        $before = $existingGemini.Substring(0, $idxBegin)
        $after  = $existingGemini.Substring($idxEnd + $EndMarker.Length)
        $finalGemini = $before + $wrappedBlock + $after
    } elseif ([string]::IsNullOrWhiteSpace($existingGemini)) {
        $finalGemini = $wrappedBlock + "`r`n"
    } else {
        $finalGemini = $existingGemini.TrimEnd("`r", "`n") + "`r`n`r`n" + $wrappedBlock + "`r`n"
    }
} else {
    $finalGemini = $wrappedBlock + "`r`n"
}
[System.IO.File]::WriteAllText($TargetGeminiPath, $finalGemini, $Utf8NoBom)

$CorePluginDir = Join-Path $PluginsDir 'antigravity-core-rules'
Copy-WithPlaceholderReplacement `
    -SrcFile (Join-Path $RepoRoot 'global\plugin.json') `
    -DstFile (Join-Path $CorePluginDir 'plugin.json')
Copy-WithPlaceholderReplacement `
    -SrcFile (Join-Path $RepoRoot 'global\AGENTS.md') `
    -DstFile (Join-Path $CorePluginDir 'rules\AGENTS.md')

$CoreRuleFiles = @(
    'BACKGROUND-RESOURCES.md',
    'IMPLEMENTATION.md',
    'LONG-TASKS.md',
    'RELEASE-PACKAGING.md',
    'RULE-MAINTENANCE.md',
    'WINDOWS-RELEASE.md'
)
foreach ($rf in $CoreRuleFiles) {
    Copy-WithPlaceholderReplacement `
        -SrcFile (Join-Path (Join-Path $RepoRoot 'rules') $rf) `
        -DstFile (Join-Path (Join-Path $CorePluginDir 'rules') $rf)
}

# Remove retired always_on rule THINKING-VISIBILITY.md (replaced by native UI
# status bar/steps and conflicted with LONG-TASKS.md no-per-tool-narration rule)
$LegacyThinkingVis = Join-Path $CorePluginDir 'rules\THINKING-VISIBILITY.md'
if (Test-Path -LiteralPath $LegacyThinkingVis) {
    Remove-Item -LiteralPath $LegacyThinkingVis -Force
    Write-Host "  [MIGRATED] Removed retired always_on rule '$LegacyThinkingVis'"
}
Write-ManagedMarker $CorePluginDir

# Migrate legacy anyi-global-rules directory if present
if (Test-Path -LiteralPath $LegacyAnyiFull) {
    Remove-Item -LiteralPath $LegacyAnyiFull -Recurse -Force
    Write-Host "  [MIGRATED] Removed legacy plugin directory '$LegacyAnyiFull' -> '$CorePluginDir'"
}

$SearchPluginDir = Join-Path $PluginsDir 'search-routing'
$SearchPluginManaged = Test-IsManagedDir $SearchPluginDir
if ($SearchPluginManaged) {
    Copy-WithPlaceholderReplacement `
        -SrcFile (Join-Path $RepoRoot 'rules\search-routing.plugin.json') `
        -DstFile (Join-Path $SearchPluginDir 'plugin.json')
    Copy-WithPlaceholderReplacement `
        -SrcFile (Join-Path $RepoRoot 'rules\SEARCH-ROUTING.md') `
        -DstFile (Join-Path $SearchPluginDir 'rules\SEARCH-ROUTING.md')
    Write-ManagedMarker $SearchPluginDir
} else {
    Write-Host "  [SKIP (unmanaged)] $SearchPluginDir"
}

Write-Host "[3/5] Merged GEMINI.md & deployed Layer 2 (global/) + Layer 3 (rules/)."

# ----------------------------------------------------------------------------
# 5. Deploy Layer 4 & 5: skills/ and tone/ (retire legacy plugin agents/)
# ----------------------------------------------------------------------------
$CoreSkills = @('task-intake', 'safe-network-diagnostics', 'multi-agent-orchestrator', 'read-only-verify')
foreach ($sk in $CoreSkills) {
    Copy-TreeWithReplacement `
        -SrcDir (Join-Path (Join-Path $RepoRoot 'skills') $sk) `
        -DstDir (Join-Path (Join-Path $CorePluginDir 'skills') $sk)
}

# Remove retired plugin agent flash-verifier.md (migrated to read-only-verify Skill
# to avoid 4x custom/plugin-agent quota billing per upstream #1890)
$LegacyPluginAgentsDir = Join-Path $CorePluginDir 'agents'
$LegacyFlashVerifier   = Join-Path $LegacyPluginAgentsDir 'flash-verifier.md'
if (Test-Path -LiteralPath $LegacyFlashVerifier) {
    Remove-Item -LiteralPath $LegacyFlashVerifier -Force
    Write-Host "  [MIGRATED] Removed retired plugin agent '$LegacyFlashVerifier' -> skills/read-only-verify/SKILL.md"
    if (Test-Path -LiteralPath $LegacyPluginAgentsDir) {
        $remainingAgents = @(Get-ChildItem -LiteralPath $LegacyPluginAgentsDir -Force -ErrorAction SilentlyContinue)
        if ($remainingAgents.Count -eq 0) {
            Remove-Item -LiteralPath $LegacyPluginAgentsDir -Force
        }
    }
}

if ($SearchPluginManaged) {
    Copy-TreeWithReplacement `
        -SrcDir (Join-Path $RepoRoot 'skills\research-routing') `
        -DstDir (Join-Path $SearchPluginDir 'skills\research-routing')
}

$OptionalPlugins = @(
    @{ Name = 'docx-delivery';        Src = (Join-Path $RepoRoot 'skills\docx-delivery') },
    @{ Name = 'lieflat-less-ai-tone'; Src = (Join-Path $RepoRoot 'tone\lieflat-less-ai-tone') },
    @{ Name = 'humanizer-zh';         Src = (Join-Path $RepoRoot 'tone\humanizer-zh') }
)
foreach ($op in $OptionalPlugins) {
    $opDst = Join-Path $PluginsDir $op.Name
    if (Test-IsManagedDir $opDst) {
        Copy-TreeWithReplacement -SrcDir $op.Src -DstDir $opDst
        Write-ManagedMarker $opDst
    } else {
        Write-Host "  [SKIP (unmanaged)] $opDst"
    }
}

$StandaloneSkills = @('client-maintenance', 'chinese-novelist')
foreach ($ssk in $StandaloneSkills) {
    $sskDst = Join-Path $GlobalSkillDir $ssk
    if (Test-IsManagedDir $sskDst) {
        Copy-TreeWithReplacement `
            -SrcDir (Join-Path (Join-Path $RepoRoot 'skills') $ssk) `
            -DstDir $sskDst
        Write-ManagedMarker $sskDst
    } else {
        Write-Host "  [SKIP (unmanaged)] $sskDst"
    }
    if (-not [string]::IsNullOrWhiteSpace($WorkspacePath)) {
        $wsSkillDir = Join-Path (Join-Path (Join-Path $WorkspacePath '.agents') 'skills') $ssk
        if (Test-IsManagedDir $wsSkillDir) {
            Copy-TreeWithReplacement `
                -SrcDir (Join-Path (Join-Path $RepoRoot 'skills') $ssk) `
                -DstDir $wsSkillDir
            Write-ManagedMarker $wsSkillDir
        } else {
            Write-Host "  [SKIP (unmanaged)] $wsSkillDir"
        }
    }
}

foreach ($lms in $LegacyManagedSkills) {
    if (Test-Path -LiteralPath $lms.Full) {
        Remove-Item -LiteralPath $lms.Full -Recurse -Force
        Write-Host ("  [MIGRATED] Removed legacy skill directory '{0}' -> '{1}'" -f $lms.Full, $lms.New)
    }
}

Write-Host "[4/5] Deployed Layer 4 (skills/) & Layer 5 (tone/)."

# ----------------------------------------------------------------------------
# 6. Enable plugins in ~/.gemini/config/config.json (migrate legacy key)
# ----------------------------------------------------------------------------
$PluginNames = @(
    'antigravity-core-rules',
    'search-routing',
    'docx-delivery',
    'lieflat-less-ai-tone',
    'humanizer-zh'
)
if ($HookPlugin) {
    $PluginNames += 'antigravity-hard-gate'
}

if ($null -eq $cfgObj) {
    $cfgObj = New-Object PSObject
}
if ($null -eq $cfgObj.PSObject.Properties['plugins']) {
    $cfgObj | Add-Member -MemberType NoteProperty -Name 'plugins' -Value (New-Object PSObject)
}
if ($null -ne $cfgObj.plugins.PSObject.Properties['anyi-global-rules']) {
    $cfgObj.plugins.PSObject.Properties.Remove('anyi-global-rules')
}
$EnabledCount = 0
foreach ($pName in $PluginNames) {
    if ($SkippedUnmanagedPlugins -contains $pName) {
        continue
    }
    if ($null -eq $cfgObj.plugins.PSObject.Properties[$pName]) {
        $pEntry = New-Object PSObject
        $pEntry | Add-Member -MemberType NoteProperty -Name 'enabled' -Value $true
        $cfgObj.plugins | Add-Member -MemberType NoteProperty -Name $pName -Value $pEntry
    } else {
        $cfgObj.plugins.$pName.enabled = $true
    }
    $EnabledCount++
}

$jsonOut = $cfgObj | ConvertTo-Json -Depth 20
[System.IO.File]::WriteAllText($ConfigJsonPath, ($jsonOut + "`r`n"), $Utf8NoBom)
Write-Host "[5/5] Enabled $EnabledCount managed plugin(s) in: $ConfigJsonPath"
}

# ----------------------------------------------------------------------------
# Optional: Run verify-hook.py self-test
# ----------------------------------------------------------------------------
if (-not $SkipHookVerify) {
    $pyCmd = Get-Command python -ErrorAction SilentlyContinue
    if ($HookPlugin) {
        $verifyScript = Join-Path $RepoRoot 'hooks\scripts\verify-hook.py'
        $tmpLogDir    = Join-Path $RepoRoot 'hooks\scripts'
    } else {
        $verifyScript = Join-Path $ScriptsDir 'verify-hook.py'
        $tmpLogDir    = $ScriptsDir
    }
    if ($null -ne $pyCmd -and (Test-Path -LiteralPath $verifyScript)) {
        Write-Host ""
        if ($HookPlugin) {
            Write-Host "Running PreToolUse hook self-test (verify-hook.py --guard node)..."
            & python $verifyScript --guard node
        } else {
            Write-Host "Running PreToolUse hook self-test (verify-hook.py)..."
            & python $verifyScript
        }
        if ($LASTEXITCODE -ne 0) {
            throw "verify-hook.py failed with exit code $LASTEXITCODE"
        }
        $tmpLog = Join-Path $tmpLogDir 'hook_log.jsonl'
        if (Test-Path -LiteralPath $tmpLog) {
            Remove-Item -LiteralPath $tmpLog -Force -ErrorAction SilentlyContinue
        }
    }
}

Write-Host ""
if ($HookOnly -and $HookPlugin) {
    Write-Host "SUCCESS: Antigravity Hard Gate plugin installed (hook-only plugin mode)."
} elseif ($HookPlugin) {
    Write-Host "SUCCESS: Antigravity Agent Rules + Hard Gate plugin installed and verified."
} elseif ($HookOnly) {
    Write-Host "SUCCESS: Antigravity Agent Rules hook layer installed (hook-only mode)."
} else {
    Write-Host "SUCCESS: Antigravity Agent Rules installed and verified."
}
