; OpenNote Windows installer (Inno Setup 6)
; setup_icon.ico is generated from setup_icon.png (multi-size 16-256).
; Compile from the repository root:
;   ISCC.exe /DMyAppVersion=3.2.31 windows\installer\OpenNote.iss

#define MyAppName "OpenNote"
#ifndef MyAppVersion
  #define MyAppVersion "3.2.14"
#endif
#define MyAppPublisher "OpenNote, Copyright (c) 2026 litongshuai"
#define MyAppURL "https://opennote.zsdn.net/"
#define MyAppExeName "open_note.exe"

[Setup]
AppId={{32D3354F-24AA-4927-804E-5B401EAD52A1}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
DefaultDirName={localappdata}\Programs\OpenNote
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=..\..\dist
OutputBaseFilename=OpenNote-v{#MyAppVersion}-windows_x86_64_setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
; Dedicated installer icon; the app executable keeps runner/resources/app_icon.ico.
SetupIconFile=setup_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
VersionInfoVersion={#MyAppVersion}
CloseApplications=yes
RestartApplications=no
#ifdef LicensePath
LicenseFile="{#LicensePath}"
#endif

; The Chocolatey Inno Setup package does not ship this language file, so it is
; vendored from the official Inno Setup source tree.
[Languages]
Name: "chinesesimp"; MessagesFile: "ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\OpenNote"; Filename: "{app}\{#MyAppExeName}"; AppUserModelID: "net.zsdn.opennote"
Name: "{autodesktop}\OpenNote"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon; AppUserModelID: "net.zsdn.opennote"

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Launch OpenNote"; Flags: nowait postinstall skipifsilent
