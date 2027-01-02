# 小红车文件夹云同步（we-folders-sync）

用 GitHub 仓库同步 Wallpaper Engine（小红车）的**文件夹分组**，让多台电脑共享同一套壁纸分类。

> 只同步「文件夹名 + 创意工坊 ID 归属」，不同步壁纸文件本体。壁纸本体由同一 Steam 账号订阅后自动下载；未订阅的壁纸，点订阅后会自动归入对应文件夹。

## 它能做什么

- **一键上传**：读取本机小红车配置里的文件夹分组，上传到云端仓库。
- **一键同步**：把云端分组写回任意一台电脑，换机不用重新分类。
- **状态查看**：对比本机和云端各有哪些文件夹、各有多少张壁纸。
- **自动找小红车**：自动探测安装位置（运行进程 / 注册表 / Steam 库 / 常见目录），不写死盘符和用户名。
- **只动 folders**：仅修改 `config.json` 里的 `general.browser.folders`，不改其它设置；写入前自动备份原配置到 `%USERPROFILE%\.we-sync\backups\`。
- **不丢本机独有文件夹**：本机有、云端没有的文件夹会保留并追加在后面。
- **读取免登录**：云端数据为公开的 `we-folders.json`，同步无需 GitHub 账号。

## 文件说明

| 文件                   | 作用                        |
| -------------------- | ------------------------- |
| `we-folder-sync.cmd` | 双击入口（Windows）             |
| `we-folder-sync.ps1` | 核心脚本，需 PowerShell 5.1 及以上 |
| `we-folders.json`    | 云端保存的文件夹数据                |

把 `we-folder-sync.cmd` 和 `we-folder-sync.ps1` 放在**同一个文件夹**即可使用，无需安装其它软件。

## 快速开始

### 上传（把本机分类保存到云端）

1. （可选）右键托盘小红车图标退出。
2. 双击 `we-folder-sync.cmd`，输入 `1` 回车。
3. 配过令牌会自动上传；没配令牌时，脚本会在桌面生成 `we-folders.json` 并打开 GitHub 上传页。
4. 把桌面的 `we-folders.json` 拖进网页 → 点 **Commit changes**。

云端以**最后一次上传**为准。

### 同步（把云端分类写到本机）

1. 右键屏幕右下角托盘小红车图标 → **退出**（是「退出」，不是关窗口）。
2. 双击 `we-folder-sync.cmd`，输入 `2` 回车。
3. 重新打开小红车，即可看到同步后的文件夹。

写入前会自动备份原 `config.json`，备份目录：`%USERPROFILE%\.we-sync\backups\`。

### 查看状态

输入 `3` 回车，显示本机与云端的文件夹列表、数量及来源信息。输入 `0` 退出菜单。

## 配置上传令牌（免拖拽，推荐）

配置一次后，在任何电脑输入 `1` 都能直接推送，不用再开网页拖拽。

1. 登录 GitHub → 右上角头像 → **Settings** → **Developer settings** → **Personal access tokens** → **Tokens (classic)** → **Generate new token (classic)**。
2. 勾选 **`public_repo`**（本仓库为公开仓库，此权限即可；若改为私有仓库需勾 `repo`），选择有效期，生成后复制令牌字符串。
3. 在本机新建文件 `%USERPROFILE%\.we-sync\token.txt`，把令牌粘贴进去保存（例如 `C:\Users\你的用户名\.we-sync\token.txt`）。

脚本按以下顺序查找令牌，命中即用：

1. 参数 `-Token`
2. 环境变量 `WE_SYNC_GH_TOKEN`
3. `%USERPROFILE%\.we-sync\token.txt`
4. 脚本所在目录的 `token.txt`

> **安全提醒**：令牌等同于账号密码，不要发到群里、不要提交进本仓库；换电脑或令牌泄露后及时在 GitHub 删除并重建。

## 命令行用法（进阶）

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\we-folder-sync.ps1 -Mode Upload
powershell -NoProfile -ExecutionPolicy Bypass -File .\we-folder-sync.ps1 -Mode Sync
powershell -NoProfile -ExecutionPolicy Bypass -File .\we-folder-sync.ps1 -Mode Status
```

常用可选参数：

| 参数                                 | 说明                  |
| ---------------------------------- | ------------------- |
| `-WeDir "D:\...\wallpaper_engine"` | 自动探测失败时，手动指定小红车安装目录 |
| `-ConfigPath "C:\...\config.json"` | 手动指定配置文件路径          |
| `-Token "ghp_xxx"`                 | 直接传入 GitHub 令牌      |
| `-Proxy "http://127.0.0.1:7897"`   | 网络不通时指定代理           |
| `-NoOpen`                          | 免令牌上传时不自动打开浏览器      |
| `-IgnoreRunning`                   | 跳过「小红车运行中」检查（一般不建议） |

## 常见问题1.0

- **提示小红车正在运行**：必须先托盘「退出」，仅关闭窗口进程仍在，写入会被拒绝。
- **找不到小红车安装目录**：确认已安装小红车；或用 `-WeDir` 指定安装目录。
- **提示云端还没有 we-folders.json**：在任意一台已分好类的电脑上先选 `1 上传`，再在其它电脑选 `2 同步`。
- **下载云端数据失败**：检查能否打开 github.com；网络受限时可加 `-Proxy`，脚本已内置多个备用下载源（jsdelivr、gh-proxy、ghfast.top）。
- **同步后壁纸没出现**：本脚本只同步文件夹归属，不含壁纸本体；在小红车里对相应创意工坊项点「订阅」即可自动下载并归入文件夹。
