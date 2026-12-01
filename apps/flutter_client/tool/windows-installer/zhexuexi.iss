; 哲学系 Windows 安装包（Inno Setup 6）
;
; 0.1.35 新增：便携版 zip 之外的第二种分发——单文件安装程序
; zhexuexi-windows-<版本>-setup.exe。装的内容与便携版 zip 完全一致
; （哲学系.exe＋data/＋DLL），只是多了安装向导、桌面与开始菜单
; 快捷方式、以及应用和功能里的卸载入口。
;
; 版本号不写死：CI 用 iscc /DMyAppVersion=<x.y.z> 传入（tag 名或
; version 输入，去掉 'v' 前缀）；AppVersion、VersionInfoVersion、
; OutputBaseFilename 都用 {#MyAppVersion} 拼。没传就直接报错，
; 不出一个版本号是 0.0.0 的安装包。
; 本地手动编（Windows 上，先把便携版内容解到 staging\）：
;   iscc /DMyAppVersion=0.1.35 zhexuexi.iss
;   （不传 /O 时输出到本目录下的 Output\；CI 传 /O 到 installer-out\）
;
; 不提权：PrivilegesRequired=lowest，默认装到用户文件夹
; {localappdata}\哲学系（用户可写，应用内更新不用管理员权限、
; 照常下 zip 换 exe 所在目录的文件——更新逻辑没动，installDir
; 取自运行中 exe 的路径，见 windows_self_update.dart）。
; 向导的“选择目标位置”页保留，用户可自选路径（选 Program Files
; 这类不可写的位置会装不上，请选用户可写的路径）。
;
; 不签名（用户 2026-11-28 定先不买证书）：首次运行 SmartScreen
; 会拦一次，点“更多信息 → 仍要运行”。
;
; 防漂移：tool/windows-installer/check_installer_manifest.py 校验
; [Files] 与便携版 zip 内容一致，CI 编安装包前先跑它，对不上
; 就直接失败；两个包以后不能各装各的。

#if !Defined(MyAppVersion)
  #error "MyAppVersion 未定义：请用 iscc /DMyAppVersion=<x.y.z> 传入"
#endif

[Setup]
AppId={{93ACA344-5FD2-4326-A486-CC6D6EE9C785}
AppName=哲学系
AppVersion={#MyAppVersion}
VersionInfoVersion={#MyAppVersion}
AppPublisher=哲学系
AppPublisherURL=https://github.com/nbbk/zhexuexi-client
DefaultDirName={localappdata}\哲学系
DefaultGroupName=哲学系
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=commandline
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\哲学系.exe
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
OutputBaseFilename=zhexuexi-windows-{#MyAppVersion}-setup
ArchitecturesInstallIn64BitMode=x64
MinVersion=10.0

[Languages]
; 简体中文语言文件随仓带（ChineseSimplified.isl，与本 .iss 同目录）：
; GitHub Windows runner 预装的 Inno Setup 6.7.1 里没有这个文件，
; 用 compiler:Languages\ChineseSimplified.isl 会在 iscc 那步报错
; "Couldn't open include file"（0.1.35 的 CI 第二次就是这么挂的）。
; 文件是 Inno Setup 官方仓库 jrsoftware/issrc 里 6.7.1 那版的简体中文
; 翻译（Files/Languages/Unofficial/ChineseSimplified.isl），相对路径
; 引用，走 .iss 所在目录，不依赖 runner 的 Languages 文件夹。
Name: "chinesesimplified"; MessagesFile: "ChineseSimplified.isl"

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加快捷方式："; Flags: checkedonce

[Files]
Source: "staging\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#SetupSetting('AppName')}"; Filename: "{app}\哲学系.exe"
Name: "{autodesktop}\{#SetupSetting('AppName')}"; Filename: "{app}\哲学系.exe"; Tasks: desktopicon
Name: "{autoprograms}\{#SetupSetting('AppName')}\卸载{#SetupSetting('AppName')}"; Filename: "{uninstallexe}"

[Run]
Filename: "{app}\哲学系.exe"; Description: "运行哲学系"; Flags: nowait postinstall skipifsilent
