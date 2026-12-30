#requires -Version 5.1
<#
.SYNOPSIS
    小红车（Wallpaper Engine）文件夹分组云同步：上传 / 同步，任意电脑通用。

.DESCRIPTION
    小红车不支持 Steam 云同步，文件夹分组只保存在每台电脑本机 config.json 的
    <用户名>.general.browser.folders 里（只有“文件夹名 + 创意工坊 ID”，不含本机路径）。
    本脚本把这一小块传到云端仓库，任何一台装了小红车的电脑都能一键同步回来：
      · 自动探测小红车安装位置（注册表 / 卸载信息 / Steam 库 / 全盘常见路径），不写死盘符和用户名
      · 只改 browser.folders，不动其它任何设置；写入前自动备份原 config.json
      · 云端是公开的 GitHub 仓库 kitschtx/we-folders-sync，读取无需登录
    不会用命令行的话：直接双击 we-folder-sync.cmd，按菜单输入 1 上传 / 2 同步 / 3 查看。

.PARAMETER Mode
    Upload  把本机文件夹上传到云端
    Sync    把云端文件夹同步到本机（需先退出小红车）
    Status  查看本机与云端现状
    留空则进入交互菜单

.PARAMETER WeDir
    手动指定小红车安装目录（默认自动探测）

.PARAMETER ConfigPath
    手动指定 config.json（默认 <小红车目录>\config.json，一般不用）

.PARAMETER Token
    GitHub 上传令牌。不填则依次查找环境变量 WE_SYNC_GH_TOKEN、
    %USERPROFILE%\.we-sync\token.txt、脚本目录 token.txt；都没有就引导网页上传

.PARAMETER Url
    云端文件地址（默认用内置 GitHub 地址 + 备用镜像）

.PARAMETER Proxy
    网络代理，如 http://127.0.0.1:7897（默认不使用，能直连就不用填）

.EXAMPLE
    .\we-folder-sync.ps1 -Mode Upload
.EXAMPLE
    .\we-folder-sync.ps1 -Mode Sync
#>
[CmdletBinding()]
param(
    [ValidateSet('', 'Upload', 'Sync', 'Status')]
    [string]$Mode = '',
    [string]$WeDir = '',
    [string]$ConfigPath = '',
    [string]$Token = '',
    [string]$Url = '',
    [string]$Proxy = '',
    [switch]$IgnoreRunning,
    [switch]$NoOpen
)

$ErrorActionPreference = 'Stop'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
try { $ProgressPreference = 'SilentlyContinue' } catch { }

# ======== 云端位置（换仓库/换地址只改这里） ========
$script:GhOwner  = 'kitschtx'
$script:GhRepo   = 'we-folders-sync'
$script:GhBranch = 'main'
$script:GhPath   = 'we-folders.json'
$script:GhWeb    = "https://github.com/$($script:GhOwner)/$($script:GhRepo)"
$script:GhUploadPage = "https://github.com/$($script:GhOwner)/$($script:GhRepo)/upload"
$script:SyncUrls = @(
    "https://raw.githubusercontent.com/$($script:GhOwner)/$($script:GhRepo)/$($script:GhBranch)/$($script:GhPath)",
    "https://github.com/$($script:GhOwner)/$($script:GhRepo)/raw/$($script:GhBranch)/$($script:GhPath)",
    "https://cdn.jsdelivr.net/gh/$($script:GhOwner)/$($script:GhRepo)@$($script:GhBranch)/$($script:GhPath)",
    "https://gh-proxy.com/https://raw.githubusercontent.com/$($script:GhOwner)/$($script:GhRepo)/$($script:GhBranch)/$($script:GhPath)",
    "https://ghfast.top/https://raw.githubusercontent.com/$($script:GhOwner)/$($script:GhRepo)/$($script:GhBranch)/$($script:GhPath)"
)
$script:ProxyArg = ''

# ---------------- 通用小工具 ----------------
function Write-TextFile([string]$Path, [string]$Text, [bool]$Bom = $false) {
    $enc = New-Object System.Text.UTF8Encoding($Bom)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

function Read-JsonFile([string]$Path) {
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    if ($raw.Length -gt 0 -and $raw[0] -eq [char]0xFEFF) { $raw = $raw.Substring(1) }
    return ($raw | ConvertFrom-Json)
}

function Get-CanonicalJson($obj) {
    # 用于比较两棵对象树是否等价（忽略键的先后顺序）
    if ($null -eq $obj) { return 'null' }
    if ($obj -is [System.Management.Automation.PSCustomObject]) {
        $parts = foreach ($p in ($obj.PSObject.Properties | Sort-Object Name)) {
            (ConvertTo-Json $p.Name -Compress) + ':' + (Get-CanonicalJson $p.Value)
        }
        return '{' + ($parts -join ',') + '}'
    }
    if ($obj -is [System.Collections.IEnumerable] -and $obj -isnot [string]) {
        $parts = foreach ($x in $obj) { Get-CanonicalJson $x }
        return '[' + ($parts -join ',') + ']'
    }
    if ($obj -is [bool]) { if ($obj) { return 'true' } else { return 'false' } }
    if ($obj -is [ValueType]) { return ([System.Convert]::ToString($obj, [System.Globalization.CultureInfo]::InvariantCulture)) }
    return (ConvertTo-Json ([string]$obj) -Compress)
}

# ---------------- 找小红车（任意电脑 / 任意盘符） ----------------
function Find-WeDir {
    $cands = New-Object System.Collections.Generic.List[string]

    # 1) 正在运行的小红车进程所在目录
    foreach ($pn in @('wallpaper64', 'wallpaper32')) {
        try {
            $pr = Get-Process -Name $pn -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($pr -and $pr.Path) { $cands.Add((Split-Path $pr.Path -Parent)) }
        } catch { }
    }

    # 2) 卸载信息（Steam 安装的小红车 AppID 是 431960）
    foreach ($k in @(
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 431960',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 431960',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 431960')) {
        try {
            $il = (Get-ItemProperty -Path $k -ErrorAction SilentlyContinue).InstallLocation
            if ($il) { $cands.Add(($il -replace '/', '\').TrimEnd('\')) }
        } catch { }
    }

    # 3) Steam 安装目录 + 所有 Steam 库（libraryfolders.vdf）
    $steamRoots = @()
    foreach ($k in @('HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam')) {
        try {
            $p = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
            $sp = if ($p.SteamPath) { $p.SteamPath } elseif ($p.InstallPath) { $p.InstallPath } else { $null }
            if ($sp) { $steamRoots += (($sp -replace '/', '\').TrimEnd('\')) }
        } catch { }
    }
    $steamRoots = $steamRoots | Select-Object -Unique
    foreach ($sr in $steamRoots) {
        $cands.Add((Join-Path $sr 'steamapps\common\wallpaper_engine'))
        $lf = Join-Path $sr 'steamapps\libraryfolders.vdf'
        if (Test-Path $lf) {
            try {
                foreach ($m in (Select-String -Path $lf -Pattern '"path"\s+"([^"]+)"' -AllMatches).Matches) {
                    $lib = $m.Groups[1].Value -replace '\\\\', '\'
                    $cands.Add((Join-Path $lib 'steamapps\common\wallpaper_engine'))
                }
            } catch { }
        }
    }

    # 4) 全盘常见路径兜底
    try {
        $drives = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } | ForEach-Object { $_.RootDirectory.FullName }
        foreach ($d in $drives) {
            $cands.Add((Join-Path $d 'Program Files (x86)\Steam\steamapps\common\wallpaper_engine'))
            $cands.Add((Join-Path $d 'Program Files\Steam\steamapps\common\wallpaper_engine'))
            $cands.Add((Join-Path $d 'Steam\steamapps\common\wallpaper_engine'))
            $cands.Add((Join-Path $d 'SteamLibrary\steamapps\common\wallpaper_engine'))
            $cands.Add((Join-Path $d 'Games\Steam\steamapps\common\wallpaper_engine'))
        }
    } catch { }

    foreach ($c in ($cands | Where-Object { $_ } | Select-Object -Unique)) {
        if (Test-Path (Join-Path $c 'config.json')) { return $c }
    }
    throw '找不到小红车（Wallpaper Engine）的安装目录。请确认本机装了小红车，或用 -WeDir 指定它的安装目录。'
}

function Get-CfgPath {
    if ($ConfigPath) {
        if (-not (Test-Path $ConfigPath)) { throw "指定的配置文件不存在：$ConfigPath" }
        return $ConfigPath
    }
    if ($WeDir) {
        $cfg = Join-Path $WeDir 'config.json'
        if (Test-Path $cfg) { return $cfg }
        throw "指定的目录里没有 config.json：$WeDir"
    }
    $dir = Find-WeDir
    return (Join-Path $dir 'config.json')
}

# ---------------- 读配置 ----------------
function Get-UserBlock($cfg) {
    # 优先取与当前 Windows 用户名同名的块，否则取第一个带 general 的用户块
    foreach ($p in $cfg.PSObject.Properties) {
        if ($p.Name -eq '?installdirectory') { continue }
        if ($p.Name -eq $env:USERNAME -and $p.Value -and $p.Value.general) { return $p }
    }
    foreach ($p in $cfg.PSObject.Properties) {
        if ($p.Name -eq '?installdirectory') { continue }
        if ($p.Value -and $p.Value.general) { return $p }
    }
    throw 'config.json 里找不到用户配置块（general）'
}

function Get-LocalState {
    $cfgPath = Get-CfgPath
    $cfg = Read-JsonFile $cfgPath
    $ub = Get-UserBlock $cfg
    $folders = @()
    if ($ub.Value.general.browser.folders) { $folders = @($ub.Value.general.browser.folders) }
    return @{ Path = $cfgPath; Cfg = $cfg; UserBlock = $ub; Folders = $folders }
}

function Get-FoldersText($folders) {
    $folders = @($folders)
    if ($folders.Count -eq 0) { return '（空）' }
    $parts = @()
    foreach ($f in $folders) {
        $n = 0
        if ($f.items) { $n = @($f.items.PSObject.Properties).Count }
        $sub = 0
        if ($f.subfolders) { $sub = @($f.subfolders).Count }
        if ($sub -gt 0) { $parts += ('{0}({1}张,{2}个子文件夹)' -f $f.title, $n, $sub) }
        else { $parts += ('{0}({1}张)' -f $f.title, $n) }
    }
    return ($parts -join '、')
}

function Test-WeRunning {
    return [bool](Get-Process -Name wallpaper64, wallpaper32 -ErrorAction SilentlyContinue)
}

# ---------------- 云端读写 ----------------
function Get-CloudData {
    $urls = @()
    if ($Url) { $urls += $Url }
    $urls += $script:SyncUrls
    $errs = @()
    $saw404 = $false
    foreach ($u in $urls) {
        try {
            $sep = '?'
            if ($u -match '\?') { $sep = '&' }
            $full = $u + $sep + 't=' + [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
            $args = @{ Uri = $full; UseBasicParsing = $true; TimeoutSec = 12; Headers = @{ 'User-Agent' = 'we-folder-sync'; 'Cache-Control' = 'no-cache' } }
            if ($script:ProxyArg) { $args.Proxy = $script:ProxyArg }
            $resp = Invoke-WebRequest @args
            $txt = $resp.Content
            if ($txt -is [byte[]]) { $txt = [System.Text.Encoding]::UTF8.GetString($txt) }
            if ($txt.Length -gt 0 -and $txt[0] -eq [char]0xFEFF) { $txt = $txt.Substring(1) }
            $j = $txt | ConvertFrom-Json
            if ($null -eq $j.folders) { throw '云端文件里没有 folders 字段' }
            return @{ Payload = $j; SourceUrl = $u }
        } catch {
            $code = 0
            try { if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode } } catch { }
            if ($code -eq 404) { $saw404 = $true }
            $errs += ('  {0}  ->  {1}' -f $u, $_.Exception.Message)
        }
    }
    if ($saw404) {
        throw ("云端还没有文件夹数据（仓库里还没有 we-folders.json）。`n请先在任意一台有小红车文件夹的电脑上双击 we-folder-sync.cmd，选「1 上传」完成第一次上传；上传后本机再选「2 同步」。")
    }
    throw ("无法从云端下载文件夹数据，请检查网络（浏览器能打开 github.com 一般就行）。已尝试：`n" + ($errs -join "`n"))
}

function Get-GhToken {
    if ($Token) { return $Token.Trim() }
    if ($env:WE_SYNC_GH_TOKEN) { return $env:WE_SYNC_GH_TOKEN.Trim() }
    $cands = @(
        (Join-Path $env:USERPROFILE '.we-sync\token.txt'),
        (Join-Path $PSScriptRoot 'token.txt')
    )
    foreach ($p in $cands) {
        if ($p -and (Test-Path $p)) {
            $t = (Get-Content -Path $p -Raw -ErrorAction SilentlyContinue)
            if ($t) { return $t.Trim() }
        }
    }
    return ''
}

function Push-ToGitHub([string]$Json, [string]$Tok) {
    $api = "https://api.github.com/repos/$($script:GhOwner)/$($script:GhRepo)/contents/$($script:GhPath)"
    $hdr = @{ Authorization = "Bearer $Tok"; Accept = 'application/vnd.github+json'; 'User-Agent' = 'we-folder-sync' }
    $base = @{ Headers = $hdr; TimeoutSec = 30; UseBasicParsing = $true }
    if ($script:ProxyArg) { $base.Proxy = $script:ProxyArg }

    $sha = $null
    try {
        $getArgs = @{} + $base
        $getArgs.Uri = "$api`?ref=$($script:GhBranch)"
        $getArgs.Method = 'Get'
        $cur = Invoke-RestMethod @getArgs
        if ($cur -and $cur.sha) { $sha = $cur.sha }
    } catch { $sha = $null }

    $cnt = 0
    try { $cnt = @(($Json | ConvertFrom-Json).folders).Count } catch { }
    $body = [ordered]@{
        message = ("上传小红车文件夹：{0} / {1} 个" -f $env:COMPUTERNAME, $cnt)
        content = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Json))
        branch  = $script:GhBranch
    }
    if ($sha) { $body.sha = $sha }
    $putBody = [System.Text.Encoding]::UTF8.GetBytes(($body | ConvertTo-Json -Depth 5 -Compress))

    $putArgs = @{} + $base
    $putArgs.Uri = $api
    $putArgs.Method = 'Put'
    $putArgs.ContentType = 'application/json; charset=utf-8'
    $putArgs.Body = $putBody
    $putArgs.TimeoutSec = 60
    return (Invoke-RestMethod @putArgs)
}

# ---------------- 上传 ----------------
function Invoke-Upload {
    $st = Get-LocalState
    if ($st.Folders.Count -eq 0) {
        Write-Host '本机 config.json 里没有找到任何文件夹，已取消上传。' -ForegroundColor Yellow
        return
    }
    $weVer = ''
    $verFile = Join-Path (Split-Path $st.Path -Parent) 'version.json'
    if (Test-Path $verFile) { try { $weVer = (Read-JsonFile $verFile).version } catch { } }

    $payload = [ordered]@{
        schema     = 1
        exportedAt = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
        machine    = $env:COMPUTERNAME
        weVersion  = $weVer
        folders    = @($st.Folders)
    }
    $json = $payload | ConvertTo-Json -Depth 100
    Write-Host ("本机文件夹({0} 个): {1}" -f $st.Folders.Count, (Get-FoldersText $st.Folders)) -ForegroundColor Cyan

    $tok = Get-GhToken
    if (-not $tok) {
        # 没有令牌：把文件放到桌面，并打开 GitHub 网页上传页
        $desktop = [Environment]::GetFolderPath('Desktop')
        $dump = Join-Path $desktop 'we-folders.json'
        Write-TextFile $dump $json $false
        Write-Host ''
        Write-Host '[没找到上传令牌] 已把要上传的文件放到桌面：' -ForegroundColor Yellow
        Write-Host ("  {0}" -f $dump)
        Write-Host '接下来在浏览器里完成上传（约 10 秒）：'
        Write-Host ("  1) 浏览器打开：{0}" -f $script:GhUploadPage)
        Write-Host ("     （如果没登录，先登录 GitHub 账号 {0}）" -f $script:GhOwner)
        Write-Host '  2) 把桌面上的 we-folders.json 拖进网页，等它出现在文件列表里'
        Write-Host '  3) 页面底部点绿色的 Commit changes 按钮'
        if (-not $NoOpen) { try { Start-Process $script:GhUploadPage | Out-Null } catch { } }
        Write-Host ''
        Write-Host '想在任意电脑上“一键上传”？配置一次上传令牌即可（见仓库 README 的「配置上传令牌」）。' -ForegroundColor DarkGray
        return
    }

    $res = Push-ToGitHub $json $tok
    Write-Host ''
    Write-Host ("[上传成功] 已把 {0} 个文件夹上传到云端仓库 {1}/{2}" -f $st.Folders.Count, $script:GhOwner, $script:GhRepo) -ForegroundColor Green
    if ($res -and $res.commit -and $res.commit.html_url) { Write-Host ("  提交记录: {0}" -f $res.commit.html_url) }
    Write-Host '  其他电脑上运行本脚本选「2 同步」即可拿到这份文件夹。'
}

# ---------------- 同步（云端 → 本机） ----------------
function Invoke-Sync {
    if ((Test-WeRunning) -and (-not $IgnoreRunning)) {
        throw '检测到小红车正在运行。请先右键屏幕右下角托盘里的红色小车图标 →「退出」（注意是退出，不是关窗口），再重新运行“同步”。'
    }
    $cloud = Get-CloudData
    $st = Get-LocalState
    $cloudFolders = @($cloud.Payload.folders)

    # 以云端为准；本机有而云端没有的文件夹追加到后面，不丢
    $titles = @{}
    foreach ($f in $cloudFolders) { $titles[[string]$f.title] = $true }
    $extra = @()
    foreach ($f in $st.Folders) {
        if (-not $titles.ContainsKey([string]$f.title)) {
            $extra += $f
            $titles[[string]$f.title] = $true
        }
    }
    $newFolders = @($cloudFolders) + @($extra)

    if ($st.Folders.Count -eq 0) { Write-Host '本机当前没有文件夹。' }
    Write-Host ("云端来源: {0}" -f $cloud.SourceUrl) -ForegroundColor DarkGray
    Write-Host ("云端文件夹({0} 个, 来自 {1} 于 {2}): {3}" -f $cloudFolders.Count, $cloud.Payload.machine, $cloud.Payload.exportedAt, (Get-FoldersText $cloudFolders)) -ForegroundColor Cyan

    if ((Get-CanonicalJson @($st.Folders)) -ceq (Get-CanonicalJson @($newFolders))) {
        Write-Host '本机文件夹已经和云端完全一致，无需改动。' -ForegroundColor Green
        return
    }

    # 备份原配置到 %USERPROFILE%\.we-sync\backups
    $bakDir = Join-Path $env:USERPROFILE '.we-sync\backups'
    if (-not (Test-Path $bakDir)) { New-Item -ItemType Directory -Path $bakDir -Force | Out-Null }
    $bak = Join-Path $bakDir ("config-{0}-{1}.json" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Copy-Item -Path $st.Path -Destination $bak -Force

    # 原文件带不带 BOM 就按原样写回
    $bytes = [System.IO.File]::ReadAllBytes($st.Path)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)

    $ub = $st.UserBlock
    $browser = $ub.Value.general.browser
    if ($null -eq $browser) { throw '本机 config.json 里没有 browser 配置块，无法写入文件夹。' }
    if ($browser.PSObject.Properties['folders']) {
        $browser.folders = @($newFolders)
    } else {
        $browser | Add-Member -NotePropertyName folders -NotePropertyValue @($newFolders) -Force
    }
    $out = $st.Cfg | ConvertTo-Json -Depth 100
    Write-TextFile $st.Path $out $hasBom

    Write-Host ''
    Write-Host ("[同步完成] 已写入 {0} 个文件夹 -> {1}" -f $newFolders.Count, $st.Path) -ForegroundColor Green
    if ($extra.Count -gt 0) {
        Write-Host ("  其中 {0} 个是本机独有的，已保留并追加在最后：{1}" -f $extra.Count, (Get-FoldersText $extra)) -ForegroundColor Yellow
    }
    Write-Host ("  现在的文件夹: {0}" -f (Get-FoldersText $newFolders))
    Write-Host ("  写入前的原配置已备份到: {0}" -f $bak)
    Write-Host '  现在重新打开小红车（Steam 启动或开始菜单里的 Wallpaper Engine）就能看到同步后的文件夹了。'
}

# ---------------- 状态 ----------------
function Invoke-Status {
    $st = Get-LocalState
    Write-Host ("小红车配置: {0}" -f $st.Path)
    Write-Host ("本机文件夹({0} 个): {1}" -f $st.Folders.Count, (Get-FoldersText $st.Folders))
    Write-Host ("小红车是否运行中: {0}" -f (Test-WeRunning))
    try {
        $c = Get-CloudData
        $cf = @($c.Payload.folders)
        Write-Host ("云端来源: {0} ({1})" -f $c.SourceUrl, $script:GhWeb)
        Write-Host ("云端文件夹({0} 个, 来自 {1}，更新于 {2}): {3}" -f $cf.Count, $c.Payload.machine, $c.Payload.exportedAt, (Get-FoldersText $cf))
    } catch {
        Write-Host ("云端读取失败: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
    }
}

# ---------------- 入口 ----------------
if ($Proxy) { $script:ProxyArg = $Proxy }

if (-not $Mode) {
    Write-Host ''
    Write-Host '================ 小红车文件夹 · 云同步 ================' -ForegroundColor Cyan
    while ($true) {
        Write-Host ''
        Write-Host '  1  上传：把本机文件夹上传到云端（在电脑上改完文件夹后用）'
        Write-Host '  2  同步：把云端文件夹同步到本机（换电脑 / 新电脑用）'
        Write-Host '  3  状态：查看本机和云端各有哪些文件夹'
        Write-Host '  0  退出'
        $c = Read-Host '输入数字后回车'
        if ($null -eq $c) { break }
        switch ($c.Trim()) {
            '1' { try { Invoke-Upload } catch { Write-Host ('失败：' + $_.Exception.Message) -ForegroundColor Red } }
            '2' { try { Invoke-Sync } catch { Write-Host ('失败：' + $_.Exception.Message) -ForegroundColor Red } }
            '3' { try { Invoke-Status } catch { Write-Host ('失败：' + $_.Exception.Message) -ForegroundColor Red } }
            '0' { break }
            default { Write-Host '没看懂，请输入 1 / 2 / 3 / 0' -ForegroundColor Yellow }
        }
        if ($c.Trim() -eq '0') { break }
    }
} else {
    switch ($Mode) {
        'Upload' { Invoke-Upload }
        'Sync' { Invoke-Sync }
        'Status' { Invoke-Status }
    }
}
