# Antigravity 中文汉化一键自动更新工具 (`antigravity-zh-updater`)

面向 Windows 平台的 Google Antigravity 桌面客户端一键汉化、版本校验与自动更新脚本。  
底层汉化补丁与版本检测工具来自开源社区项目 [antigravity-cn-community/Antigravity-Chinese-Localization](https://github.com/antigravity-cn-community/Antigravity-Chinese-Localization)（MIT 协议）。

## 核心特性

- **更新后一键恢复汉化**：每次 Antigravity 自动更新恢复为英文后，双击 `一键更新汉化.bat` 即可自动完成版本检测、补丁拉取与重新汉化。
- **严格防白屏版本门禁**：同时核对本机客户端版本号、GitHub Release 标签以及补丁 `app.asar` 内部 `package.json` 版本；若社区尚未发布新版本补丁，自动安全中止，不覆盖任何客户端文件。
- **SHA-256 强校验与本地缓存**：自动下载并核对 Release 附带的 `SHA256SUMS.txt`，已校验补丁缓存在 `cache/` 目录中，支持离线复用。
- **纯净原版备份与失败回滚**：替换前自动备份官方未汉化的 `resources\app.asar` 为 `app.asar.bak`（升级大版本时自动归档旧版备份）；原子替换失败时自动回滚。
- **一键无损还原**：提供 `还原英文原版.bat`，校验备份版本一致后一键恢复官方英文界面。

## 环境要求

- Windows 10 / 11（内置 Windows PowerShell 5.1 即可运行，无需 PowerShell 7）
- [Git](https://git-scm.com/)
- [Node.js](https://nodejs.org/) >= 18.18.0
- 可选：[GitHub CLI (`gh`)](https://cli.github.com/)（若已登录将优先通过 `gh api` 查询 Releases，避免未认证 API 限流）

## 快速开始

```powershell
git clone https://github.com/Subwoofer91/antigravity-zh-updater.git
cd antigravity-zh-updater
```

首次运行直接双击 **`一键更新汉化.bat`**，脚本会自动克隆上游汉化仓库至 `repo/`、下载并校验匹配本机 Antigravity 版本的汉化补丁、备份原版 `app.asar`，然后自动关闭并重启 Antigravity 生效。

## 脚本与文件说明

| 文件 | 用途 |
| :--- | :--- |
| `一键更新汉化.bat` | 日常双击入口：检测客户端版本、自动拉取最新匹配汉化补丁并重启生效 |
| `检查汉化状态.bat` | 只读检查当前客户端版本、汉化状态与远端匹配补丁，不修改任何文件 |
| `还原英文原版.bat` | 校验原版备份后，一键无损恢复官方英文界面 |
| `Update-AntigravityZh.ps1` | 核心 PowerShell 脚本（详见下方参数说明） |

### 命令行高级参数

```powershell
# 仅检查本机版本、汉化状态与远端匹配 Release
powershell -NoProfile -ExecutionPolicy Bypass -File .\Update-AntigravityZh.ps1 -CheckOnly

# 仅预下载校验补丁并创建原版备份，不关闭当前客户端
powershell -NoProfile -ExecutionPolicy Bypass -File .\Update-AntigravityZh.ps1 -PrepareOnly

# 即使已汉化也强制重新应用当前最新匹配补丁
powershell -NoProfile -ExecutionPolicy Bypass -File .\Update-AntigravityZh.ps1 -Force

# 当官方刚发布新版本、社区尚未发布预制 Release 时，拉取最新源码尝试本地重新打包注入
powershell -NoProfile -ExecutionPolicy Bypass -File .\Update-AntigravityZh.ps1 -AllowLocalBuild

# 离线模式（跳过 GitHub 同步与联网查询，使用本地 cache/ 或 repo/）
powershell -NoProfile -ExecutionPolicy Bypass -File .\Update-AntigravityZh.ps1 -SkipRemoteCheck

# 应用完成后不自动重新启动 Antigravity
powershell -NoProfile -ExecutionPolicy Bypass -File .\Update-AntigravityZh.ps1 -NoRelaunch

# 一键还原官方英文原版
powershell -NoProfile -ExecutionPolicy Bypass -File .\Update-AntigravityZh.ps1 -Restore
```

## 运行时目录（自动生成，不纳入 Git）

- `repo/`：上游 `Antigravity-Chinese-Localization` 仓库本地浅克隆镜像
- `cache/`：按 Release 标签保存的已校验 `app.asar` 与 `SHA256SUMS.txt`
- `logs/update.log`：完整执行日志
- `state.json`：本机最近一次应用汉化的版本与哈希记录

## 致谢与协议

- 汉化词典、DOM 翻译引擎及核心工具均由 [antigravity-cn-community/Antigravity-Chinese-Localization](https://github.com/antigravity-cn-community/Antigravity-Chinese-Localization) 开源社区维护。
- 本仓库封装脚本采用 [MIT License](LICENSE) 开源。
