[CmdletBinding()]
param(
    [switch]$CheckOnly,
    [switch]$PrepareOnly,
    [switch]$Restore,
    [switch]$Force,
    [switch]$NoRelaunch,
    [switch]$SkipRemoteCheck,
    [switch]$AllowLocalBuild,
    [int]$DelaySeconds = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Ensure UTF-8 console output on Windows PowerShell 5.1
try {
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $OutputEncoding = [System.Text.UTF8Encoding]::new($false)
} catch {}

$BaseDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoDir   = Join-Path $BaseDir 'repo'
$CacheDir  = Join-Path $BaseDir 'cache'
$LogDir    = Join-Path $BaseDir 'logs'
$LogFile   = Join-Path $LogDir  'update.log'
$StateFile = Join-Path $BaseDir 'state.json'
$GitHubRepo = 'antigravity-cn-community/Antigravity-Chinese-Localization'

New-Item -ItemType Directory -Force -Path $CacheDir, $LogDir | Out-Null

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('INFO', 'OK', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )
    $ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $line = "[$ts] [$Level] $Message"
    Add-Content -Path $LogFile -Value $line -Encoding UTF8
    $color = switch ($Level) {
        'OK'    { 'Green' }
        'WARN'  { 'Yellow' }
        'ERROR' { 'Red' }
        default { 'Cyan' }
    }
    Write-Host $line -ForegroundColor $color
}

function Get-NodePath {
    $cmd = Get-Command node -ErrorAction SilentlyContinue
    if (-not $cmd) {
        throw '未找到 node 命令，请先安装 Node.js (>= 18.18.0)。'
    }
    return $cmd.Source
}

function Get-AsarVersion {
    param([string]$AsarFile)
    $node = Get-NodePath
    $script = "const { readAsarPackageVersion } = require(process.argv[1]); console.log(readAsarPackageVersion(process.argv[2]) || '');"
    $asarVerJs = Join-Path $RepoDir 'asar-version.js'
    $ver = & $node -e $script $asarVerJs $AsarFile 2>$null
    if ($LASTEXITCODE -ne 0) { return '' }
    return ($ver | Out-String).Trim()
}

function Test-AsarLocalized {
    param([string]$AsarFile)
    $node = Get-NodePath
    $script = "const { isLocalizedAsar } = require(process.argv[1]); console.log(isLocalizedAsar(process.argv[2]) ? 'true' : 'false');"
    $autoRestoreJs = Join-Path $RepoDir 'auto-restore.js'
    $res = & $node -e $script $autoRestoreJs $AsarFile 2>$null
    return (($res | Out-String).Trim() -eq 'true')
}

function Get-ClientStatus {
    $node = Get-NodePath
    $localizeJs = Join-Path $RepoDir 'localize.js'
    if (-not (Test-Path $localizeJs)) {
        throw "未找到汉化仓库脚本: $localizeJs"
    }
    $oldErrPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $raw = & $node $localizeJs --check-status 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $oldErrPref
    }
    if ($code -ne 0) {
        throw "检查客户端状态失败: $($raw -join "`n")"
    }
    return ($raw -join "`n") | ConvertFrom-Json
}

function Get-SavedState {
    if (Test-Path $StateFile) {
        try {
            return (Get-Content -Path $StateFile -Raw -Encoding UTF8) | ConvertFrom-Json
        } catch {
            return $null
        }
    }
    return $null
}

function Save-State {
    param([hashtable]$Data)
    $json = $Data | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText($StateFile, $json, [System.Text.UTF8Encoding]::new($false))
}

function Update-LocalRepo {
    if ($SkipRemoteCheck) {
        Write-Log '已跳过远程仓库同步 (-SkipRemoteCheck)。' 'INFO'
        return
    }
    $git = Get-Command git -ErrorAction SilentlyContinue
    if (-not $git) {
        Write-Log '未检测到 git，跳过本地仓库更新。' 'WARN'
        return
    }
    if (-not (Test-Path (Join-Path $RepoDir '.git'))) {
        Write-Log "正在克隆汉化仓库 $GitHubRepo ..." 'INFO'
        $oldErrPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & git clone --depth 1 "https://github.com/$GitHubRepo.git" $RepoDir 2>$null | Out-Null
            $cloneCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $oldErrPref
        }
        if ($cloneCode -ne 0) {
            throw "克隆汉化仓库 $GitHubRepo 失败 (退出码 $cloneCode)，请检查网络连接或 Git 配置。"
        }
        return
    }
    Write-Log '正在同步 GitHub 汉化仓库最新代码...' 'INFO'
    $oldErrPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & git -C $RepoDir pull --ff-only 2>&1 | Out-Null
    $pullCode = $LASTEXITCODE
    if ($pullCode -ne 0) {
        Write-Log 'git pull --ff-only 未直接快进，尝试 fetch 并对齐 origin/main...' 'WARN'
        & git -C $RepoDir fetch --depth 1 origin main 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            & git -C $RepoDir reset --hard origin/main 2>&1 | Out-Null
        } else {
            Write-Log '无法连接 GitHub 同步仓库，将使用本地现有文件继续。' 'WARN'
        }
    }
    $ErrorActionPreference = $oldErrPref
}

function Get-GitHubReleases {
    if ($SkipRemoteCheck) { return @() }
    $gh = Get-Command gh -ErrorAction SilentlyContinue
    if ($gh) {
        $oldErrPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $raw = & gh api "repos/$GitHubRepo/releases?per_page=15" 2>$null
        $code = $LASTEXITCODE
        $ErrorActionPreference = $oldErrPref
        if ($code -eq 0 -and $raw) {
            try {
                $parsed = ($raw -join "`n") | ConvertFrom-Json
                return @($parsed)
            } catch {}
        }
    }
    try {
        $resp = Invoke-RestMethod -Uri "https://api.github.com/repos/$GitHubRepo/releases?per_page=15" -Headers @{ 'User-Agent' = 'Antigravity-Zh-Updater' } -TimeoutSec 15
        return @($resp)
    } catch {
        Write-Log "拉取 GitHub Releases 列表失败: $($_.Exception.Message)" 'WARN'
        return @()
    }
}

function Find-MatchingRelease {
    param(
        [array]$Releases,
        [string]$AppVersion
    )
    if (-not $Releases -or $Releases.Count -eq 0 -or -not $AppVersion) { return $null }
    $escaped = [regex]::Escape($AppVersion.Trim().TrimStart('v', 'V'))
    $pattern = "^[vV]?$escaped(\.\d+)?$"
    foreach ($rel in $Releases) {
        if ($rel.draft) { continue }
        if ($rel.tag_name -match $pattern) {
            $hasAsar = @($rel.assets | Where-Object { $_.name -eq 'app.asar' -or $_.name -eq 'app.asar.ready' }).Count -gt 0
            if ($hasAsar) { return $rel }
        }
    }
    return $null
}

function Parse-Sha256Sums {
    param([string]$SumsFile)
    $map = @{}
    if (-not (Test-Path $SumsFile)) { return $map }
    foreach ($line in (Get-Content -Path $SumsFile -Encoding UTF8)) {
        $trimmed = $line.Trim()
        if ($trimmed -match '^([a-fA-F0-9]{64})\s+\*?(.+)$') {
            $hash = $Matches[1].ToLowerInvariant()
            $name = $Matches[2].Trim()
            $map[$name] = $hash
        }
    }
    return $map
}

function Download-ReleasePatch {
    param([object]$Release)
    $tag = [string]$Release.tag_name
    $safeTag = $tag -replace '[^A-Za-z0-9._-]', '_'
    $targetDir = Join-Path $CacheDir $safeTag
    New-Item -ItemType Directory -Force -Path $targetDir | Out-Null

    $asarAsset = $Release.assets | Where-Object { $_.name -eq 'app.asar' } | Select-Object -First 1
    if (-not $asarAsset) {
        $asarAsset = $Release.assets | Where-Object { $_.name -eq 'app.asar.ready' } | Select-Object -First 1
    }
    if (-not $asarAsset) {
        throw "Release $tag 中未找到 app.asar 或 app.asar.ready 附件。"
    }
    $sumsAsset = $Release.assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' } | Select-Object -First 1

    $localAsar = Join-Path $targetDir $asarAsset.name
    $localSums = Join-Path $targetDir 'SHA256SUMS.txt'

    $expectedHash = ''
    if ($sumsAsset) {
        if (-not (Test-Path $localSums)) {
            Write-Log "正在下载校验文件 SHA256SUMS.txt ($tag)..." 'INFO'
            Invoke-WebRequest -Uri $sumsAsset.browser_download_url -OutFile $localSums -UseBasicParsing -TimeoutSec 30
        }
        $sumsMap = Parse-Sha256Sums -SumsFile $localSums
        if ($sumsMap.ContainsKey($asarAsset.name)) {
            $expectedHash = $sumsMap[$asarAsset.name]
        }
    }

    $needDownload = $true
    if (Test-Path $localAsar) {
        $currentHash = (Get-FileHash -Path $localAsar -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($expectedHash -and $currentHash -eq $expectedHash) {
            Write-Log "命中本地缓存且 SHA-256 校验通过: $localAsar" 'OK'
            $needDownload = $false
        } elseif (-not $expectedHash -and (Get-Item $localAsar).Length -eq $asarAsset.size) {
            Write-Log "命中本地缓存 (大小一致): $localAsar" 'OK'
            $needDownload = $false
        }
    }

    if ($needDownload) {
        $tmpDownload = "$localAsar.downloading"
        Write-Log "正在下载 Release $tag 的 $($asarAsset.name) ($([math]::Round($asarAsset.size / 1MB, 2)) MB)..." 'INFO'
        try {
            Invoke-WebRequest -Uri $asarAsset.browser_download_url -OutFile $tmpDownload -UseBasicParsing -TimeoutSec 180
            $dlHash = (Get-FileHash -Path $tmpDownload -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($expectedHash -and $dlHash -ne $expectedHash) {
                Remove-Item -Force -Path $tmpDownload -ErrorAction SilentlyContinue
                throw "SHA-256 校验失败! 期望: $expectedHash，实际: $dlHash"
            }
            Move-Item -Force -Path $tmpDownload -Destination $localAsar
            Write-Log "下载完成并通过 SHA-256 校验 ($dlHash)。" 'OK'
        } catch {
            Remove-Item -Force -Path $tmpDownload -ErrorAction SilentlyContinue
            throw
        }
    }

    $finalHash = (Get-FileHash -Path $localAsar -Algorithm SHA256).Hash.ToLowerInvariant()
    return [PSCustomObject]@{
        Source     = 'github-release'
        Tag        = $tag
        Path       = $localAsar
        Sha256     = $finalHash
        Version    = (Get-AsarVersion -AsarFile $localAsar)
    }
}

function Stop-AntigravityProcesses {
    $allNames = @('Antigravity', 'language_server')
    $running = Get-Process -Name $allNames -ErrorAction SilentlyContinue
    if (-not $running) {
        Write-Log 'Antigravity 当前未运行。' 'INFO'
        return
    }
    Write-Log '正在关闭运行中的 Antigravity 进程...' 'INFO'
    # Try graceful close first for GUI windows
    foreach ($p in $running) {
        try { $null = $p.CloseMainWindow() } catch {}
    }
    Start-Sleep -Seconds 2

    # In Windows PowerShell 5.1, native command stderr + 2>&1 throws under ErrorActionPreference=Stop
    $oldErrPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        foreach ($img in @('Antigravity.exe', 'language_server.exe')) {
            & taskkill.exe /F /T /IM $img 2>$null | Out-Null
        }
        Stop-Process -Name 'Antigravity' -Force -ErrorAction SilentlyContinue
        Stop-Process -Name 'language_server' -Force -ErrorAction SilentlyContinue
    } finally {
        $ErrorActionPreference = $oldErrPref
    }

    $deadline = (Get-Date).AddSeconds(15)
    while ((Get-Date) -lt $deadline) {
        $stillMain = Get-Process -Name 'Antigravity' -ErrorAction SilentlyContinue
        if (-not $stillMain) {
            Start-Sleep -Milliseconds 800
            Write-Log 'Antigravity 主进程已彻底退出。' 'OK'
            return
        }
        $oldErrPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            Stop-Process -Name 'Antigravity' -Force -ErrorAction SilentlyContinue
        } finally {
            $ErrorActionPreference = $oldErrPref
        }
        Start-Sleep -Milliseconds 500
    }
    throw '等待 Antigravity 主进程退出超时，请手动关闭后重试。'
}

function Ensure-OriginalBackup {
    param(
        [string]$ResourcesDir,
        [string]$AsarPath,
        [string]$AppVersion
    )
    if (Test-AsarLocalized -AsarFile $AsarPath) {
        Write-Log '当前 app.asar 已是汉化版本，保留已有原版备份不变。' 'INFO'
        return
    }
    $bakPath = Join-Path $ResourcesDir 'app.asar.bak'
    $needBackup = $true
    if (Test-Path $bakPath) {
        $bakLocalized = Test-AsarLocalized -AsarFile $bakPath
        $bakVer = Get-AsarVersion -AsarFile $bakPath
        if (-not $bakLocalized -and $bakVer -eq $AppVersion) {
            $origHash = (Get-FileHash -Path $AsarPath -Algorithm SHA256).Hash
            $bakHash  = (Get-FileHash -Path $bakPath  -Algorithm SHA256).Hash
            if ($origHash -eq $bakHash) {
                Write-Log "原版备份 app.asar.bak (v$bakVer) 已存在且哈希一致，跳过重复备份。" 'OK'
                $needBackup = $false
            }
        } elseif (-not $bakLocalized -and $bakVer) {
            $safeVer = $bakVer -replace '[^A-Za-z0-9._-]', '_'
            $archiveName = "app.asar.bak.$safeVer.$((Get-Date).ToString('yyyyMMddHHmmss'))"
            Copy-Item -Path $bakPath -Destination (Join-Path $ResourcesDir $archiveName) -Force
            Write-Log "已归档旧版本原版备份: $archiveName" 'INFO'
        }
    }
    if ($needBackup) {
        $stageBak = Join-Path $ResourcesDir ".app.asar.bak.$(Get-Random).stage"
        Copy-Item -Path $AsarPath -Destination $stageBak -Force
        $h1 = (Get-FileHash -Path $AsarPath -Algorithm SHA256).Hash
        $h2 = (Get-FileHash -Path $stageBak -Algorithm SHA256).Hash
        if ($h1 -ne $h2) {
            Remove-Item -Force -Path $stageBak -ErrorAction SilentlyContinue
            throw '原版备份 SHA-256 校验不一致，已中止操作。'
        }
        Move-Item -Force -Path $stageBak -Destination $bakPath
        Write-Log "已创建纯净原版备份: $bakPath (v$AppVersion, SHA256=$h1)" 'OK'
    }
}

function Install-AsarAtomic {
    param(
        [string]$SourceAsar,
        [string]$TargetAsar,
        [string]$ExpectedSha256,
        [string]$ExpectedVersion
    )
    $resourcesDir = Split-Path -Parent $TargetAsar
    $stagePath = Join-Path $resourcesDir ".app.asar.apply.$(Get-Random).stage"
    try {
        Copy-Item -Path $SourceAsar -Destination $stagePath -Force
        $stageHash = (Get-FileHash -Path $stagePath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($ExpectedSha256 -and $stageHash -ne $ExpectedSha256.ToLowerInvariant()) {
            throw "暂存文件 SHA-256 校验失败: 期望 $ExpectedSha256，实际 $stageHash"
        }
        $stageVer = Get-AsarVersion -AsarFile $stagePath
        if ($ExpectedVersion -and $stageVer -ne $ExpectedVersion) {
            throw "暂存文件版本不匹配: 期望 v$ExpectedVersion，实际 v$stageVer"
        }
        # Retry replace briefly in case AV/OS holds file handle for a moment
        $replaced = $false
        for ($i = 0; $i -lt 10; $i++) {
            try {
                Move-Item -Force -Path $stagePath -Destination $TargetAsar
                $replaced = $true
                break
            } catch {
                Start-Sleep -Milliseconds 600
            }
        }
        if (-not $replaced) {
            throw '无法覆盖 resources\app.asar（文件可能仍被占用）。'
        }
    } catch {
        Remove-Item -Force -Path $stagePath -ErrorAction SilentlyContinue
        throw
    }
}

function Start-AntigravityApp {
    param([string]$AppDir)
    if ($NoRelaunch) {
        Write-Log '已按参数跳过自动重启 (-NoRelaunch)。' 'INFO'
        return
    }
    $exePath = Join-Path $AppDir 'Antigravity.exe'
    if (Test-Path $exePath) {
        Write-Log "正在重新启动 Antigravity: $exePath" 'INFO'
        Start-Process -FilePath $exePath -WorkingDirectory $AppDir
    } else {
        Write-Log "未找到主程序 $exePath，请手动启动 Antigravity。" 'WARN'
    }
}

# ==================== 主流程 ====================
try {
    Write-Log '========== Antigravity 中文汉化自动检测与更新 ==========' 'INFO'

    $repoSynced = $false
    if (-not (Test-Path (Join-Path $RepoDir 'localize.js'))) {
        Update-LocalRepo
        $repoSynced = $true
    }

    $info = Get-ClientStatus
    $status = $info.status
    if (-not $status.isInstalled) {
        throw '未检测到本地安装的 Antigravity 客户端。'
    }

    $appDir       = [string]$status.appDir
    $resourcesDir = [string]$status.resourcesDir
    $asarPath     = [string]$status.asarPath
    $backupPath   = [string]$status.backupPath
    $appVersion   = [string]$status.appVersion
    $isLocalized  = [bool]$status.isLocalized

    Write-Log "客户端目录: $appDir" 'INFO'
    Write-Log "客户端版本: v$appVersion | 当前汉化状态: $(if ($isLocalized) { '已汉化' } else { '英文原版' }) | 原版备份: $(if ($status.hasBackup) { '存在' } else { '无' })" 'INFO'

    # ----- 还原英文原版模式 -----
    if ($Restore) {
        if (-not (Test-Path $backupPath)) {
            throw "未找到原版备份文件: $backupPath"
        }
        if (Test-AsarLocalized -AsarFile $backupPath) {
            throw "备份文件 $backupPath 已被汉化污染，拒绝还原。"
        }
        $bakVer = Get-AsarVersion -AsarFile $backupPath
        if ($bakVer -ne $appVersion) {
            throw "备份版本 (v$bakVer) 与当前客户端版本 (v$appVersion) 不一致，为防白屏已阻止还原。"
        }
        $bakHash = (Get-FileHash -Path $backupPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($DelaySeconds -gt 0) {
            Write-Log "将在 $DelaySeconds 秒后关闭 Antigravity 并还原英文原版..." 'INFO'
            Start-Sleep -Seconds $DelaySeconds
        }
        Stop-AntigravityProcesses
        Install-AsarAtomic -SourceAsar $backupPath -TargetAsar $asarPath -ExpectedSha256 $bakHash -ExpectedVersion $appVersion
        if (Test-Path $StateFile) { Remove-Item -Force -Path $StateFile -ErrorAction SilentlyContinue }
        Write-Log "已成功还原 Antigravity v$appVersion 为官方英文原版！" 'OK'
        Start-AntigravityApp -AppDir $appDir
        exit 0
    }

    # ----- 同步远程信息 -----
    if (-not $repoSynced) {
        Update-LocalRepo
    }
    $releases = Get-GitHubReleases
    $matchedRelease = Find-MatchingRelease -Releases $releases -AppVersion $appVersion
    $savedState = Get-SavedState

    $latestReleaseTag = if ($releases -and $releases.Count -gt 0) { [string]$releases[0].tag_name } else { '未知' }
    if ($matchedRelease) {
        Write-Log "发现匹配当前版本 (v$appVersion) 的 GitHub Release: $($matchedRelease.tag_name) (发布于 $($matchedRelease.published_at))" 'OK'
    } else {
        Write-Log "GitHub Releases 中暂未找到匹配 v$appVersion 的预制补丁 (最新 Release: $latestReleaseTag)。" 'WARN'
    }

    # 仅检查模式
    if ($CheckOnly) {
        $readyPath = Join-Path $RepoDir 'app.asar.ready'
        $readyVer = if (Test-Path $readyPath) { Get-AsarVersion -AsarFile $readyPath } else { '' }
        Write-Log "本地仓库 app.asar.ready 版本: $(if ($readyVer) { "v$readyVer" } else { '无' })" 'INFO'
        if ($savedState) {
            Write-Log "上次应用记录: $($savedState.patchTag) (v$($savedState.appVersion), $($savedState.appliedAt))" 'INFO'
        }
        exit 0
    }

    # 判断是否需要更新
    $needPatch = (-not $isLocalized) -or $Force
    if (-not $needPatch -and $matchedRelease -and $savedState) {
        if ($savedState.patchTag -ne $matchedRelease.tag_name) {
            Write-Log "检测到同版本更新补丁: $($savedState.patchTag) -> $($matchedRelease.tag_name)，准备升级汉化补丁..." 'INFO'
            $needPatch = $true
        }
    }

    if (-not $needPatch) {
        Write-Log "当前 Antigravity v$appVersion 已完成汉化且为最新匹配补丁，无需重复操作（如需强制覆盖请加 -Force）。" 'OK'
        exit 0
    }

    # 选择补丁来源（严格版本门禁）
    $patch = $null
    if ($matchedRelease) {
        try {
            $patch = Download-ReleasePatch -Release $matchedRelease
        } catch {
            Write-Log "下载 Release 补丁失败 ($($_.Exception.Message))，尝试检查本地仓库 app.asar.ready..." 'WARN'
        }
    }

    if (-not $patch) {
        # Check verified local Release cache (e.g. offline / -SkipRemoteCheck)
        $escapedVer = [regex]::Escape($appVersion.Trim().TrimStart('v', 'V'))
        $tagPattern = "^[vV]?$escapedVer(\.\d+)?$"
        $cachedDirs = Get-ChildItem -Path $CacheDir -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match $tagPattern } |
            Sort-Object Name -Descending
        foreach ($dir in $cachedDirs) {
            $candAsar = Join-Path $dir.FullName 'app.asar'
            if (-not (Test-Path $candAsar)) {
                $candAsar = Join-Path $dir.FullName 'app.asar.ready'
            }
            if (Test-Path $candAsar) {
                $candVer = Get-AsarVersion -AsarFile $candAsar
                if ($candVer -eq $appVersion) {
                    $candHash = (Get-FileHash -Path $candAsar -Algorithm SHA256).Hash.ToLowerInvariant()
                    $sumsPath = Join-Path $dir.FullName 'SHA256SUMS.txt'
                    $sumsMap = Parse-Sha256Sums -SumsFile $sumsPath
                    $candName = Split-Path -Leaf $candAsar
                    if ($sumsMap.ContainsKey($candName) -and $sumsMap[$candName] -ne $candHash) {
                        Write-Log "缓存文件校验不匹配，已跳过: $candAsar" 'WARN'
                        continue
                    }
                    $patch = [PSCustomObject]@{
                        Source  = 'local-release-cache'
                        Tag     = $dir.Name
                        Path    = $candAsar
                        Sha256  = $candHash
                        Version = $candVer
                    }
                    Write-Log "命中已校验的本地 Release 缓存: $($dir.Name) (v$candVer)。" 'OK'
                    break
                }
            }
        }
    }

    if (-not $patch) {
        $readyPath = Join-Path $RepoDir 'app.asar.ready'
        if (Test-Path $readyPath) {
            $readyVer = Get-AsarVersion -AsarFile $readyPath
            if ($readyVer -eq $appVersion) {
                $readyHash = (Get-FileHash -Path $readyPath -Algorithm SHA256).Hash.ToLowerInvariant()
                $patch = [PSCustomObject]@{
                    Source  = 'repo-ready'
                    Tag     = "main-v$readyVer"
                    Path    = $readyPath
                    Sha256  = $readyHash
                    Version = $readyVer
                }
                Write-Log "使用本地仓库匹配的 app.asar.ready (v$readyVer)。" 'OK'
            }
        }
    }

    if (-not $patch) {
        if ($AllowLocalBuild) {
            Write-Log "未找到 v$appVersion 预制补丁，已启用 -AllowLocalBuild，尝试基于最新源码本地重新解包注入..." 'WARN'
            Ensure-OriginalBackup -ResourcesDir $resourcesDir -AsarPath $asarPath -AppVersion $appVersion
            if ($DelaySeconds -gt 0) {
                Write-Log "将在 $DelaySeconds 秒后关闭 Antigravity 并开始本地构建..." 'INFO'
                Start-Sleep -Seconds $DelaySeconds
            }
            Stop-AntigravityProcesses
            Push-Location $RepoDir
            try {
                & (Get-NodePath) localize.js --now
                if ($LASTEXITCODE -ne 0) {
                    throw "本地构建汉化失败 (退出码 $LASTEXITCODE)。"
                }
            } finally {
                Pop-Location
            }
            $newHash = (Get-FileHash -Path $asarPath -Algorithm SHA256).Hash.ToLowerInvariant()
            Save-State @{
                appVersion  = $appVersion
                patchTag    = "local-build-v$appVersion"
                patchSource = 'local-build'
                patchSha256 = $newHash
                appliedAt   = (Get-Date).ToString('o')
            }
            Write-Log "本地源码构建并应用汉化成功 (v$appVersion)！" 'OK'
            Start-AntigravityApp -AppDir $appDir
            exit 0
        }

        Write-Log "未找到适配 Antigravity v$appVersion 的官方预制汉化包（当前最新 Release: $latestReleaseTag）。" 'WARN'
        Write-Log '为防止版本不匹配导致白屏，已安全中止，未修改任何客户端文件。' 'WARN'
        Write-Log '请等待社区发布新版 Release 后再次运行，或手动加参数 -AllowLocalBuild 尝试源码本地构建。' 'INFO'
        exit 2
    }

    # 最终版本门禁校验
    if ($patch.Version -ne $appVersion) {
        throw "版本校验门禁拦截: 补丁内部版本 (v$($patch.Version)) 与本机客户端版本 (v$appVersion) 不一致！"
    }

    # 在关闭客户端前先安全备份原版 app.asar（只读复制，不冲突）
    Ensure-OriginalBackup -ResourcesDir $resourcesDir -AsarPath $asarPath -AppVersion $appVersion

    if ($PrepareOnly) {
        Write-Log "预备检查完成 (-PrepareOnly)：已校验补丁 $($patch.Tag) (v$($patch.Version)) 并确认原版备份就绪，未关闭客户端。" 'OK'
        exit 0
    }

    if ($DelaySeconds -gt 0) {
        Write-Log "将在 $DelaySeconds 秒后关闭 Antigravity、应用 $($patch.Tag) 汉化补丁并自动重启..." 'INFO'
        Start-Sleep -Seconds $DelaySeconds
    }

    Stop-AntigravityProcesses

    try {
        Install-AsarAtomic -SourceAsar $patch.Path -TargetAsar $asarPath -ExpectedSha256 $patch.Sha256 -ExpectedVersion $appVersion
    } catch {
        Write-Log "替换 app.asar 失败: $($_.Exception.Message)，尝试从原版备份自动回滚..." 'ERROR'
        if (Test-Path $backupPath) {
            try {
                Copy-Item -Path $backupPath -Destination $asarPath -Force
                Write-Log '已自动回滚至原版 app.asar。' 'WARN'
            } catch {
                Write-Log "自动回滚失败: $($_.Exception.Message)" 'ERROR'
            }
        }
        throw
    }

    Save-State @{
        appVersion  = $appVersion
        patchTag    = $patch.Tag
        patchSource = $patch.Source
        patchSha256 = $patch.Sha256
        appliedAt   = (Get-Date).ToString('o')
    }

    Write-Log "汉化应用成功！版本: v$appVersion | 补丁: $($patch.Tag) | 来源: $($patch.Source)" 'OK'
    Start-AntigravityApp -AppDir $appDir
    exit 0
} catch {
    Write-Log "执行出错: $($_.Exception.Message)" 'ERROR'
    exit 1
}
