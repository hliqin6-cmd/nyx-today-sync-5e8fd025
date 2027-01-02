# Nyx 桌面四宫格 - 一张白纸贴在桌面右侧, 正面四格, 背面近30天趋势
# 数据只存在本机 %LOCALAPPDATA%\NyxDesktopFourGrid: data.json / history.json / review.json / settings.json
# 运行: powershell -STA -ExecutionPolicy Bypass -File four-grid.ps1
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
# v21: 声明 DPI 感知, 避免 Windows 显示缩放把整张纸位图拉伸发糊
try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class NyxDpi {
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@
    if (-not [NyxDpi]::SetProcessDpiAwarenessContext([IntPtr](-4))) { [void][NyxDpi]::SetProcessDPIAware() }
} catch {}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
# 单实例 v47: 锁名固定, 不再每版换名。旧版每版换名, 新旧两个实例能同时跑,
# 旧实例拿着旧数据, 它下一次保存(同步/跨天/打勾)就把她新加的任务和移动过的位置整份覆盖回去
# ——这就是「昨天加的任务今天没了、移动过的任务第二天回原位」的根源之一。
# WaitOne 等5秒: 自动更新时旧进程先拉起新进程再退出, 新进程等旧的退出释放锁;
# 旧进程没正常释放锁就退出时 WaitOne 抛 AbandonedMutexException, 那也算拿到锁。
# 更新标记 NyxDesktopFourGridSingleInstanceV48: 旧版自动更新校验认这个字符串, 勿删;
# 以后升版时同步改这里的版本号(与 appVersion、版本标签三处一致)。
$script:mutex = [System.Threading.Mutex]::new($false, 'NyxDesktopFourGridSingleInstance')
$mutexAcquired = $false
try { $mutexAcquired = $script:mutex.WaitOne(5000) }
catch [System.Threading.AbandonedMutexException] { $mutexAcquired = $true }
if (-not $mutexAcquired) { exit }

# 数据目录 v47: 固定放 %LOCALAPPDATA%\NyxDesktopFourGrid, 不再跟程序文件夹走。
# 以前 data.json 在程序文件夹里, 她从另一个文件夹/新解压的包打开就是另一份数据,
# 手动任务和移动位置看起来就像「第二天没了/回原位」。固定目录后所有入口共用一份数据。
# 首次运行把旧位置(程序文件夹 / 开机启动项指向的文件夹)里最新的一份迁过来, 旧文件原样留作备份;
# 固定目录已有数据就绝不覆盖。
$dataDir = $scriptDir
if ($env:LOCALAPPDATA) {
    $dataDir = Join-Path $env:LOCALAPPDATA 'NyxDesktopFourGrid'
    try { if (-not (Test-Path $dataDir)) { New-Item -ItemType Directory -Path $dataDir -Force | Out-Null } } catch {}
    if (-not (Test-Path $dataDir)) { $dataDir = $scriptDir }
}
if ($dataDir -ne $scriptDir) {
    $candidateDirs = @($scriptDir)
    try {
        $runCmd = (Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'NyxDesktopFourGrid' -ErrorAction Stop).NyxDesktopFourGrid
        if ($runCmd -match '"([^"]+four-grid\.ps1)"') {
            $autoDir = Split-Path -Parent $Matches[1]
            if ($autoDir -and $autoDir -ne $scriptDir -and (Test-Path $autoDir)) { $candidateDirs += $autoDir }
        }
    } catch {}
    foreach ($fname in @('data.json', 'history.json', 'review.json', 'settings.json')) {
        $destFile = Join-Path $dataDir $fname
        if (Test-Path $destFile) { continue }
        $bestFile = $null; $bestTime = $null
        foreach ($candDir in $candidateDirs) {
            $candFile = Join-Path $candDir $fname
            if (Test-Path $candFile) {
                $candTime = (Get-Item $candFile).LastWriteTime
                if ($null -eq $bestTime -or $candTime -gt $bestTime) { $bestFile = $candFile; $bestTime = $candTime }
            }
        }
        if ($bestFile) { try { Copy-Item $bestFile $destFile -Force } catch {} }
    }
}
$dataPath = Join-Path $dataDir 'data.json'
$historyPath = Join-Path $dataDir 'history.json'
$reviewPath = Join-Path $dataDir 'review.json'  # v41 回顾: 最近30天任务明细快照
$settingsPath = Join-Path $dataDir 'settings.json'
$errorLogPath = Join-Path $dataDir 'error.log'
# 开机自动出现: 注册到当前用户启动项(不用管理员权限), 托盘菜单可关
$script:autoStartName = 'NyxDesktopFourGrid'
function Get-AutoStart {
    try { return $null -ne (Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name $script:autoStartName -ErrorAction Stop) }
    catch { return $false }
}
function Set-AutoStart([bool]$on) {
    $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    try {
        if ($on) {
            $ps1 = Join-Path $scriptDir 'four-grid.ps1'
            $cmd = 'powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $ps1 + '"'
            Set-ItemProperty -Path $runKey -Name $script:autoStartName -Value $cmd
        } else {
            Remove-ItemProperty -Path $runKey -Name $script:autoStartName -ErrorAction SilentlyContinue
        }
    } catch {}
}
# 每次启动都把启动项刷新成当前路径(文件夹挪过位置也能开机出现); 她在托盘关掉后 settings 里记住, 不再自动加回
$script:autoStartOff = $false
try {
    if (Test-Path $settingsPath) {
        $st = Get-Content $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($st.autoStartOff) { $script:autoStartOff = $true }
    }
} catch {}
if (-not $script:autoStartOff) { Set-AutoStart $true }
$script:appVersion = 48
# GitHub 自动更新: 只认 Nyx 签名过的新版, 验不过就继续用当前版, 数据文件永不覆盖
$script:updateManifestUrls = @(
    'https://raw.githubusercontent.com/hliqin6-cmd/nyx-today-sync-5e8fd025/main/four-grid/update.json',
    'https://cdn.jsdelivr.net/gh/hliqin6-cmd/nyx-today-sync-5e8fd025@main/four-grid/update.json'
)
$script:updateFileUrls = @(
    'https://raw.githubusercontent.com/hliqin6-cmd/nyx-today-sync-5e8fd025/main/four-grid/four-grid.ps1',
    'https://cdn.jsdelivr.net/gh/hliqin6-cmd/nyx-today-sync-5e8fd025@main/four-grid/four-grid.ps1'
)
# 雅思每日安排: Nyx 每天早上发布 four-grid/ielts.json, 只认今天日期的计划, 拉不到就保留本地
$script:ieltsPlanUrls = @(
    'https://raw.githubusercontent.com/hliqin6-cmd/nyx-today-sync-5e8fd025/main/four-grid/ielts.json',
    'https://cdn.jsdelivr.net/gh/hliqin6-cmd/nyx-today-sync-5e8fd025@main/four-grid/ielts.json'
)
# 阅读每日邀请: Nyx 每天早上发布 four-grid/reading.json, 写入「学习」格(与雅思同格), 只认今天日期
$script:readingPlanUrls = @(
    'https://raw.githubusercontent.com/hliqin6-cmd/nyx-today-sync-5e8fd025/main/four-grid/reading.json',
    'https://cdn.jsdelivr.net/gh/hliqin6-cmd/nyx-today-sync-5e8fd025@main/four-grid/reading.json'
)
# BOSS巡查每日安排: Nyx 每天发布 four-grid/boss.json, 写入「项目」格, 只认今天日期
$script:bossPlanUrls = @(
    'https://raw.githubusercontent.com/hliqin6-cmd/nyx-today-sync-5e8fd025/main/four-grid/boss.json',
    'https://cdn.jsdelivr.net/gh/hliqin6-cmd/nyx-today-sync-5e8fd025@main/four-grid/boss.json'
)
# 头条预定任务: Nyx 每次排头条任务时发布 four-grid/toutiao.json, 写入「项目」格, 只认今天日期
$script:toutiaoPlanUrls = @(
    'https://raw.githubusercontent.com/hliqin6-cmd/nyx-today-sync-5e8fd025/main/four-grid/toutiao.json',
    'https://cdn.jsdelivr.net/gh/hliqin6-cmd/nyx-today-sync-5e8fd025@main/four-grid/toutiao.json'
)
# 剪辑每日练习: Nyx 每天发布 four-grid/editing.json, 写入「项目」格, 只认今天日期
$script:editingPlanUrls = @(
    'https://raw.githubusercontent.com/hliqin6-cmd/nyx-today-sync-5e8fd025/main/four-grid/editing.json',
    'https://cdn.jsdelivr.net/gh/hliqin6-cmd/nyx-today-sync-5e8fd025@main/four-grid/editing.json'
)
$script:updatePublicKeyB64 = 'BgIAAAAkAABSU0ExAAgAAAEAAQAjimPNPTuNioIBjwq2TYnlk0Lw+3Icxlj82RbHyv2t8spF+QLTN82NT9dtoCipH0w9qzmfIQ61hIW5i6Xwy3NY8EaKgttaYtfyfof3hAHejrUJ3XDDw91odoqy7N5nLTs5oOZQ8EGQ0TeLa/8C3vMRAKf3Qh6WmsbH8zCTzjYnVu++67Zquc7ZA4Ztxof1GZA660RIt6VNW2tsh52qY7lIvBhDRj1558Bb+WVgRcOqSSXHcAVEWJbCIt6GgMa70yRaeFdPSjXEMrOQyiE71nvUsnEyZmSTefQfPW/IYsM29pwDL5BTcaxXRBNcAsAg9arFM4xPdI8cboneNYyQWNm0'
$script:loading = $true
$script:reallyExit = $false
$script:showingBack = $false
$script:showingReview = $false  # v41 回顾页(背面内切换)
$script:reviewDate = $null      # 回顾选中日期 yyyy-MM-dd
$script:reviewExpanded = @{}    # 回顾页展开的格 slot -> $true
$script:reviewDays = @{}        # 日期 -> 四格任务明细快照
$script:calendarMonth = $null   # v44 起四页共用正在看的月份(该月1日), 默认本月, 翻月四页同步
$script:flipping = $false
$script:addingCat = $null
$script:editingTask = $null
$script:namingCat = $null
# v38 高智感编辑式 token(GPT评审+她确认效果图): 米白底+墨字+细线, 粉只做标记
$script:cBase = '#F7F4EF'; $script:cCell = '#FCFAF6'
$script:cInk = '#2B2926'; $script:cInk2 = '#6E6A63'; $script:cInk3 = '#9A958C'
$script:cLine = '#E3DED4'; $script:cLineStrong = '#CFC8BA'; $script:cPink = '#D96C8A'
$script:enLabels = @('D A I L Y','P R O J E C T','B O D Y','S T U D Y')
$script:weekChars = @('日','一','二','三','四','五','六')
# v21: 体态健身格内置视频。点任务文字直接打开视频, 左侧方框只打勾, 悬停看要点。
# 选片经 GPT 评审后筛选: A/B3 跟练, B1/B2/B4 短示范, 热身用全身动态热身(她选定要链接)
$script:fitnessVideos = @{
    '热身：原地踏步摆臂1分钟' = @{ title = '《全身动态热身》体育老师Marshall'; dur = '1:22'; url = 'https://www.bilibili.com/video/BV1d4YJ6wEcp/'; btn = '打开热身视频'; tip = '原地轻松踏步、双臂自然前后摆动，身体慢慢活动开。视频动作多，跟不上就只做踏步摆臂；穿袜子，别光脚踩瓷砖。' }
    'A 欧阳春晓翼状肩胛8分钟' = @{ title = '欧阳春晓《8min拯救翼状肩胛》'; dur = '约8分钟'; url = 'https://www.bilibili.com/video/BV1tt421u7QW/'; btn = '打开跟练视频'; tip = '趴地/跪地垫厚毛巾；脖子抢力或肩前夹疼就缩小幅度，不夹背硬跟。' }
    'B1 墙面推撑 8次×2组' = @{ title = '《墙壁俯卧撑横板》FreeFitness健身'; dur = '1:28'; url = 'https://www.bilibili.com/video/BV1y3dsB7ESj/'; btn = '打开动作示范'; tip = '双手扶墙与肩同宽，身体成斜线，推时感受腋下侧面发力，不耸肩不夹背；太轻松就脚往后挪一点。' }
    'B2 坐床沿起立 8次×2组' = @{ title = '《膝盖康复必练动作——椅子起身》张翔炜'; dur = '2:27'; url = 'https://www.bilibili.com/video/BV1A14y137bo/'; btn = '打开动作示范'; tip = '家里用凳子代替视频里的椅子：凳子靠墙放防滑，坐前半边脚踩稳，身体略前倾，臀部发力站起，坐下放慢；凳子晃或太矮就改坐床沿。' }
    'B3 床上臀桥 10次×2组' = @{ title = '《仰卧臀桥详细教程》飞特那斯'; dur = '1:19'; url = 'https://www.bilibili.com/video/BV1RA411f7PB/'; btn = '打开动作示范'; tip = '躺床上屈膝，臀部发力抬起停1秒再放下，不用腰硬顶。' }
    'B4 扶墙提踵 12次×2组' = @{ title = '《如何进行提踵训练？》大奇运动康复'; dur = '1:11'; url = 'https://www.bilibili.com/video/BV1Eob8eEEjs/'; btn = '打开动作示范'; tip = '扶墙站稳，脚跟抬起停1秒慢慢落下，穿袜子别光脚踩瓷砖。' }
}
function Write-ErrorLog([string]$where, $err) {
    try {
        $line = "{0} [{1}] {2}" -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $where, ($err | Out-String).Trim()
        Add-Content -Path $errorLogPath -Value $line -Encoding UTF8
    } catch {}
}
function Brush([string]$hex) { [Windows.Media.BrushConverter]::new().ConvertFromString($hex) }
# 纸面透明度: 只透纸和格子背景, 字不透(她2026-12-31定版可调, 含只剩字)
function Get-PaperOpacity {
    if ($script:settings -and $null -ne $script:settings.paperOpacity) { return [double]$script:settings.paperOpacity }
    return 0.68
}
function Get-AuxColor {
    # 极透38%及以下辅助字升一档, 保证花壁纸上对比度
    if ((Get-PaperOpacity) -le 0.38) { return $script:cInk2 }
    return $script:cInk3
}
function Apply-PaperOpacity {
    # 只透纸面与格面背景; 文字/勾选框/细线/标记永远不透明。背面底至少0.85保图表可读
    $op = Get-PaperOpacity
    try {
        if ($paper -and $paper.Background) {
            $paperOp = $op  # v40: 纸面按档位全量, 刊头/页脚不再单独发虚
            if ($script:showingBack) { $paperOp = 1.0 }  # v43: 背面全不透明, 她反馈发虚看不清
            $paper.Background.Opacity = $paperOp
        }
    } catch {}
    try { if ($foldCorner) { $foldCorner.Opacity = 1.0 } } catch {}
}
function TodayStr { (Get-Date).ToString('yyyy-MM-dd') }

# ---------- 数据 ----------
function New-TaskObj([string]$title, [bool]$recurring, [string]$kind, [string]$note = '') {
    [pscustomobject]@{
        id = [Guid]::NewGuid().ToString('N').Substring(0,8)
        title = $title; done = $false; recurring = $recurring; kind = $kind; count = 0; note = $note
    }
}
function New-CatObj([int]$slot, [string]$title, [string]$placeholder, [bool]$enabled) {
    [pscustomobject]@{
        slot = $slot; title = $title; placeholder = $placeholder; enabled = $enabled
        tasks = (New-Object System.Collections.ArrayList)
    }
}
function New-WinterTasks([bool]$done) {
    # B 冬天版抗阻四件套: 全程站着或在床上, 不趴冷地板, 不用器材, 约8分钟
    $items = @(
        (New-TaskObj 'B1 墙面推撑 8次×2组' $true 'choiceB' '双手扶墙与肩同宽，身体成斜线，推时感受腋下侧面发力，不耸肩不夹背；太轻松就脚往后挪一点。'),
        (New-TaskObj 'B2 坐床沿起立 8次×2组' $true 'choiceB' '坐在床沿脚踩稳，站起时臀部发力，坐下放慢；膝盖不适就减小幅度、手扶床沿借力。'),
        (New-TaskObj 'B3 床上臀桥 10次×2组' $true 'choiceB' '躺床上屈膝，臀部发力抬起停1秒再放下，不用腰硬顶。'),
        (New-TaskObj 'B4 扶墙提踵 12次×2组' $true 'choiceB' '扶墙站稳，脚跟抬起停1秒慢慢落下，穿袜子别光脚踩瓷砖。')
    )
    foreach ($t in $items) { $t.done = $done }
    return $items
}
function New-FitnessCat {
    # 左下格: 热身必做, A/B 二选一(趋势图里只算一件, 不重复扣分; B 拆成四件, 做几件算几分之几)
    $cat = New-CatObj 2 '体态健身（二选一）' '' $true
    [void]$cat.tasks.Add((New-TaskObj '热身：原地踏步摆臂1分钟' $true 'check' '身体冰凉时先热身；穿袜子，别光脚踩瓷砖。'))
    [void]$cat.tasks.Add((New-TaskObj 'A 欧阳春晓翼状肩胛8分钟' $true 'choice' '欧阳春晓《8min拯救翼状肩胛》BV1tt421u7QW。趴地/跪地垫厚毛巾；脖子抢力或肩前夹疼就缩小幅度，不夹背硬跟。'))
    foreach ($t in (New-WinterTasks $false)) { [void]$cat.tasks.Add($t) }
    return $cat
}
function Migrate-WinterTasks($cats) {
    # v9: 左下格旧的单条 B 冬天版原地换成 B1-B4; 旧 B 今天已勾就四件全勾。其他格子/她加的任务不动
    $slot2 = $cats | Where-Object { [int]$_.slot -eq 2 } | Select-Object -First 1
    if (-not $slot2) { return }
    $oldIdx = -1; $oldDone = $false; $hasNew = $false
    for ($i = 0; $i -lt $slot2.tasks.Count; $i++) {
        $title = [string]$slot2.tasks[$i].title
        if ($title -eq 'B 冬天版：推撑·起立·臀桥·提踵') { $oldIdx = $i; $oldDone = [bool]$slot2.tasks[$i].done }
        if ($title -like 'B[1-4] *') { $hasNew = $true }
    }
    if ($oldIdx -lt 0) { return }
    $newTasks = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $slot2.tasks.Count; $i++) {
        if ($i -eq $oldIdx) {
            if (-not $hasNew) {
                foreach ($t in (New-WinterTasks $oldDone)) { [void]$newTasks.Add($t) }
            }
            continue
        }
        [void]$newTasks.Add($slot2.tasks[$i])
    }
    $slot2.tasks = $newTasks
}
function Migrate-RestoreFitnessNames($cats) {
    # v25: 她说体态格改回之前的任务名字(本来也不长); v24改短过的原地恢复, 打勾和 id 不动
    $map = @{
        '热身 1分钟' = '热身：原地踏步摆臂1分钟'
        'A 翼状肩胛' = 'A 欧阳春晓翼状肩胛8分钟'
        'B1 推撑' = 'B1 墙面推撑 8次×2组'
        'B2 起立' = 'B2 坐床沿起立 8次×2组'
        'B3 臀桥' = 'B3 床上臀桥 10次×2组'
        'B4 提踵' = 'B4 扶墙提踵 12次×2组'
    }
    foreach ($cat in $cats) {
        if ([int]$cat.slot -ne 2) { continue }
        foreach ($tk in $cat.tasks) {
            $old = [string]$tk.title
            if ($map.ContainsKey($old)) { $tk.title = $map[$old] }
        }
    }
}

function New-IeltsCat {
    # 右下格: 学习(雅思+阅读)。远程计划没到时先放兜底任务, 格子不空; id 带 ielts- 前缀, 远程计划来时整体替换
    $cat = New-CatObj 3 '学习' '' $true
    $main = New-TaskObj '词汇花园' $true 'check' '过一关约5分钟。工作台「词汇花园」页签，点当前关卡配对就行。保底版：只配对1组也算，约1分钟。'
    $main.id = 'ielts-default-main'
    [void]$cat.tasks.Add($main)
    $shot = New-TaskObj '截图记星 ⭐' $true 'check' '截图发到雅思侧聊，Nyx 当场记星和具体表扬。'
    $shot.id = 'ielts-default-shot'
    [void]$cat.tasks.Add($shot)
    return $cat
}
function New-CheckinTasks {
    # v27: 日常格两行签到(她2026-12-31要求加进日常栏); id 固定, 迁移和去重都认它
    $cliff = New-TaskObj 'CLIFF签到' $true 'check' '每天约11:33 Nyx先问电脑打开没，你说打开了她再签。签上后自己打勾。'
    $cliff.id = 'cliff-checkin'
    $wb = New-TaskObj 'WorkBuddy签到' $true 'check' '桌面客户端点头像→Buddy加油站/签到领积分，自己点。积分当月有效，月底清零。'
    $wb.id = 'workbuddy-checkin'
    return @($cliff, $wb)
}
function Migrate-CheckinTasks($cats) {
    # v27: 日常格没有这两行就补上(插在喝水行之后, 找不到喝水加到末尾); 已有就不动, 保留她的打勾
    # v47: 全表查存在——她把签到行移到别的格, 重启不能在日常格再补一行重复的
    $slot0 = $cats | Where-Object { [int]$_.slot -eq 0 } | Select-Object -First 1
    if (-not $slot0) { return }
    $missing = New-Object System.Collections.ArrayList
    foreach ($nt in (New-CheckinTasks)) {
        $exists = $false
        foreach ($cat in $cats) {
            foreach ($tk in $cat.tasks) {
                if (([string]$tk.id) -eq $nt.id -or ([string]$tk.title) -eq $nt.title) { $exists = $true; break }
            }
            if ($exists) { break }
        }
        if (-not $exists) { [void]$missing.Add($nt) }
    }
    if ($missing.Count -eq 0) { return }
    $waterIdx = -1
    for ($i = 0; $i -lt $slot0.tasks.Count; $i++) {
        if (([string]$slot0.tasks[$i].kind) -eq 'water' -or ([string]$slot0.tasks[$i].title) -like '喝水*') { $waterIdx = $i; break }
    }
    if ($waterIdx -ge 0) {
        for ($j = $missing.Count - 1; $j -ge 0; $j--) { $slot0.tasks.Insert($waterIdx + 1, $missing[$j]) }
    } else {
        foreach ($nt in $missing) { [void]$slot0.tasks.Add($nt) }
    }
}
function New-PpureCheckinTask {
    # v28 加进项目栏, v29 她2026-12-31选定挪到日常栏和另外两个签到放一起;
    # recurring 每日任务: Process-CrossDay 跨天保留行并重置 done, 每天重新打勾
    $t = New-TaskObj 'Muse额度签到' $true 'check' 'Telegram 的 Ppure Store Bot 里点签到，漏签重算。免费领取暂停中，不要买次数。'
    $t.id = 'ppure-checkin'
    return $t
}
function Migrate-PpureCheckinTask($cats) {
    # v29: 「Muse额度签到」挪到日常格和 CLIFF/WorkBuddy 签到放一起(她2026-12-31选定)。
    # v47: 只在全表都没有这一行时才往日常格补; 她手动把这行移到别的格, 重启不许搬回来
    # (以前每次启动都把项目格里的 ppure 行搬回日常, 她移动过的位置第二天就复原)。
    # 日常和项目两边都有(重复)时保留日常的、删项目的。
    $slot0 = $cats | Where-Object { [int]$_.slot -eq 0 } | Select-Object -First 1
    $slot1 = $cats | Where-Object { [int]$_.slot -eq 1 } | Select-Object -First 1
    if (-not $slot0) { return }
    $isPpure = { param($tk) (([string]$tk.id) -eq 'ppure-checkin' -or ([string]$tk.title) -eq 'Muse额度签到') }
    $inDaily = $null
    foreach ($tk in $slot0.tasks) { if (& $isPpure $tk) { $inDaily = $tk; break } }
    $inProject = $null
    if ($slot1) { foreach ($tk in $slot1.tasks) { if (& $isPpure $tk) { $inProject = $tk; break } } }
    if ($inDaily) {
        if ($inProject) { [void]$slot1.tasks.Remove($inProject) }
        return
    }
    if ($inProject) { return }  # 她自己移到项目格的, 尊重她的位置
    foreach ($cat in $cats) {
        foreach ($tk in $cat.tasks) { if (& $isPpure $tk) { return } }  # 在其他格, 同样不动
    }
    $row = New-PpureCheckinTask
    # 插入位置: WorkBuddy签到之后 > CLIFF签到之后 > 喝水之后 > 末尾
    $anchorIdx = -1
    foreach ($anchor in @(@('workbuddy-checkin', 'WorkBuddy签到'), @('cliff-checkin', 'CLIFF签到'))) {
        for ($i = 0; $i -lt $slot0.tasks.Count; $i++) {
            if (([string]$slot0.tasks[$i].id) -eq $anchor[0] -or ([string]$slot0.tasks[$i].title) -eq $anchor[1]) { $anchorIdx = $i; break }
        }
        if ($anchorIdx -ge 0) { break }
    }
    if ($anchorIdx -lt 0) {
        for ($i = 0; $i -lt $slot0.tasks.Count; $i++) {
            if (([string]$slot0.tasks[$i].kind) -eq 'water' -or ([string]$slot0.tasks[$i].title) -like '喝水*') { $anchorIdx = $i; break }
        }
    }
    if ($anchorIdx -ge 0) { $slot0.tasks.Insert($anchorIdx + 1, $row) }
    else { [void]$slot0.tasks.Add($row) }
}
function New-VitaminTask {
    # v35: 日常格加「吃维生素」每日行(她2027-01-01要求, 每日重置打勾)
    $t = New-TaskObj '吃维生素' $true 'check' 'D3 随餐 2 粒，维C 1 粒，吃了打勾。'
    $t.id = 'daily-vitamin'
    return $t
}
function Migrate-VitaminTask($cats) {
    # v47: 全表查存在, 她把吃维生素移到别的格, 重启不能在日常格再补一行重复的
    $slot0 = $cats | Where-Object { [int]$_.slot -eq 0 } | Select-Object -First 1
    if (-not $slot0) { return }
    foreach ($cat in $cats) {
        foreach ($tk in $cat.tasks) {
            if (([string]$tk.id) -eq 'daily-vitamin' -or ([string]$tk.title) -eq '吃维生素') {
                $tk.note = 'D3 随餐 2 粒，维C 1 粒，吃了打勾。'
                return
            }
        }
    }
    $anchorIdx = -1
    for ($i = 0; $i -lt $slot0.tasks.Count; $i++) {
        if (([string]$slot0.tasks[$i].title) -eq '晚上喝镁') { $anchorIdx = $i; break }
    }
    if ($anchorIdx -ge 0) { $slot0.tasks.Insert($anchorIdx + 1, (New-VitaminTask)) }
    else { [void]$slot0.tasks.Add((New-VitaminTask)) }
}
function New-VaselineTask {
    # v48: 日常格左列加「凡士林护唇」每日行(她2027-01-02要求, 每日重置打勾)
    $t = New-TaskObj '凡士林护唇' $true 'check' '睡前厚涂一层当唇膜，别舔、别撕死皮，涂了打勾。'
    $t.id = 'daily-vaseline'
    return $t
}
function Migrate-VaselineTask($cats) {
    # v48: 全表查存在, 她把凡士林护唇移到别的格, 重启不能在日常格再补一行重复的(同 v47 吃维生素)
    $slot0 = $cats | Where-Object { [int]$_.slot -eq 0 } | Select-Object -First 1
    if (-not $slot0) { return }
    foreach ($cat in $cats) {
        foreach ($tk in $cat.tasks) {
            if (([string]$tk.id) -eq 'daily-vaseline' -or ([string]$tk.title) -eq '凡士林护唇') {
                $tk.note = '睡前厚涂一层当唇膜，别舔、别撕死皮，涂了打勾。'
                return
            }
        }
    }
    # 位置: 「涂大宝」之后、「晚上喝镁」之前(晚间护理顺序); 酸夜只改涂大宝的显示标题, 存的标题不变, 锚点不受影响
    $anchorIdx = -1
    for ($i = 0; $i -lt $slot0.tasks.Count; $i++) {
        if (([string]$slot0.tasks[$i].title) -eq '涂大宝') { $anchorIdx = $i; break }
    }
    if ($anchorIdx -ge 0) { $slot0.tasks.Insert($anchorIdx + 1, (New-VaselineTask)); return }
    for ($i = 0; $i -lt $slot0.tasks.Count; $i++) {
        if (([string]$slot0.tasks[$i].title) -eq '晚上喝镁') { $anchorIdx = $i; break }
    }
    if ($anchorIdx -ge 0) { $slot0.tasks.Insert($anchorIdx, (New-VaselineTask)) }
    else { [void]$slot0.tasks.Add((New-VaselineTask)) }
}
function New-DefaultCats {
    $cats = New-Object System.Collections.ArrayList
    $daily = New-CatObj 0 '日常' '' $true
    [void]$daily.tasks.Add((New-TaskObj '喝水 1500ml' $true 'water'))
    foreach ($ct in (New-CheckinTasks)) { [void]$daily.tasks.Add($ct) }
    [void]$daily.tasks.Add((New-PpureCheckinTask))
    [void]$daily.tasks.Add((New-TaskObj '涂大宝' $true 'check'))
    [void]$daily.tasks.Add((New-VaselineTask))
    [void]$daily.tasks.Add((New-TaskObj '晚上喝镁' $true 'check'))
    [void]$daily.tasks.Add((New-VitaminTask))
    [void]$cats.Add($daily)
    $project = New-CatObj 1 '项目' '' $true
    [void]$project.tasks.Add((New-TaskObj '公众号' $true 'check'))
    [void]$cats.Add($project)
    [void]$cats.Add((New-FitnessCat))
    [void]$cats.Add((New-IeltsCat))
    return $cats
}
function Write-JsonAtomic([string]$path, [string]$json, [bool]$keepBak = $false) {
    # v47: 先把完整内容写到 .tmp 再整份换过去。以前直接 Set-Content 覆盖,
    # 写一半被关机/更新重启打断, data.json 就成半截坏文件, 下次启动读坏重置默认, 任务全没。
    # keepBak 时换之前把上一份好数据留成 .bak, 读坏时能恢复。
    $tmpPath = $path + '.tmp'
    [IO.File]::WriteAllText($tmpPath, $json, [Text.UTF8Encoding]::new($true))
    if ($keepBak -and (Test-Path $path)) {
        try { Copy-Item $path ($path + '.bak') -Force } catch {}
    }
    Move-Item $tmpPath $path -Force
}
function Save-Data {
    try {
        $catArr = @()
        foreach ($cat in $script:cats) {
            $catArr += [ordered]@{
                slot = [int]$cat.slot; title = [string]$cat.title
                placeholder = [string]$cat.placeholder; enabled = [bool]$cat.enabled
                tasks = @($cat.tasks)
            }
        }
        $out = [ordered]@{ date = $script:dataDate; categories = $catArr }
        Write-JsonAtomic $dataPath ($out | ConvertTo-Json -Depth 6) $true
    } catch {
        # 保存失败绝不能静默: 记日志, 托盘在就弹一句, 免得她以为存上了、第二天才发现没了
        Write-ErrorLog 'Save-Data' $_
        try {
            if ($script:tray) { $script:tray.ShowBalloonTip(4000, 'Nyx 桌面四宫格', '刚才的改动没存上, 先别关机, 告诉 Nyx 一声', [System.Windows.Forms.ToolTipIcon]::Warning) }
        } catch {}
    }
}
function Try-ParseDataFile([string]$path) {
    # 解析一份 data.json, 成功返回 date+cats, 坏了/结构不对返回 $null(不抛, 让调用方走恢复)
    try {
        $raw = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $raw.categories) { return $null }
        $loaded = New-Object System.Collections.ArrayList
        foreach ($rc in @($raw.categories)) {
            $cat = New-CatObj ([int]$rc.slot) ([string]$rc.title) ([string]$rc.placeholder) ([bool]$rc.enabled)
            foreach ($rt in @($rc.tasks)) {
                if ($null -eq $rt -or -not ([string]$rt.title)) { continue }
                $t = New-TaskObj ([string]$rt.title) ([bool]$rt.recurring) ([string]$rt.kind)
                if ($rt.id) { $t.id = [string]$rt.id }
                $t.done = [bool]$rt.done
                if ($null -ne $rt.count) { $t.count = [int]$rt.count }
                if ($rt.note) { $t.note = [string]$rt.note }
                [void]$cat.tasks.Add($t)
            }
            [void]$loaded.Add($cat)
        }
        if ($loaded.Count -ne 4) { return $null }
        $dateStr = TodayStr
        if ($raw.date) { $dateStr = [string]$raw.date }
        return [pscustomobject]@{ date = $dateStr; cats = $loaded }
    } catch { return $null }
}
function Load-Data {
    $script:cats = New-DefaultCats
    $script:dataDate = TodayStr
    $parsed = $null
    if (Test-Path $dataPath) { $parsed = Try-ParseDataFile $dataPath }
    if (-not $parsed -and (Test-Path ($dataPath + '.bak'))) {
        # v47: data.json 读坏先用上一份好备份恢复, 不再直接重置默认把她加的任务全清掉
        $parsed = Try-ParseDataFile ($dataPath + '.bak')
        if ($parsed) { Write-ErrorLog 'Load-Data' 'data.json 读坏, 已用 data.json.bak 恢复' }
    }
    if (-not $parsed) {
        if (Test-Path $dataPath) {
            # 两份都坏才用默认, 坏文件先另存一份留底, 不让启动后的 Save-All 把它无声覆盖掉
            try { Copy-Item $dataPath ($dataPath + '.corrupt-' + (Get-Date).ToString('yyyyMMddHHmmss')) -Force } catch {}
            Write-ErrorLog 'Load-Data' 'data.json 与 .bak 都读坏, 已另存坏文件并用默认数据'
        }
        return
    }
    $script:dataDate = $parsed.date
    $loaded = $parsed.cats
    # v8: 只填仍空着的左下格; 她已命名或加过任务就不动她的数据
    $slot2 = $loaded | Where-Object { [int]$_.slot -eq 2 } | Select-Object -First 1
    if ($slot2 -and -not $slot2.enabled -and -not ([string]$slot2.title).Trim() -and $slot2.tasks.Count -eq 0) {
        $loaded[$loaded.IndexOf($slot2)] = New-FitnessCat
    }
    # v11: 右下格仍空着才改成雅思学习; 她已命名或加过任务就不动, 远程计划也不会写入
    $slot3 = $loaded | Where-Object { [int]$_.slot -eq 3 } | Select-Object -First 1
    if ($slot3 -and -not $slot3.enabled -and -not ([string]$slot3.title).Trim() -and $slot3.tasks.Count -eq 0) {
        $loaded[$loaded.IndexOf($slot3)] = New-IeltsCat
    }
    # v16: 阅读搬进右下格与雅思同格, 格名改「学习」
    $slot3b = $loaded | Where-Object { [int]$_.slot -eq 3 } | Select-Object -First 1
    if ($slot3b -and ([string]$slot3b.title).Trim() -eq '雅思学习') { $slot3b.title = '学习' }
    # v47: 不再清日常格里的 reading- 行——她把阅读行移到日常格是她的安排, 重启不能删掉
    $script:cats = $loaded
    Migrate-WinterTasks $script:cats
    Migrate-RestoreFitnessNames $script:cats
    Migrate-CheckinTasks $script:cats
    Migrate-PpureCheckinTask $script:cats
    Migrate-VitaminTask $script:cats
    Migrate-VaselineTask $script:cats
}
function Load-History {
    $script:history = @{}
    if (Test-Path $historyPath) {
        try {
            $raw = Get-Content $historyPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($raw.days) {
                foreach ($prop in $raw.days.PSObject.Properties) {
                    $catArr = @()
                    foreach ($rc in @($prop.Value.cats)) {
                        $catArr += [pscustomobject]@{ planned = [int]$rc.planned; score = [double]$rc.score }
                    }
                    $script:history[$prop.Name] = $catArr
                }
            }
        } catch { $script:history = @{} }
    }
}
function Save-History {
    # 只保留最近 90 天, 够月视图慢慢长满, 文件也不会无限变大
    $cutoff = (Get-Date).Date.AddDays(-90).ToString('yyyy-MM-dd')
    foreach ($k in @($script:history.Keys)) {
        if ($k -lt $cutoff) { $script:history.Remove($k) }
    }
    $days = [ordered]@{}
    foreach ($k in ($script:history.Keys | Sort-Object)) {
        $days[$k] = [ordered]@{ cats = @($script:history[$k]) }
    }
    try { Write-JsonAtomic $historyPath ([ordered]@{ days = $days } | ConvertTo-Json -Depth 6) } catch { Write-ErrorLog 'Save-History' $_ }
}
# ---------- v41 回顾: 最近30天任务明细快照(review.json, 与 history 完成率分开存) ----------
function Load-Review {
    $script:reviewDays = @{}
    if (Test-Path $reviewPath) {
        try {
            $raw = Get-Content $reviewPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($raw.days) {
                foreach ($prop in $raw.days.PSObject.Properties) {
                    $catArr = @()
                    foreach ($rc in @($prop.Value.cats)) {
                        $taskArr = @()
                        foreach ($rt in @($rc.tasks)) {
                            $taskArr += [pscustomobject]@{ title = [string]$rt.title; done = [bool]$rt.done; count = $(if ($null -ne $rt.count) { [int]$rt.count } else { 0 }) }
                        }
                        $catArr += [pscustomobject]@{ slot = [int]$rc.slot; title = [string]$rc.title; en = [string]$rc.en; tasks = $taskArr }
                    }
                    $script:reviewDays[$prop.Name] = $catArr
                }
            }
        } catch { $script:reviewDays = @{} }
    }
}
function Save-Review {
    # 只保留最近30天明细; 超期只删明细, history 完成率不动
    $cutoff = (Get-Date).Date.AddDays(-29).ToString('yyyy-MM-dd')
    foreach ($k in @($script:reviewDays.Keys)) {
        if ($k -lt $cutoff) { $script:reviewDays.Remove($k) }
    }
    $days = [ordered]@{}
    foreach ($k in ($script:reviewDays.Keys | Sort-Object)) {
        $days[$k] = [ordered]@{ cats = @($script:reviewDays[$k]) }
    }
    try { Write-JsonAtomic $reviewPath ([ordered]@{ days = $days } | ConvertTo-Json -Depth 6) } catch { Write-ErrorLog 'Save-Review' $_ }
}
function Update-ReviewSnapshot([string]$dateStr = '') {
    # 把当前四格任务拍成该日明细快照(格名/英文标签/标题/完成/顺序, 喝水记 count)
    if (-not $dateStr) { $dateStr = TodayStr }
    $catArr = @()
    foreach ($cat in ($script:cats | Sort-Object { [int]$_.slot })) {
        $taskArr = @()
        if ($cat.enabled) {
            foreach ($t in $cat.tasks) {
                if (-not (Is-TaskShownToday $cat $t)) { continue }
                $done = [bool]$t.done
                if ($t.kind -eq 'water') { $done = ([int]$t.count -ge 3) }
                $taskArr += [pscustomobject]@{ title = [string]$t.title; done = $done; count = [int]$t.count }
            }
        }
        $catArr += [pscustomobject]@{ slot = [int]$cat.slot; title = [string]$cat.title; en = $script:enLabels[[int]$cat.slot]; tasks = $taskArr }
    }
    $script:reviewDays[$dateStr] = $catArr
    Save-Review
}
function Get-TodayFitnessTitles {
    # v22: 体态健身格只推今天要练的。周二/周五腿臀抗阻, 其余日子体态二选一, 周日恢复
    $today = Get-Date
    $key = $today.ToString('yyyy-MM-dd')
    if ($key -eq '2026-12-30') { return @('热身：原地踏步摆臂1分钟','B1 墙面推撑 8次×2组','B2 坐床沿起立 8次×2组') }
    if ($key -eq '2026-12-31') { return @('热身：原地踏步摆臂1分钟','A 欧阳春晓翼状肩胛8分钟','B1 墙面推撑 8次×2组') }
    switch ([int]$today.DayOfWeek) {
        2 { return @('热身：原地踏步摆臂1分钟','B2 坐床沿起立 8次×2组','B3 床上臀桥 10次×2组','B4 扶墙提踵 12次×2组') }
        5 { return @('热身：原地踏步摆臂1分钟','B2 坐床沿起立 8次×2组','B3 床上臀桥 10次×2组','B4 扶墙提踵 12次×2组') }
        0 { return @('热身：原地踏步摆臂1分钟','B4 扶墙提踵 12次×2组') }
        default { return @('热身：原地踏步摆臂1分钟','A 欧阳春晓翼状肩胛8分钟','B1 墙面推撑 8次×2组') }
    }
}
function Is-TaskShownToday($cat, $task) {
    if ([int]$cat.slot -ne 2) { return $true }
    if (-not $script:fitnessVideos.ContainsKey([string]$task.title)) { return $true }
    return (Get-TodayFitnessTitles) -contains [string]$task.title
}
function Get-CatScore($cat) {
    # 返回 planned(计划件数) 和 score(完成折算件数, 喝水按 count/3)
    $planned = 0; $score = 0.0
    if ($cat.enabled) {
        $choicePlanned = $false; $aDone = $false; $bTotal = 0; $bDone = 0
        foreach ($t in $cat.tasks) {
            if (-not (Is-TaskShownToday $cat $t)) { continue }
            if ([string]$t.title -eq 'B4 扶墙提踵 12次×2组') { continue }
            if ($t.kind -eq 'choice' -or $t.kind -eq 'choiceB') {
                # A/B 二选一: 整组只算一件; A 做完算满, B 四件做几件算几分之几, 取高者不叠加
                if (-not $choicePlanned) { $planned++; $choicePlanned = $true }
                if ($t.kind -eq 'choice') { if ($t.done) { $aDone = $true } }
                else { $bTotal++; if ($t.done) { $bDone++ } }
                continue
            }
            $planned++
            if ($t.kind -eq 'water') { $score += ([Math]::Min(3, [int]$t.count) / 3.0) }
            elseif ($t.done) { $score += 1.0 }
        }
        $bFrac = 0.0
        if ($bTotal -gt 0) { $bFrac = $bDone / [double]$bTotal }
        $score += [Math]::Max($(if ($aDone) { 1.0 } else { 0.0 }), $bFrac)
    }
    [pscustomobject]@{ planned = $planned; score = [Math]::Round($score, 3) }
}
function Update-TodaySnapshot {
    $catArr = @()
    foreach ($cat in $script:cats) { $catArr += (Get-CatScore $cat) }
    $script:history[(TodayStr)] = $catArr
    Save-History
}
function Save-All {
    Save-Data
    Update-TodaySnapshot
    Update-ReviewSnapshot
}
function Process-CrossDay {
    # 跨天: 每天都有的任务重置; 一次性任务做完的清掉, 没做完的留到今天
    if ($script:dataDate -eq (TodayStr)) { return $false }
    # v41: 重置前先把旧日期的明细快照补上(关机过夜时昨天的样子留住), 已有不覆盖
    if ($script:dataDate -and -not $script:reviewDays.ContainsKey([string]$script:dataDate)) {
        try { Update-ReviewSnapshot ([string]$script:dataDate) } catch { Write-ErrorLog 'CrossDay-ReviewSnapshot' $_ }
    }
    foreach ($cat in $script:cats) {
        $keep = New-Object System.Collections.ArrayList
        foreach ($t in $cat.tasks) {
            if ($t.recurring) {
                $t.done = $false; $t.count = 0
                [void]$keep.Add($t)
            } elseif (-not $t.done) {
                [void]$keep.Add($t)
            }
        }
        $cat.tasks = $keep
    }
    $script:dataDate = TodayStr
    Save-All
    return $true
}
function Load-Settings {
    $script:settings = [pscustomobject]@{ left = -1; top = -1; version = 0; paperOpacity = 0.68; autoStartOff = $false; chartForm = 'BARS' }
    if (Test-Path $settingsPath) {
        try {
            $raw = Get-Content $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $raw.left) { $script:settings.left = [double]$raw.left }
            if ($null -ne $raw.top) { $script:settings.top = [double]$raw.top }
            if ($null -ne $raw.version) { $script:settings.version = [int]$raw.version }
            if ($null -ne $raw.paperOpacity) {
                # v38 档位改为 82/68/52/38/0, 旧值映射到最近新档(她选的只剩字0保持0)
                $oldOp = [double]$raw.paperOpacity
                $nearest = 0.68; $bestDiff = 9.0
                foreach ($lv in @(0.82, 0.68, 0.52, 0.38, 0.0)) {
                    $diff = [Math]::Abs($oldOp - $lv)
                    if ($diff -lt $bestDiff) { $bestDiff = $diff; $nearest = $lv }
                }
                $script:settings.paperOpacity = $nearest
            }
            if ($null -ne $raw.autoStartOff) { $script:settings.autoStartOff = [bool]$raw.autoStartOff }
            if ($null -ne $raw.chartForm -and @('BARS','CALENDAR','TREND','DOTS') -contains [string]$raw.chartForm) { $script:settings.chartForm = [string]$raw.chartForm }
        } catch {}
    }
}
function Save-Settings {
    if ($script:loading -or $null -eq $script:window) { return }
    $script:settings.left = [Math]::Round($script:window.Left)
    $script:settings.top = [Math]::Round($script:window.Top)
    $script:settings.version = 8
    try { Write-JsonAtomic $settingsPath ($script:settings | ConvertTo-Json) } catch {}
}

function Download-Bytes([string]$url) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $req = [Net.HttpWebRequest]::Create($url)
    $req.UserAgent = 'NyxDesktopFourGrid'
    $req.Timeout = 6000; $req.ReadWriteTimeout = 6000
    $resp = $req.GetResponse()
    try {
        $ms = New-Object IO.MemoryStream
        $resp.GetResponseStream().CopyTo($ms)
        return $ms.ToArray()
    } finally { $resp.Close() }
}
function Try-GitHubUpdate {
    # 返回 latest / failed; 有新版且验签通过时替换程序并自动重启(不返回)
    try {
        $stamp = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $manifest = $null
        foreach ($u in $script:updateManifestUrls) {
            try { $manifest = [Text.Encoding]::UTF8.GetString((Download-Bytes "$u`?t=$stamp")) | ConvertFrom-Json; break } catch {}
        }
        if ($null -eq $manifest) { return 'failed' }
        $newVersion = [int]$manifest.version
        if ($newVersion -le $script:appVersion) { return 'latest' }
        $bytes = $null
        foreach ($u in $script:updateFileUrls) {
            try { $bytes = Download-Bytes "$u`?t=$stamp"; break } catch {}
        }
        if ($null -eq $bytes -or $bytes.Length -lt 10000 -or $bytes.Length -gt 500000) { return 'failed' }
        $sha = [Security.Cryptography.SHA256]::Create()
        $hash = ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-','').ToLowerInvariant()
        if ($hash -ne ([string]$manifest.sha256).ToLowerInvariant()) { return 'failed' }
        $rsa = [Security.Cryptography.RSACryptoServiceProvider]::new()
        $rsa.ImportCspBlob([Convert]::FromBase64String($script:updatePublicKeyB64))
        $sigOk = $rsa.VerifyData($bytes, [Security.Cryptography.CryptoConfig]::MapNameToOID('SHA256'), [Convert]::FromBase64String([string]$manifest.signature))
        if (-not $sigOk) { return 'failed' }
        $text = [Text.Encoding]::UTF8.GetString($bytes)
        if ($text -notlike "*NyxDesktopFourGridSingleInstanceV$newVersion*") { return 'failed' }
        $selfPath = Join-Path $scriptDir 'four-grid.ps1'
        Copy-Item $selfPath (Join-Path $scriptDir 'four-grid.ps1.bak') -Force
        $tmpPath = Join-Path $scriptDir 'four-grid.ps1.update'
        [IO.File]::WriteAllBytes($tmpPath, $bytes)
        Move-Item $tmpPath $selfPath -Force
        Start-Process 'powershell.exe' -ArgumentList @('-STA','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File', $selfPath)
        exit
    } catch {
        Write-ErrorLog 'GitHubUpdate' $_
        return 'failed'
    }
}
function Sync-RemotePlan([int]$slotNum, [string]$slotTitle, $urls, [string]$prefix, [bool]$insertAtEnd) {
    # 拉取今日远程安排并写入指定格子。只认 date=今天的计划; 只动指定前缀任务,
    # 她手动加的任务保留; 同 id 保留已勾状态; 拉取/校验失败静默保留本地, 不弹窗
    # v47: 原地更新, 绝不整格重建。旧版把格子重排成「手动行一堆+远程行一堆」,
    # 她移动过的位置每次同步(启动/每小时/跨天)都被冲回原样, 这是「移动第二天复原」的根源之一。
    # 现在: 已有的远程行不管被她移到哪一格、哪个位置, 就地改标题/备注, 位置和打勾不动;
    # 计划里没了的远程行删掉; 新出现的远程行才插入目标格; 手动行一根手指都不碰。
    try {
        $slot3 = $script:cats | Where-Object { [int]$_.slot -eq $slotNum } | Select-Object -First 1
        if (-not $slot3 -or -not $slot3.enabled -or ([string]$slot3.title).Trim() -ne $slotTitle) { return $false }
        $stamp = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $plan = $null
        foreach ($u in $urls) {
            try { $plan = [Text.Encoding]::UTF8.GetString((Download-Bytes "$u`?t=$stamp")) | ConvertFrom-Json; break } catch {}
        }
        if ($null -eq $plan) { return $false }
        if ([string]$plan.date -ne (TodayStr)) {
            # 计划不是今天(未来或过期): 清掉本地已应用的该前缀任务, 免得残留;
            # 只删该前缀(全表查, 她移走的远程行也算残留), 手动任务/其他前缀/顺序不动
            $removed = $false
            foreach ($cat in $script:cats) {
                $kept = New-Object System.Collections.ArrayList
                foreach ($t in $cat.tasks) {
                    if (([string]$t.id) -like ($prefix + '-*')) { $removed = $true }
                    else { [void]$kept.Add($t) }
                }
                $cat.tasks = $kept
            }
            if (-not $removed) { return $false }
            Save-All
            try { if ($null -ne $frontPanel -and -not $script:showingBack) { Render-Front } } catch { Write-ErrorLog 'RemotePlan-Render' $_ }
            return $true
        }
        $remote = @($plan.tasks)
        if ($remote.Count -lt 1 -or $remote.Count -gt 4) { return $false }
        $clean = @()
        $cleanById = @{}
        foreach ($rt in $remote) {
            $id = ([string]$rt.id).Trim()
            $title = ([string]$rt.title).Trim()
            $note = ([string]$rt.note).Trim()
            if ($id -notmatch ('^' + $prefix + '-[A-Za-z0-9-]+$')) { return $false }
            if ($title.Length -lt 1 -or $title.Length -gt 60) { return $false }
            if ($note.Length -gt 200) { $note = $note.Substring(0, 200) }
            $row = [pscustomobject]@{ id = $id; title = $title; note = $note }
            $clean += $row
            $cleanById[$id] = $row
        }
        # 与本地远程任务一致就不动, 免得每小时重绘。按 id 对比不看顺序:
        # 她把远程行上下移动过, 不算「不一致」, 不能因此触发重排
        $localRemote = @()
        foreach ($cat in $script:cats) {
            foreach ($t in $cat.tasks) {
                if (([string]$t.id) -like ($prefix + '-*')) { $localRemote += $t }
            }
        }
        $same = ($localRemote.Count -eq $clean.Count)
        if ($same) {
            foreach ($rt in $clean) {
                $match = $null
                foreach ($t in $localRemote) { if ([string]$t.id -eq $rt.id) { $match = $t; break } }
                if (-not $match -or [string]$match.title -ne $rt.title -or [string]$match.note -ne $rt.note) { $same = $false; break }
            }
        }
        if ($same) { return $false }
        # 原地更新: 遍历每一格, 远程行就地改内容保位置保打勾, 计划里没了的删, 重复的只留第一份
        $seen = @{}
        foreach ($cat in $script:cats) {
            $kept = New-Object System.Collections.ArrayList
            foreach ($t in $cat.tasks) {
                $tid = [string]$t.id
                if ($tid -like ($prefix + '-*')) {
                    if ($cleanById.ContainsKey($tid) -and -not $seen.ContainsKey($tid)) {
                        $t.title = $cleanById[$tid].title
                        $t.note = $cleanById[$tid].note
                        $t.recurring = $true
                        $t.kind = 'check'
                        $seen[$tid] = $true
                        [void]$kept.Add($t)
                    }
                    # 计划里没了或重复行: 不加进 kept, 等于删掉
                } else {
                    [void]$kept.Add($t)
                }
            }
            $cat.tasks = $kept
        }
        # 新出现的远程行插入目标格: insertAtEnd 加到格尾, 否则插到该前缀已有行之前(没有就格头)
        $newRows = @($clean | Where-Object { -not $seen.ContainsKey($_.id) })
        if ($newRows.Count -gt 0) {
            $insertIdx = $slot3.tasks.Count
            if (-not $insertAtEnd) {
                $insertIdx = 0
                for ($i = 0; $i -lt $slot3.tasks.Count; $i++) {
                    if (([string]$slot3.tasks[$i].id) -like ($prefix + '-*')) { $insertIdx = $i; break }
                }
            }
            foreach ($rt in $newRows) {
                $task = New-TaskObj $rt.title $true 'check' $rt.note
                $task.id = $rt.id
                $slot3.tasks.Insert($insertIdx, $task)
                $insertIdx++
            }
        }
        Save-All
        try { if ($null -ne $frontPanel -and -not $script:showingBack) { Render-Front } } catch { Write-ErrorLog 'RemotePlan-Render' $_ }
        return $true
    } catch {
        Write-ErrorLog 'RemotePlan' $_
        return $false
    }
}
function Sync-IeltsPlan { return (Sync-RemotePlan 3 '学习' $script:ieltsPlanUrls 'ielts' $false) }
function Sync-ReadingPlan { return (Sync-RemotePlan 3 '学习' $script:readingPlanUrls 'reading' $true) }
function Sync-BossPlan { return (Sync-RemotePlan 1 '项目' $script:bossPlanUrls 'boss' $true) }
function Sync-ToutiaoPlan { return (Sync-RemotePlan 1 '项目' $script:toutiaoPlanUrls 'toutiao' $true) }
function Sync-EditingPlan { return (Sync-RemotePlan 1 '项目' $script:editingPlanUrls 'editing' $true) }
[void](Try-GitHubUpdate)

Load-Data
Load-History
Load-Review
Load-Settings
[void](Process-CrossDay)
Save-All
[void](Sync-IeltsPlan)
[void](Sync-ReadingPlan)
[void](Sync-BossPlan)
[void](Sync-ToutiaoPlan)
[void](Sync-EditingPlan)

# ---------- 小工具: 造控件 ----------
function New-Text([string]$text, [double]$size, [string]$color, [bool]$bold) {
    $tb = [Windows.Controls.TextBlock]::new()
    $tb.Text = $text; $tb.FontSize = $size; $tb.Foreground = Brush $color
    if ($bold) { $tb.FontWeight = 'SemiBold' }
    $tb.VerticalAlignment = 'Center'
    return $tb
}
function New-TextW([string]$text, [double]$size, [string]$color, [string]$weight) {
    $tb = New-Text $text $size $color $false
    $tb.FontWeight = $weight
    return $tb
}
function New-CircleBtn([string]$glyph, [double]$diameter, [string]$bg, [string]$fg, [double]$fontSize) {
    $b = [Windows.Controls.Border]::new()
    $b.Width = $diameter; $b.Height = $diameter
    $b.CornerRadius = [Windows.CornerRadius]::new($diameter / 2)
    $b.Background = Brush $bg; $b.Cursor = [Windows.Input.Cursors]::Hand
    $tb = New-Text $glyph $fontSize $fg $false
    $tb.HorizontalAlignment = 'Center'; $tb.VerticalAlignment = 'Center'
    $b.Child = $tb
    return $b
}
function New-InlineInput([string]$hint) {
    $wrap = [Windows.Controls.Border]::new()
    $wrap.BorderBrush = Brush $script:cLineStrong; $wrap.BorderThickness = [Windows.Thickness]::new(0,0,0,1)
    $wrap.Padding = [Windows.Thickness]::new(2,2,2,3)
    $tb = [Windows.Controls.TextBox]::new()
    $tb.BorderThickness = [Windows.Thickness]::new(0)
    $tb.Background = [Windows.Media.Brushes]::Transparent
    $tb.FontSize = 14; $tb.Foreground = Brush $script:cInk
    $tb.ToolTip = $hint
    $wrap.Child = $tb
    return $wrap
}

# ---------- 窗口骨架 ----------
$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1040" SizeToContent="Height" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" Topmost="False" ShowInTaskbar="False"
        ResizeMode="NoResize" Title="Nyx 桌面四宫格" FontFamily="Microsoft YaHei UI">
  <Grid>
    <Border x:Name="Paper" CornerRadius="14" Margin="12" Padding="36,28,36,20" MinHeight="776">
      <Border.Background>
        <SolidColorBrush Color="#F7F4EF"/>
      </Border.Background>
      <Border.RenderTransform>
        <ScaleTransform x:Name="PaperScale" ScaleX="1" ScaleY="1"/>
      </Border.RenderTransform>
      <Grid>
        <StackPanel x:Name="FrontPanel"/>
        <StackPanel x:Name="BackPanel" Visibility="Collapsed"/>
      </Grid>
    </Border>
    <Polygon x:Name="FoldCorner" Points="0,36 36,36 36,0" Fill="#E3DED4" Stroke="#CFC8BA" StrokeThickness="1"
             HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,12,12"
             Cursor="Hand" ToolTip="翻到近30天"/>
  </Grid>
</Window>
"@
$reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml))
$script:window = [Windows.Markup.XamlReader]::Load($reader)
$window = $script:window
$paper = $window.FindName('Paper')
[Windows.Media.TextOptions]::SetTextFormattingMode($window, [Windows.Media.TextFormattingMode]::Display)
[Windows.Media.TextOptions]::SetTextRenderingMode($window, [Windows.Media.TextRenderingMode]::ClearType)
$window.UseLayoutRounding = $true
$window.SnapsToDevicePixels = $true
$paperScale = $window.FindName('PaperScale')
$paper.RenderTransformOrigin = [Windows.Point]::new(0.5, 0.5)
Load-Settings
Apply-PaperOpacity
$frontPanel = $window.FindName('FrontPanel')
$backPanel = $window.FindName('BackPanel')
$foldCorner = $window.FindName('FoldCorner')
Apply-PaperOpacity

# ---------- 正面 ----------
function Move-TaskStep($cat, $task, [int]$delta) {
    # v47: 上移/下移只和「看得见的同列邻居」交换位置, 换完立刻落盘。
    # 旧版直接和列表里相邻行交换: 日常格里左列任务的邻居常是右列签到行,
    # 换完画面没变化, 她以为移动没生效; 体态格里邻居可能是今天不显示的行, 同理。
    $checkinIds = @('cliff-checkin', 'workbuddy-checkin', 'ppure-checkin')
    $taskIsCheckin = $checkinIds -contains [string]$task.id
    $visible = @()
    foreach ($t in $cat.tasks) {
        if (-not (Is-TaskShownToday $cat $t)) { continue }
        if ([int]$cat.slot -eq 0 -and (($checkinIds -contains [string]$t.id) -ne $taskIsCheckin)) { continue }
        $visible += $t
    }
    $vi = -1
    for ($i = 0; $i -lt $visible.Count; $i++) {
        if ([object]::ReferenceEquals($visible[$i], $task)) { $vi = $i; break }
    }
    $target = $vi + $delta
    if ($vi -lt 0 -or $target -lt 0 -or $target -ge $visible.Count) { return }
    $other = $visible[$target]
    $i1 = $cat.tasks.IndexOf($task)
    $i2 = $cat.tasks.IndexOf($other)
    if ($i1 -lt 0 -or $i2 -lt 0) { return }
    $cat.tasks[$i1] = $other
    $cat.tasks[$i2] = $task
    Save-All
    Render-Front
}
function Toggle-Task($cat, $task) {
    if ($task.kind -eq 'water') {
        $task.count = ([int]$task.count + 1) % 4
        $task.done = ([int]$task.count -ge 3)
    } else {
        $task.done = -not [bool]$task.done
    }
    Save-All
    Render-Front
}
function New-TaskRow($cat, $task, [double]$titleMaxWidth = 340) {
    $row = [Windows.Controls.Grid]::new()
    $row.Margin = [Windows.Thickness]::new(0,3,0,3)
    $row.MinHeight = 24
    $row.Background = [Windows.Media.Brushes]::Transparent
    foreach ($w in @(24, 0, 20)) {  # 勾选框+间距10
        $cd = [Windows.Controls.ColumnDefinition]::new()
        if ($w -eq 0) { $cd.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star) }
        else { $cd.Width = [Windows.GridLength]::new($w) }
        [void]$row.ColumnDefinitions.Add($cd)
    }
    $pair = [pscustomobject]@{ cat = $cat; task = $task }
    # 勾选框
    # v39: 外层24x28透明热区, 内层14x14视觉框, 防小框点不中
    $box = [Windows.Controls.Border]::new()
    $box.Width = 24; $box.Height = 28
    $box.Cursor = [Windows.Input.Cursors]::Hand; $box.Tag = $pair
    $box.VerticalAlignment = 'Center'; $box.HorizontalAlignment = 'Left'
    $box.Background = [Windows.Media.Brushes]::Transparent
    $inner = [Windows.Controls.Border]::new()
    $inner.Width = 14; $inner.Height = 14; $inner.CornerRadius = [Windows.CornerRadius]::new(2)
    $inner.HorizontalAlignment = 'Left'; $inner.VerticalAlignment = 'Center'
    $inner.Background = [Windows.Media.Brushes]::Transparent
    $inner.BorderBrush = Brush $script:cLineStrong; $inner.BorderThickness = [Windows.Thickness]::new(1)
    if ($task.done) {
        $mark = New-TextW '✓' 11 $script:cPink 'SemiBold'
        $mark.HorizontalAlignment = 'Center'; $mark.VerticalAlignment = 'Center'
        $mark.Margin = [Windows.Thickness]::new(0,-2,0,0)
        $inner.Child = $mark
    }
    $box.Child = $inner
    $box.Add_MouseLeftButtonDown({ param($s,$e) Toggle-Task $s.Tag.cat $s.Tag.task })
    [Windows.Controls.Grid]::SetColumn($box, 0); [void]$row.Children.Add($box)
    # 标题(喝水带进度点)
    $titlePanel = [Windows.Controls.StackPanel]::new()
    $titlePanel.Orientation = 'Horizontal'; $titlePanel.VerticalAlignment = 'Center'
    # v13: 周二/周五是水杨酸夜, 「涂大宝」这一行显示成酸夜提示, 涂大宝仍在里面不被顶掉;
    # 只改显示不改存的标题, 打勾和记录都不受影响, 其他日子照常显示「涂大宝」
    $displayTitle = [string]$task.title
    $acidNight = ($displayTitle -eq '涂大宝') -and ((Get-Date).DayOfWeek -in @([DayOfWeek]::Tuesday, [DayOfWeek]::Friday))
    if ($acidNight) { $displayTitle = '酸夜：擦T区+涂大宝' }
    if ($script:editingTask -eq $task) {
        $editWrap = New-InlineInput '改任务名, 回车确定, Esc 取消'
        $etb = $editWrap.Child
        $etb.Text = [string]$task.title; $etb.Tag = $pair; $etb.Width = $titleMaxWidth
        $etb.Add_KeyDown({ param($s,$e)
            if ($e.Key -eq 'Return') {
                $name = $s.Text.Trim()
                if ($name) { $s.Tag.task.title = $name }
                $script:editingTask = $null; Save-All; Render-Front; $e.Handled = $true
            } elseif ($e.Key -eq 'Escape') {
                $script:editingTask = $null; Render-Front; $e.Handled = $true
            }
        })
        $etb.Add_Loaded({ param($s,$e) $s.Focus(); $s.SelectAll() })
        [void]$titlePanel.Children.Add($editWrap)
        [Windows.Controls.Grid]::SetColumn($titlePanel, 1); [void]$row.Children.Add($titlePanel)
        return $row
    }
    $titleTb = New-Text $displayTitle 14 $script:cInk $false
    $titleTb.Cursor = [Windows.Input.Cursors]::Hand; $titleTb.Tag = $pair
    $titleTb.TextTrimming = 'CharacterEllipsis'; $titleTb.MaxWidth = $titleMaxWidth
    $hasVideo = $script:fitnessVideos.ContainsKey([string]$task.title)
    $titleTb.ToolTip = $(if ($acidNight) { '洁面后水杨酸棉片只擦不敷：额头、鼻子、下巴，再涂大宝按压上脸。脸颊红或刺痛就避开脸颊和鼻翼。' } elseif ($hasVideo) { "点一下打开视频：$($script:fitnessVideos[[string]$task.title].title) $($script:fitnessVideos[[string]$task.title].dur)`n$($script:fitnessVideos[[string]$task.title].tip)" } elseif ($task.note) { [string]$task.note } else { [string]$task.title })
    if ($task.done) {
        $titleTb.Foreground = Brush (Get-AuxColor)
        $deco = [Windows.TextDecoration]::new()
        $deco.Location = 'Strikethrough'
        $pen = [Windows.Media.Pen]::new((Brush '#C9C3B6'), 1)
        $deco.Pen = $pen
        $decoCol = [Windows.TextDecorationCollection]::new()
        [void]$decoCol.Add($deco)
        $titleTb.TextDecorations = $decoCol
    }
    $titleTb.Add_MouseLeftButtonDown({ param($s,$e)
        if ($script:fitnessVideos.ContainsKey([string]$s.Tag.task.title)) {
            try { Start-Process $script:fitnessVideos[[string]$s.Tag.task.title].url } catch { Write-ErrorLog 'open-video' $_ }
        } else { Toggle-Task $s.Tag.cat $s.Tag.task }
    })
    [void]$titlePanel.Children.Add($titleTb)
    if ($hasVideo) {
        $arrowTb = New-Text '›' 13 (Get-AuxColor) $false
        $arrowTb.Opacity = 0.55
        $arrowTb.Margin = [Windows.Thickness]::new(5,0,0,0)
        $arrowTb.Cursor = [Windows.Input.Cursors]::Hand
        $arrowTb.Tag = $pair
        $arrowTb.ToolTip = '点一下打开视频'
        $arrowTb.Add_MouseLeftButtonDown({ param($s,$e) try { Start-Process $script:fitnessVideos[[string]$s.Tag.task.title].url } catch { Write-ErrorLog 'open-video' $_ } })
        [void]$titlePanel.Children.Add($arrowTb)
    }
    if ($task.kind -eq 'water') {
        $cnt = [Math]::Min(3, [int]$task.count)
        $dots = ('●' * $cnt) + ('○' * (3 - $cnt))
        $dotsTb = New-Text $dots 11 $script:cInk2 $false
        $dotsTb.Margin = [Windows.Thickness]::new(12,0,0,0)
        $dotsTb.Cursor = [Windows.Input.Cursors]::Hand; $dotsTb.Tag = $pair
        $dotsTb.ToolTip = '点一下记一杯, 点满三杯达标, 再点清零'
        $dotsTb.Add_MouseLeftButtonDown({ param($s,$e) Toggle-Task $s.Tag.cat $s.Tag.task })
        [void]$titlePanel.Children.Add($dotsTb)
    }
    [Windows.Controls.Grid]::SetColumn($titlePanel, 1); [void]$row.Children.Add($titlePanel)
    # 删除 x: 平时很淡, 鼠标移上去才清楚
    $del = New-Text '×' 12 (Get-AuxColor) $false
    $del.Opacity = 0.22; $del.Cursor = [Windows.Input.Cursors]::Hand
    $del.HorizontalAlignment = 'Center'; $del.ToolTip = '删除这条'
    $del.Tag = $pair
    $del.Add_MouseLeftButtonDown({ param($s,$e)
        [void]$s.Tag.cat.tasks.Remove($s.Tag.task)
        Save-All; Render-Front
    })
    [Windows.Controls.Grid]::SetColumn($del, 2); [void]$row.Children.Add($del)
    $row.Tag = $del
    $row.Add_MouseEnter({ param($s,$e) $s.Tag.Opacity = 0.95 })
    $row.Add_MouseLeave({ param($s,$e) $s.Tag.Opacity = 0.22 })
    # v37: 右键菜单 编辑/上移/下移/移到其他格/删除(她2027-01-01要求可编辑可移动)
    $menu = [Windows.Controls.ContextMenu]::new()
    $miEdit = [Windows.Controls.MenuItem]::new(); $miEdit.Header = '编辑任务名'; $miEdit.Tag = $pair
    $miEdit.Add_Click({ param($s,$e) $script:editingTask = $s.Tag.task; Render-Front })
    [void]$menu.Items.Add($miEdit)
    $miUp = [Windows.Controls.MenuItem]::new(); $miUp.Header = '上移'; $miUp.Tag = $pair
    $miUp.Add_Click({ param($s,$e) Move-TaskStep $s.Tag.cat $s.Tag.task -1 })
    [void]$menu.Items.Add($miUp)
    $miDown = [Windows.Controls.MenuItem]::new(); $miDown.Header = '下移'; $miDown.Tag = $pair
    $miDown.Add_Click({ param($s,$e) Move-TaskStep $s.Tag.cat $s.Tag.task 1 })
    [void]$menu.Items.Add($miDown)
    $miMove = [Windows.Controls.MenuItem]::new(); $miMove.Header = '移到其他格'
    foreach ($dest in $script:cats) {
        if ($dest -eq $cat -or -not $dest.enabled) { continue }
        $miDest = [Windows.Controls.MenuItem]::new()
        $miDest.Header = [string]$dest.title
        $miDest.Tag = [pscustomobject]@{ pair = $pair; dest = $dest }
        $miDest.Add_Click({ param($s,$e)
            [void]$s.Tag.pair.cat.tasks.Remove($s.Tag.pair.task)
            [void]$s.Tag.dest.tasks.Add($s.Tag.pair.task)
            Save-All; Render-Front
        })
        [void]$miMove.Items.Add($miDest)
    }
    [void]$menu.Items.Add($miMove)
    $miDel = [Windows.Controls.MenuItem]::new(); $miDel.Header = '删除'; $miDel.Tag = $pair
    $miDel.Add_Click({ param($s,$e) [void]$s.Tag.cat.tasks.Remove($s.Tag.task); Save-All; Render-Front })
    [void]$menu.Items.Add($miDel)
    $row.ContextMenu = $menu
    return $row
}
function New-Cell($cat) {
    $cell = [Windows.Controls.Grid]::new()
    if (-not $cat.enabled) {
        # 空格子: 细线虚框, 中间小字提示, 点了起名字
        $cell.MinHeight = 270; $cell.Cursor = [Windows.Input.Cursors]::Hand
        $rect = [Windows.Shapes.Rectangle]::new()
        $rect.Stroke = Brush $script:cLineStrong; $rect.StrokeThickness = 1
        $dash = [Windows.Media.DoubleCollection]::new()
        [void]$dash.Add(4.0); [void]$dash.Add(4.0)
        $rect.StrokeDashArray = $dash
        $rect.RadiusX = 2; $rect.RadiusY = 2
        $rectFill = Brush $script:cCell; $rectFill.Opacity = (Get-PaperOpacity)
        $rect.Fill = $rectFill
        $rect.Margin = [Windows.Thickness]::new(10,9,10,9)
        [void]$cell.Children.Add($rect)
        if ($script:namingCat -eq $cat) {
            $inputWrap = New-InlineInput '输入分类名, 回车确定, Esc 取消'
            $inputWrap.Width = 260
            $inputWrap.HorizontalAlignment = 'Center'; $inputWrap.VerticalAlignment = 'Center'
            $tb = $inputWrap.Child; $tb.Tag = $cat; $tb.TextAlignment = 'Center'
            $tb.Add_KeyDown({ param($s,$e)
                if ($e.Key -eq 'Return') {
                    $name = $s.Text.Trim()
                    if ($name) {
                        $s.Tag.title = $name; $s.Tag.enabled = $true
                        $script:namingCat = $null; Save-All; Render-Front
                    }
                    $e.Handled = $true
                } elseif ($e.Key -eq 'Escape') {
                    $script:namingCat = $null; Render-Front; $e.Handled = $true
                }
            })
            $tb.Add_Loaded({ param($s,$e) [void]$s.Focus() })
            [void]$cell.Children.Add($inputWrap)
        } else {
            $center = [Windows.Controls.StackPanel]::new()
            $center.HorizontalAlignment = 'Center'; $center.VerticalAlignment = 'Center'
            $plus = New-Text '+' 18 (Get-AuxColor) $false
            $plus.HorizontalAlignment = 'Center'
            [void]$center.Children.Add($plus)
            $label = New-Text ([string]$cat.placeholder) 11.5 (Get-AuxColor) $false
            $label.HorizontalAlignment = 'Center'
            $label.Margin = [Windows.Thickness]::new(0,8,0,0)
            [void]$center.Children.Add($label)
            [void]$cell.Children.Add($center)
            $cell.Tag = $cat
            $cell.Add_MouseLeftButtonDown({ param($s,$e)
                $script:namingCat = $s.Tag; Render-Front
            })
        }
        return $cell
    }
    # 正常格子 v38: 去卡片化, 一张纸细线分栏(左列右边线/上排下边线), 无阴影无圆角
    $border = [Windows.Controls.Border]::new()
    $cellBg = Brush $script:cCell; $cellBg.Opacity = (Get-PaperOpacity)
    $border.Background = $cellBg
    $border.BorderBrush = Brush $script:cLine
    $bwR = 0; $bwB = 0
    if (([int]$cat.slot % 2) -eq 0) { $bwR = 1 }
    if ([int]$cat.slot -lt 2) { $bwB = 1 }
    $border.BorderThickness = [Windows.Thickness]::new(0,0,$bwR,$bwB)
    $border.Padding = [Windows.Thickness]::new(20,16,20,16)
    if ([int]$cat.slot -lt 2) { $border.MinHeight = 308 } else { $border.MinHeight = 272 }
    $stack = [Windows.Controls.StackPanel]::new()
    $enTb = New-TextW $script:enLabels[[int]$cat.slot] 9.5 (Get-AuxColor) 'Medium'
    [void]$stack.Children.Add($enTb)
    $cellTitle = [string]$cat.title
    if ([int]$cat.slot -eq 2) {
        $dow = [int](Get-Date).DayOfWeek
        if ((Get-Date).ToString('yyyy-MM-dd') -eq '2026-12-30') { $cellTitle = '体态健身 · 今天' }
        elseif ($dow -eq 2 -or $dow -eq 5) { $cellTitle = '体态健身 · 今天腿臀' }
        elseif ($dow -eq 0) { $cellTitle = '体态健身 · 恢复日' }
        else { $cellTitle = '体态健身 · 今天体态' }
    }
    $titleTb = New-TextW $cellTitle 17 $script:cInk 'SemiBold'
    $titleTb.Margin = [Windows.Thickness]::new(0,4,0,14)
    $titleTb.MaxWidth = 400; $titleTb.TextTrimming = 'CharacterEllipsis'
    [void]$stack.Children.Add($titleTb)
    $taskHost = $stack
    if ([int]$cat.slot -eq 0) {
        # 日常格内部分两列: 左生活、右三个签到, 中间无竖线靠留白; 数据仍是 slot0 一个列表
        $cols = [Windows.Controls.Grid]::new()
        foreach ($w in @(0, 36, 0)) {
            $cd = [Windows.Controls.ColumnDefinition]::new()
            if ($w -eq 0) { $cd.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star) }
            else { $cd.Width = [Windows.GridLength]::new($w) }
            [void]$cols.ColumnDefinitions.Add($cd)
        }
        $leftStack = [Windows.Controls.StackPanel]::new()
        $rightStack = [Windows.Controls.StackPanel]::new()
        [Windows.Controls.Grid]::SetColumn($leftStack, 0); [void]$cols.Children.Add($leftStack)
        [Windows.Controls.Grid]::SetColumn($rightStack, 2); [void]$cols.Children.Add($rightStack)
        [void]$stack.Children.Add($cols)
        $checkinIds = @('cliff-checkin', 'workbuddy-checkin', 'ppure-checkin')
        foreach ($task in $cat.tasks) {
            if (-not (Is-TaskShownToday $cat $task)) { continue }
            if ($checkinIds -contains [string]$task.id) { continue }
            [void]$leftStack.Children.Add((New-TaskRow $cat $task 150))
        }
        # v47: 右列按她排的顺序渲染(旧版固定 CLIFF/WorkBuddy/Muse 顺序, 她移动签到行第二天就复原)
        foreach ($task in $cat.tasks) {
            if (-not ($checkinIds -contains [string]$task.id)) { continue }
            if (-not (Is-TaskShownToday $cat $task)) { continue }
            [void]$rightStack.Children.Add((New-TaskRow $cat $task 150))
        }
        $taskHost = $leftStack
    } else {
        foreach ($task in $cat.tasks) {
            if (-not (Is-TaskShownToday $cat $task)) { continue }
            [void]$stack.Children.Add((New-TaskRow $cat $task 380))
        }
    }
    if ($script:addingCat -eq $cat) {
        $inputWrap = New-InlineInput '输入任务, 回车确定, Esc 取消'
        $inputWrap.Margin = [Windows.Thickness]::new(24,5,0,2)
        $tb = $inputWrap.Child; $tb.Tag = $cat
        $tb.Add_KeyDown({ param($s,$e)
            if ($e.Key -eq 'Return') {
                $name = $s.Text.Trim()
                if ($name) {
                    [void]$s.Tag.tasks.Add((New-TaskObj $name $false 'check'))
                    $script:addingCat = $null; Save-All; Render-Front
                }
                $e.Handled = $true
            } elseif ($e.Key -eq 'Escape') {
                $script:addingCat = $null; Render-Front; $e.Handled = $true
            }
        })
        $tb.Add_Loaded({ param($s,$e) [void]$s.Focus() })
        [void]$taskHost.Children.Add($inputWrap)
    } else {
        # v38: 格子底部「+ 添加」文字按钮, hover 变墨色
        $addBtn = New-Text '+ 添加' 11.5 (Get-AuxColor) $false
        $addBtn.Margin = [Windows.Thickness]::new(24,8,0,0)
        $addBtn.HorizontalAlignment = 'Left'
        $addBtn.Cursor = [Windows.Input.Cursors]::Hand
        $addBtn.ToolTip = '新增一条'
        $addBtn.Tag = $cat
        $addBtn.Add_MouseEnter({ param($s,$e) $s.Foreground = Brush $script:cInk })
        $addBtn.Add_MouseLeave({ param($s,$e) $s.Foreground = Brush (Get-AuxColor) })
        $addBtn.Add_MouseLeftButtonDown({ param($s,$e)
            $script:addingCat = $s.Tag; Render-Front
        })
        [void]$stack.Children.Add($addBtn)
    }
    $border.Child = $stack
    [void]$cell.Children.Add($border)
    return $cell
}
function Render-Front {
    $frontPanel.Children.Clear()
    $now = Get-Date
    # 刊头: 大数字日期 + 星期/月份英文小标签 + 右侧计数, 下方细线左端粉短线
    $head = [Windows.Controls.Grid]::new()
    $head.Cursor = [Windows.Input.Cursors]::SizeAll
    $leftHead = [Windows.Controls.StackPanel]::new()
    $leftHead.Orientation = 'Horizontal'; $leftHead.VerticalAlignment = 'Bottom'
    $dayTb = New-TextW ([string]$now.Day) 56 $script:cInk 'Light'
    $dayTb.VerticalAlignment = 'Bottom'
    [void]$leftHead.Children.Add($dayTb)
    $subStack = [Windows.Controls.StackPanel]::new()
    $subStack.Margin = [Windows.Thickness]::new(16,0,0,6)
    $subStack.VerticalAlignment = 'Bottom'
    $weekEn = @('S U N D A Y','M O N D A Y','T U E S D A Y','W E D N E S D A Y','T H U R S D A Y','F R I D A Y','S A T U R D A Y')[[int]$now.DayOfWeek]
    $monthEn = @('J A N U A R Y','F E B R U A R Y','M A R C H','A P R I L','M A Y','J U N E','J U L Y','A U G U S T','S E P T E M B E R','O C T O B E R','N O V E M B E R','D E C E M B E R')[$now.Month - 1]
    [void]$subStack.Children.Add((New-Text "星期$($script:weekChars[[int]$now.DayOfWeek])  $weekEn" 11 $script:cInk2 $false))
    [void]$subStack.Children.Add((New-Text "$($now.Year) · $monthEn" 11 $script:cInk2 $false))
    [void]$leftHead.Children.Add($subStack)
    [void]$head.Children.Add($leftHead)
    $totalPlanned = 0; $totalScore = 0.0
    foreach ($cat in $script:cats) {
        $sc = Get-CatScore $cat
        $totalPlanned += [int]$sc.planned; $totalScore += [double]$sc.score
    }
    $countTb = New-Text "共 $totalPlanned 项 · 已完成 $(Format-Score $totalScore) · v48" 11.5 $script:cInk2 $false
    $countTb.HorizontalAlignment = 'Right'; $countTb.VerticalAlignment = 'Bottom'
    $countTb.Margin = [Windows.Thickness]::new(0,0,0,6)
    [void]$head.Children.Add($countTb)
    $head.Add_MouseLeftButtonDown({ param($s,$e)
        if ($e.ButtonState -eq 'Pressed' -and $window.IsVisible) {
            try { $window.DragMove() } catch {}
            Save-Settings
        }
    })
    [void]$frontPanel.Children.Add($head)
    $mastLine = [Windows.Controls.Grid]::new()
    $mastLine.Margin = [Windows.Thickness]::new(0,14,0,4)
    $lineRect = [Windows.Shapes.Rectangle]::new()
    $lineRect.Height = 1; $lineRect.Fill = Brush $script:cLineStrong
    $lineRect.VerticalAlignment = 'Center'
    [void]$mastLine.Children.Add($lineRect)
    $pinkSeg = [Windows.Shapes.Rectangle]::new()
    $pinkSeg.Width = 24; $pinkSeg.Height = 2; $pinkSeg.Fill = Brush $script:cPink
    $pinkSeg.HorizontalAlignment = 'Left'; $pinkSeg.VerticalAlignment = 'Center'
    [void]$mastLine.Children.Add($pinkSeg)
    [void]$frontPanel.Children.Add($mastLine)
    $grid = [Windows.Controls.Grid]::new()
    foreach ($i in 0..1) {
        $cd = [Windows.Controls.ColumnDefinition]::new()
        $cd.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star)
        [void]$grid.ColumnDefinitions.Add($cd)
        $rd = [Windows.Controls.RowDefinition]::new()
        $rd.Height = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Auto)
        [void]$grid.RowDefinitions.Add($rd)
    }
    foreach ($cat in $script:cats) {
        $cell = New-Cell $cat
        [Windows.Controls.Grid]::SetRow($cell, [Math]::Floor([int]$cat.slot / 2))
        [Windows.Controls.Grid]::SetColumn($cell, ([int]$cat.slot % 2))
        [void]$grid.Children.Add($cell)
    }
    [void]$frontPanel.Children.Add($grid)
    # 页脚: 细线 + 左脚注 + 右翻面提示
    $footLine = [Windows.Shapes.Rectangle]::new()
    $footLine.Height = 1; $footLine.Fill = Brush $script:cLine
    $footLine.Margin = [Windows.Thickness]::new(0,10,0,10)
    [void]$frontPanel.Children.Add($footLine)
    $footer = [Windows.Controls.Grid]::new()
    [void]$footer.Children.Add((New-Text '慢慢来，记录本身就是积累' 10.5 (Get-AuxColor) $false))
    $flipHint = New-Text '近 30 天 ↩' 10.5 (Get-AuxColor) $false
    $flipHint.HorizontalAlignment = 'Right'
    $flipHint.Cursor = [Windows.Input.Cursors]::Hand
    $flipHint.Add_MouseLeftButtonDown({ param($s,$e) Flip-Paper })
    [void]$footer.Children.Add($flipHint)
    [void]$frontPanel.Children.Add($footer)
}

# ---------- 背面: 近30天月视图(30 根细柱 + 7日趋势线, 翻面时生长动画) ----------
function Get-DayCats([string]$dateStr) {
    # 今天用实时数据, 过去的日子读历史快照; 没记录返回 $null(不补假的 0)
    if ($dateStr -eq (TodayStr)) {
        $arr = @()
        foreach ($cat in $script:cats) { $arr += (Get-CatScore $cat) }
        return $arr
    }
    if ($script:history.ContainsKey($dateStr)) { return @($script:history[$dateStr]) }
    return $null
}
function Format-Score([double]$v) {
    if ([Math]::Abs($v - [Math]::Round($v)) -lt 0.05) { return [string][int][Math]::Round($v) }
    return $v.ToString('0.0')
}

# ---------- v44 CALENDAR: 按自然月记录的月历(她选定 Nyx 初版, 左月历右本月小结) ----------
function Get-CalendarDayInfo($day) {
    # 单日完成情况: review.json 有明细以明细为准(完成件数/任务数), 没有用 history 口径; 算不出 ratio=$null 不编造
    $today = (Get-Date).Date
    $dateStr = $day.ToString('yyyy-MM-dd')
    $catScores = @($null, $null, $null, $null)
    $planned = 0; $score = 0.0
    if ($day -le $today -and $script:reviewDays.ContainsKey($dateStr)) {
        foreach ($rc in @($script:reviewDays[$dateStr])) {
            $slot = [int]$rc.slot
            if ($slot -lt 0 -or $slot -gt 3) { continue }
            $cp = @($rc.tasks).Count
            $cs = 0.0
            foreach ($t in @($rc.tasks)) { if ($t.done) { $cs += 1.0 } }
            if ($cp -gt 0) { $catScores[$slot] = [pscustomobject]@{ planned = $cp; score = $cs } }
            $planned += $cp; $score += $cs
        }
    } elseif ($day -le $today) {
        $dayCats = Get-DayCats $dateStr
        if ($null -ne $dayCats) {
            for ($sIdx = 0; $sIdx -lt [Math]::Min(4, $dayCats.Count); $sIdx++) {
                $dc = $dayCats[$sIdx]
                if ([int]$dc.planned -le 0) { continue }
                $catScores[$sIdx] = [pscustomobject]@{ planned = [int]$dc.planned; score = [double]$dc.score }
                $planned += [int]$dc.planned; $score += [double]$dc.score
            }
        }
    }
    $ratio = $null
    if ($planned -gt 0) { $ratio = [Math]::Min(1.0, $score / $planned) }
    $tipLines = @("$($day.Month)月$($day.Day)日 · 周$($script:weekChars[[int]$day.DayOfWeek])")
    if ($day -gt $today) { $tipLines += '还没到' }
    elseif ($planned -gt 0) {
        for ($slot = 0; $slot -lt 4; $slot++) {
            if ($null -eq $catScores[$slot]) { continue }
            $catName = ''
            foreach ($cat in $script:cats) { if ([int]$cat.slot -eq $slot) { $catName = [string]$cat.title } }
            if (-not $catName) { $catName = "分类$($slot + 1)" }
            $tipLines += "$catName $(Format-Score ([double]$catScores[$slot].score))/$([int]$catScores[$slot].planned) 项"
        }
    } else { $tipLines += '这天没有记录' }
    [pscustomobject]@{ date = $day; planned = $planned; score = $score; ratio = $ratio; cats = $catScores; tip = ($tipLines -join "`n") }
}
function Render-CalendarMonth($today) {
    if ($null -eq $script:calendarMonth) { $script:calendarMonth = [DateTime]::new($today.Year, $today.Month, 1) }
    $month = ([DateTime]$script:calendarMonth).Date
    $month = [DateTime]::new($month.Year, $month.Month, 1)
    $script:calendarMonth = $month
    $daysInMonth = [DateTime]::DaysInMonth($month.Year, $month.Month)
    $monthEn = @('J A N U A R Y','F E B R U A R Y','M A R C H','A P R I L','M A Y','J U N E','J U L Y','A U G U S T','S E P T E M B E R','O C T O B E R','N O V E M B E R','D E C E M B E R')[$month.Month - 1]
    # 先算整月数据与本月小结(分母只算已记录天, 月初不难看)
    $infos = @{}
    $recordedDays = 0; $sumPlanned = 0; $sumScore = 0.0
    $catPlanned = @(0, 0, 0, 0); $catScore = @(0.0, 0.0, 0.0, 0.0)
    for ($dNum = 1; $dNum -le $daysInMonth; $dNum++) {
        $day = [DateTime]::new($month.Year, $month.Month, $dNum)
        $info = Get-CalendarDayInfo $day
        $infos[$dNum] = $info
        if ($day -le $today -and $info.planned -gt 0) {
            $recordedDays++; $sumPlanned += $info.planned; $sumScore += $info.score
            for ($slot = 0; $slot -lt 4; $slot++) {
                if ($null -ne $info.cats[$slot]) {
                    $catPlanned[$slot] += [int]$info.cats[$slot].planned
                    $catScore[$slot] += [double]$info.cats[$slot].score
                }
            }
        }
    }
    # 左右布局: 左月历约1.5份, 右本月小结1份, 中间竖细线
    $main = [Windows.Controls.Grid]::new()
    foreach ($w in @(552.0, 40.0, 0.0)) {
        $cd = [Windows.Controls.ColumnDefinition]::new()
        if ($w -eq 0) { $cd.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star) }
        else { $cd.Width = [Windows.GridLength]::new($w) }
        [void]$main.ColumnDefinitions.Add($cd)
    }
    $left = [Windows.Controls.StackPanel]::new()
    # 标题行: ‹ 2027 年 1 月 JANUARY ›
    $titleRow = [Windows.Controls.StackPanel]::new()
    $titleRow.Orientation = 'Horizontal'
    $titleRow.Margin = [Windows.Thickness]::new(0,0,0,12)
    foreach ($arrow in @(@('‹', -1), @('›', 1))) {
        $arrTb = New-Text $arrow[0] 16 $script:cInk2 $false
        $arrTb.Cursor = [Windows.Input.Cursors]::Hand
        $arrTb.Tag = [int]$arrow[1]
        $arrTb.ToolTip = $(if ([int]$arrow[1] -lt 0) { '上个月' } else { '下个月' })
        $arrTb.Add_MouseLeftButtonDown({ param($s,$e)
            $script:calendarMonth = ([DateTime]$script:calendarMonth).AddMonths([int]$s.Tag)
            Render-Back
        })
        if ([int]$arrow[1] -lt 0) {
            $arrTb.Margin = [Windows.Thickness]::new(0,0,14,0)
            [void]$titleRow.Children.Add($arrTb)
            $monthTb = New-TextW "$($month.Year) 年 $($month.Month) 月" 18 $script:cInk 'SemiBold'
            $monthTb.Margin = [Windows.Thickness]::new(0,0,14,0)
            [void]$titleRow.Children.Add($monthTb)
            $enTb = New-TextW $monthEn 9.5 $script:cInk2 'Medium'
            $enTb.Margin = [Windows.Thickness]::new(0,0,14,0)
            [void]$titleRow.Children.Add($enTb)
        } else {
            [void]$titleRow.Children.Add($arrTb)
        }
    }
    [void]$left.Children.Add($titleRow)
    # 星期行 + 月历格(周一起始, 固定6行不跳动)
    $cellW = 73.7; $cellH = 59.0; $gap = 6.0
    $wkCanvas = [Windows.Controls.Canvas]::new()
    $wkCanvas.Width = 552; $wkCanvas.Height = 24
    $dowLabels = @('M O N','T U E','W E D','T H U','F R I','S A T','S U N')
    for ($c = 0; $c -lt 7; $c++) {
        $lb = New-TextW $dowLabels[$c] 9.5 $script:cInk2 'Medium'
        $lb.Width = $cellW; $lb.TextAlignment = 'Center'
        [Windows.Controls.Canvas]::SetLeft($lb, $c * ($cellW + $gap))
        [Windows.Controls.Canvas]::SetTop($lb, 0)
        [void]$wkCanvas.Children.Add($lb)
    }
    [void]$left.Children.Add($wkCanvas)
    $calCanvas = [Windows.Controls.Canvas]::new()
    $calCanvas.Width = 552; $calCanvas.Height = 6 * $cellH + 5 * $gap
    $firstDow = ([int]$month.DayOfWeek + 6) % 7
    $heatCols = @('#DDD6C6','#B9B09A','#8A8271','#45413A')
    for ($pos = 0; $pos -lt 42; $pos++) {
        $col = $pos % 7; $rowI = [Math]::Floor($pos / 7)
        $dNum = $pos - $firstDow + 1
        $cell = [Windows.Controls.Border]::new()
        $cell.Width = $cellW; $cell.Height = $cellH
        $cell.CornerRadius = [Windows.CornerRadius]::new(3)
        [Windows.Controls.Canvas]::SetLeft($cell, $col * ($cellW + $gap))
        [Windows.Controls.Canvas]::SetTop($cell, $rowI * ($cellH + $gap))
        if ($dNum -lt 1 -or $dNum -gt $daysInMonth) {
            $cell.Background = [Windows.Media.Brushes]::Transparent
            [void]$calCanvas.Children.Add($cell)
            continue
        }
        $day = [DateTime]::new($month.Year, $month.Month, $dNum)
        $info = $infos[$dNum]
        $numColor = $script:cInk2
        if ($day -gt $today) {
            $cell.Background = Brush '#FCFAF6'
            $cell.BorderBrush = Brush $script:cLine; $cell.BorderThickness = [Windows.Thickness]::new(1)
            $numColor = $script:cInk3
        } elseif ($day -eq $today) {
            $cell.Background = Brush '#45413A'
            $cell.BorderBrush = Brush $script:cPink; $cell.BorderThickness = [Windows.Thickness]::new(2)
            $numColor = $script:cBase
        } else {
            if ($null -eq $info.ratio) { $cell.Background = Brush $heatCols[0] }
            else {
                $lvl = [Math]::Min(3, [int][Math]::Floor($info.ratio * 4))
                if ($info.ratio -gt 0 -and $lvl -eq 0) { $lvl = 1 }
                $cell.Background = Brush $heatCols[$lvl]
                if ($lvl -ge 3) { $numColor = $script:cBase }
            }
            $cell.BorderBrush = Brush $script:cLineStrong; $cell.BorderThickness = [Windows.Thickness]::new(1)
        }
        $numTb = New-Text ([string]$dNum) 11 $numColor $false
        $numTb.Margin = [Windows.Thickness]::new(8,5,0,0)
        $numTb.HorizontalAlignment = 'Left'; $numTb.VerticalAlignment = 'Top'
        $cell.Child = $numTb
        $cell.ToolTip = $info.tip
        # 点某天进回顾(回顾范围最近30天, 超出范围只看 tooltip 不下钻免得定位错日)
        if ($day -le $today -and $day -ge $today.AddDays(-29)) {
            $cell.Cursor = [Windows.Input.Cursors]::Hand
            $cell.Tag = $day.ToString('yyyy-MM-dd')
            $cell.Add_MouseLeftButtonDown({ param($s,$e) Open-Review ([string]$s.Tag) })
        }
        [void]$calCanvas.Children.Add($cell)
    }
    [void]$left.Children.Add($calCanvas)
    # 图例: 一般/完成率≥80%/今天/还没到
    $legend = [Windows.Controls.StackPanel]::new()
    $legend.Orientation = 'Horizontal'
    $legend.Margin = [Windows.Thickness]::new(0,14,0,0)
    foreach ($lg in @(@('#B9B09A','一般'), @($script:cInk2,'完成率 ≥80%'), @($script:cPink,'今天'), @('#FCFAF6','还没到'))) {
        $sw = [Windows.Controls.Border]::new()
        $sw.Width = 10; $sw.Height = 10
        $sw.Background = Brush $lg[0]
        if ($lg[1] -eq '还没到') { $sw.BorderBrush = Brush $script:cLine; $sw.BorderThickness = [Windows.Thickness]::new(1) }
        $sw.Margin = [Windows.Thickness]::new(0,0,6,0)
        $sw.VerticalAlignment = 'Center'
        [void]$legend.Children.Add($sw)
        $lgTb = New-Text $lg[1] 11 $script:cInk2 $false
        $lgTb.Margin = [Windows.Thickness]::new(0,0,20,0)
        [void]$legend.Children.Add($lgTb)
    }
    [void]$left.Children.Add($legend)
    [Windows.Controls.Grid]::SetColumn($left, 0)
    [void]$main.Children.Add($left)
    # 中间竖细线
    $divider = [Windows.Shapes.Rectangle]::new()
    $divider.Width = 1; $divider.Fill = Brush $script:cLine
    $divider.HorizontalAlignment = 'Center'; $divider.VerticalAlignment = 'Stretch'
    [Windows.Controls.Grid]::SetColumn($divider, 1)
    [void]$main.Children.Add($divider)
    # 右: 本月小结
    $side = [Windows.Controls.StackPanel]::new()
    [void]$side.Children.Add((New-TextW 'T H I S  M O N T H · 本月' 9.5 $script:cInk2 'Medium'))
    $rateText = '—'
    if ($sumPlanned -gt 0) { $rateText = [string][int][Math]::Round(100.0 * $sumScore / $sumPlanned) + '%' }
    $bigTb = New-TextW $rateText 40 $script:cInk 'Light'
    $bigTb.Margin = [Windows.Thickness]::new(0,8,0,0)
    [void]$side.Children.Add($bigTb)
    $subText = '本月还没有记录'
    if ($recordedDays -gt 0) { $subText = "已记录 $recordedDays 天 · 日均 $(($sumScore / $recordedDays).ToString('0.0')) 项" }
    $subTb = New-Text $subText 12.5 $script:cInk2 $false
    $subTb.Margin = [Windows.Thickness]::new(0,8,0,14)
    [void]$side.Children.Add($subTb)
    for ($slot = 0; $slot -lt 4; $slot++) {
        $catName = ''
        foreach ($cat in $script:cats) { if ([int]$cat.slot -eq $slot) { $catName = [string]$cat.title } }
        if (-not $catName) { $catName = "分类$($slot + 1)" }
        $valText = '—'
        if ($catPlanned[$slot] -gt 0) { $valText = "$(Format-Score ([double]$catScore[$slot]))/$([int]$catPlanned[$slot])" }
        $rowGrid = [Windows.Controls.Grid]::new()
        [void]$rowGrid.Children.Add((New-Text $catName 12.5 $script:cInk $false))
        $valTb = New-Text $valText 12.5 $script:cInk $true
        $valTb.HorizontalAlignment = 'Right'
        [void]$rowGrid.Children.Add($valTb)
        $rowWrap = [Windows.Controls.Border]::new()
        $rowWrap.BorderBrush = Brush $script:cLine
        $rowWrap.BorderThickness = [Windows.Thickness]::new(0,0,0,1)
        $rowWrap.Padding = [Windows.Thickness]::new(0,9,0,9)
        $rowWrap.Child = $rowGrid
        [void]$side.Children.Add($rowWrap)
    }
    $hintTb = New-Text '点任意一天进那天的回顾；‹ › 翻上个月/下个月。' 12.5 $script:cInk2 $false
    $hintTb.TextWrapping = 'Wrap'
    $hintTb.Margin = [Windows.Thickness]::new(0,14,0,0)
    [void]$side.Children.Add($hintTb)
    [Windows.Controls.Grid]::SetColumn($side, 2)
    [void]$main.Children.Add($side)
    [void]$backPanel.Children.Add($main)
    # 页脚: 右下显示月份
    $footLine = [Windows.Shapes.Rectangle]::new()
    $footLine.Height = 1; $footLine.Fill = Brush $script:cLineStrong
    $footLine.Margin = [Windows.Thickness]::new(0,16,0,10)
    [void]$backPanel.Children.Add($footLine)
    $footer = [Windows.Controls.Grid]::new()
    [void]$footer.Children.Add((New-Text '慢慢来，记录本身就是积累' 10.5 $script:cInk2 $false))
    $rangeTb = New-Text "$($month.Year) 年 $($month.Month) 月" 10.5 $script:cInk2 $false
    $rangeTb.HorizontalAlignment = 'Right'
    [void]$footer.Children.Add($rangeTb)
    [void]$backPanel.Children.Add($footer)
}

# ---------- v45 BARS: 也按自然月记录(每天一柱, 与 CALENDAR 共用月份状态) ----------
function Render-BarsMonth($today) {
    if ($null -eq $script:calendarMonth) { $script:calendarMonth = [DateTime]::new($today.Year, $today.Month, 1) }
    $month = ([DateTime]$script:calendarMonth).Date
    $month = [DateTime]::new($month.Year, $month.Month, 1)
    $script:calendarMonth = $month
    $daysInMonth = [DateTime]::DaysInMonth($month.Year, $month.Month)
    $monthEn = @('J A N U A R Y','F E B R U A R Y','M A R C H','A P R I L','M A Y','J U N E','J U L Y','A U G U S T','S E P T E M B E R','O C T O B E R','N O V E M B E R','D E C E M B E R')[$month.Month - 1]
    # 整月数据(Get-CalendarDayInfo 口径)与本月统计(分母只算已记录天)
    $infos = @{}
    $recordedDays = 0; $sumPlanned = 0; $sumScore = 0.0
    for ($dNum = 1; $dNum -le $daysInMonth; $dNum++) {
        $day = [DateTime]::new($month.Year, $month.Month, $dNum)
        $info = Get-CalendarDayInfo $day
        $infos[$dNum] = $info
        if ($day -le $today -and $info.planned -gt 0) {
            $recordedDays++; $sumPlanned += $info.planned; $sumScore += $info.score
        }
    }
    # 月份标题行: ‹ 2027 年 1 月 JANUARY ›(与 CALENDAR 一致, 共用 calendarMonth)
    $titleRow = [Windows.Controls.StackPanel]::new()
    $titleRow.Orientation = 'Horizontal'
    $titleRow.Margin = [Windows.Thickness]::new(0,0,0,10)
    foreach ($arrow in @(@('‹', -1), @('›', 1))) {
        $arrTb = New-Text $arrow[0] 16 $script:cInk2 $false
        $arrTb.Cursor = [Windows.Input.Cursors]::Hand
        $arrTb.Tag = [int]$arrow[1]
        $arrTb.ToolTip = $(if ([int]$arrow[1] -lt 0) { '上个月' } else { '下个月' })
        $arrTb.Add_MouseLeftButtonDown({ param($s,$e)
            $script:calendarMonth = ([DateTime]$script:calendarMonth).AddMonths([int]$s.Tag)
            Render-Back
        })
        if ([int]$arrow[1] -lt 0) {
            $arrTb.Margin = [Windows.Thickness]::new(0,0,14,0)
            [void]$titleRow.Children.Add($arrTb)
            $monthTb = New-TextW "$($month.Year) 年 $($month.Month) 月" 18 $script:cInk 'SemiBold'
            $monthTb.Margin = [Windows.Thickness]::new(0,0,14,0)
            [void]$titleRow.Children.Add($monthTb)
            $enTb = New-TextW $monthEn 9.5 $script:cInk2 'Medium'
            $enTb.Margin = [Windows.Thickness]::new(0,0,14,0)
            [void]$titleRow.Children.Add($enTb)
        } else {
            [void]$titleRow.Children.Add($arrTb)
        }
    }
    [void]$backPanel.Children.Add($titleRow)
    # 三统计本月口径: 完成率(分母已记录天总计划)/连续(本月截至今天, 历史月取最长)/日均
    $rateText = '—'; $avgText = '—'
    if ($sumPlanned -gt 0) { $rateText = [string][int][Math]::Round(100.0 * $sumScore / $sumPlanned) + '%' }
    if ($recordedDays -gt 0) { $avgText = ($sumScore / $recordedDays).ToString('0.0') }
    $streak = 0; $run = 0
    $monthEnd = [DateTime]::new($month.Year, $month.Month, $daysInMonth)
    for ($dNum = 1; $dNum -le $daysInMonth; $dNum++) {
        $info = $infos[$dNum]
        if ($info.date -le $today -and $null -ne $info.ratio -and $info.score -gt 0) { $run++ } else { $run = 0 }
        if ($run -gt $streak) { $streak = $run }
    }
    if ($today -ge $month -and $today -le $monthEnd) {
        # 本月: 连续截至今天(今天还没记录则从昨天往前数, 不清零)
        $streak = 0
        $cursor = $today
        if ($null -eq $infos[$today.Day].ratio) { $cursor = $today.AddDays(-1) }
        while ($cursor -ge $month) {
            $info = $infos[$cursor.Day]
            if ($null -ne $info.ratio -and $info.score -gt 0) { $streak++; $cursor = $cursor.AddDays(-1) } else { break }
        }
    }
    $stats = [Windows.Controls.StackPanel]::new()
    $stats.Orientation = 'Horizontal'
    $stats.Margin = [Windows.Thickness]::new(0,0,0,14)
    foreach ($st in @(@($rateText,'C O M P L E T I O N'), @([string]$streak,'S T R E A K · D A Y S'), @($avgText,'P E R  D A Y'))) {
        $stStack = [Windows.Controls.StackPanel]::new()
        $stStack.Margin = [Windows.Thickness]::new(0,0,56,0)
        [void]$stStack.Children.Add((New-TextW $st[0] 36 $script:cInk 'Light'))
        $lab = New-TextW $st[1] 9.5 $script:cInk2 'Medium'
        $lab.Margin = [Windows.Thickness]::new(0,4,0,0)
        [void]$stStack.Children.Add($lab)
        [void]$stats.Children.Add($stStack)
    }
    [void]$backPanel.Children.Add($stats)
    # 柱图: 每天一柱铺满内容宽, 柱高=完成率, 高度用足 plotH 380
    $chartW = 952.0; $plotH = 380.0
    $canvas = [Windows.Controls.Canvas]::new()
    $canvas.Width = $chartW; $canvas.Height = $plotH + 26
    $canvas.HorizontalAlignment = 'Center'
    $barW = 20.0
    $gap = ($chartW - $daysInMonth * $barW) / ($daysInMonth - 1)
    $barHolders = @()
    for ($dNum = 1; $dNum -le $daysInMonth; $dNum++) {
        $info = $infos[$dNum]
        $day = $info.date
        $x = ($dNum - 1) * ($barW + $gap)
        $h = 2.0
        if ($null -ne $info.ratio) { $h = [Math]::Max(2.0, $info.ratio * $plotH) }
        $bar = [Windows.Controls.Border]::new()
        $bar.Width = $barW; $bar.Height = $h
        if ($day -gt $today) { $bar.Background = Brush '#EDE9E0' }
        elseif ($day -eq $today) { $bar.Background = Brush $script:cPink }
        elseif ($null -ne $info.ratio -and $info.ratio -ge 0.8) { $bar.Background = Brush $script:cInk2 }
        else { $bar.Background = Brush '#B9B09A' }
        $tip = $info.tip
        if ($null -ne $info.ratio) { $tip = $tip + "`n完成率 $([int][Math]::Round(100.0 * $info.ratio))%" }
        $holder = [Windows.Controls.Grid]::new()
        $holder.Width = $barW; $holder.Height = $plotH
        $holder.Background = [Windows.Media.Brushes]::Transparent
        $holder.ToolTip = $tip
        $bar.VerticalAlignment = 'Bottom'
        [void]$holder.Children.Add($bar)
        # 点柱进回顾(回顾范围最近30天, 超出只看 tooltip)
        if ($day -le $today -and $day -ge $today.AddDays(-29)) {
            $holder.Cursor = [Windows.Input.Cursors]::Hand
            $holder.Tag = $day.ToString('yyyy-MM-dd')
            $holder.Add_MouseLeftButtonDown({ param($s,$e) Open-Review ([string]$s.Tag) })
        }
        $holder.RenderTransformOrigin = [Windows.Point]::new(0.5, 1)
        $holder.RenderTransform = [Windows.Media.ScaleTransform]::new(1, 1)
        [Windows.Controls.Canvas]::SetLeft($holder, $x)
        [Windows.Controls.Canvas]::SetTop($holder, 0)
        [void]$canvas.Children.Add($holder)
        $barHolders += $holder
    }
    $base = [Windows.Shapes.Rectangle]::new()
    $base.Width = $chartW; $base.Height = 1; $base.Fill = Brush $script:cLineStrong
    [Windows.Controls.Canvas]::SetLeft($base, 0)
    [Windows.Controls.Canvas]::SetTop($base, $plotH)
    [void]$canvas.Children.Add($base)
    # X轴标签: 1/8/15/22/月末日 + 今天粉字
    $labelDays = @(1, 8, 15, 22, $daysInMonth)
    $todayInMonth = ($today -ge $month -and $today -le $monthEnd)
    foreach ($dNum in $labelDays) {
        if ($todayInMonth -and $dNum -eq $today.Day) { continue }
        $lb = New-Text "$($dNum)日" 10.5 $script:cInk2 $false
        $lb.Width = 60; $lb.TextAlignment = 'Center'
        $lx = ($dNum - 1) * ($barW + $gap) + $barW / 2 - 30
        if ($lx -lt 0) { $lx = 0 }
        if ($lx -gt $chartW - 60) { $lx = $chartW - 60 }
        [Windows.Controls.Canvas]::SetLeft($lb, $lx)
        [Windows.Controls.Canvas]::SetTop($lb, $plotH + 8)
        [void]$canvas.Children.Add($lb)
    }
    if ($todayInMonth) {
        $lb = New-Text '今天' 10.5 $script:cPink $false
        $lb.Width = 60; $lb.TextAlignment = 'Center'
        $lx = ($today.Day - 1) * ($barW + $gap) + $barW / 2 - 30
        if ($lx -lt 0) { $lx = 0 }
        if ($lx -gt $chartW - 60) { $lx = $chartW - 60 }
        [Windows.Controls.Canvas]::SetLeft($lb, $lx)
        [Windows.Controls.Canvas]::SetTop($lb, $plotH + 8)
        [void]$canvas.Children.Add($lb)
    }
    [void]$backPanel.Children.Add($canvas)
    if ($recordedDays -lt 3) {
        $gentle = New-Text '记录正在慢慢积累，过几天这里会长出趋势' 11.5 $script:cInk2 $false
        $gentle.HorizontalAlignment = 'Center'
        $gentle.Margin = [Windows.Thickness]::new(0,6,0,0)
        [void]$backPanel.Children.Add($gentle)
    }
    # 图例: 一般/完成率≥80%/今天/还没到
    $legend = [Windows.Controls.StackPanel]::new()
    $legend.Orientation = 'Horizontal'
    $legend.Margin = [Windows.Thickness]::new(0,12,0,0)
    foreach ($lg in @(@('#B9B09A','一般'), @($script:cInk2,'完成率 ≥80%'), @($script:cPink,'今天'), @('#EDE9E0','还没到'))) {
        $sw = [Windows.Controls.Border]::new()
        $sw.Width = 10; $sw.Height = 10
        $sw.Background = Brush $lg[0]
        $sw.Margin = [Windows.Thickness]::new(0,0,6,0)
        $sw.VerticalAlignment = 'Center'
        [void]$legend.Children.Add($sw)
        $lgTb = New-Text $lg[1] 11 $script:cInk2 $false
        $lgTb.Margin = [Windows.Thickness]::new(0,0,20,0)
        [void]$legend.Children.Add($lgTb)
    }
    [void]$backPanel.Children.Add($legend)
    # 页脚: 右下显示月份
    $footLine = [Windows.Shapes.Rectangle]::new()
    $footLine.Height = 1; $footLine.Fill = Brush $script:cLineStrong
    $footLine.Margin = [Windows.Thickness]::new(0,12,0,10)
    [void]$backPanel.Children.Add($footLine)
    $footer = [Windows.Controls.Grid]::new()
    [void]$footer.Children.Add((New-Text '慢慢来，记录本身就是积累' 10.5 $script:cInk2 $false))
    $rangeTb = New-Text "$($month.Year) 年 $($month.Month) 月" 10.5 $script:cInk2 $false
    $rangeTb.HorizontalAlignment = 'Right'
    [void]$footer.Children.Add($rangeTb)
    [void]$backPanel.Children.Add($footer)
    # 生长动画; 失败不影响最终显示
    try {
        $ease = [Windows.Media.Animation.CubicEase]::new()
        $ease.EasingMode = 'EaseOut'
        for ($i = 0; $i -lt $barHolders.Count; $i++) {
            $holder = $barHolders[$i]
            $holder.RenderTransform.ScaleY = 0
            $anim = [Windows.Media.Animation.DoubleAnimation]::new(0.0, 1.0, [Windows.Duration]::new([TimeSpan]::FromMilliseconds(550)))
            $anim.BeginTime = [TimeSpan]::FromMilliseconds($i * 15)
            $anim.EasingFunction = $ease
            $anim.FillBehavior = 'HoldEnd'
            $holder.RenderTransform.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $anim)
        }
    } catch {
        Write-ErrorLog 'BarsMonth-Animation' $_
        foreach ($holder in $barHolders) { $holder.RenderTransform.ScaleY = 1 }
    }
}


# ---------- v46 TREND/DOTS: 也按自然月记录(与 BARS/CALENDAR 共用月份状态) ----------
function Render-TrendDotsMonth($today, $form) {
    if ($null -eq $script:calendarMonth) { $script:calendarMonth = [DateTime]::new($today.Year, $today.Month, 1) }
    $month = ([DateTime]$script:calendarMonth).Date
    $month = [DateTime]::new($month.Year, $month.Month, 1)
    $script:calendarMonth = $month
    $daysInMonth = [DateTime]::DaysInMonth($month.Year, $month.Month)
    $monthEnd = [DateTime]::new($month.Year, $month.Month, $daysInMonth)
    $monthEn = @('J A N U A R Y','F E B R U A R Y','M A R C H','A P R I L','M A Y','J U N E','J U L Y','A U G U S T','S E P T E M B E R','O C T O B E R','N O V E M B E R','D E C E M B E R')[$month.Month - 1]
    # 整月数据(Get-CalendarDayInfo 口径)与本月统计(分母只算已记录天)
    $infos = @{}
    $recordedDays = 0; $sumPlanned = 0; $sumScore = 0.0; $maxPlanned = 0
    for ($dNum = 1; $dNum -le $daysInMonth; $dNum++) {
        $day = [DateTime]::new($month.Year, $month.Month, $dNum)
        $info = Get-CalendarDayInfo $day
        $infos[$dNum] = $info
        if ($day -le $today -and $info.planned -gt 0) {
            $recordedDays++; $sumPlanned += $info.planned; $sumScore += $info.score
            if ($info.planned -gt $maxPlanned) { $maxPlanned = $info.planned }
        }
    }
    # 月份标题行: ‹ 2027 年 1 月 JANUARY ›(与 BARS/CALENDAR 一致, 共用 calendarMonth)
    $titleRow = [Windows.Controls.StackPanel]::new()
    $titleRow.Orientation = 'Horizontal'
    $titleRow.Margin = [Windows.Thickness]::new(0,0,0,10)
    foreach ($arrow in @(@('‹', -1), @('›', 1))) {
        $arrTb = New-Text $arrow[0] 16 $script:cInk2 $false
        $arrTb.Cursor = [Windows.Input.Cursors]::Hand
        $arrTb.Tag = [int]$arrow[1]
        $arrTb.ToolTip = $(if ([int]$arrow[1] -lt 0) { '上个月' } else { '下个月' })
        $arrTb.Add_MouseLeftButtonDown({ param($s,$e)
            $script:calendarMonth = ([DateTime]$script:calendarMonth).AddMonths([int]$s.Tag)
            Render-Back
        })
        if ([int]$arrow[1] -lt 0) {
            $arrTb.Margin = [Windows.Thickness]::new(0,0,14,0)
            [void]$titleRow.Children.Add($arrTb)
            $monthTb = New-TextW "$($month.Year) 年 $($month.Month) 月" 18 $script:cInk 'SemiBold'
            $monthTb.Margin = [Windows.Thickness]::new(0,0,14,0)
            [void]$titleRow.Children.Add($monthTb)
            $enTb = New-TextW $monthEn 9.5 $script:cInk2 'Medium'
            $enTb.Margin = [Windows.Thickness]::new(0,0,14,0)
            [void]$titleRow.Children.Add($enTb)
        } else {
            [void]$titleRow.Children.Add($arrTb)
        }
    }
    [void]$backPanel.Children.Add($titleRow)
    # 三统计本月口径: 完成率(分母已记录天总计划)/连续(本月截至今天, 历史月取最长)/日均
    $rateText = '—'; $avgText = '—'
    if ($sumPlanned -gt 0) { $rateText = [string][int][Math]::Round(100.0 * $sumScore / $sumPlanned) + '%' }
    if ($recordedDays -gt 0) { $avgText = ($sumScore / $recordedDays).ToString('0.0') }
    $streak = 0; $run = 0
    for ($dNum = 1; $dNum -le $daysInMonth; $dNum++) {
        $info = $infos[$dNum]
        if ($info.date -le $today -and $null -ne $info.ratio -and $info.score -gt 0) { $run++ } else { $run = 0 }
        if ($run -gt $streak) { $streak = $run }
    }
    if ($today -ge $month -and $today -le $monthEnd) {
        # 本月: 连续截至今天(今天还没记录则从昨天往前数, 不清零)
        $streak = 0
        $cursor = $today
        if ($null -eq $infos[$today.Day].ratio) { $cursor = $today.AddDays(-1) }
        while ($cursor -ge $month) {
            $info = $infos[$cursor.Day]
            if ($null -ne $info.ratio -and $info.score -gt 0) { $streak++; $cursor = $cursor.AddDays(-1) } else { break }
        }
    }
    $stats = [Windows.Controls.StackPanel]::new()
    $stats.Orientation = 'Horizontal'
    $stats.Margin = [Windows.Thickness]::new(0,0,0,14)
    foreach ($st in @(@($rateText,'C O M P L E T I O N'), @([string]$streak,'S T R E A K · D A Y S'), @($avgText,'P E R  D A Y'))) {
        $stStack = [Windows.Controls.StackPanel]::new()
        $stStack.Margin = [Windows.Thickness]::new(0,0,56,0)
        [void]$stStack.Children.Add((New-TextW $st[0] 36 $script:cInk 'Light'))
        $lab = New-TextW $st[1] 9.5 $script:cInk2 'Medium'
        $lab.Margin = [Windows.Thickness]::new(0,4,0,0)
        [void]$stStack.Children.Add($lab)
        [void]$stats.Children.Add($stStack)
    }
    [void]$backPanel.Children.Add($stats)
    # 图表区: X 轴当月 1 日到月末, 未来日留空位
    $chartW = 952.0; $plotH = 380.0
    $canvas = [Windows.Controls.Canvas]::new()
    $canvas.Width = $chartW; $canvas.Height = $plotH + 26
    $canvas.HorizontalAlignment = 'Center'
    $todayInMonth = ($today -ge $month -and $today -le $monthEnd)
    if ($form -eq 'TREND') {
        # 墨色折线只画到今天 + 7日均线虚线(只算有记录日) + 50%参考线, 今天点粉
        $x0 = 60.0; $plotW = $chartW - 120
        $pitch = $plotW / ($daysInMonth - 1)
        $ref = [Windows.Shapes.Line]::new()
        $ref.X1 = $x0; $ref.X2 = $x0 + $plotW
        $ref.Y1 = $plotH / 2; $ref.Y2 = $plotH / 2
        $ref.Stroke = Brush $script:cLineStrong; $ref.StrokeThickness = 1
        [void]$canvas.Children.Add($ref)
        $refLb = New-Text '50%' 10.5 $script:cInk2 $false
        [Windows.Controls.Canvas]::SetLeft($refLb, $x0 + $plotW + 8)
        [Windows.Controls.Canvas]::SetTop($refLb, $plotH / 2 - 8)
        [void]$canvas.Children.Add($refLb)
        $base = [Windows.Shapes.Rectangle]::new()
        $base.Width = $plotW; $base.Height = 1; $base.Fill = Brush $script:cLineStrong
        [Windows.Controls.Canvas]::SetLeft($base, $x0)
        [Windows.Controls.Canvas]::SetTop($base, $plotH)
        [void]$canvas.Children.Add($base)
        $pts = New-Object System.Collections.ArrayList
        $avgPts = New-Object System.Collections.ArrayList
        for ($dNum = 1; $dNum -le $daysInMonth; $dNum++) {
            $info = $infos[$dNum]
            if ($info.date -gt $today) { continue }
            $x = $x0 + $pitch * ($dNum - 1)
            if ($null -ne $info.ratio) {
                [void]$pts.Add([Windows.Point]::new($x, $plotH - $info.ratio * $plotH))
            }
            $sum = 0.0; $cnt = 0
            for ($j = [Math]::Max(1, $dNum - 6); $j -le $dNum; $j++) {
                if ($null -ne $infos[$j].ratio) { $sum += [double]$infos[$j].ratio; $cnt++ }
            }
            if ($cnt -ge 2) { [void]$avgPts.Add([Windows.Point]::new($x, $plotH - ($sum / $cnt) * $plotH)) }
        }
        if ($avgPts.Count -ge 2) {
            $avgLine = [Windows.Shapes.Polyline]::new()
            foreach ($pt in $avgPts) { [void]$avgLine.Points.Add($pt) }
            $avgLine.Stroke = Brush $script:cInk2; $avgLine.StrokeThickness = 1.5
            $dash = [Windows.Media.DoubleCollection]::new()
            [void]$dash.Add(4.0); [void]$dash.Add(4.0)
            $avgLine.StrokeDashArray = $dash
            [void]$canvas.Children.Add($avgLine)
        }
        if ($pts.Count -ge 2) {
            $line = [Windows.Shapes.Polyline]::new()
            foreach ($pt in $pts) { [void]$line.Points.Add($pt) }
            $line.Stroke = Brush $script:cInk; $line.StrokeThickness = 2.5
            $line.StrokeLineJoin = 'Round'
            [void]$canvas.Children.Add($line)
        } elseif ($pts.Count -eq 1) {
            $onlyDot = [Windows.Shapes.Ellipse]::new()
            $onlyDot.Width = 8; $onlyDot.Height = 8; $onlyDot.Fill = Brush $script:cInk
            [Windows.Controls.Canvas]::SetLeft($onlyDot, $pts[0].X - 4)
            [Windows.Controls.Canvas]::SetTop($onlyDot, $pts[0].Y - 4)
            [void]$canvas.Children.Add($onlyDot)
        }
        if ($todayInMonth -and $null -ne $infos[$today.Day].ratio) {
            $dot = [Windows.Shapes.Ellipse]::new()
            $dot.Width = 10; $dot.Height = 10; $dot.Fill = Brush $script:cPink
            [Windows.Controls.Canvas]::SetLeft($dot, $x0 + $pitch * ($today.Day - 1) - 5)
            [Windows.Controls.Canvas]::SetTop($dot, $plotH - $infos[$today.Day].ratio * $plotH - 5)
            [void]$canvas.Children.Add($dot)
        }
        # 悬停看该日情况, 点进回顾(回顾范围最近30天, 超出只看 tooltip)
        for ($dNum = 1; $dNum -le $daysInMonth; $dNum++) {
            $info = $infos[$dNum]
            $tip = $info.tip
            if ($null -ne $info.ratio) { $tip = $tip + "`n完成率 $([int][Math]::Round(100.0 * $info.ratio))%" }
            $hit = [Windows.Controls.Border]::new()
            $hit.Width = $pitch; $hit.Height = $plotH
            $hit.Background = [Windows.Media.Brushes]::Transparent
            $hit.ToolTip = $tip
            if ($info.date -le $today -and $info.date -ge $today.AddDays(-29)) {
                $hit.Cursor = [Windows.Input.Cursors]::Hand
                $hit.Tag = $info.date.ToString('yyyy-MM-dd')
                $hit.Add_MouseLeftButtonDown({ param($s,$e) Open-Review ([string]$s.Tag) })
            }
            [Windows.Controls.Canvas]::SetLeft($hit, $x0 + $pitch * ($dNum - 1) - $pitch / 2)
            [Windows.Controls.Canvas]::SetTop($hit, 0)
            [void]$canvas.Children.Add($hit)
        }
        # X轴标签: 1/8/15/22/月末日 + 今天粉字
        foreach ($dNum in @(1, 8, 15, 22, $daysInMonth)) {
            if ($todayInMonth -and $dNum -eq $today.Day) { continue }
            $lb = New-Text "$($dNum)日" 10.5 $script:cInk2 $false
            $lb.Width = 60; $lb.TextAlignment = 'Center'
            $lx = $x0 + $pitch * ($dNum - 1) - 30
            if ($lx -lt 0) { $lx = 0 }
            if ($lx -gt $chartW - 60) { $lx = $chartW - 60 }
            [Windows.Controls.Canvas]::SetLeft($lb, $lx)
            [Windows.Controls.Canvas]::SetTop($lb, $plotH + 8)
            [void]$canvas.Children.Add($lb)
        }
        if ($todayInMonth) {
            $lb = New-Text '今天' 10.5 $script:cPink $false
            $lb.Width = 60; $lb.TextAlignment = 'Center'
            $lx = $x0 + $pitch * ($today.Day - 1) - 30
            if ($lx -lt 0) { $lx = 0 }
            if ($lx -gt $chartW - 60) { $lx = $chartW - 60 }
            [Windows.Controls.Canvas]::SetLeft($lb, $lx)
            [Windows.Controls.Canvas]::SetTop($lb, $plotH + 8)
            [void]$canvas.Children.Add($lb)
        }
    } else {
        # DOTS: 当月每天一列, 每项一点; 点数按 planned(封顶14)折算, 实心数=round(完成比例*点数)
        $spanW = 928.0
        $pitch = $spanW / ($daysInMonth - 1)
        $x0 = ($chartW - $spanW) / 2
        $futureRows = [Math]::Min(14, [Math]::Max(1, $maxPlanned))
        for ($dNum = 1; $dNum -le $daysInMonth; $dNum++) {
            $info = $infos[$dNum]
            $isFuture = ($info.date -gt $today)
            if ($isFuture) { $rows = $futureRows; $filled = 0 }
            else {
                $rows = [Math]::Min(14, [Math]::Max(1, $info.planned))
                $filled = 0
                if ($info.planned -gt 0) { $filled = [int][Math]::Round($info.score / $info.planned * $rows) }
            }
            $colH = $rows * 22
            $yTop = ($plotH - $colH) / 2
            for ($r = 0; $r -lt $rows; $r++) {
                $pt = [Windows.Shapes.Ellipse]::new()
                $pt.Width = 7; $pt.Height = 7
                if ($isFuture) {
                    # 未来日整列极淡空心占位
                    $pt.Fill = [Windows.Media.Brushes]::Transparent
                    $pt.Stroke = Brush '#DDD6C6'; $pt.StrokeThickness = 1.2
                } elseif ($r -lt $filled) {
                    if ($info.date -eq $today) { $pt.Fill = Brush $script:cPink } else { $pt.Fill = Brush $script:cInk }
                } else {
                    $pt.Fill = [Windows.Media.Brushes]::Transparent
                    $pt.Stroke = Brush $script:cInk2; $pt.StrokeThickness = 1.2
                }
                [Windows.Controls.Canvas]::SetLeft($pt, $x0 + $pitch * ($dNum - 1) - 3.5)
                [Windows.Controls.Canvas]::SetTop($pt, $yTop + $r * 22)
                [void]$canvas.Children.Add($pt)
            }
        }
        # 悬停看该日情况, 点列进回顾(回顾范围最近30天, 超出只看 tooltip)
        for ($dNum = 1; $dNum -le $daysInMonth; $dNum++) {
            $info = $infos[$dNum]
            $tip = $info.tip
            if ($null -ne $info.ratio) { $tip = $tip + "`n完成率 $([int][Math]::Round(100.0 * $info.ratio))%" }
            $hit = [Windows.Controls.Border]::new()
            $hit.Width = $pitch; $hit.Height = $plotH
            $hit.Background = [Windows.Media.Brushes]::Transparent
            $hit.ToolTip = $tip
            if ($info.date -le $today -and $info.date -ge $today.AddDays(-29)) {
                $hit.Cursor = [Windows.Input.Cursors]::Hand
                $hit.Tag = $info.date.ToString('yyyy-MM-dd')
                $hit.Add_MouseLeftButtonDown({ param($s,$e) Open-Review ([string]$s.Tag) })
            }
            $hx = $x0 + $pitch * ($dNum - 1) - $pitch / 2
            if ($hx -lt 0) { $hx = 0 }
            [Windows.Controls.Canvas]::SetLeft($hit, $hx)
            [Windows.Controls.Canvas]::SetTop($hit, 0)
            [void]$canvas.Children.Add($hit)
        }
        # X轴标签: 1/8/15/22/月末日 + 今天粉字
        foreach ($dNum in @(1, 8, 15, 22, $daysInMonth)) {
            if ($todayInMonth -and $dNum -eq $today.Day) { continue }
            $lb = New-Text "$($dNum)日" 10.5 $script:cInk2 $false
            $lb.Width = 60; $lb.TextAlignment = 'Center'
            $lx = $x0 + $pitch * ($dNum - 1) - 30
            if ($lx -lt 0) { $lx = 0 }
            if ($lx -gt $chartW - 60) { $lx = $chartW - 60 }
            [Windows.Controls.Canvas]::SetLeft($lb, $lx)
            [Windows.Controls.Canvas]::SetTop($lb, $plotH + 8)
            [void]$canvas.Children.Add($lb)
        }
        if ($todayInMonth) {
            $lb = New-Text '今天' 10.5 $script:cPink $false
            $lb.Width = 60; $lb.TextAlignment = 'Center'
            $lx = $x0 + $pitch * ($today.Day - 1) - 30
            if ($lx -lt 0) { $lx = 0 }
            if ($lx -gt $chartW - 60) { $lx = $chartW - 60 }
            [Windows.Controls.Canvas]::SetLeft($lb, $lx)
            [Windows.Controls.Canvas]::SetTop($lb, $plotH + 8)
            [void]$canvas.Children.Add($lb)
        }
    }
    [void]$backPanel.Children.Add($canvas)
    if ($recordedDays -lt 3) {
        $gentle = New-Text '记录正在慢慢积累，过几天这里会长出趋势' 11.5 $script:cInk2 $false
        $gentle.HorizontalAlignment = 'Center'
        $gentle.Margin = [Windows.Thickness]::new(0,6,0,0)
        [void]$backPanel.Children.Add($gentle)
    }
    # 图例: 一般/完成率≥80%/今天/还没到(与 BARS 一致)
    $legend = [Windows.Controls.StackPanel]::new()
    $legend.Orientation = 'Horizontal'
    $legend.Margin = [Windows.Thickness]::new(0,12,0,0)
    foreach ($lg in @(@('#B9B09A','一般'), @($script:cInk2,'完成率 ≥80%'), @($script:cPink,'今天'), @('#EDE9E0','还没到'))) {
        $sw = [Windows.Controls.Border]::new()
        $sw.Width = 10; $sw.Height = 10
        $sw.Background = Brush $lg[0]
        $sw.Margin = [Windows.Thickness]::new(0,0,6,0)
        $sw.VerticalAlignment = 'Center'
        [void]$legend.Children.Add($sw)
        $lgTb = New-Text $lg[1] 11 $script:cInk2 $false
        $lgTb.Margin = [Windows.Thickness]::new(0,0,20,0)
        [void]$legend.Children.Add($lgTb)
    }
    [void]$backPanel.Children.Add($legend)
    # 页脚: 右下显示月份
    $footLine = [Windows.Shapes.Rectangle]::new()
    $footLine.Height = 1; $footLine.Fill = Brush $script:cLineStrong
    $footLine.Margin = [Windows.Thickness]::new(0,12,0,10)
    [void]$backPanel.Children.Add($footLine)
    $footer = [Windows.Controls.Grid]::new()
    [void]$footer.Children.Add((New-Text '慢慢来，记录本身就是积累' 10.5 $script:cInk2 $false))
    $rangeTb = New-Text "$($month.Year) 年 $($month.Month) 月" 10.5 $script:cInk2 $false
    $rangeTb.HorizontalAlignment = 'Right'
    [void]$footer.Children.Add($rangeTb)
    [void]$backPanel.Children.Add($footer)
}

function Render-Back {
    if ($script:showingReview) { Render-Review; return }
    $backPanel.Children.Clear()
    $today = (Get-Date).Date
    # 刊头式标题
    $head = [Windows.Controls.Grid]::new()
    $head.Cursor = [Windows.Input.Cursors]::SizeAll
    $titleStack = [Windows.Controls.StackPanel]::new()
    [void]$titleStack.Children.Add((New-TextW 'L A S T  3 0  D A Y S' 9.5 $script:cInk2 'Medium'))
    $titleTb = New-TextW '近 30 天' 22 $script:cInk 'SemiBold'
    $titleTb.Margin = [Windows.Thickness]::new(0,4,0,0)
    [void]$titleStack.Children.Add($titleTb)
    [void]$head.Children.Add($titleStack)
    $rightHead = [Windows.Controls.StackPanel]::new()
    $rightHead.HorizontalAlignment = 'Right'; $rightHead.VerticalAlignment = 'Stretch'
    # v41: REVIEW 独立次级入口(右上角小字, hover 墨色+粉短线), 不与四种图并列
    $reviewEntry = [Windows.Controls.StackPanel]::new()
    $reviewEntry.HorizontalAlignment = 'Right'
    $reviewEntry.Cursor = [Windows.Input.Cursors]::Hand
    $reviewEntry.ToolTip = '回顾最近30天每一天做了什么'
    $reviewEntryTb = New-TextW 'R E V I E W ↗' 9.5 $script:cInk2 'Medium'
    $reviewEntryTb.HorizontalAlignment = 'Right'
    [void]$reviewEntry.Children.Add($reviewEntryTb)
    $reviewUnder = [Windows.Shapes.Rectangle]::new()
    $reviewUnder.Width = 12; $reviewUnder.Height = 1.5
    $reviewUnder.HorizontalAlignment = 'Right'
    $reviewUnder.Margin = [Windows.Thickness]::new(0,3,0,0)
    $reviewUnder.Fill = [Windows.Media.Brushes]::Transparent
    [void]$reviewEntry.Children.Add($reviewUnder)
    $reviewEntry.Tag = @($reviewEntryTb, $reviewUnder)
    $reviewEntry.Add_MouseEnter({ param($s,$e) $s.Tag[0].Foreground = Brush $script:cInk; $s.Tag[1].Fill = Brush $script:cPink })
    $reviewEntry.Add_MouseLeave({ param($s,$e) $s.Tag[0].Foreground = Brush $script:cInk2; $s.Tag[1].Fill = [Windows.Media.Brushes]::Transparent })
    $reviewEntry.Add_MouseLeftButtonDown({ param($s,$e)
        Open-Review ((Get-Date).Date.AddDays(-1).ToString('yyyy-MM-dd'))
    })
    [void]$rightHead.Children.Add($reviewEntry)
    $backBtn = New-Text '↩ 返回今天' 11.5 $script:cInk2 $false
    $backBtn.HorizontalAlignment = 'Right'; $backBtn.VerticalAlignment = 'Bottom'
    $backBtn.Cursor = [Windows.Input.Cursors]::Hand
    $backBtn.Add_MouseLeftButtonDown({ param($s,$e) Flip-Paper })
    $spacer = [Windows.Controls.Border]::new()
    $spacer.Height = 18
    [void]$rightHead.Children.Add($spacer)
    [void]$rightHead.Children.Add($backBtn)
    [void]$head.Children.Add($rightHead)
    $head.Add_MouseLeftButtonDown({ param($s,$e)
        if ($e.ButtonState -eq 'Pressed') {
            try { $window.DragMove() } catch {}
            Save-Settings
        }
    })
    [void]$backPanel.Children.Add($head)
    $mastLine = [Windows.Controls.Grid]::new()
    $mastLine.Margin = [Windows.Thickness]::new(0,14,0,10)
    $lineRect = [Windows.Shapes.Rectangle]::new()
    $lineRect.Height = 1; $lineRect.Fill = Brush $script:cLineStrong
    $lineRect.VerticalAlignment = 'Center'
    [void]$mastLine.Children.Add($lineRect)
    $pinkSeg = [Windows.Shapes.Rectangle]::new()
    $pinkSeg.Width = 24; $pinkSeg.Height = 2; $pinkSeg.Fill = Brush $script:cPink
    $pinkSeg.HorizontalAlignment = 'Left'; $pinkSeg.VerticalAlignment = 'Center'
    [void]$mastLine.Children.Add($pinkSeg)
    [void]$backPanel.Children.Add($mastLine)
    # 切换入口: 英文小字 + 粉下划线, 选择存 settings.chartForm
    $form = [string]$script:settings.chartForm
    if (@('BARS','CALENDAR','TREND','DOTS') -notcontains $form) { $form = 'BARS' }
    $tabs = [Windows.Controls.StackPanel]::new()
    $tabs.Orientation = 'Horizontal'; $tabs.HorizontalAlignment = 'Right'
    $tabs.Margin = [Windows.Thickness]::new(0,0,0,14)
    foreach ($f in @('BARS','CALENDAR','TREND','DOTS')) {
        $tabWrap = [Windows.Controls.StackPanel]::new()
        $tabWrap.Margin = [Windows.Thickness]::new(22,0,0,0)
        $tabWrap.Cursor = [Windows.Input.Cursors]::Hand
        $tabWrap.Tag = $f
        $spaced = ($f.ToCharArray() -join ' ')
        $tabTb = New-TextW $spaced 9.5 $(if ($f -eq $form) { $script:cInk } else { Get-AuxColor }) 'Medium'
        [void]$tabWrap.Children.Add($tabTb)
        $under = [Windows.Shapes.Rectangle]::new()
        $under.Height = 1.5; $under.Margin = [Windows.Thickness]::new(0,4,0,0)
        if ($f -eq $form) { $under.Fill = Brush $script:cPink } else { $under.Fill = [Windows.Media.Brushes]::Transparent }
        [void]$tabWrap.Children.Add($under)
        $tabWrap.Add_MouseLeftButtonDown({ param($s,$e)
            $script:settings.chartForm = [string]$s.Tag
            Save-Settings
            Render-Back
        })
        [void]$tabs.Children.Add($tabWrap)
    }
    [void]$backPanel.Children.Add($tabs)
    if ($form -eq 'CALENDAR') {
        # v44: CALENDAR 按自然月记录(左月历右本月小结), 顶部三统计由此页本月小结替代
        Render-CalendarMonth $today
        return
    }
    if ($form -eq 'BARS') {
        # v45: BARS 也按自然月记录(每天一柱), 与 CALENDAR 共用月份状态
        Render-BarsMonth $today
        return
    }
    # v46: TREND/DOTS 也按自然月记录, 与 BARS/CALENDAR 共用月份状态
    Render-TrendDotsMonth $today $form
    return
}

# ---------- v41 回顾页: 翻日记, 不是查账 ----------
function Get-ReviewRatio([string]$dateStr) {
    $dayCats = Get-DayCats $dateStr
    if ($null -eq $dayCats) { return $null }
    $planned = 0; $score = 0.0
    foreach ($dc in $dayCats) { $planned += [int]$dc.planned; $score += [double]$dc.score }
    if ($planned -le 0) { return $null }
    return [Math]::Min(1.0, $score / $planned)
}
function Open-Review([string]$dateStr) {
    $today = (Get-Date).Date
    $d = [DateTime]::ParseExact($dateStr, 'yyyy-MM-dd', $null)
    if ($d -gt $today) { $d = $today }
    if ($d -lt $today.AddDays(-29)) { $d = $today.AddDays(-29) }
    $script:reviewDate = $d.ToString('yyyy-MM-dd')
    $script:reviewExpanded = @{}
    $script:showingReview = $true
    Render-Review
}
function Close-Review {
    $script:showingReview = $false
    Render-Back
}
function Move-ReviewDay([int]$delta) {
    if (-not $script:reviewDate) { return }
    $today = (Get-Date).Date
    $d = [DateTime]::ParseExact([string]$script:reviewDate, 'yyyy-MM-dd', $null).AddDays($delta)
    if ($d -gt $today -or $d -lt $today.AddDays(-29)) { return }
    $script:reviewDate = $d.ToString('yyyy-MM-dd')
    $script:reviewExpanded = @{}
    Render-Review
}

# v42 回顾环图: 单色整环(GPT评审+她确认), 平头端点, 0/100退化分支在Render-Review处理
$script:reviewCatColors = @('#93A893','#C48A9B','#C2B08C','#93A7B5')
$script:reviewRingTimer = $null
function New-ReviewArcGeometry([double]$ratio) {
    $r = 88.5; $c = 95.0
    $ang = (-90.0 + 360.0 * [Math]::Min(0.999, [Math]::Max(0.0, $ratio))) * [Math]::PI / 180.0
    $end = [Windows.Point]::new($c + $r * [Math]::Cos($ang), $c + $r * [Math]::Sin($ang))
    $fig = [Windows.Media.PathFigure]::new()
    $fig.StartPoint = [Windows.Point]::new($c, $c - $r)
    $seg = [Windows.Media.ArcSegment]::new()
    $seg.Point = $end
    $seg.Size = [Windows.Size]::new($r, $r)
    $seg.IsLargeArc = ($ratio -gt 0.5)
    $seg.SweepDirection = 'Clockwise'
    [void]$fig.Segments.Add($seg)
    $geo = [Windows.Media.PathGeometry]::new()
    [void]$geo.Figures.Add($fig)
    return $geo
}
function Render-Review {
    $backPanel.Children.Clear()
    $today = (Get-Date).Date
    if (-not $script:reviewDate) { $script:reviewDate = $today.AddDays(-1).ToString('yyyy-MM-dd') }
    $sel = [DateTime]::ParseExact([string]$script:reviewDate, 'yyyy-MM-dd', $null)
    $selStr = $sel.ToString('yyyy-MM-dd')
    # 刊头
    $head = [Windows.Controls.Grid]::new()
    $head.Cursor = [Windows.Input.Cursors]::SizeAll
    $titleStack = [Windows.Controls.StackPanel]::new()
    [void]$titleStack.Children.Add((New-TextW 'R E V I E W' 9.5 (Get-AuxColor) 'Medium'))
    $titleTb = New-TextW '回顾' 22 $script:cInk 'SemiBold'
    $titleTb.Margin = [Windows.Thickness]::new(0,4,0,0)
    [void]$titleStack.Children.Add($titleTb)
    [void]$head.Children.Add($titleStack)
    $backBtn = New-Text '↩ 返回背面' 11.5 $script:cInk2 $false
    $backBtn.HorizontalAlignment = 'Right'; $backBtn.VerticalAlignment = 'Bottom'
    $backBtn.Cursor = [Windows.Input.Cursors]::Hand
    $backBtn.Add_MouseLeftButtonDown({ param($s,$e) Close-Review })
    [void]$head.Children.Add($backBtn)
    [void]$backPanel.Children.Add($head)
    $mastLine = [Windows.Controls.Grid]::new()
    $mastLine.Margin = [Windows.Thickness]::new(0,14,0,6)
    $lineRect = [Windows.Shapes.Rectangle]::new()
    $lineRect.Height = 1; $lineRect.Fill = Brush $script:cLineStrong
    $lineRect.VerticalAlignment = 'Center'
    [void]$mastLine.Children.Add($lineRect)
    $pinkSeg = [Windows.Shapes.Rectangle]::new()
    $pinkSeg.Width = 24; $pinkSeg.Height = 2; $pinkSeg.Fill = Brush $script:cPink
    $pinkSeg.HorizontalAlignment = 'Left'; $pinkSeg.VerticalAlignment = 'Center'
    [void]$mastLine.Children.Add($pinkSeg)
    [void]$backPanel.Children.Add($mastLine)
    # 日期带: 可见7天窗口, 箭头/滚轮/键盘切日, 选中粉短线, 日期下完成率小点
    $winStart = $sel.AddDays(-3)
    if ($winStart -lt $today.AddDays(-29)) { $winStart = $today.AddDays(-29) }
    if ($winStart.AddDays(6) -gt $today) { $winStart = $today.AddDays(-6) }
    $band = [Windows.Controls.Grid]::new()
    $band.Margin = [Windows.Thickness]::new(0,8,0,2)
    foreach ($w in @(36, 0, 0, 0, 0, 0, 0, 0, 36)) {
        $cd = [Windows.Controls.ColumnDefinition]::new()
        if ($w -eq 0) { $cd.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star) }
        else { $cd.Width = [Windows.GridLength]::new($w) }
        [void]$band.ColumnDefinitions.Add($cd)
    }
    foreach ($side in @(@(0, '‹', -1), @(8, '›', 1))) {
        $arr = New-Text $side[1] 18 $script:cInk2 $false
        $arr.HorizontalAlignment = 'Center'; $arr.VerticalAlignment = 'Center'
        $arr.Cursor = [Windows.Input.Cursors]::Hand
        $arr.Tag = [int]$side[2]
        $atEdge = ($side[2] -lt 0 -and $sel -le $today.AddDays(-29)) -or ($side[2] -gt 0 -and $sel -ge $today)
        if ($atEdge) { $arr.Opacity = 0.2 }
        $arr.Add_MouseLeftButtonDown({ param($s,$e) Move-ReviewDay ([int]$s.Tag) })
        [Windows.Controls.Grid]::SetColumn($arr, [int]$side[0])
        [void]$band.Children.Add($arr)
    }
    for ($i = 0; $i -lt 7; $i++) {
        $day = $winStart.AddDays($i)
        $dayStr = $day.ToString('yyyy-MM-dd')
        $isSel = ($dayStr -eq $selStr)
        $cell = [Windows.Controls.StackPanel]::new()
        $cell.Cursor = [Windows.Input.Cursors]::Hand
        $cell.Tag = $dayStr
        $dTb = New-TextW ("{0}.{1:00}" -f $day.Month, $day.Day) $(if ($isSel) { 15 } else { 13 }) $(if ($isSel) { $script:cInk } else { $script:cInk2 }) $(if ($isSel) { 'SemiBold' } else { 'Normal' })
        if (-not $isSel) { $dTb.Opacity = 0.75 }
        $dTb.HorizontalAlignment = 'Center'
        [void]$cell.Children.Add($dTb)
        $wTb = New-Text $(if ($day -eq $today) { '今天' } else { $script:weekChars[[int]$day.DayOfWeek] }) 11 $script:cInk2 $false
        if (-not $isSel) { $wTb.Opacity = 0.6 }
        $wTb.HorizontalAlignment = 'Center'
        $wTb.Margin = [Windows.Thickness]::new(0,2,0,0)
        [void]$cell.Children.Add($wTb)
        $dot = [Windows.Shapes.Ellipse]::new()
        $dot.Width = 3; $dot.Height = 3
        $dot.HorizontalAlignment = 'Center'
        $dot.Margin = [Windows.Thickness]::new(0,5,0,0)
        $ratio = Get-ReviewRatio $dayStr
        if ($null -eq $ratio) {
            $dot.Fill = [Windows.Media.Brushes]::Transparent
            $dot.Stroke = Brush $script:cLine; $dot.StrokeThickness = 1
        } elseif ($ratio -ge 0.7) { $dot.Fill = Brush $script:cPink }
        else { $dot.Fill = Brush $script:cLineStrong }
        [void]$cell.Children.Add($dot)
        $under = [Windows.Shapes.Rectangle]::new()
        $under.Width = 14; $under.Height = 1.5
        $under.HorizontalAlignment = 'Center'
        $under.Margin = [Windows.Thickness]::new(0,4,0,0)
        if ($isSel) { $under.Fill = Brush $script:cPink } else { $under.Fill = [Windows.Media.Brushes]::Transparent }
        [void]$cell.Children.Add($under)
        $cell.Add_MouseLeftButtonDown({ param($s,$e)
            $script:reviewDate = [string]$s.Tag
            $script:reviewExpanded = @{}
            Render-Review
        })
        [Windows.Controls.Grid]::SetColumn($cell, $i + 1)
        [void]$band.Children.Add($cell)
    }
    $band.Add_PreviewMouseWheel({ param($s,$e)
        if ($e.Delta -gt 0) { Move-ReviewDay -1 } else { Move-ReviewDay 1 }
        $e.Handled = $true
    })
    [void]$backPanel.Children.Add($band)
    # 日期行: 左相对称呼, 右完成数(不显示百分比)
    $rel = "周$($script:weekChars[[int]$sel.DayOfWeek])"
    if ($sel -eq $today) { $rel = '今天' }
    elseif ($sel -eq $today.AddDays(-1)) { $rel = '昨天' }
    elseif ($sel -eq $today.AddDays(-2)) { $rel = '前天' }
    $meta = [Windows.Controls.Grid]::new()
    $meta.Margin = [Windows.Thickness]::new(2,6,2,4)
    [void]$meta.Children.Add((New-Text ("{0}.{1:00} · $rel" -f $sel.Month, $sel.Day) 11 $script:cInk2 $false))
    $detail = $null
    if ($script:reviewDays.ContainsKey($selStr)) { $detail = @($script:reviewDays[$selStr]) }
    if ($null -ne $detail) {
        $doneN = 0; $totalN = 0
        foreach ($rc in $detail) { foreach ($rt in @($rc.tasks)) { $totalN++; if ($rt.done) { $doneN++ } } }
        $cntStack = [Windows.Controls.StackPanel]::new()
        $cntStack.Orientation = 'Horizontal'; $cntStack.HorizontalAlignment = 'Right'
        [void]$cntStack.Children.Add((New-Text "$doneN / $totalN" 11 $script:cInk $false))
        $doneLab = New-TextW ' D O N E' 8 (Get-AuxColor) 'Medium'
        $doneLab.VerticalAlignment = 'Center'
        [void]$cntStack.Children.Add($doneLab)
        [void]$meta.Children.Add($cntStack)
    }
    [void]$backPanel.Children.Add($meta)
    # 中部 v42: 左单色整环+图例微型进度条, 右已完成/未完成两列清单; 旧日期环+说明; 无数据一行灰字
    $ratio = Get-ReviewRatio $selStr
    if ($null -eq $detail -and $null -eq $ratio) {
        $center = [Windows.Controls.StackPanel]::new()
        $center.HorizontalAlignment = 'Center'
        $center.Margin = [Windows.Thickness]::new(0,160,0,160)
        $noTb = New-Text '这一天没有留下记录' 12.5 $script:cInk2 $false
        $noTb.HorizontalAlignment = 'Center'
        [void]$center.Children.Add($noTb)
        [void]$backPanel.Children.Add($center)
    } else {
        # 当天总量: 有明细按明细数, 旧日期按history完成率
        $doneN = 0; $totalN = 0
        if ($null -ne $detail) {
            foreach ($rc in $detail) { foreach ($rt in @($rc.tasks)) { $totalN++; if ($rt.done) { $doneN++ } } }
            $ringRatio = $(if ($totalN -gt 0) { $doneN / [double]$totalN } else { 0.0 })
        } else { $ringRatio = [double]$ratio }
        $main = [Windows.Controls.Grid]::new()
        $main.Margin = [Windows.Thickness]::new(0,10,0,0)
        $main.MinHeight = 400
        foreach ($w in @(210, 48, 0)) {
            $cd = [Windows.Controls.ColumnDefinition]::new()
            if ($w -eq 0) { $cd.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star) }
            else { $cd.Width = [Windows.GridLength]::new($w) }
            [void]$main.ColumnDefinitions.Add($cd)
        }
        # 左列: 环图 + 图例
        $leftStack = [Windows.Controls.StackPanel]::new()
        $ringGrid = [Windows.Controls.Grid]::new()
        $ringGrid.Width = 190; $ringGrid.Height = 190
        $ringGrid.HorizontalAlignment = 'Center'
        $track = [Windows.Shapes.Ellipse]::new()
        $track.Width = 177; $track.Height = 177
        $track.Stroke = Brush '#EDE9E0'; $track.StrokeThickness = 13
        $track.HorizontalAlignment = 'Center'; $track.VerticalAlignment = 'Center'
        [void]$ringGrid.Children.Add($track)
        if ($ringRatio -ge 1.0) {
            # 全完成: 粉色满环(奖励时刻)
            $full = [Windows.Shapes.Ellipse]::new()
            $full.Width = 177; $full.Height = 177
            $full.Stroke = Brush $script:cPink; $full.StrokeThickness = 13
            $full.HorizontalAlignment = 'Center'; $full.VerticalAlignment = 'Center'
            [void]$ringGrid.Children.Add($full)
        } elseif ($ringRatio -gt 0) {
            $arcPath = [Windows.Shapes.Path]::new()
            $arcPath.Stroke = Brush '#6F8A74'; $arcPath.StrokeThickness = 13
            $arcPath.StrokeStartLineCap = 'Flat'; $arcPath.StrokeEndLineCap = 'Flat'
            $arcPath.Data = New-ReviewArcGeometry 0.001
            [void]$ringGrid.Children.Add($arcPath)
            # 切日环弧300ms EaseOut
            try {
                if ($script:reviewRingTimer) { $script:reviewRingTimer.Stop() }
                $script:ringAnimPath = $arcPath
                $script:ringAnimTarget = $ringRatio
                $script:ringAnimStep = 0
                $rt2 = [Windows.Threading.DispatcherTimer]::new()
                $rt2.Interval = [TimeSpan]::FromMilliseconds(16)
                $rt2.Add_Tick({ param($s,$e)
                    $script:ringAnimStep++
                    $t = [Math]::Min(1.0, $script:ringAnimStep * 16 / 300.0)
                    $ease = 1 - [Math]::Pow(1 - $t, 3)
                    try { $script:ringAnimPath.Data = New-ReviewArcGeometry ($script:ringAnimTarget * $ease) } catch {}
                    if ($t -ge 1.0) { $s.Stop() }
                })
                $script:reviewRingTimer = $rt2
                $rt2.Start()
            } catch { $arcPath.Data = New-ReviewArcGeometry $ringRatio }
        }
        $centerStack = [Windows.Controls.StackPanel]::new()
        $centerStack.HorizontalAlignment = 'Center'; $centerStack.VerticalAlignment = 'Center'
        if ($null -ne $detail -and $doneN -eq 0) {
            $cTb = New-Text '尚未开始' 15 $script:cInk2 $false
            $cTb.HorizontalAlignment = 'Center'
            [void]$centerStack.Children.Add($cTb)
            $sTb = New-Text "0 / $totalN" 11 $script:cInk2 $false
            $sTb.Opacity = 0.8; $sTb.HorizontalAlignment = 'Center'
            $sTb.Margin = [Windows.Thickness]::new(0,6,0,0)
            [void]$centerStack.Children.Add($sTb)
        } else {
            $cTb = New-TextW ([string][int][Math]::Round($ringRatio * 100) + '%') 38 $script:cInk 'Light'
            $cTb.HorizontalAlignment = 'Center'
            [void]$centerStack.Children.Add($cTb)
            $subText = $(if ($null -ne $detail -and $doneN -ge $totalN -and $totalN -gt 0) { '全部完成' } elseif ($null -ne $detail) { "已完成 $doneN / $totalN" } else { '仅保留完成率' })
            $sTb = New-Text $subText 11 $script:cInk2 $false
            $sTb.Opacity = 0.8; $sTb.HorizontalAlignment = 'Center'
            $sTb.Margin = [Windows.Thickness]::new(0,4,0,0)
            [void]$centerStack.Children.Add($sTb)
        }
        [void]$ringGrid.Children.Add($centerStack)
        [void]$leftStack.Children.Add($ringGrid)
        # 图例: 圆点+格名+56x3微型进度条+计数; 旧日期一行说明
        $legend = [Windows.Controls.StackPanel]::new()
        $legend.Margin = [Windows.Thickness]::new(0,22,0,0)
        if ($null -ne $detail) {
            foreach ($rc in ($detail | Sort-Object { [int]$_.slot })) {
                $slot = [int]$rc.slot
                $tasks = @($rc.tasks)
                $doneC = @($tasks | Where-Object { $_.done }).Count
                $row = [Windows.Controls.Grid]::new()
                $row.Margin = [Windows.Thickness]::new(0,5,0,5)
                foreach ($w in @(14, 0, 56, 38)) {
                    $cd = [Windows.Controls.ColumnDefinition]::new()
                    if ($w -eq 0) { $cd.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star) }
                    else { $cd.Width = [Windows.GridLength]::new($w) }
                    [void]$row.ColumnDefinitions.Add($cd)
                }
                $dot = [Windows.Shapes.Ellipse]::new()
                $dot.Width = 6; $dot.Height = 6
                $dot.Fill = Brush $script:reviewCatColors[$slot]
                $dot.VerticalAlignment = 'Center'; $dot.HorizontalAlignment = 'Left'
                [void]$row.Children.Add($dot)
                $nameTb = New-Text ([string]$rc.title) 12 $script:cInk $false
                $nameTb.Opacity = 0.72; $nameTb.VerticalAlignment = 'Center'
                [Windows.Controls.Grid]::SetColumn($nameTb, 1)
                [void]$row.Children.Add($nameTb)
                $barGrid = [Windows.Controls.Grid]::new()
                $barGrid.Width = 56; $barGrid.Height = 3
                $barGrid.VerticalAlignment = 'Center'
                $barTrack = [Windows.Shapes.Rectangle]::new()
                $barTrack.Height = 3; $barTrack.Fill = Brush '#EDE9E0'
                [void]$barGrid.Children.Add($barTrack)
                if ($tasks.Count -gt 0 -and $doneC -gt 0) {
                    $barFill = [Windows.Shapes.Rectangle]::new()
                    $barFill.Height = 3
                    $barFill.Width = 56.0 * $doneC / $tasks.Count
                    $barFill.Fill = Brush $script:reviewCatColors[$slot]
                    $barFill.HorizontalAlignment = 'Left'
                    [void]$barGrid.Children.Add($barFill)
                }
                [Windows.Controls.Grid]::SetColumn($barGrid, 2)
                [void]$row.Children.Add($barGrid)
                $cntTb = New-Text "$doneC/$($tasks.Count)" 11 $script:cInk2 $false
                $cntTb.Opacity = 0.8
                $cntTb.HorizontalAlignment = 'Right'; $cntTb.VerticalAlignment = 'Center'
                [Windows.Controls.Grid]::SetColumn($cntTb, 3)
                [void]$row.Children.Add($cntTb)
                [void]$legend.Children.Add($row)
            }
        } else {
            $noCat = New-Text '该日无分格记录' 11 (Get-AuxColor) $false
            $noCat.HorizontalAlignment = 'Center'
            [void]$legend.Children.Add($noCat)
        }
        [void]$leftStack.Children.Add($legend)
        [void]$main.Children.Add($leftStack)
        # 右侧: 已完成/未完成两列清单(无竖线, 行尾格色小点, 不分组)
        if ($null -ne $detail) {
            $doneItems = @(); $missItems = @()
            foreach ($rc in ($detail | Sort-Object { [int]$_.slot })) {
                foreach ($rt in @($rc.tasks)) {
                    $item = [pscustomobject]@{ title = [string]$rt.title; slot = [int]$rc.slot }
                    if ($rt.done) { $doneItems += $item } else { $missItems += $item }
                }
            }
            $lists = [Windows.Controls.Grid]::new()
            foreach ($w in @(0, 40, 0)) {
                $cd = [Windows.Controls.ColumnDefinition]::new()
                if ($w -eq 0) { $cd.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star) }
                else { $cd.Width = [Windows.GridLength]::new($w) }
                [void]$lists.ColumnDefinitions.Add($cd)
            }
            $doneExpanded = ($script:reviewExpanded.ContainsKey(99) -and $script:reviewExpanded[99])
            $colDefs = @(
                [pscustomobject]@{ col = 0; head = '已完成'; items = $doneItems; isDone = $true },
                [pscustomobject]@{ col = 2; head = '未完成'; items = $missItems; isDone = $false }
            )
            foreach ($colDef in $colDefs) {
                $col = [Windows.Controls.StackPanel]::new()
                $hTb = New-TextW $colDef.head 13 $script:cInk 'SemiBold'
                $hTb.Margin = [Windows.Thickness]::new(0,0,0,8)
                [void]$col.Children.Add($hTb)
                $items = @($colDef.items); $isDoneCol = [bool]$colDef.isDone
                if ($items.Count -eq 0) {
                    $emptyTb = New-Text $(if ($isDoneCol) { '暂无完成项' } else { '无未完成项' }) 12.5 (Get-AuxColor) $false
                    [void]$col.Children.Add($emptyTb)
                } else {
                    $showN = $items.Count
                    if ($isDoneCol -and -not $doneExpanded -and $showN -gt 10) { $showN = 10 }
                    for ($ti = 0; $ti -lt $showN; $ti++) {
                        $it = $items[$ti]
                        $row = [Windows.Controls.Grid]::new()
                        $row.MinHeight = 28
                        foreach ($w in @(22, 0, 14)) {
                            $cd = [Windows.Controls.ColumnDefinition]::new()
                            if ($w -eq 0) { $cd.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star) }
                            else { $cd.Width = [Windows.GridLength]::new($w) }
                            [void]$row.ColumnDefinitions.Add($cd)
                        }
                        if ($isDoneCol) { $mark = New-Text '✓' 13 $script:cPink $true }
                        else { $mark = New-Text '○' 13 $script:cLineStrong $false }
                        $mark.VerticalAlignment = 'Center'
                        [void]$row.Children.Add($mark)
                        $tTb = New-Text $it.title 13 $script:cInk $false
                        $tTb.Opacity = $(if ($isDoneCol) { 0.65 } else { 0.55 })
                        $tTb.VerticalAlignment = 'Center'
                        $tTb.TextTrimming = 'CharacterEllipsis'
                        [Windows.Controls.Grid]::SetColumn($tTb, 1)
                        [void]$row.Children.Add($tTb)
                        $cdot = [Windows.Shapes.Ellipse]::new()
                        $cdot.Width = 5; $cdot.Height = 5
                        $cdot.Fill = Brush $script:reviewCatColors[$it.slot]
                        $cdot.HorizontalAlignment = 'Right'; $cdot.VerticalAlignment = 'Center'
                        [Windows.Controls.Grid]::SetColumn($cdot, 2)
                        [void]$row.Children.Add($cdot)
                        [void]$col.Children.Add($row)
                    }
                    if ($isDoneCol -and $items.Count -gt 10) {
                        $moreTb = New-Text $(if ($doneExpanded) { '收起' } else { "其余 $($items.Count - 10) 项已完成" }) 11 (Get-AuxColor) $false
                        $moreTb.Margin = [Windows.Thickness]::new(22,6,0,0)
                        $moreTb.Cursor = [Windows.Input.Cursors]::Hand
                        $moreTb.Add_MouseLeftButtonDown({ param($s,$e)
                            $script:reviewExpanded[99] = -not ($script:reviewExpanded.ContainsKey(99) -and $script:reviewExpanded[99])
                            Render-Review
                        })
                        [void]$col.Children.Add($moreTb)
                    }
                }
                [Windows.Controls.Grid]::SetColumn($col, [int]$colDef.col)
                [void]$lists.Children.Add($col)
            }
            $scroll = [Windows.Controls.ScrollViewer]::new()
            $scroll.VerticalScrollBarVisibility = 'Auto'
            $scroll.HorizontalScrollBarVisibility = 'Disabled'
            $scroll.MaxHeight = 430
            $scroll.Content = $lists
            [Windows.Controls.Grid]::SetColumn($scroll, 2)
            [void]$main.Children.Add($scroll)
        } else {
            $onlyTb = New-Text '仅保存了完成率' 12.5 $script:cInk2 $false
            $onlyTb.HorizontalAlignment = 'Center'; $onlyTb.VerticalAlignment = 'Center'
            [Windows.Controls.Grid]::SetColumn($onlyTb, 2)
            [void]$main.Children.Add($onlyTb)
        }
        [void]$backPanel.Children.Add($main)
    }
    # 底部小结: 所选日往前7天(含所选日)完成率 / 最稳一格 / 有记录天数; 全无数据隐藏
    $sumPlanned = 0; $sumScore = 0.0; $activeDays = 0
    $catPlanned = @(0,0,0,0); $catScore = @(0.0,0.0,0.0,0.0)
    for ($i = 0; $i -lt 7; $i++) {
        $dStr = $sel.AddDays(-$i).ToString('yyyy-MM-dd')
        $dayCats = Get-DayCats $dStr
        if ($null -eq $dayCats) { continue }
        $dayPlanned = 0
        for ($sIdx = 0; $sIdx -lt [Math]::Min(4, $dayCats.Count); $sIdx++) {
            $catPlanned[$sIdx] += [int]$dayCats[$sIdx].planned
            $catScore[$sIdx] += [double]$dayCats[$sIdx].score
            $dayPlanned += [int]$dayCats[$sIdx].planned
            $sumPlanned += [int]$dayCats[$sIdx].planned
            $sumScore += [double]$dayCats[$sIdx].score
        }
        if ($dayPlanned -gt 0) { $activeDays++ }
    }
    if ($activeDays -gt 0 -and $sumPlanned -gt 0) {
        $footLine = [Windows.Shapes.Rectangle]::new()
        $footLine.Height = 1; $footLine.Fill = Brush $script:cLine
        $footLine.Margin = [Windows.Thickness]::new(0,14,0,12)
        [void]$backPanel.Children.Add($footLine)
        $rateText = [string][int][Math]::Round(100.0 * $sumScore / $sumPlanned) + '%'
        $bestName = '—'; $bestRatio = -1.0
        for ($sIdx = 0; $sIdx -lt 4; $sIdx++) {
            if ($catPlanned[$sIdx] -le 0) { continue }
            $r = $catScore[$sIdx] / $catPlanned[$sIdx]
            if ($r -gt $bestRatio) { $bestRatio = $r; $bestName = [string]$script:cats[$sIdx].title }
        }
        if (-not $bestName) { $bestName = '—' }
        $week = [Windows.Controls.StackPanel]::new()
        $week.Orientation = 'Horizontal'
        foreach ($st in @(@($rateText,'L A S T  7  D A Y S · 近7天完成率'), @($bestName,'S T E A D I E S T · 最稳一格'), @("$activeDays/7",'A C T I V E · 有记录天数'))) {
            $stStack = [Windows.Controls.StackPanel]::new()
            $stStack.Margin = [Windows.Thickness]::new(0,0,48,0)
            [void]$stStack.Children.Add((New-TextW $st[0] 18 $script:cInk 'Normal'))
            $lab = New-TextW $st[1] 9 (Get-AuxColor) 'Medium'
            $lab.Margin = [Windows.Thickness]::new(0,4,0,0)
            [void]$stStack.Children.Add($lab)
            [void]$week.Children.Add($stStack)
        }
        [void]$backPanel.Children.Add($week)
    }
    # 切日淡入约120ms
    try {
        $backPanel.Opacity = 0.35
        $anim = [Windows.Media.Animation.DoubleAnimation]::new(0.35, 1.0, [Windows.Duration]::new([TimeSpan]::FromMilliseconds(120)))
        $anim.FillBehavior = 'HoldEnd'
        $backPanel.BeginAnimation([Windows.UIElement]::OpacityProperty, $anim)
    } catch { $backPanel.Opacity = 1 }
}

# ---------- 翻面(横向挤压再展开, 约 450ms) ----------
function Flip-Paper {
    if ($script:flipping) { return }
    $script:flipping = $true
    $script:flipStep = 0
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(16)
    $timer.Add_Tick({ param($s,$e)
        $script:flipStep++
        $half = 14
        if ($script:flipStep -le $half) {
            $paperScale.ScaleX = [Math]::Cos(($script:flipStep / $half) * [Math]::PI / 2)
            if ($script:flipStep -eq $half) {
                if ($script:showingBack) {
                    $script:showingReview = $false
                    try { Render-Front } catch { Write-ErrorLog 'Flip-RenderFront' $_ }
                    $backPanel.Visibility = 'Collapsed'; $frontPanel.Visibility = 'Visible'
                    $foldCorner.ToolTip = '翻到近30天'
                } else {
                    try { Render-Back } catch { Write-ErrorLog 'Flip-RenderBack' $_ }
                    $frontPanel.Visibility = 'Collapsed'; $backPanel.Visibility = 'Visible'
                    $foldCorner.ToolTip = '返回今天'
                }
                $script:showingBack = -not $script:showingBack
                Apply-PaperOpacity
            }
        } else {
            $t = ($script:flipStep - $half) / $half
            $paperScale.ScaleX = [Math]::Sin($t * [Math]::PI / 2)
            if ($script:flipStep -ge ($half * 2)) {
                $paperScale.ScaleX = 1
                $script:flipping = $false
                $s.Stop()
            }
        }
    })
    $timer.Start()
}
$foldCorner.Add_MouseLeftButtonDown({ param($s,$e) Flip-Paper })
$window.Add_PreviewKeyDown({ param($s,$e)
    if ($script:showingBack -and $script:showingReview) {
        if ($e.Key -eq 'Left') { Move-ReviewDay -1; $e.Handled = $true }
        elseif ($e.Key -eq 'Right') { Move-ReviewDay 1; $e.Handled = $true }
        elseif ($e.Key -eq 'Escape') { Close-Review; $e.Handled = $true }
    }
})

# ---------- 桌面层 / 托盘 ----------
Add-Type -Namespace NyxGrid -Name Native -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool SetWindowPos(System.IntPtr hWnd, System.IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
'@
function Send-DesktopLayer {
    try {
        $hwnd = (New-Object Windows.Interop.WindowInteropHelper($window)).Handle
        [void][NyxGrid.Native]::SetWindowPos($hwnd, [IntPtr]1, 0, 0, 0, 0, 0x0013)
    } catch {}
}
function Show-FromTray {
    # 只按普通窗口顺序显示, 绝不置顶: 点其他 App 时立刻被盖住, 回到桌面就能看见
    $window.Show()
    [void]$window.Activate()
}
function Hide-ToTray { $window.Hide() }
function Toggle-Tray {
    if ($window.IsVisible -and $window.IsActive) { Hide-ToTray } else { Show-FromTray }
}
function Exit-App {
    $script:reallyExit = $true
    if ($script:tray) { $script:tray.Visible = $false; $script:tray.Dispose() }
    try { Save-All } catch {}  # v47: 退出前把任务再落盘一次, 添加/移动不靠下次保存
    Save-Settings; $window.Close()
    [Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown()
}
$script:tray = [System.Windows.Forms.NotifyIcon]::new()
$icoPath = Join-Path $scriptDir 'nyx.ico'
if (Test-Path $icoPath) {
    try { $script:tray.Icon = [System.Drawing.Icon]::new($icoPath) }
    catch { $script:tray.Icon = [System.Drawing.SystemIcons]::Application }
} else { $script:tray.Icon = [System.Drawing.SystemIcons]::Application }
$script:tray.Text = 'Nyx 桌面四宫格'
$script:tray.Visible = $true
$trayMenu = [System.Windows.Forms.ContextMenuStrip]::new()
$miShow = $trayMenu.Items.Add('显示 / 隐藏')
$miShow.Add_Click({ Toggle-Tray })
$miUpdate = $trayMenu.Items.Add('检查更新')
$miUpdate.Add_Click({
    [void](Sync-IeltsPlan)
[void](Sync-ReadingPlan)
[void](Sync-BossPlan)
[void](Sync-ToutiaoPlan)
[void](Sync-EditingPlan)
    $r = Try-GitHubUpdate
    try {
        if ($r -eq 'latest') { $script:tray.ShowBalloonTip(3000, 'Nyx 桌面四宫格', "已经是最新版 v$($script:appVersion)", [System.Windows.Forms.ToolTipIcon]::Info) }
        else { $script:tray.ShowBalloonTip(3000, 'Nyx 桌面四宫格', '这次没连上 GitHub, 先继续用当前版', [System.Windows.Forms.ToolTipIcon]::Info) }
    } catch {}
})
$miOpacity = [System.Windows.Forms.ToolStripMenuItem]::new('透明度')
$opacityLevels = @(
    @{ label = '清晰 82%'; value = 0.82 }, @{ label = '轻透 68%'; value = 0.68 },
    @{ label = '通透 52%'; value = 0.52 }, @{ label = '极透 38%'; value = 0.38 },
    @{ label = '只剩字'; value = 0.0 }
)
foreach ($lv in $opacityLevels) {
    $mi = [System.Windows.Forms.ToolStripMenuItem]::new($lv.label)
    $mi.Tag = $lv.value
    $mi.Checked = ([Math]::Abs((Get-PaperOpacity) - [double]$lv.value) -lt 0.01)
    $mi.Add_Click({
        param($sender, $e)
        $script:settings.paperOpacity = [double]$sender.Tag
        Save-Settings
        Apply-PaperOpacity
        if ($script:showingBack) { Render-Back } else { Render-Front }
        foreach ($sub in $miOpacity.DropDownItems) { $sub.Checked = ([Math]::Abs((Get-PaperOpacity) - [double]$sub.Tag) -lt 0.01) }
    })
    [void]$miOpacity.DropDownItems.Add($mi)
}
[void]$trayMenu.Items.Add($miOpacity)
$miAuto = $trayMenu.Items.Add('开机自动出现')
$miAuto.Checked = (Get-AutoStart)
$miAuto.Add_Click({
    $now = -not (Get-AutoStart)
    Set-AutoStart $now
    $miAuto.Checked = $now
    $script:autoStartOff = -not $now
    try {
        $st = @{}
        if (Test-Path $settingsPath) { $st = Get-Content $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json }
        $st | Add-Member -NotePropertyName autoStartOff -NotePropertyValue $script:autoStartOff -Force
        Write-JsonAtomic $settingsPath ($st | ConvertTo-Json -Depth 5)
    } catch {}
    try { $script:tray.ShowBalloonTip(3000, 'Nyx 桌面四宫格', $(if ($now) { '已开: 以后开机自动出现' } else { '已关: 开机不再自动出现' }), [System.Windows.Forms.ToolTipIcon]::Info) } catch {}
})
$miExit = $trayMenu.Items.Add('退出')
$miExit.Add_Click({ Exit-App })
$script:tray.ContextMenuStrip = $trayMenu
$script:tray.Add_MouseClick({ param($s,$e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Toggle-Tray }
})
$window.Add_Closing({ param($s,$e)
    if (-not $script:reallyExit) { $e.Cancel = $true; $window.Hide() }
})
$window.Add_Deactivated({
    if ($window.IsVisible) { Send-DesktopLayer }
})
$window.Add_Loaded({ Send-DesktopLayer })
$window.Add_LocationChanged({ Save-Settings })

# 每 20 秒: 沉回桌面层 + 跨天自动换新一天
$timer = [Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromSeconds(20)
$timer.Add_Tick({
    if ($window.IsVisible) { Send-DesktopLayer }
    if (Process-CrossDay) {
        [void](Sync-IeltsPlan)
[void](Sync-ReadingPlan)
[void](Sync-BossPlan)
[void](Sync-ToutiaoPlan)
[void](Sync-EditingPlan)
        try { if ($script:showingBack) { Render-Back } else { Render-Front } } catch { Write-ErrorLog 'CrossDay-Render' $_ }
    }
})
$timer.Start()

# 每小时拉一次今日雅思/阅读安排(早上计划发布后不用重启就能更新)
$ieltsTimer = [Windows.Threading.DispatcherTimer]::new()
$ieltsTimer.Interval = [TimeSpan]::FromHours(1)
$ieltsTimer.Add_Tick({ [void](Sync-IeltsPlan); [void](Sync-ReadingPlan)
[void](Sync-BossPlan)
[void](Sync-ToutiaoPlan)
[void](Sync-EditingPlan) })
$ieltsTimer.Start()

# ---------- 初始位置: 桌面右侧, 不挡左边的图标 ----------
$area = [Windows.SystemParameters]::WorkArea
if ([int]$script:settings.version -ge 7 -and [double]$script:settings.left -ge ($area.Left - 60) -and [double]$script:settings.left -lt ($area.Right - 100)) {
    $window.Left = [double]$script:settings.left
    $window.Top = [double]$script:settings.top
} else {
    # 新版默认位置: 贴右边缘, 左边留出图标列; 屏幕窄时右对齐优先, 不把右边推出屏幕
    $defLeft = [Math]::Max($area.Left + 340, $area.Right - 1040 - 20)
    if (($defLeft + 1040) -gt $area.Right) { $defLeft = $area.Right - 1040 - 20 }
    if ($defLeft -lt $area.Left) { $defLeft = $area.Left }
    $window.Left = $defLeft
    $defTop = $area.Top + 24
    if (($defTop + 800) -gt $area.Bottom) { $defTop = [Math]::Max($area.Top, $area.Bottom - 800) }
    $window.Top = $defTop
}
try { Render-Front } catch { Write-ErrorLog 'Initial-RenderFront' $_ }
$script:loading = $false
Save-Settings
$window.Show()
[Windows.Threading.Dispatcher]::Run()
