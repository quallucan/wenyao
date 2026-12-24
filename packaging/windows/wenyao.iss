; Wenyao (文鳐) Windows x64 Inno Setup 6 Installer Script
; Compile via:
;   Standard (CPU + Vulkan): ISCC.exe /DMyAppVersion=0.1.0-alpha3 /DSourceDir=... /DOutputDir=... wenyao.iss
;   CUDA (CPU + CUDA 12.4):  ISCC.exe /DMyAppVersion=0.1.0-alpha3 /DMyAppEditionSuffix=-cuda "/DMyAppEditionLabel= (CUDA)" /DMyAppCompression=lzma2/fast /DMyAppSolidCompression=no /DSourceDir=... /DOutputDir=... wenyao.iss

#ifndef MyAppVersion
  #define MyAppVersion "0.1.0-alpha3"
#endif
#ifndef MyAppEditionSuffix
  #define MyAppEditionSuffix ""
#endif
#ifndef MyAppEditionLabel
  #define MyAppEditionLabel ""
#endif
#ifndef MyAppCompression
  #define MyAppCompression "lzma2/ultra64"
#endif
#ifndef MyAppSolidCompression
  #define MyAppSolidCompression "yes"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\dist\installer-stage"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist\release\0.1.0-alpha3"
#endif

#define MyAppName "文鳐"
#define MyAppEnglishName "Wenyao"
#define MyAppPublisher "Wenyao Project"
#define MyAppExeName "ai_translator.exe"

[Setup]
AppId={{8F6E6A93-4C1B-4A9D-9E8D-7A1E5B24C0D1}
AppName={#MyAppName}
AppVerName={#MyAppName} {#MyAppVersion}{#MyAppEditionLabel}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\{#MyAppEnglishName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
AllowNoIcons=yes
LicenseFile=..\..\LICENSE
OutputDir={#OutputDir}
OutputBaseFilename=Wenyao-{#MyAppVersion}-win64{#MyAppEditionSuffix}-setup
SetupIconFile=..\..\frontend\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
UninstallDisplayName={#MyAppName} {#MyAppVersion}{#MyAppEditionLabel}
WizardStyle=modern
WizardImageFile=wizard-large.bmp
WizardSmallImageFile=wizard-small.bmp
Compression={#MyAppCompression}
SolidCompression={#MyAppSolidCompression}
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
CloseApplications=yes
RestartApplications=no
ChangesAssociations=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
#if FileExists(AddBackslash(CompilerPath) + "Languages\ChineseSimplified.isl")
Name: "chinesesimplified"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "portable.flag,data\db\*,data\logs\*,data\workspace\*,data\client.json"

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
