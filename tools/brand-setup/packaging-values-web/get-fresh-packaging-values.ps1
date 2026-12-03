# 生成全新打包信息（给第一次部署的新人用，本地网页版）
# 用法：双击 run.bat，脚本启动只绑 127.0.0.1 的本地服务，自动打开浏览器；
# 页面上填 4 个必填＋2 个选填 → 点「生成全新密钥」→ 在页面上一键复制各值、下载生成的文件 → 点「关闭工具」。
# 流程：浏览器里填值 → 服务端先校验 → 查 openssl/keytool → 查文件夹里已有密钥 → 现场生成全新的 Ed25519 密钥对＋Android keystore＋随机密码。
# 输出：同目录下的 remote-config-private-key.pem、zhexuexi-release.keystore、keystore-password.txt、packaging-values.txt
# 安全警告：这个工具本身不含任何密钥，生成的文件只在你本机；私钥与密码只能你自己留着，绝不要传到 GitHub、不要发给别人。
# 重要：已有部署绝不能用这个工具换 keystore——换了签名，老用户在客户端里就升不了级。这个工具只给第一次部署的新人用。

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$outDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$keystoreAlias = 'zhexuexi'
$downloadWhitelist = @('zhexuexi-release.keystore', 'remote-config-private-key.pem', 'keystore-password.txt', 'packaging-values.txt')

# ---------- 加密随机密码（32 位字母数字；不用 Get-Random） ----------
function New-RandomPassword {
    param([int]$Length = 32)
    $alphabet = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $chars = New-Object System.Text.StringBuilder
        $buf = New-Object byte[] 64
        while ($chars.Length -lt $Length) {
            $rng.GetBytes($buf)
            foreach ($b in $buf) {
                # 拒绝采样：只接受 < 248 的字节（62*4），去模偏差
                if ($b -lt 248) {
                    [void]$chars.Append($alphabet[$b % 62])
                    if ($chars.Length -ge $Length) { break }
                }
            }
        }
        return $chars.ToString()
    } finally {
        $rng.Dispose()
    }
}

# ---------- 跑外部命令（openssl / keytool），失败就抛错 ----------
function Invoke-External {
    param([string]$FileName, [string[]]$Arguments, [string]$What)
    $out = & $FileName @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "$What 失败（exit $LASTEXITCODE）：$($out -join "`n")"
    }
    return $out
}

# ---------- 取一个空闲端口（TcpListener 占 0 端口拿到号再放掉） ----------
function Get-FreePort {
    $l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    $l.Start()
    $p = $l.LocalEndpoint.Port
    $l.Stop()
    return $p
}

# ---------- 页面（单引号 here-string，不展开变量；所有值都走 API，不在 HTML 里插值） ----------
$html = @'
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<title>生成全新打包信息</title>
<style>
body { font-family: "Microsoft YaHei", sans-serif; max-width: 760px; margin: 24px auto; padding: 0 16px; color: #222; }
h1 { font-size: 20px; }
h2 { font-size: 16px; border-bottom: 1px solid #ddd; padding-bottom: 6px; margin-top: 28px; }
h3 { font-size: 14px; margin: 14px 0 0 0; }
label { display: block; margin-top: 12px; font-weight: bold; }
.hint { color: #666; font-size: 12px; font-weight: normal; }
input[type=text], input[type=password], select { width: 100%; box-sizing: border-box; padding: 8px; margin-top: 4px; font-size: 14px; }
button { padding: 8px 16px; font-size: 14px; cursor: pointer; margin-top: 12px; }
button.primary { background: #0b5fff; color: #fff; border: none; }
button:disabled { opacity: 0.5; cursor: default; }
.error { color: #c00; white-space: pre-line; margin-top: 10px; }
.row { display: flex; align-items: center; gap: 8px; margin-top: 8px; }
.row .name { width: 250px; flex: none; font-family: Consolas, monospace; font-size: 13px; }
.row input { flex: 1; margin-top: 0; }
.row button { margin-top: 0; white-space: nowrap; }
.hidden { display: none; }
.status { color: #080; margin-left: 8px; }
.toolbar { margin-top: 10px; }
.toolbar button { margin-top: 0; margin-right: 8px; }
a.dl { display: inline-block; margin: 6px 12px 6px 0; }
</style>
</head>
<body>
<h1>生成全新打包信息</h1>
<p>给第一次部署的新人用：填 4 个自己的值，程序在本机现场生成全新的 Ed25519 密钥对和 Android keystore。<b>已有部署绝不要用这个换 keystore</b>（换了签名，老用户升不了级）。</p>

<h2>1. 输入</h2>
<div id="inputArea">
  <label>应用名（必填）<span class="hint">如：哲学系</span><input type="text" id="brand_name"></label>
  <label>远程配置域名（必填）<span class="hint">如：sub.example.com（订阅链接里的域名，不是更新通道域名；只填域名，不要带 https://）</span><input type="text" id="remote_config_domain"></label>
  <label>面板 API 地址（必填）<span class="hint">如：https://ccpanel.example.com:11111（只到主机和端口，不要带路径）</span><input type="text" id="panel_api_base"></label>
  <label>配置仓库（必填）<span class="hint">如：owner/repo</span><input type="text" id="config_repo"></label>
  <label>Logo 图片地址（选填）<span class="hint">空着用仓里自带的 Logo</span><input type="text" id="logo_url"></label>
  <label>版本号 x.y.z（选填）<span class="hint">留空自动取最新 tag +1</span><input type="text" id="version"></label>
  <label>打包平台<span class="hint">默认 all</span>
    <select id="platform">
      <option value="all" selected>all（Windows + 安卓）</option>
      <option value="windows">windows（只打 Windows 版）</option>
      <option value="android">android（只打安卓 APK）</option>
    </select>
  </label>
  <button class="primary" id="generateBtn" onclick="onGenerate()">生成全新密钥</button>
  <span class="status" id="genStatus"></span>
  <div class="error" id="errorBox"></div>
</div>

<h2>2. 结果（一键复制）</h2>
<div id="resultArea" class="hidden">
  <div class="toolbar">
    <button id="toggleSecretsBtn" onclick="toggleSecrets()">显示密钥内容</button>
    <button id="copyAllBtn" onclick="copyAll()">复制全部</button>
    <span class="status" id="copyStatus"></span>
  </div>
  <div id="formGroup"><h3>打包表单</h3></div>
  <div id="secretGroup"><h3>GitHub Secrets</h3></div>
</div>

<h2>3. 下载生成的文件</h2>
<div id="downloadArea" class="hidden">
  <a class="dl" href="/api/download?file=zhexuexi-release.keystore">zhexuexi-release.keystore</a>
  <a class="dl" href="/api/download?file=remote-config-private-key.pem">remote-config-private-key.pem（私钥）</a>
  <a class="dl" href="/api/download?file=keystore-password.txt">keystore-password.txt（密码）</a>
  <a class="dl" href="/api/download?file=packaging-values.txt">packaging-values.txt（全部值）</a>
  <p class="hint">私钥与密码只留你自己手里，不要传到 GitHub、不要发给别人。</p>
</div>

<p style="margin-top:24px"><button id="shutdownBtn" onclick="onShutdown()">关闭工具</button></p>
<div id="shutdownMsg" class="hidden">工具已关闭，可以关掉这个浏览器标签页了。</div>

<script>
var currentValues = {};
var secretsShown = false;
var formFields = ['brand_name','version','logo_url','remote_config_domain','panel_api_base','config_repo','verify_public_key','platform'];
var secretFields = ['ANDROID_KEYSTORE_BASE64','ANDROID_KEYSTORE_PASSWORD','ANDROID_KEY_PASSWORD','ANDROID_KEY_ALIAS'];
var fieldHints = { version: '留空，CI 自动取最新 tag +1', logo_url: '选填，空着用仓里自带的 Logo' };

function el(id) { return document.getElementById(id); }
function val(id) { return el(id).value.trim(); }

function copyText(text, okMsg) {
  function done() {
    el('copyStatus').textContent = okMsg;
    setTimeout(function() { el('copyStatus').textContent = ''; }, 3000);
  }
  if (navigator.clipboard && navigator.clipboard.writeText) {
    navigator.clipboard.writeText(text).then(done, function() { fallbackCopy(text, done); });
  } else {
    fallbackCopy(text, done);
  }
}
function fallbackCopy(text, done) {
  var ta = document.createElement('textarea');
  ta.value = text;
  ta.style.position = 'fixed';
  ta.style.opacity = '0';
  document.body.appendChild(ta);
  ta.select();
  try { document.execCommand('copy'); } catch (e) {}
  document.body.removeChild(ta);
  done();
}

function buildRows() {
  buildGroup('formGroup', formFields, false);
  buildGroup('secretGroup', secretFields, true);
}
function buildGroup(groupId, fields, isSecret) {
  var g = el(groupId);
  fields.forEach(function(name) {
    var row = document.createElement('div');
    row.className = 'row';
    var nm = document.createElement('span');
    nm.className = 'name';
    nm.textContent = name;
    var inp = document.createElement('input');
    inp.type = isSecret ? 'password' : 'text';
    inp.readOnly = true;
    inp.id = 'val_' + name;
    inp.setAttribute('data-secret', isSecret ? '1' : '0');
    var btn = document.createElement('button');
    btn.textContent = '复制';
    btn.id = 'copy_' + name;
    btn.onclick = function() { copyText(currentValues[name] || '', '已复制 ' + name); };
    row.appendChild(nm);
    row.appendChild(inp);
    row.appendChild(btn);
    g.appendChild(row);
  });
}

function renderValues(values) {
  currentValues = values;
  el('resultArea').classList.remove('hidden');
  el('downloadArea').classList.remove('hidden');
  formFields.concat(secretFields).forEach(function(name) {
    var inp = el('val_' + name);
    var btn = el('copy_' + name);
    var v = values[name] || '';
    if (v === '') {
      inp.value = '（' + (fieldHints[name] || '') + '）';
      inp.style.color = '#888';
      btn.disabled = true;
    } else {
      inp.value = v;
      inp.style.color = '';
      btn.disabled = false;
    }
    if (inp.getAttribute('data-secret') === '1') {
      inp.type = secretsShown ? 'text' : 'password';
    }
  });
}

function toggleSecrets() {
  secretsShown = !secretsShown;
  el('toggleSecretsBtn').textContent = secretsShown ? '隐藏密钥内容' : '显示密钥内容';
  secretFields.forEach(function(name) {
    var inp = el('val_' + name);
    if (inp) { inp.type = secretsShown ? 'text' : 'password'; }
  });
}

function copyAll() {
  var lines = [];
  formFields.concat(secretFields).forEach(function(name) {
    var v = currentValues[name] || '';
    if (v !== '') { lines.push(name + '=' + v); }
  });
  copyText(lines.join('\n'), '已复制全部 ' + lines.length + ' 项');
}

function onGenerate() {
  el('errorBox').textContent = '';
  el('genStatus').textContent = '正在生成…';
  el('generateBtn').disabled = true;
  var payload = {
    brand_name: val('brand_name'),
    remote_config_domain: val('remote_config_domain'),
    panel_api_base: val('panel_api_base'),
    config_repo: val('config_repo'),
    logo_url: val('logo_url'),
    version: val('version'),
    platform: el('platform').value
  };
  fetch('/api/generate', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(payload)
  }).then(function(r) { return r.json(); }).then(function(data) {
    el('generateBtn').disabled = false;
    el('genStatus').textContent = '';
    if (data.ok) {
      renderValues(data.values);
      el('errorBox').textContent = '';
      el('genStatus').textContent = '已生成';
    } else {
      el('errorBox').textContent = data.error || '生成失败';
    }
  }).catch(function(err) {
    el('generateBtn').disabled = false;
    el('genStatus').textContent = '';
    el('errorBox').textContent = '请求失败：' + err.message + '（工具还在跑吗？控制台看一眼）';
  });
}

function onShutdown() {
  fetch('/api/shutdown', { method: 'POST' }).catch(function() {});
  el('shutdownMsg').classList.remove('hidden');
}

buildRows();
</script>
</body>
</html>
'@

# ---------- 响应助手 ----------
function Send-JsonResponse {
    param($Context, $Object)
    $json = $Object | ConvertTo-Json -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $resp = $Context.Response
    $resp.ContentType = 'application/json; charset=utf-8'
    $resp.ContentLength64 = $bytes.Length
    $resp.OutputStream.Write($bytes, 0, $bytes.Length)
    $resp.OutputStream.Close()
}

function Send-TextResponse {
    param($Context, [int]$StatusCode, [string]$Text)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $resp = $Context.Response
    $resp.StatusCode = $StatusCode
    $resp.ContentType = 'text/plain; charset=utf-8'
    $resp.ContentLength64 = $bytes.Length
    $resp.OutputStream.Write($bytes, 0, $bytes.Length)
    $resp.OutputStream.Close()
}

function Send-FileResponse {
    param($Context, [string]$FilePath, [string]$FileName)
    $bytes = [IO.File]::ReadAllBytes($FilePath)
    $resp = $Context.Response
    if ($FileName -like '*.keystore') { $resp.ContentType = 'application/octet-stream' }
    else { $resp.ContentType = 'text/plain; charset=utf-8' }
    $resp.AddHeader('Content-Disposition', "attachment; filename=`"$FileName`"")
    $resp.ContentLength64 = $bytes.Length
    $resp.OutputStream.Write($bytes, 0, $bytes.Length)
    $resp.OutputStream.Close()
}

# ---------- 生成全新密钥（校验 → 查工具 → 查已有密钥 → 生成；失败就抛中文错） ----------
function Invoke-GenerateFreshValues {
    param($Data)

    $brandName    = ('' + $Data.brand_name).Trim()
    $remoteDomain = ('' + $Data.remote_config_domain).Trim()
    $panelApiBase = ('' + $Data.panel_api_base).Trim()
    $configRepo   = ('' + $Data.config_repo).Trim()
    $logoUrl      = ('' + $Data.logo_url).Trim()
    $typedVersion = ('' + $Data.version).Trim()
    $platform     = ('' + $Data.platform).Trim()
    if ([string]::IsNullOrEmpty($platform)) { $platform = 'all' }

    # 1. 校验
    $missing = @()
    if ([string]::IsNullOrEmpty($brandName)) { $missing += 'brand_name（应用名）' }
    if ([string]::IsNullOrEmpty($remoteDomain)) { $missing += 'remote_config_domain（远程配置域名）' }
    if ([string]::IsNullOrEmpty($panelApiBase)) { $missing += 'panel_api_base（面板 API 地址）' }
    if ([string]::IsNullOrEmpty($configRepo)) { $missing += 'config_repo（配置仓库）' }
    if ($missing.Count -gt 0) {
        throw "以下必填项还没填：$($missing -join '、')"
    }
    # 域名只填裸域名：顺手去掉前面误带的 http(s):// 与后面误带的路径和斜杠
    $remoteDomain = $remoteDomain -replace '^https?://', ''
    $remoteDomain = ($remoteDomain -split '/')[0].TrimEnd('/')
    if ($remoteDomain -notmatch '^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$') {
        throw 'remote_config_domain 只填域名，如 sub.example.com，不要带 https://'
    }
    if ($panelApiBase -notmatch '^https://[^/\s]+$') {
        throw 'panel_api_base 必须是 https:// 开头、只到主机和端口，不要带路径'
    }
    if ($configRepo -notmatch '^[^/\s]+/[^/\s]+$') {
        throw 'config_repo 必须是 owner/repo 格式'
    }
    if (-not [string]::IsNullOrEmpty($typedVersion) -and $typedVersion -notmatch '^\d+\.\d+\.\d+$') {
        throw 'version 必须是 x.y.z 格式，不填就留空自动 +1'
    }
    if ($platform -notin @('all', 'windows', 'android')) {
        throw 'platform 只能是 all、windows 或 android'
    }

    # 2. 查工具（缺一个就停下，生成一半之前就要停）
    $missingTools = @()
    if (-not (Get-Command openssl -ErrorAction SilentlyContinue)) { $missingTools += 'openssl' }
    if (-not (Get-Command keytool -ErrorAction SilentlyContinue)) { $missingTools += 'keytool' }
    if ($missingTools.Count -gt 0) {
        $msg = "还不能生成，缺了这些工具：$($missingTools -join '、')。先双击同文件夹的 install-tools.bat 一键安装（自动装 openssl 和 JDK 17），装完关掉重开这个窗口再跑。"
        if ($missingTools -contains 'openssl') { $msg += ' 手动装也可以：openssl 官网 https://www.openssl.org/ ，或用 Chocolatey：choco install openssl。' }
        if ($missingTools -contains 'keytool') { $msg += ' 手动装也可以：先装 JDK 17 或更新版（注意不要只装 JRE，JRE 里没有 keytool）。' }
        throw $msg
    }

    # 3. 查已有密钥（绝不覆盖）
    $keystorePath   = Join-Path $outDir 'zhexuexi-release.keystore'
    $privateKeyPath = Join-Path $outDir 'remote-config-private-key.pem'
    $existing = @()
    if (Test-Path $keystorePath) { $existing += 'zhexuexi-release.keystore' }
    if (Test-Path $privateKeyPath) { $existing += 'remote-config-private-key.pem' }
    if ($existing.Count -gt 0) {
        throw "这个文件夹里已经有密钥文件了（$($existing -join '、')），为防止盖掉别人的密钥，请换一个空文件夹，把这 3 个文件拷过去再运行。"
    }

    # 4. 生成（失败就清理本次刚生成的文件）
    $created = New-Object System.Collections.Generic.List[string]
    try {
        Invoke-External 'openssl' @('genpkey', '-algorithm', 'ed25519', '-out', $privateKeyPath) 'openssl 生成 Ed25519 私钥'
        $created.Add($privateKeyPath)

        $derPath = Join-Path $env:TEMP 'fresh-pkg-pub.der'
        Invoke-External 'openssl' @('pkey', '-in', $privateKeyPath, '-pubout', '-outform', 'DER', '-out', $derPath) 'openssl 导出 Ed25519 公钥'
        $der = [IO.File]::ReadAllBytes($derPath)
        Remove-Item $derPath -Force -ErrorAction SilentlyContinue
        if ($der.Length -ne 44) {
            throw 'openssl 导出的公钥 DER 不是 44 字节，openssl 版本可能不认 Ed25519'
        }
        $derPrefixHex = [BitConverter]::ToString($der[0..11])
        if ($derPrefixHex -ne '30-2A-30-05-06-03-2B-65-70-03-21-00') {
            throw 'openssl 导出的公钥 DER 前缀不对，openssl 版本可能不认 Ed25519'
        }
        $verifyPublicKey = [Convert]::ToBase64String($der[12..43])

        $keystorePassword = New-RandomPassword -Length 32
        $keyPassword = $keystorePassword
        Invoke-External 'keytool' @('-genkeypair', '-keystore', $keystorePath, '-alias', $keystoreAlias, '-keyalg', 'RSA', '-keysize', '2048', '-validity', '10000', '-storepass', $keystorePassword, '-keypass', $keyPassword, '-dname', 'CN=zhexuexi, OU=zhexuexi, O=zhexuexi, L=Unknown, ST=Unknown, C=CN', '-storetype', 'PKCS12') 'keytool 生成 keystore'
        $created.Add($keystorePath)

        $keystoreBase64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($keystorePath))
    } catch {
        foreach ($f in $created) { Remove-Item $f -Force -ErrorAction SilentlyContinue }
        throw "生成失败，本次刚生成的文件已清理：$($_.Exception.Message)"
    }

    # 5. 写文件
    $pwPath = Join-Path $outDir 'keystore-password.txt'
    [IO.File]::WriteAllText($pwPath, $keystorePassword + "`n", [Text.UTF8Encoding]::new($false))

    # 6. 版本号：填了就用填的；留空就查 config_repo 的最新 Release 算 +1，查不到就留空
    $nextVersion = $typedVersion
    if ([string]::IsNullOrEmpty($nextVersion)) {
        try {
            $latest = Invoke-RestMethod -Uri "https://api.github.com/repos/$configRepo/releases/latest" -TimeoutSec 10
            if ($latest.tag_name -match '^v(\d+)\.(\d+)\.(\d+)$') {
                $nextVersion = "$($Matches[1]).$($Matches[2]).$([int]$Matches[3] + 1)"
            }
        } catch { }
    }

    $lines = @(
      '# 打包表单（GitHub → Actions → build → Run workflow）',
      "brand_name=$brandName",
      "version=$nextVersion",
      '# version 提示：留空时 CI 自动取最新 tag +1',
      "logo_url=$logoUrl",
      '# logo_url 提示：选填，空着用仓里自带的 Logo',
      "remote_config_domain=$remoteDomain",
      "platform=$platform",
      '',
      '# 0.1.37 新增的表单项',
      "panel_api_base=$panelApiBase",
      "config_repo=$configRepo",
      "verify_public_key=$verifyPublicKey",
      '',
      '# GitHub Secrets（GitHub → Settings → Secrets and variables → Actions → New repository secret）',
      "ANDROID_KEYSTORE_BASE64=$keystoreBase64",
      "ANDROID_KEYSTORE_PASSWORD=$keystorePassword",
      "ANDROID_KEY_PASSWORD=$keyPassword",
      "ANDROID_KEY_ALIAS=$keystoreAlias"
    )
    $txtPath = Join-Path $outDir 'packaging-values.txt'
    [IO.File]::WriteAllLines($txtPath, $lines, [Text.UTF8Encoding]::new($false))

    return @{
        brand_name = $brandName
        version = $nextVersion
        logo_url = $logoUrl
        remote_config_domain = $remoteDomain
        panel_api_base = $panelApiBase
        config_repo = $configRepo
        verify_public_key = $verifyPublicKey
        platform = $platform
        ANDROID_KEYSTORE_BASE64 = $keystoreBase64
        ANDROID_KEYSTORE_PASSWORD = $keystorePassword
        ANDROID_KEY_PASSWORD = $keyPassword
        ANDROID_KEY_ALIAS = $keystoreAlias
    }
}

# ---------- 请求分发（返回 $false 表示关机） ----------
function Handle-Request {
    param($Context)
    $req = $Context.Request
    $path = $req.Url.AbsolutePath

    if ($req.HttpMethod -eq 'GET' -and $path -eq '/') {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($html)
        $resp = $Context.Response
        $resp.ContentType = 'text/html; charset=utf-8'
        $resp.ContentLength64 = $bytes.Length
        $resp.OutputStream.Write($bytes, 0, $bytes.Length)
        $resp.OutputStream.Close()
        return $true
    }

    if ($req.HttpMethod -eq 'POST' -and $path -eq '/api/generate') {
        try {
            $reader = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
            $bodyText = $reader.ReadToEnd()
            $reader.Close()
            $data = $bodyText | ConvertFrom-Json
            $values = Invoke-GenerateFreshValues -Data $data
            Send-JsonResponse -Context $Context -Object @{ ok = $true; values = $values }
        } catch {
            Send-JsonResponse -Context $Context -Object @{ ok = $false; error = $_.Exception.Message }
        }
        return $true
    }

    if ($req.HttpMethod -eq 'GET' -and $path -eq '/api/download') {
        $file = $req.QueryString['file']
        if ([string]::IsNullOrEmpty($file) -or ($downloadWhitelist -notcontains $file)) {
            Send-TextResponse -Context $Context -StatusCode 404 -Text '没有这个文件'
            return $true
        }
        $full = Join-Path $outDir $file
        if (-not (Test-Path $full)) {
            Send-TextResponse -Context $Context -StatusCode 404 -Text '文件还没生成，请先点「生成全新密钥」'
            return $true
        }
        Send-FileResponse -Context $Context -FilePath $full -FileName $file
        return $true
    }

    if ($req.HttpMethod -eq 'POST' -and $path -eq '/api/shutdown') {
        Send-JsonResponse -Context $Context -Object @{ ok = $true }
        return $false
    }

    Send-TextResponse -Context $Context -StatusCode 404 -Text '没有这个地址'
    return $true
}

# ================= 启动本地服务（只绑 127.0.0.1） =================

$listener = New-Object System.Net.HttpListener
$port = 0
$started = $false
for ($attempt = 0; $attempt -lt 20 -and -not $started; $attempt++) {
    $port = Get-FreePort
    $listener.Prefixes.Clear()
    $listener.Prefixes.Add("http://127.0.0.1:$port/")
    try {
        $listener.Start()
        $started = $true
    } catch {
        Start-Sleep -Milliseconds 200
    }
}
if (-not $started) {
    Write-Host '本地服务启动失败（连试 20 次都没抢到空闲端口），请关掉重开再试。'
    exit 1
}

$url = "http://127.0.0.1:$port/"
Write-Host ''
Write-Host '全新打包信息工具已启动：'
Write-Host "  浏览器地址：$url"
Write-Host '  服务只绑本机 127.0.0.1，别人连不上。'
Write-Host '  用完点页面上的「关闭工具」，或直接关掉这个黑窗口。'
Write-Host ''
try { Start-Process $url } catch { Write-Host '浏览器没自动打开，请手动把上面的地址粘贴到浏览器里。' }

$running = $true
while ($running -and $listener.IsListening) {
    try {
        $ctx = $listener.GetContext()
    } catch {
        break
    }
    try {
        $running = Handle-Request -Context $ctx
    } catch {
        try { Send-TextResponse -Context $ctx -StatusCode 500 -Text '服务器内部错误，请看控制台' } catch { }
        Write-Host "处理请求时出错：$($_.Exception.Message)"
    }
}
$listener.Stop()
Write-Host '工具已关闭。'
