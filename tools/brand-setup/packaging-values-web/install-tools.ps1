# 一键安装前置工具（openssl + JDK 17 的 keytool）
# 用法：双击 install-tools.bat。先查两样在不在，缺哪个装哪个；两样都有就直接退出。
# 主路 winget（Windows 10/11 自带），失败了走 Chocolatey（先装 Chocolatey 再装包），
# 两路都失败就打印手动装法，不静默退出。
# 需要管理员权限：不是管理员就自己提权（Start-Process -Verb RunAs），提权后工作目录会变
# System32，脚本开头要 cd 回 $PSScriptRoot；提权被用户拒绝就明说“点了取消就装不了”退出。
# 包 ID 核实过（2026-12-02，winget-pkgs 仓库里查过）：winget 的 openssl 是
# ShiningLight.OpenSSL.Light（OpenSSL.OpenSSL 这个 ID 在仓库里不存在），JDK 17 是
# Microsoft.OpenJDK.17；Chocolatey 的包是 openssl 与 temurin17。
# 注意：提权后会新开一个管理员窗口跑安装，装完那个窗口会停住等你按回车再关，
# 免得结果一闪而过看不见。

param([switch]$Elevated)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Set-Location $PSScriptRoot

function Stop-Script {
    param([int]$Code = 0)
    if ($Elevated) { Read-Host '按回车关掉这个窗口' }
    exit $Code
}

# ---------- 是不是管理员，不是就自己提权 ----------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host '一键安装要管理员权限，正在请求提权…'
    Write-Host '（弹出的窗口请点“是”；点了“否”就装不了）'
    try {
        $p = Start-Process -FilePath 'powershell.exe' -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Elevated" -Verb RunAs -Wait -PassThru
        Stop-Script -Code $p.ExitCode
    } catch {
        Write-Host ''
        Write-Host '提权被取消了（点了“否”或关掉了窗口），没法安装。'
        Write-Host '想装就重新双击 install-tools.bat，弹出的窗口点“是”。'
        Stop-Script -Code 1
    }
}

# ---------- 查工具在不在 ----------
function Test-ToolPresent {
    param([string]$Name)
    return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

# ---------- 从注册表重读 Machine＋User 的 PATH，合并进当前会话 ----------
function Update-SessionPath {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @()
    if ($machine) { $parts += $machine }
    if ($user) { $parts += $user }
    if ($parts.Count -gt 0) { $env:Path = ($parts -join ';') }
}

# ---------- 安装器有时没把目录写进 PATH，去常见安装位置找一找 ----------
function Add-KnownToolDirToPath {
    $opensslPaths = @(
        'C:\Program Files\OpenSSL-Win64\bin\openssl.exe',
        'C:\Program Files\OpenSSL\bin\openssl.exe',
        'C:\Program Files (x86)\OpenSSL-Win32\bin\openssl.exe'
    )
    foreach ($c in $opensslPaths) {
        if ((-not (Test-ToolPresent 'openssl')) -and (Test-Path $c)) {
            $env:Path = (Split-Path $c -Parent) + ';' + $env:Path
            Write-Host "在 $(Split-Path $c -Parent) 找到了 openssl，已加进当前窗口的 PATH。"
        }
    }
    $jdkPatterns = @(
        'C:\Program Files\Microsoft\jdk-*\bin\keytool.exe',
        'C:\Program Files\Eclipse Adoptium\jdk-17*\bin\keytool.exe'
    )
    foreach ($pattern in $jdkPatterns) {
        if (-not (Test-ToolPresent 'keytool')) {
            $found = Get-ChildItem $pattern -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) {
                $env:Path = (Split-Path $found.FullName -Parent) + ';' + $env:Path
                Write-Host "在 $(Split-Path $found.FullName -Parent) 找到了 keytool，已加进当前窗口的 PATH。"
            }
        }
    }
}

# ---------- winget 装一个（退出码不全信，装完靠复查说话） ----------
function Install-WithWinget {
    param([string]$Id, [string]$What)
    Write-Host "正在用 winget 安装 $What（包：$Id），要下载一阵子，别关窗口…"
    winget install -e --id $Id --accept-source-agreements --accept-package-agreements --silent
    if ($LASTEXITCODE -eq 0) {
        Write-Host "$What：winget 说装好了。"
    } else {
        Write-Host "$What：winget 返回了 exit $LASTEXITCODE，稍后复查是不是真的装上了（有的版本装好了也报非零码）。"
    }
}

# ---------- 装 Chocolatey 本身（官方安装命令，需联网） ----------
function Install-Chocolatey {
    Write-Host '正在安装 Chocolatey（包管理器，要联网下载一阵子）…'
    try {
        Set-ExecutionPolicy Bypass -Scope Process -Force
        [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor 3072
        Invoke-Expression ((New-Object System.Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1'))
    } catch {
        Write-Host "安装 Chocolatey 失败：$($_.Exception.Message)"
        return $false
    }
    Update-SessionPath
    if (Test-ToolPresent 'choco') { return $true }
    $chocoExe = Join-Path $env:ProgramData 'chocolatey\bin\choco.exe'
    if (Test-Path $chocoExe) {
        $env:Path = (Split-Path $chocoExe -Parent) + ';' + $env:Path
        return $true
    }
    return $false
}

# ---------- Chocolatey 装一个（退出码不全信，装完靠复查说话） ----------
# 中途关过窗口可能留下一个“Chocolatey 说装好了、实际不能用”的半截安装：
# choco 认这个包已装、再跑 choco install 只会回“already installed”不重装，
# 须 --force 才肯重装。所以装完复查不到就强制重装一次。
function Install-WithChoco {
    param([string]$Package, [string]$What, [string]$Tool)
    Write-Host "正在用 Chocolatey 安装 $What（包：$Package），要下载一阵子，别关窗口…"
    choco install $Package -y
    if ($LASTEXITCODE -eq 0) {
        Write-Host "$What：Chocolatey 说装好了。"
    } else {
        Write-Host "$What：Chocolatey 返回了 exit $LASTEXITCODE，稍后复查是不是真的装上了。"
    }
    Update-SessionPath
    Add-KnownToolDirToPath
    if (($Tool) -and (-not (Test-ToolPresent $Tool))) {
        Write-Host "$What：Chocolatey 说装好了，但复查没找到（可能是上次中途关窗口留下的半截安装），强制重装一次…"
        choco install $Package --force -y
        Update-SessionPath
        Add-KnownToolDirToPath
        if (Test-ToolPresent $Tool) {
            Write-Host "$What：强制重装后复查到了。"
        } else {
            Write-Host "$What：强制重装后还是找不到，见最后的手动装法（先 choco uninstall $Package 再重装）。"
        }
    }
}

# ================= 主流程 =================

Write-Host ''
Write-Host '一键安装打包工具的前置工具：openssl 和 JDK 17（带 keytool）。'
Write-Host '先查一下这两样装了没有，缺哪个装哪个。'
Write-Host ''

$hasOpenSSL = Test-ToolPresent 'openssl'
$hasKeytool = Test-ToolPresent 'keytool'
if ($hasOpenSSL -and $hasKeytool) {
    Write-Host '两样都装好了，不用再装：'
    Write-Host "  openssl：$((Get-Command openssl).Source)"
    Write-Host "  keytool：$((Get-Command keytool).Source)"
    try { Write-Host "  openssl 版本：$( & openssl version )" } catch { }
    Write-Host '可以直接双击 run.bat 跑打包工具了。'
    Stop-Script -Code 0
}
if (-not $hasOpenSSL) { Write-Host '缺 openssl。' }
if (-not $hasKeytool) { Write-Host '缺 keytool（JDK 17）。' }

# ---------- 第一路：winget ----------
if (Test-ToolPresent 'winget') {
    Write-Host ''
    Write-Host '先用 winget 装（Windows 自带的包管理器）…'
    if (-not $hasOpenSSL) { Install-WithWinget -Id 'ShiningLight.OpenSSL.Light' -What 'openssl' }
    if (-not $hasKeytool) { Install-WithWinget -Id 'Microsoft.OpenJDK.17' -What 'JDK 17' }
    Update-SessionPath
    Add-KnownToolDirToPath
    $hasOpenSSL = Test-ToolPresent 'openssl'
    $hasKeytool = Test-ToolPresent 'keytool'
} else {
    Write-Host ''
    Write-Host '这台机器上没有 winget（老版 Windows 10 可能没有），改走 Chocolatey。'
}

# ---------- 第二路：Chocolatey ----------
if (-not $hasOpenSSL -or -not $hasKeytool) {
    Write-Host ''
    Write-Host '还有没装上的，改走 Chocolatey…'
    $chocoOk = $false
    if (Test-ToolPresent 'choco') {
        $chocoOk = $true
    } else {
        $chocoOk = Install-Chocolatey
    }
    if ($chocoOk) {
        if (-not $hasOpenSSL) { Install-WithChoco -Package 'openssl' -What 'openssl' -Tool 'openssl' }
        if (-not $hasKeytool) { Install-WithChoco -Package 'temurin17' -What 'JDK 17' -Tool 'keytool' }
        Update-SessionPath
        Add-KnownToolDirToPath
        $hasOpenSSL = Test-ToolPresent 'openssl'
        $hasKeytool = Test-ToolPresent 'keytool'
    } else {
        Write-Host 'Chocolatey 也没装上，走不了这条路。'
    }
}

# ---------- 收尾复查 ----------
Write-Host ''
if ($hasOpenSSL -and $hasKeytool) {
    Write-Host '都装好了：'
    Write-Host "  openssl：$((Get-Command openssl).Source)"
    Write-Host "  keytool：$((Get-Command keytool).Source)"
    try { Write-Host "  openssl 版本：$( & openssl version )" } catch { }
    Write-Host ''
    Write-Host '装好了，关掉这个窗口，重新双击 run.bat 跑打包工具就行。'
    Write-Host '（新开的窗口才能认到刚装好的工具；如果 run.bat 还说缺工具，关掉重开一次打包工具窗口。）'
    Stop-Script -Code 0
}

Write-Host '还有没装上的：'
if (-not $hasOpenSSL) { Write-Host '  - openssl：没装上' }
if (-not $hasKeytool) { Write-Host '  - keytool（JDK 17）：没装上' }
Write-Host ''
Write-Host '手动装法（两路自动安装都失败了才需要）：'
Write-Host '  openssl：去官网 https://www.openssl.org/ 找 Windows 二进制下载安装；或装好 Chocolatey 后跑 choco install openssl；如果 Chocolatey 说已装好但复查找不到（中途关窗口留下的半截安装），先跑 choco uninstall openssl 再重装；装完把 openssl 所在目录加进 PATH。'
Write-Host '  JDK 17：去 Microsoft 官网下载 Microsoft Build of OpenJDK 17（或 Adoptium Temurin 17），装 JDK，不要只装 JRE（JRE 里没有 keytool）。'
Write-Host '装完关掉重开窗口，再双击 run.bat 跑打包工具。'
Stop-Script -Code 1
