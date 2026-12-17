; Lumi Lite for Windows: 100% offline 1-click per-user installer (Inno Setup 6.1 or newer).
;
; Build with windows\scripts\build-installer.ps1, or by hand after a self-contained win-x64 publish:
;   iscc /DAppVersion=1.2.3 windows\installer\LumiLite.iss   (defaults: ..\publish\LumiLite-win-x64 -> ..\dist)
;
; The app ships self-contained (.NET 9 + Windows App SDK 1.8 bundled side-by-side):
;   - Zero runtime downloads during install (works 100% offline).
;   - Zero admin UAC prompts (PrivilegesRequired=lowest, installs into {localappdata}\Programs\LumiLite).
;   - Launches LumiLite.exe automatically as soon as setup finishes.

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef PublishDir
  #define PublishDir "..\publish\LumiLite-win-x64"
#endif
#ifndef OutputDir
  #define OutputDir "..\dist"
#endif

#define AppName "Lumi Lite"
#define AppExe "LumiLite.exe"
#define RepoUrl "https://github.com/xvierpalopo/LumiLite"

; Must match LaunchAtLogin in LumiLite.Core (Productivity.cs) so the in-app toggle sees the same entry.
#define RunKey "Software\Microsoft\Windows\CurrentVersion\Run"
#define RunValue "LumiLite"

[Setup]
AppId={{CB295E3B-3C19-4C05-9EE9-418C8541FC4C}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppName}
AppPublisherURL={#RepoUrl}
AppSupportURL={#RepoUrl}/issues
AppUpdatesURL={#RepoUrl}/releases
VersionInfoVersion={#AppVersion}
VersionInfoProductName={#AppName}
DefaultDirName={localappdata}\Programs\LumiLite
DefaultGroupName={#AppName}
DisableWelcomePage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
DisableDirPage=auto
PrivilegesRequired=lowest
UsedUserAreasWarning=no
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir={#OutputDir}
OutputBaseFilename=LumiLite-Setup
SetupIconFile=..\LumiLite.App\Assets\AppIcon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
Compression=lzma2/ultra64
SolidCompression=yes
LZMAUseSeparateProcess=yes
WizardStyle=modern
ShowLanguageDialog=no
; Upgrades: close a running Lumi Lite (Restart Manager) before files are replaced.
CloseApplications=force
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
english:StartupGroup=Startup:
english:StartupTask=Launch Lumi Lite when I sign in to Windows

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "startup"; Description: "{cm:StartupTask}"; GroupDescription: "{cm:StartupGroup}"; Flags: unchecked

[Files]
Source: "{#PublishDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "{#RunKey}"; ValueType: string; ValueName: "{#RunValue}"; ValueData: """{app}\{#AppExe}"" --autostart"; Flags: uninsdeletevalue; Tasks: startup

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[Code]
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  { Remove the login entry whether setup or the in-app switch created it. User data in
    %LOCALAPPDATA%\LumiLite (settings, encrypted sign-ins, crash.log) is left in place. }
  if CurUninstallStep = usUninstall then
    RegDeleteValue(HKEY_CURRENT_USER, '{#RunKey}', '{#RunValue}');
end;
