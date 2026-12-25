; Inno Setup script for Xiaomi Router Firewall (Windows x64)
; Built by CI after `flutter build windows --release`.
;
; Required defines (passed via /D):
;   AppVersion   e.g. 1.0.0
;   SourceDir    absolute path to build\windows\x64\runner\Release
;   OutputDir    absolute path to dist
;   OutputBase   e.g. XiaomiRouterFirewall-Setup-x64

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif
#ifndef OutputBase
  #define OutputBase "XiaomiRouterFirewall-Setup-x64"
#endif

; Keep ProductName / install dir ASCII-stable so shared_preferences path
; (%APPDATA%\com.luna\<ProductName>) is not reset across upgrades.
#define MyAppName "Xiaomi Firewall Manager"
#define MyAppPublisher "com.luna"
#define MyAppExeName "xiaomi_router_firewall.exe"

[Setup]
AppId={{A5F3C8E1-7B2D-4E9A-9C41-2D8F6B1A0E73}}
AppName={#MyAppName}
AppVersion={#AppVersion}
AppVerName={#MyAppName} {#AppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBase}
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
Compression=lzma
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=admin
CloseApplications=force
RestartApplications=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#MyAppExeName}
VersionInfoVersion={#AppVersion}.0
VersionInfoProductName={#MyAppName}
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppName} Setup

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop shortcut"; GroupDescription: "Additional icons:"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Registry]
; 仅在卸载时清理软件内「开机启动」写入的值（名称须与 lib/services/launch_at_startup.dart 一致）。
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "XiaomiFirewallManager"; Flags: uninsdeletevalue dontcreatekey

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Launch {#MyAppName}"; Flags: nowait postinstall skipifsilent
