# Nyx 桌面四宫格 - 一张白纸贴在桌面右侧, 正面四格, 背面近30天趋势
# 数据只存在本机: data.json / history.json / settings.json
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

# 单实例: 已经开着一个就不再开第二个(v11 换了新名字, 旧版实例再也挡不住新版)
$script:mutex = [System.Threading.Mutex]::new($false, 'NyxDesktopFourGridSingleInstanceV37')
if (-not $script:mutex.WaitOne(0)) { exit }

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$dataPath = Join-Path $scriptDir 'data.json'
$historyPath = Join-Path $scriptDir 'history.json'
$settingsPath = Join-Path $scriptDir 'settings.json'
$errorLogPath = Join-Path $scriptDir 'error.log'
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
$script:appVersion = 37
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
$script:flipping = $false
$script:addingCat = $null
$script:editingTask = $null
$script:namingCat = $null
# 四个格子的趋势图分段颜色: 日常绿 / 项目粉 / 预留两格的柔和色
$script:slotColors = @('#9CAD91', '#D4A9A5', '#CFC0A4', '#A9B6C4')
# 正面每格的点缀色与浅底色: 日常鼠尾草绿 / 项目灰粉 / 预留两格柔和色
$script:accentColors = @('#7F9776', '#B98782', '#A58D65', '#7D94A8')
$script:tintColors = @('#E7EDE2', '#F3E4E1', '#F0E8D8', '#E5EAF0')
$script:topColors = @('#F4F5EC', '#FAF1EB', '#F9F3E7', '#F3F4F4')
$script:borderColors = @('#CAD7C3', '#E3C9C4', '#DCD0B7', '#CAD5DF')
$script:titleColors = @('#5D7658', '#986F6C', '#8E7956', '#667D91')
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
    return 1.0
}
function Apply-PaperOpacity {
    $op = Get-PaperOpacity
    try { if ($paper -and $paper.Background) { $paper.Background.Opacity = $op } } catch {}
    try { if ($foldCorner) { $foldCorner.Opacity = [Math]::Max(0.25, $op) } } catch {}
    try { foreach ($panel in @($frontPanel, $backPanel)) { if ($panel) { $panel.Effect = $null } } } catch {}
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
    $slot0 = $cats | Where-Object { [int]$_.slot -eq 0 } | Select-Object -First 1
    if (-not $slot0) { return }
    $missing = New-Object System.Collections.ArrayList
    foreach ($nt in (New-CheckinTasks)) {
        $exists = $false
        foreach ($tk in $slot0.tasks) {
            if (([string]$tk.id) -eq $nt.id -or ([string]$tk.title) -eq $nt.title) { $exists = $true; break }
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
    # 目标: 日常格有且仅有一行 ppure-checkin、项目格没有。兼容没升v27/v28、升了v27、升了v28:
    # 项目有就整行移过去(保留 done/id); 两边都有保留日常的删项目的; 都没有日常补新行; 只有日常不动。
    $slot0 = $cats | Where-Object { [int]$_.slot -eq 0 } | Select-Object -First 1
    $slot1 = $cats | Where-Object { [int]$_.slot -eq 1 } | Select-Object -First 1
    if (-not $slot0) { return }
    $isPpure = { param($tk) (([string]$tk.id) -eq 'ppure-checkin' -or ([string]$tk.title) -eq 'Muse额度签到') }
    $inDaily = $null
    foreach ($tk in $slot0.tasks) { if (& $isPpure $tk) { $inDaily = $tk; break } }
    $inProject = $null
    if ($slot1) { foreach ($tk in $slot1.tasks) { if (& $isPpure $tk) { $inProject = $tk; break } } }
    if ($inDaily) {
        if ($inProject) { $slot1.tasks.Remove($inProject) }
        return
    }
    $row = $inProject
    if ($row) { $slot1.tasks.Remove($row) } else { $row = New-PpureCheckinTask }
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
    $slot0 = $cats | Where-Object { [int]$_.slot -eq 0 } | Select-Object -First 1
    if (-not $slot0) { return }
    foreach ($tk in $slot0.tasks) {
        if (([string]$tk.id) -eq 'daily-vitamin' -or ([string]$tk.title) -eq '吃维生素') {
            $tk.note = 'D3 随餐 2 粒，维C 1 粒，吃了打勾。'
            return
        }
    }
    $anchorIdx = -1
    for ($i = 0; $i -lt $slot0.tasks.Count; $i++) {
        if (([string]$slot0.tasks[$i].title) -eq '晚上喝镁') { $anchorIdx = $i; break }
    }
    if ($anchorIdx -ge 0) { $slot0.tasks.Insert($anchorIdx + 1, (New-VitaminTask)) }
    else { [void]$slot0.tasks.Add((New-VitaminTask)) }
}
function New-DefaultCats {
    $cats = New-Object System.Collections.ArrayList
    $daily = New-CatObj 0 '日常' '' $true
    [void]$daily.tasks.Add((New-TaskObj '喝水 1500ml' $true 'water'))
    foreach ($ct in (New-CheckinTasks)) { [void]$daily.tasks.Add($ct) }
    [void]$daily.tasks.Add((New-PpureCheckinTask))
    [void]$daily.tasks.Add((New-TaskObj '涂大宝' $true 'check'))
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
function Save-Data {
    $catArr = @()
    foreach ($cat in $script:cats) {
        $catArr += [ordered]@{
            slot = [int]$cat.slot; title = [string]$cat.title
            placeholder = [string]$cat.placeholder; enabled = [bool]$cat.enabled
            tasks = @($cat.tasks)
        }
    }
    $out = [ordered]@{ date = $script:dataDate; categories = $catArr }
    $out | ConvertTo-Json -Depth 6 | Set-Content -Path $dataPath -Encoding UTF8
}
function Load-Data {
    $script:cats = New-DefaultCats
    $script:dataDate = TodayStr
    if (Test-Path $dataPath) {
        try {
            $raw = Get-Content $dataPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($raw.date) { $script:dataDate = [string]$raw.date }
            $loaded = New-Object System.Collections.ArrayList
            foreach ($rc in @($raw.categories)) {
                $cat = New-CatObj ([int]$rc.slot) ([string]$rc.title) ([string]$rc.placeholder) ([bool]$rc.enabled)
                foreach ($rt in @($rc.tasks)) {
                    $t = New-TaskObj ([string]$rt.title) ([bool]$rt.recurring) ([string]$rt.kind)
                    if ($rt.id) { $t.id = [string]$rt.id }
                    $t.done = [bool]$rt.done
                    if ($null -ne $rt.count) { $t.count = [int]$rt.count }
                    if ($rt.note) { $t.note = [string]$rt.note }
                    [void]$cat.tasks.Add($t)
                }
                [void]$loaded.Add($cat)
            }
            if ($loaded.Count -eq 4) {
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
                # v16: 阅读搬进右下格与雅思同格, 格名改「学习」; 清掉日常格里旧的 reading- 任务
                $slot3b = $loaded | Where-Object { [int]$_.slot -eq 3 } | Select-Object -First 1
                if ($slot3b -and ([string]$slot3b.title).Trim() -eq '雅思学习') { $slot3b.title = '学习' }
                $slot0 = $loaded | Where-Object { [int]$_.slot -eq 0 } | Select-Object -First 1
                if ($slot0) {
                    $keep = New-Object System.Collections.ArrayList
                    foreach ($tk in $slot0.tasks) { if (([string]$tk.id) -notlike 'reading-*') { [void]$keep.Add($tk) } }
                    $slot0.tasks = $keep
                }
                $script:cats = $loaded
                Migrate-WinterTasks $script:cats
                Migrate-RestoreFitnessNames $script:cats
                Migrate-CheckinTasks $script:cats
                Migrate-PpureCheckinTask $script:cats
                Migrate-VitaminTask $script:cats
            }
        } catch { $script:cats = New-DefaultCats; $script:dataDate = TodayStr }
    }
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
    [ordered]@{ days = $days } | ConvertTo-Json -Depth 6 | Set-Content -Path $historyPath -Encoding UTF8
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
}
function Process-CrossDay {
    # 跨天: 每天都有的任务重置; 一次性任务做完的清掉, 没做完的留到今天
    if ($script:dataDate -eq (TodayStr)) { return $false }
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
    $script:settings = [pscustomobject]@{ left = -1; top = -1; version = 0; paperOpacity = 1.0; autoStartOff = $false }
    if (Test-Path $settingsPath) {
        try {
            $raw = Get-Content $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $raw.left) { $script:settings.left = [double]$raw.left }
            if ($null -ne $raw.top) { $script:settings.top = [double]$raw.top }
            if ($null -ne $raw.version) { $script:settings.version = [int]$raw.version }
            if ($null -ne $raw.paperOpacity) { $script:settings.paperOpacity = [double]$raw.paperOpacity }
            if ($null -ne $raw.autoStartOff) { $script:settings.autoStartOff = [bool]$raw.autoStartOff }
        } catch {}
    }
}
function Save-Settings {
    if ($script:loading -or $null -eq $script:window) { return }
    $script:settings.left = [Math]::Round($script:window.Left)
    $script:settings.top = [Math]::Round($script:window.Top)
    $script:settings.version = 8
    $script:settings | ConvertTo-Json | Set-Content -Path $settingsPath -Encoding UTF8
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
    # 拉取今日远程安排并写入指定格子。只认 date=今天的计划; 只替换指定前缀任务,
    # 她手动加的任务保留; 同 id 保留已勾状态; 拉取/校验失败静默保留本地, 不弹窗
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
            # 只删该前缀, 她手动任务/其他前缀/历史打勾记录不动
            $stale = @($slot3.tasks | Where-Object { ([string]$_.id) -like ($prefix + '-*') })
            if ($stale.Count -lt 1) { return $false }
            $kept = New-Object System.Collections.ArrayList
            foreach ($t in @($slot3.tasks | Where-Object { ([string]$_.id) -notlike ($prefix + '-*') })) { [void]$kept.Add($t) }
            $slot3.tasks = $kept
            Save-All
            try { if ($null -ne $frontPanel -and -not $script:showingBack) { Render-Front } } catch { Write-ErrorLog 'RemotePlan-Render' $_ }
            return $true
        }
        $remote = @($plan.tasks)
        if ($remote.Count -lt 1 -or $remote.Count -gt 4) { return $false }
        $clean = @()
        foreach ($rt in $remote) {
            $id = ([string]$rt.id).Trim()
            $title = ([string]$rt.title).Trim()
            $note = ([string]$rt.note).Trim()
            if ($id -notmatch ('^' + $prefix + '-[A-Za-z0-9-]+$')) { return $false }
            if ($title.Length -lt 1 -or $title.Length -gt 60) { return $false }
            if ($note.Length -gt 200) { $note = $note.Substring(0, 200) }
            $clean += [pscustomobject]@{ id = $id; title = $title; note = $note }
        }
        # 与本地远程任务完全一致就不动, 免得每小时重绘
        $localRemote = @($slot3.tasks | Where-Object { ([string]$_.id) -like ($prefix + '-*') })
        $same = ($localRemote.Count -eq $clean.Count)
        if ($same) {
            for ($i = 0; $i -lt $clean.Count; $i++) {
                if ([string]$localRemote[$i].id -ne $clean[$i].id -or
                    [string]$localRemote[$i].title -ne $clean[$i].title -or
                    [string]$localRemote[$i].note -ne $clean[$i].note) { $same = $false; break }
            }
        }
        if ($same) { return $false }
        $doneById = @{}
        foreach ($t in $slot3.tasks) { $doneById[[string]$t.id] = [bool]$t.done }
        $newTasks = New-Object System.Collections.ArrayList
        $remoteTasks = @()
        foreach ($rt in $clean) {
            $task = New-TaskObj $rt.title $true 'check' $rt.note
            $task.id = $rt.id
            if ($doneById.ContainsKey($rt.id)) { $task.done = $doneById[$rt.id] }
            $remoteTasks += $task
        }
        $manualTasks = @($slot3.tasks | Where-Object { ([string]$_.id) -notlike ($prefix + '-*') })
        if ($insertAtEnd) {
            foreach ($t in $manualTasks) { [void]$newTasks.Add($t) }
            foreach ($t in $remoteTasks) { [void]$newTasks.Add($t) }
        } else {
            foreach ($t in $remoteTasks) { [void]$newTasks.Add($t) }
            foreach ($t in $manualTasks) { [void]$newTasks.Add($t) }
        }
        $slot3.tasks = $newTasks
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
    $wrap.BorderBrush = Brush '#DCD7CA'; $wrap.BorderThickness = [Windows.Thickness]::new(0,0,0,1)
    $wrap.Padding = [Windows.Thickness]::new(2,2,2,3)
    $tb = [Windows.Controls.TextBox]::new()
    $tb.BorderThickness = [Windows.Thickness]::new(0)
    $tb.Background = [Windows.Media.Brushes]::Transparent
    $tb.FontSize = 14; $tb.Foreground = Brush '#494840'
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
    <Border x:Name="Paper" CornerRadius="16" Margin="12" Padding="32" MinHeight="776">
      <Border.Background>
        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
          <GradientStop Color="#F8F1E5" Offset="0"/>
          <GradientStop Color="#F1EAE2" Offset="0.55"/>
          <GradientStop Color="#EDEAE4" Offset="1"/>
        </LinearGradientBrush>
      </Border.Background>
      <Border.Effect>
        <DropShadowEffect BlurRadius="24" ShadowDepth="3" Opacity="0.14" Color="#8A8272"/>
      </Border.Effect>
      <Border.RenderTransform>
        <ScaleTransform x:Name="PaperScale" ScaleX="1" ScaleY="1"/>
      </Border.RenderTransform>
      <Grid>
        <StackPanel x:Name="FrontPanel"/>
        <StackPanel x:Name="BackPanel" Visibility="Collapsed"/>
      </Grid>
    </Border>
    <Polygon x:Name="FoldCorner" Points="0,36 36,36 36,0" Fill="#E3DED2"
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
    $row.Margin = [Windows.Thickness]::new(0,4,0,4)
    $row.Background = [Windows.Media.Brushes]::Transparent
    foreach ($w in @(24, 0, 20)) {
        $cd = [Windows.Controls.ColumnDefinition]::new()
        if ($w -eq 0) { $cd.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star) }
        else { $cd.Width = [Windows.GridLength]::new($w) }
        [void]$row.ColumnDefinitions.Add($cd)
    }
    $pair = [pscustomobject]@{ cat = $cat; task = $task }
    # 勾选框
    $box = [Windows.Controls.Border]::new()
    $box.Width = 14; $box.Height = 14; $box.CornerRadius = [Windows.CornerRadius]::new(5)
    $box.Cursor = [Windows.Input.Cursors]::Hand; $box.Tag = $pair
    $box.VerticalAlignment = 'Center'; $box.HorizontalAlignment = 'Left'
    if ($task.done) {
        $box.Background = Brush '#A5B49B'; $box.BorderThickness = [Windows.Thickness]::new(0)
        $mark = New-Text '✓' 10 '#FFFFFF' $true
        $mark.HorizontalAlignment = 'Center'
        $box.Child = $mark
    } else {
        $box.Background = [Windows.Media.Brushes]::Transparent
        $box.BorderBrush = Brush '#CBD3C2'; $box.BorderThickness = [Windows.Thickness]::new(1.5)
    }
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
        $pillE = [Windows.Controls.Border]::new()
        $pillE.CornerRadius = [Windows.CornerRadius]::new(9)
        $pillE.Padding = [Windows.Thickness]::new(8,1,4,1)
        $pillE.Margin = [Windows.Thickness]::new(-8,0,-4,0)
        $pillEBg = Brush '#FFFFFF'
        $pillEBg.Opacity = [Math]::Min(0.85, (1.0 - (Get-PaperOpacity)) * 0.68 + 0.25)
        $pillE.Background = $pillEBg
        $pillE.Child = $row
        return $pillE
    }
    $titleTb = New-Text $displayTitle 14 $(if ((Get-PaperOpacity) -lt 0.6) { '#33302A' } else { '#494840' }) $false
    $titleTb.Cursor = [Windows.Input.Cursors]::Hand; $titleTb.Tag = $pair
    $titleTb.TextTrimming = 'CharacterEllipsis'; $titleTb.MaxWidth = $titleMaxWidth
    $hasVideo = $script:fitnessVideos.ContainsKey([string]$task.title)
    $titleTb.ToolTip = $(if ($acidNight) { '洁面后水杨酸棉片只擦不敷：额头、鼻子、下巴，再涂大宝按压上脸。脸颊红或刺痛就避开脸颊和鼻翼。' } elseif ($hasVideo) { "点一下打开视频：$($script:fitnessVideos[[string]$task.title].title) $($script:fitnessVideos[[string]$task.title].dur)`n$($script:fitnessVideos[[string]$task.title].tip)" } elseif ($task.note) { [string]$task.note } else { [string]$task.title })
    if ($task.done) {
        $titleTb.Foreground = Brush '#B5B2A6'
        $titleTb.TextDecorations = [Windows.TextDecorations]::Strikethrough
    }
    $titleTb.Add_MouseLeftButtonDown({ param($s,$e)
        if ($script:fitnessVideos.ContainsKey([string]$s.Tag.task.title)) {
            try { Start-Process $script:fitnessVideos[[string]$s.Tag.task.title].url } catch { Write-ErrorLog 'open-video' $_ }
        } else { Toggle-Task $s.Tag.cat $s.Tag.task }
    })
    [void]$titlePanel.Children.Add($titleTb)
    if ($hasVideo) {
        $arrowTb = New-Text '›' 13 '#A58D65' $false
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
        $dotsTb = New-Text $dots 11 '#879D80' $false
        $dotsTb.Margin = [Windows.Thickness]::new(12,0,0,0)
        $dotsTb.Cursor = [Windows.Input.Cursors]::Hand; $dotsTb.Tag = $pair
        $dotsTb.ToolTip = '点一下记一杯, 点满三杯达标, 再点清零'
        $dotsTb.Add_MouseLeftButtonDown({ param($s,$e) Toggle-Task $s.Tag.cat $s.Tag.task })
        [void]$titlePanel.Children.Add($dotsTb)
    }
    [Windows.Controls.Grid]::SetColumn($titlePanel, 1); [void]$row.Children.Add($titlePanel)
    # 删除 x: 平时很淡, 鼠标移上去才清楚
    $del = New-Text '×' 12 '#C99496' $false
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
    # 越透, 每行后面垫一条半透明白胶囊托住字, 纸面本身保持透明(她2026-12-31说光晕怪)
    $pill = [Windows.Controls.Border]::new()
    $pill.CornerRadius = [Windows.CornerRadius]::new(9)
    $pill.Padding = [Windows.Thickness]::new(8,1,4,1)
    $pill.Margin = [Windows.Thickness]::new(-8,0,-4,0)
    $pillBg = Brush '#FFFFFF'
    $pillBg.Opacity = [Math]::Min(0.62, (1.0 - (Get-PaperOpacity)) * 0.68)
    $pill.Background = $pillBg
    $pill.Child = $row
    # v37: 右键菜单 编辑/上移/下移/移到其他格/删除(她2027-01-01要求可编辑可移动)
    $menu = [Windows.Controls.ContextMenu]::new()
    $miEdit = [Windows.Controls.MenuItem]::new(); $miEdit.Header = '编辑任务名'; $miEdit.Tag = $pair
    $miEdit.Add_Click({ param($s,$e) $script:editingTask = $s.Tag.task; Render-Front })
    [void]$menu.Items.Add($miEdit)
    $miUp = [Windows.Controls.MenuItem]::new(); $miUp.Header = '上移'; $miUp.Tag = $pair
    $miUp.Add_Click({ param($s,$e)
        $list = $s.Tag.cat.tasks; $idx = $list.IndexOf($s.Tag.task)
        if ($idx -gt 0) { $list.RemoveAt($idx); $list.Insert($idx - 1, $s.Tag.task); Save-All; Render-Front }
    })
    [void]$menu.Items.Add($miUp)
    $miDown = [Windows.Controls.MenuItem]::new(); $miDown.Header = '下移'; $miDown.Tag = $pair
    $miDown.Add_Click({ param($s,$e)
        $list = $s.Tag.cat.tasks; $idx = $list.IndexOf($s.Tag.task)
        if ($idx -ge 0 -and $idx -lt $list.Count - 1) { $list.RemoveAt($idx); $list.Insert($idx + 1, $s.Tag.task); Save-All; Render-Front }
    })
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
    $pill.ContextMenu = $menu
    return $pill
}
function New-Cell($cat) {
    $cell = [Windows.Controls.Grid]::new()
    $cell.Margin = [Windows.Thickness]::new(10,9,10,9)
    if (-not $cat.enabled) {
        # 空格子: 虚线边框, 中间加号和一句话, 点了起名字
        $cell.MinHeight = 270; $cell.Cursor = [Windows.Input.Cursors]::Hand
        $rect = [Windows.Shapes.Rectangle]::new()
        $rect.Stroke = Brush '#DCD7CA'; $rect.StrokeThickness = 1
        $dash = [Windows.Media.DoubleCollection]::new()
        [void]$dash.Add(4.0); [void]$dash.Add(4.0)
        $rect.StrokeDashArray = $dash
        $rect.RadiusX = 14; $rect.RadiusY = 14
        $rect.Fill = Brush '#F7F5EF'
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
            $plus = New-CircleBtn '+' 32 '#FCFBF7' '#969388' 18
            $plus.HorizontalAlignment = 'Center'
            [void]$center.Children.Add($plus)
            $label = New-Text ([string]$cat.placeholder) 12 '#969388' $false
            $label.HorizontalAlignment = 'Center'
            $label.Margin = [Windows.Thickness]::new(0,10,0,0)
            [void]$center.Children.Add($label)
            [void]$cell.Children.Add($center)
            $cell.Tag = $cat
            $cell.Add_MouseLeftButtonDown({ param($s,$e)
                $script:namingCat = $s.Tag; Render-Front
            })
        }
        return $cell
    }
    # 正常格子
    $border = [Windows.Controls.Border]::new()
    $cardGrad = [Windows.Media.LinearGradientBrush]::new()
    $cardGrad.StartPoint = [Windows.Point]::new(0,0); $cardGrad.EndPoint = [Windows.Point]::new(0,1)
    [void]$cardGrad.GradientStops.Add([Windows.Media.GradientStop]::new([Windows.Media.ColorConverter]::ConvertFromString($script:topColors[[int]$cat.slot]), 0))
    [void]$cardGrad.GradientStops.Add([Windows.Media.GradientStop]::new([Windows.Media.ColorConverter]::ConvertFromString($script:tintColors[[int]$cat.slot]), 0.35))
    [void]$cardGrad.GradientStops.Add([Windows.Media.GradientStop]::new([Windows.Media.ColorConverter]::ConvertFromString($script:tintColors[[int]$cat.slot]), 1))
    $cardGrad.Opacity = [Math]::Min(1.0, (Get-PaperOpacity) * 0.92 + 0.04)
    if ((Get-PaperOpacity) -eq 0) { $cardGrad.Opacity = 0 }
    $border.Background = $cardGrad
    $bb = Brush $script:borderColors[[int]$cat.slot]
    $bb.Opacity = [Math]::Max(0.15, (Get-PaperOpacity))
    if ((Get-PaperOpacity) -eq 0) { $bb.Opacity = 0.18 }
    $border.BorderBrush = $bb; $border.BorderThickness = [Windows.Thickness]::new(1)
    $border.CornerRadius = [Windows.CornerRadius]::new(14)
    $border.Padding = [Windows.Thickness]::new(20)
    $cardShadow = [Windows.Media.Effects.DropShadowEffect]::new()
    $cardShadow.Color = [Windows.Media.ColorConverter]::ConvertFromString('#766F60')
    $cardShadow.Opacity = 0.11; $cardShadow.BlurRadius = 18; $cardShadow.ShadowDepth = 3; $cardShadow.Direction = 270
    $border.Effect = $cardShadow
    if ([int]$cat.slot -lt 2) { $border.MinHeight = 310 } else { $border.MinHeight = 270 }
    $stack = [Windows.Controls.StackPanel]::new()
    $head = [Windows.Controls.Grid]::new()
    $head.Margin = [Windows.Thickness]::new(0,0,0,8)
    $dot = [Windows.Controls.Border]::new()
    $dot.Width = 8; $dot.Height = 8; $dot.CornerRadius = [Windows.CornerRadius]::new(4)
    $dot.Background = Brush $script:accentColors[[int]$cat.slot]
    $dot.HorizontalAlignment = 'Left'; $dot.VerticalAlignment = 'Center'
    [void]$head.Children.Add($dot)
    $cellTitle = [string]$cat.title
    if ([int]$cat.slot -eq 2) {
        $dow = [int](Get-Date).DayOfWeek
        if ((Get-Date).ToString('yyyy-MM-dd') -eq '2026-12-30') { $cellTitle = '体态健身 · 今天' }
        elseif ($dow -eq 2 -or $dow -eq 5) { $cellTitle = '体态健身 · 今天腿臀' }
        elseif ($dow -eq 0) { $cellTitle = '体态健身 · 恢复日' }
        else { $cellTitle = '体态健身 · 今天体态' }
    }
    $titleTb = New-Text $cellTitle 16 $script:titleColors[[int]$cat.slot] $true
    $titleTb.Margin = [Windows.Thickness]::new(16,0,0,0)
    $titleTb.MaxWidth = 340; $titleTb.TextTrimming = 'CharacterEllipsis'
    [void]$head.Children.Add($titleTb)
    $plus = New-CircleBtn '+' 22 '#FCFBF7' $script:accentColors[[int]$cat.slot] 15
    $plus.HorizontalAlignment = 'Right'; $plus.ToolTip = '新增一条'
    $plus.Tag = $cat
    $plus.Add_MouseLeftButtonDown({ param($s,$e)
        $script:addingCat = $s.Tag; Render-Front
    })
    [void]$head.Children.Add($plus)
    [void]$stack.Children.Add($head)
    $taskHost = $stack
    if ([int]$cat.slot -eq 0) {
        # v30: 日常格内部分两列(她确认效果图): 左生活、右三个签到, 中间无竖线靠留白;
        # 纸面/格子尺寸/字号/行高全不变, 数据仍是 slot0 一个列表, 只改渲染分组
        $cols = [Windows.Controls.Grid]::new()
        foreach ($w in @(0, 40, 0)) {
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
            [void]$leftStack.Children.Add((New-TaskRow $cat $task 140))
        }
        foreach ($cid in $checkinIds) {
            foreach ($task in $cat.tasks) {
                if ([string]$task.id -ne $cid) { continue }
                if (-not (Is-TaskShownToday $cat $task)) { continue }
                [void]$rightStack.Children.Add((New-TaskRow $cat $task 140))
            }
        }
        $taskHost = $leftStack
    } else {
        foreach ($task in $cat.tasks) {
            if (-not (Is-TaskShownToday $cat $task)) { continue }
            [void]$stack.Children.Add((New-TaskRow $cat $task))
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
    }
    $border.Child = $stack
    [void]$cell.Children.Add($border)
    return $cell
}
function Render-Front {
    $frontPanel.Children.Clear()
    $now = Get-Date
    $head = [Windows.Controls.Grid]::new()
    $head.Margin = [Windows.Thickness]::new(0,0,0,20)
    $head.Cursor = [Windows.Input.Cursors]::SizeAll
    $title = New-Text '今天' 24 '#494840' $true
    [void]$head.Children.Add($title)
    $right = [Windows.Controls.StackPanel]::new()
    $right.Orientation = 'Horizontal'; $right.HorizontalAlignment = 'Right'
    $dateTb = New-Text "$($now.Month)月$($now.Day)日 · v37" 12 '#969388' $false
    [void]$right.Children.Add($dateTb)
    [void]$head.Children.Add($right)
    $head.Add_MouseLeftButtonDown({ param($s,$e)
        if ($e.ButtonState -eq 'Pressed' -and $window.IsVisible) {
            try { $window.DragMove() } catch {}
            Save-Settings
        }
    })
    [void]$frontPanel.Children.Add($head)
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
    $spacer = [Windows.Controls.Border]::new()
    $spacer.Height = 24
    [void]$frontPanel.Children.Add($spacer)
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
function Render-Back {
    $backPanel.Children.Clear()
    $today = (Get-Date).Date
    $start = $today.AddDays(-29)
    $head = [Windows.Controls.Grid]::new()
    $head.Cursor = [Windows.Input.Cursors]::SizeAll
    [void]$head.Children.Add((New-Text '近30天' 23 '#494840' $true))
    $range = New-Text "$($start.Month)月$($start.Day)日 — $($today.Month)月$($today.Day)日 · 每日记录" 12 '#969388' $false
    $range.HorizontalAlignment = 'Right'
    [void]$head.Children.Add($range)
    $head.Add_MouseLeftButtonDown({ param($s,$e)
        if ($e.ButtonState -eq 'Pressed') {
            try { $window.DragMove() } catch {}
            Save-Settings
        }
    })
    [void]$backPanel.Children.Add($head)
    # 图例
    $legend = [Windows.Controls.StackPanel]::new()
    $legend.Orientation = 'Horizontal'
    $legend.Margin = [Windows.Thickness]::new(0,18,0,4)
    foreach ($cat in $script:cats) {
        if (-not $cat.enabled) { continue }
        $swatch = [Windows.Controls.Border]::new()
        $swatch.Width = 11; $swatch.Height = 11
        $swatch.CornerRadius = [Windows.CornerRadius]::new(3)
        $swatch.Background = Brush @('#7FA06F','#C97E76','#C2A35E','#7E97B0')[[int]$cat.slot]
        $swatch.Margin = [Windows.Thickness]::new(0,0,5,0)
        $swatch.VerticalAlignment = 'Center'
        [void]$legend.Children.Add($swatch)
        $name = [string]$cat.title
        if ([int]$cat.slot -eq 1) { $name = '项目 · 公众号' }
        $nameTb = New-Text $name 12 '#6E6A5E' $false
        $nameTb.Margin = [Windows.Thickness]::new(0,0,16,0)
        [void]$legend.Children.Add($nameTb)
    }
    $trendKey = New-Text '— 7日趋势' 12 '#788A78' $false
    $trendKey.Margin = [Windows.Thickness]::new(0,0,16,0)
    [void]$legend.Children.Add($trendKey)
    [void]$legend.Children.Add((New-Text '柱高 = 那天完成程度' 12 '#6E6A5E' $false))
    [void]$backPanel.Children.Add($legend)
    # 图表区: 30 根细柱(一天一根, 整合分段) + 7日均线
    $chartW = 952.0; $plotH = 340.0; $barW = 12.0
    $pitch = $chartW / 30
    $canvas = [Windows.Controls.Canvas]::new()
    $canvas.Width = $chartW; $canvas.Height = $plotH
    $canvas.Margin = [Windows.Thickness]::new(0,14,0,0)
    $canvas.HorizontalAlignment = 'Center'
    $ratios = @()          # 每天完成比例, 没记录为 $null
    $barStacks = @()       # 参与生长动画的柱子
    $recordedDays = 0
    for ($i = 0; $i -lt 30; $i++) {
        $day = $start.AddDays($i)
        $dateStr = $day.ToString('yyyy-MM-dd')
        $isToday = ($i -eq 29)
        $cx = $pitch * $i + $pitch / 2
        if ($isToday) {
            $todayBg = [Windows.Controls.Border]::new()
            $todayBg.Width = $pitch - 4; $todayBg.Height = $plotH
            $todayBg.Background = Brush '#FFFFFF'; $todayBg.Opacity = 0.35
            $todayBg.CornerRadius = [Windows.CornerRadius]::new(8)
            [Windows.Controls.Canvas]::SetLeft($todayBg, $cx - ($pitch - 4) / 2)
            [Windows.Controls.Canvas]::SetTop($todayBg, 0)
            [void]$canvas.Children.Add($todayBg)
        }
        # 极淡的整高轨道: 没记录的日子只剩它, 不画假的 0 柱
        $track = [Windows.Controls.Border]::new()
        $track.Width = $barW; $track.Height = $plotH
        $track.Background = Brush '#FFFFFF'; $track.Opacity = 0.22
        $track.CornerRadius = [Windows.CornerRadius]::new(4)
        [Windows.Controls.Canvas]::SetLeft($track, $cx - $barW / 2)
        [Windows.Controls.Canvas]::SetTop($track, 0)
        [void]$canvas.Children.Add($track)
        $dayCats = Get-DayCats $dateStr
        $ratio = $null
        $tipLines = @("$($day.Month)月$($day.Day)日 · 周$($script:weekChars[[int]$day.DayOfWeek])")
        if ($null -ne $dayCats) {
            $totalPlanned = 0; $totalScore = 0.0
            foreach ($dc in $dayCats) {
                if ([int]$dc.planned -gt 0) {
                    $totalPlanned += [int]$dc.planned
                    $totalScore += [double]$dc.score
                }
            }
            if ($totalPlanned -gt 0) {
                $recordedDays++
                $ratio = $totalScore / $totalPlanned
                if ($ratio -gt 1) { $ratio = 1 }
                # 分段堆叠: 日常在最下面, 往上依次是其他格子
                $inner = [Windows.Controls.StackPanel]::new()
                $inner.VerticalAlignment = 'Bottom'
                for ($sIdx = 3; $sIdx -ge 0; $sIdx--) {
                    if ($sIdx -ge $dayCats.Count) { continue }
                    $dc = $dayCats[$sIdx]
                    if ([int]$dc.planned -le 0) { continue }
                    $catName = [string]$script:cats[$sIdx].title
                    if (-not $catName) { $catName = "分类$($sIdx + 1)" }
                    $tipLines += "$catName $(Format-Score ([double]$dc.score))/$([int]$dc.planned) 项"
                    if ([double]$dc.score -le 0) { continue }
                    $segH = $plotH * ([double]$dc.score / $totalPlanned)
                    if ($segH -lt 2) { $segH = 2 }
                    $seg = [Windows.Controls.Border]::new()
                    $seg.Width = $barW; $seg.Height = $segH
                    $seg.Background = Brush @('#7FA06F','#C97E76','#C2A35E','#7E97B0')[$sIdx]
                    $seg.CornerRadius = [Windows.CornerRadius]::new(3,3,0,0)
                    [void]$inner.Children.Add($seg)
                }
                $holder = [Windows.Controls.Grid]::new()
                $holder.Width = $barW; $holder.Height = $plotH
                $inner.VerticalAlignment = 'Bottom'
                [void]$holder.Children.Add($inner)
                $holder.RenderTransformOrigin = [Windows.Point]::new(0.5, 1)
                $holder.RenderTransform = [Windows.Media.ScaleTransform]::new(1, 1)
                [Windows.Controls.Canvas]::SetLeft($holder, $cx - $barW / 2)
                [Windows.Controls.Canvas]::SetTop($holder, 0)
                [void]$canvas.Children.Add($holder)
                $barStacks += $holder
            }
        }
        if ($null -eq $ratio) { $tipLines += '这天没有记录' }
        $ratios += $ratio
        # 悬停热区: 一整列, 暖白小卡片
        $hit = [Windows.Controls.Border]::new()
        $hit.Width = $pitch; $hit.Height = $plotH
        $hit.Background = [Windows.Media.Brushes]::Transparent
        $tipBorder = [Windows.Controls.Border]::new()
        $tipBorder.Background = Brush '#FCFBF7'
        $tipBorder.BorderBrush = Brush '#E7E3D9'; $tipBorder.BorderThickness = [Windows.Thickness]::new(1)
        $tipBorder.CornerRadius = [Windows.CornerRadius]::new(8)
        $tipBorder.Padding = [Windows.Thickness]::new(10,7,10,7)
        $tipTb = New-Text ($tipLines -join "`n") 12 '#494840' $false
        $tipBorder.Child = $tipTb
        $hit.ToolTip = $tipBorder
        [Windows.Controls.ToolTipService]::SetInitialShowDelay($hit, 250)
        [Windows.Controls.Canvas]::SetLeft($hit, $pitch * $i)
        [Windows.Controls.Canvas]::SetTop($hit, 0)
        [void]$canvas.Children.Add($hit)
    }
    # 7日均线: 只用有记录的日子算, 记录满 3 天才出现, 满 7 天才实
    $trendPath = $null; $trendLen = 0.0
    if ($recordedDays -ge 3) {
        $points = New-Object System.Collections.ArrayList
        $seen = 0
        for ($i = 0; $i -lt 30; $i++) {
            if ($null -ne $ratios[$i]) { $seen++ }
            if ($seen -lt 2) { continue }
            $sum = 0.0; $cnt = 0
            for ($j = [Math]::Max(0, $i - 6); $j -le $i; $j++) {
                if ($null -ne $ratios[$j]) { $sum += [double]$ratios[$j]; $cnt++ }
            }
            if ($cnt -eq 0) { continue }
            $avg = $sum / $cnt
            $px = $pitch * $i + $pitch / 2
            $py = $plotH - $avg * $plotH
            [void]$points.Add([Windows.Point]::new($px, $py))
        }
        if ($points.Count -ge 2) {
            $figure = [Windows.Media.PathFigure]::new()
            $figure.StartPoint = $points[0]
            for ($i = 1; $i -lt $points.Count; $i++) {
                $prev = $points[$i - 1]; $curr = $points[$i]
                $midX = ($prev.X + $curr.X) / 2
                $seg = [Windows.Media.BezierSegment]::new(
                    [Windows.Point]::new($midX, $prev.Y),
                    [Windows.Point]::new($midX, $curr.Y),
                    $curr, $true)
                [void]$figure.Segments.Add($seg)
                $dx = $curr.X - $prev.X; $dy = $curr.Y - $prev.Y
                $trendLen += [Math]::Sqrt($dx * $dx + $dy * $dy) * 1.05
            }
            $geo = [Windows.Media.PathGeometry]::new()
            [void]$geo.Figures.Add($figure)
            $trendPath = [Windows.Shapes.Path]::new()
            $trendPath.Data = $geo
            $trendPath.Stroke = Brush '#788A78'; $trendPath.StrokeThickness = 2
            $trendPath.StrokeStartLineCap = 'Round'; $trendPath.StrokeEndLineCap = 'Round'
            $trendPath.IsHitTestVisible = $false
            if ($recordedDays -lt 7) { $trendPath.Opacity = 0.45 } else { $trendPath.Opacity = 0.9 }
            [void]$canvas.Children.Add($trendPath)
        }
    }
    [void]$backPanel.Children.Add($canvas)
    # 日期标签: 每 7 天一个, 最后是今天
    $labelCanvas = [Windows.Controls.Canvas]::new()
    $labelCanvas.Width = $chartW; $labelCanvas.Height = 18
    $labelCanvas.Margin = [Windows.Thickness]::new(0,10,0,0)
    $labelCanvas.HorizontalAlignment = 'Center'
    foreach ($i in @(0, 7, 14, 21, 29)) {
        $day = $start.AddDays($i)
        if ($i -eq 29) {
            $lb = New-Text '今天' 12 '#879D80' $true
        } else {
            $lb = New-Text "$($day.Month)/$($day.Day)" 11 '#969388' $false
        }
        $lb.Width = 60; $lb.TextAlignment = 'Center'
        [Windows.Controls.Canvas]::SetLeft($lb, $pitch * $i + $pitch / 2 - 30)
        [Windows.Controls.Canvas]::SetTop($lb, 0)
        [void]$labelCanvas.Children.Add($lb)
    }
    [void]$backPanel.Children.Add($labelCanvas)
    if ($recordedDays -lt 3) {
        $gentle = New-Text '记录正在慢慢积累, 过几天这里会长出趋势线' 12 '#B5B2A6' $false
        $gentle.HorizontalAlignment = 'Center'
        $gentle.Margin = [Windows.Thickness]::new(0,16,0,0)
        [void]$backPanel.Children.Add($gentle)
    }
    # 页脚
    $footer = [Windows.Controls.Grid]::new()
    $footer.Margin = [Windows.Thickness]::new(0,192,36,0)
    [void]$footer.Children.Add((New-Text '慢慢来, 记录本身就是积累' 12 '#969388' $false))
    $backBtn = New-Text '↩ 返回今天' 12 '#7C7A70' $false
    $backBtn.HorizontalAlignment = 'Right'
    $backBtn.Cursor = [Windows.Input.Cursors]::Hand
    $backBtn.Add_MouseLeftButtonDown({ param($s,$e) Flip-Paper })
    [void]$footer.Children.Add($backBtn)
    [void]$backPanel.Children.Add($footer)
    # 生长动画: 柱子依次长出, 趋势线随后描绘; 动画失败也不影响最终显示
    try {
        $ease = [Windows.Media.Animation.CubicEase]::new()
        $ease.EasingMode = 'EaseOut'
        for ($i = 0; $i -lt $barStacks.Count; $i++) {
            $holder = $barStacks[$i]
            $holder.RenderTransform.ScaleY = 0
            $anim = [Windows.Media.Animation.DoubleAnimation]::new(0.0, 1.0, [Windows.Duration]::new([TimeSpan]::FromMilliseconds(550)))
            $anim.BeginTime = [TimeSpan]::FromMilliseconds($i * 15)
            $anim.EasingFunction = $ease
            $anim.FillBehavior = 'HoldEnd'
            $holder.RenderTransform.BeginAnimation([Windows.Media.ScaleTransform]::ScaleYProperty, $anim)
        }
        if ($null -ne $trendPath -and $trendLen -gt 0) {
            $dashVal = $trendLen / 2
            $dash = [Windows.Media.DoubleCollection]::new()
            [void]$dash.Add($dashVal); [void]$dash.Add($dashVal)
            $trendPath.StrokeDashArray = $dash
            $trendPath.StrokeDashOffset = $dashVal
            $lineAnim = [Windows.Media.Animation.DoubleAnimation]::new($dashVal, 0.0, [Windows.Duration]::new([TimeSpan]::FromMilliseconds(500)))
            $lineAnim.BeginTime = [TimeSpan]::FromMilliseconds(450)
            $lineAnim.EasingFunction = $ease
            $lineAnim.FillBehavior = 'HoldEnd'
            $trendPath.BeginAnimation([Windows.Shapes.Shape]::StrokeDashOffsetProperty, $lineAnim)
        }
    } catch {
        Write-ErrorLog 'Back-Animation' $_
        foreach ($holder in $barStacks) { $holder.RenderTransform.ScaleY = 1 }
        if ($null -ne $trendPath) { $trendPath.StrokeDashOffset = 0 }
    }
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
                    try { Render-Front } catch { Write-ErrorLog 'Flip-RenderFront' $_ }
                    $backPanel.Visibility = 'Collapsed'; $frontPanel.Visibility = 'Visible'
                    $foldCorner.ToolTip = '翻到近30天'
                } else {
                    try { Render-Back } catch { Write-ErrorLog 'Flip-RenderBack' $_ }
                    $frontPanel.Visibility = 'Collapsed'; $backPanel.Visibility = 'Visible'
                    $foldCorner.ToolTip = '返回今天'
                }
                $script:showingBack = -not $script:showingBack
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
    @{ label = '不透明'; value = 1.0 }, @{ label = '轻透 85%'; value = 0.85 },
    @{ label = '半透 70%'; value = 0.70 }, @{ label = '55%'; value = 0.55 },
    @{ label = '40%'; value = 0.40 }, @{ label = '30%'; value = 0.30 },
    @{ label = '20%'; value = 0.20 }, @{ label = '只剩字'; value = 0.0 }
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
        Render-Front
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
        $st | ConvertTo-Json -Depth 5 | Set-Content -Path $settingsPath -Encoding UTF8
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
