; Lumi Lite for Windows: one-file installer (Inno Setup 6.1 or newer).
;
; Build with windows\scripts\build-installer.ps1, or by hand after a framework-dependent publish:
;   iscc /DAppVersion=1.2.3 windows\installer\LumiLite.iss   (defaults: ..\publish\LumiLite-win-x64 -> ..\dist)
;
; The app is framework-dependent (small payload), so setup installs whichever Microsoft runtime is missing:
;   - .NET 9 Desktop Runtime (x64)
;   - Windows App Runtime 1.8 (x64), at least the version the app was built against
; Both come straight from Microsoft's official download links and are installed silently.
;
; PrivilegesRequired=admin: both runtimes install machine-wide, so setup asks for UAC once at the start
; instead of the runtime installers each prompting on their own. Lumi Lite itself is started afterwards
; as the signed-in user (runasoriginaluser), never elevated.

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

; Keep in sync with <PackageReference Include="Microsoft.WindowsAppSDK"> in ..\LumiLite.App\LumiLite.App.csproj
; and with the constants in ..\LumiLite.App\Program.cs. build-installer.ps1 fails the build if the major.minor differ.
#define WinAppSdkMajorMinor "1.8"
#define WinAppRuntimeMinVersion "8000.994.2142.0"
#define WinAppRuntimeUrl "https://aka.ms/windowsappsdk/1.8/latest/windowsappruntimeinstall-x64.exe"

#define DotNetMajor "9"
#define DotNetUrl "https://aka.ms/dotnet/9.0/windowsdesktop-runtime-win-x64.exe"
#define DotNetManualUrl "https://dotnet.microsoft.com/download/dotnet/9.0"
#define WinAppRuntimeManualUrl "https://learn.microsoft.com/windows/apps/windows-app-sdk/downloads"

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
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
DisableDirPage=auto
PrivilegesRequired=admin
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
english:InstallingDotNet=Installing .NET {#DotNetMajor} Desktop Runtime (x64)...
english:InstallingWinAppRuntime=Installing Windows App Runtime {#WinAppSdkMajorMinor} (x64)...
english:RuntimeWait=This can take a minute. Please wait.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "startup"; Description: "{cm:StartupTask}"; GroupDescription: "{cm:StartupGroup}"; Flags: unchecked

[Files]
Source: "{#PublishDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
; Write the per-user Run entry as the original signed-in user (not the elevated admin account on OTS UAC)
; so the in-app "Launch at login" toggle sees the exact same HKCU entry on standard user accounts.
Filename: "{sys}\reg.exe"; Parameters: "add ""HKCU\{#RunKey}"" /v ""{#RunValue}"" /t REG_SZ /d ""\""{app}\{#AppExe}\"" --autostart"" /f"; Tasks: startup; Flags: runasoriginaluser runhidden waituntilterminated
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent runasoriginaluser

[Code]
var
  DownloadPage: TDownloadWizardPage;
  NeedDotNet: Boolean;
  NeedWinAppRuntime: Boolean;
  RestartNeeded: Boolean;

{ ---------- detection ---------- }

function IsDotNetDesktopInstalled: Boolean;
var
  Names: TArrayOfString;
  I: Integer;
  FindRec: TFindRec;
begin
  Result := False;
  { Registry written by the official .NET installers. }
  if RegGetValueNames(HKLM64, 'SOFTWARE\dotnet\Setup\InstalledVersions\x64\sharedfx\Microsoft.WindowsDesktop.App', Names) then
    for I := 0 to GetArrayLength(Names) - 1 do
      if Pos('{#DotNetMajor}.', Names[I]) = 1 then
      begin
        Result := True;
        Exit;
      end;
  { Fallback: the shared framework folder itself (covers xcopy / zip installs of the runtime). }
  if FindFirst(ExpandConstant('{commonpf64}\dotnet\shared\Microsoft.WindowsDesktop.App\{#DotNetMajor}.*'), FindRec) then
  try
    repeat
      if (FindRec.Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
      begin
        Result := True;
        Exit;
      end;
    until not FindNext(FindRec);
  finally
    FindClose(FindRec);
  end;
end;

function IsWinAppRuntimeInstalled: Boolean;
var
  Script: String;
  ResultCode: Integer;
begin
  { The runtime is a set of MSIX packages: the 1.8 framework plus its DDLM package (needed to bootstrap
    unpackaged apps), both x64 and at least the version the app was built with. MSIX major 8000 = 1.8.
    Query -AllUsers when elevated so over-the-shoulder admin UAC sees packages provisioned for standard users,
    falling back to current-user Appx query if needed. }
  Script :=
    '$min = [version]''{#WinAppRuntimeMinVersion}''; ' +
    '$pkgs = @(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue); ' +
    'if ($pkgs.Count -eq 0) { $pkgs = @(Get-AppxPackage -ErrorAction SilentlyContinue) }; ' +
    '$fw = $pkgs | Where-Object { $_.Name -eq ''Microsoft.WindowsAppRuntime.{#WinAppSdkMajorMinor}'' -and $_.Architecture -eq ''X64'' -and [version]$_.Version -ge $min }; ' +
    '$ddlm = $pkgs | Where-Object { $_.Name -like ''Microsoft.WinAppRuntime.DDLM.*-x6'' -and ([version]$_.Version) -ge $min -and ([version]$_.Version).Major -eq $min.Major }; ' +
    'if ($fw -and $ddlm) { exit 0 } else { exit 1 }';
  Result := Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "' + Script + '"',
    '', SW_HIDE, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0);
  Log(Format('Windows App Runtime {#WinAppSdkMajorMinor} >= {#WinAppRuntimeMinVersion} present: %d', [Ord(Result)]));
end;

{ ---------- wizard ---------- }

function OnDownloadProgress(const Url, FileName: String; const Progress, ProgressMax: Int64): Boolean;
begin
  if Progress = ProgressMax then
    Log(Format('Downloaded %s', [FileName]));
  Result := True;
end;

procedure InitializeWizard;
begin
  NeedDotNet := not IsDotNetDesktopInstalled;
  NeedWinAppRuntime := not IsWinAppRuntimeInstalled;
  Log(Format('Need .NET {#DotNetMajor} Desktop Runtime: %d, need Windows App Runtime: %d', [Ord(NeedDotNet), Ord(NeedWinAppRuntime)]));
  DownloadPage := CreateDownloadPage(SetupMessage(msgWizardPreparing), SetupMessage(msgPreparingDesc), @OnDownloadProgress);
end;

function UpdateReadyMemo(Space, NewLine, MemoUserInfoInfo, MemoDirInfo, MemoTypeInfo, MemoComponentsInfo, MemoGroupInfo, MemoTasksInfo: String): String;
var
  Runtimes: String;
begin
  Result := MemoDirInfo + NewLine;
  if MemoGroupInfo <> '' then Result := Result + NewLine + MemoGroupInfo + NewLine;
  if MemoTasksInfo <> '' then Result := Result + NewLine + MemoTasksInfo + NewLine;
  if NeedDotNet then Runtimes := Runtimes + Space + '.NET {#DotNetMajor} Desktop Runtime (x64)' + NewLine;
  if NeedWinAppRuntime then Runtimes := Runtimes + Space + 'Windows App Runtime {#WinAppSdkMajorMinor} (x64)' + NewLine;
  if Runtimes <> '' then
    Result := Result + NewLine + 'Will be downloaded from Microsoft and installed:' + NewLine + Runtimes;
end;

{ Offline / failed download or install: explain, give the manual link, and let the user decide. }
function AskContinueWithoutRuntimes(const Reason: String): Boolean;
var
  Links: String;
begin
  if NeedDotNet then Links := Links + #13#10 + '.NET {#DotNetMajor} Desktop Runtime (x64): {#DotNetManualUrl}';
  if NeedWinAppRuntime then Links := Links + #13#10 + 'Windows App Runtime {#WinAppSdkMajorMinor} (x64): {#WinAppRuntimeManualUrl}';
  Result := SuppressibleMsgBox(
    Reason + #13#10#13#10 +
    'Lumi Lite needs these Microsoft components, which setup could not install:' + Links + #13#10#13#10 +
    'Check your internet connection and run setup again, or install them yourself from the links above.' + #13#10#13#10 +
    'Continue installing Lumi Lite anyway?',
    mbError, MB_YESNO, IDNO) = IDYES;
end;

function RunInstaller(const FileName, Params, Status: String; var ExitCode: Integer): Boolean;
begin
  DownloadPage.SetText(Status, CustomMessage('RuntimeWait'));
  DownloadPage.SetProgress(0, 0);
  Result := Exec(ExpandConstant('{tmp}\') + FileName, Params, '', SW_HIDE, ewWaitUntilTerminated, ExitCode);
  Log(Format('%s %s -> started=%d exit=%d', [FileName, Params, Ord(Result), ExitCode]));
end;

function InstallRuntimes: String;
var
  Code: Integer;
begin
  Result := '';
  if NeedDotNet then
  begin
    { 0 = ok, 3010 = ok but reboot pending, 1638 = a newer 9.x is already installed. }
    if RunInstaller('windowsdesktop-runtime-win-x64.exe', '/install /quiet /norestart', CustomMessage('InstallingDotNet'), Code)
       and ((Code = 0) or (Code = 3010) or (Code = 1638)) then
    begin
      NeedDotNet := False;
      if Code = 3010 then RestartNeeded := True;
    end
    else
      Result := Format('The .NET {#DotNetMajor} Desktop Runtime installer failed (exit code %d).', [Code]);
  end;

  if NeedWinAppRuntime then
  begin
    RunInstaller('WindowsAppRuntimeInstall-x64.exe', '--quiet', CustomMessage('InstallingWinAppRuntime'), Code);
    { Trust the package store over the exit code: it is what the app's bootstrapper will check. }
    if IsWinAppRuntimeInstalled then
      NeedWinAppRuntime := False
    else if Result = '' then
      Result := Format('The Windows App Runtime installer failed (exit code %d).', [Code]);
  end;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
var
  Error: String;
begin
  Result := True;
  if (CurPageID <> wpReady) or not (NeedDotNet or NeedWinAppRuntime) then Exit;

  DownloadPage.Clear;
  if NeedDotNet then DownloadPage.Add('{#DotNetUrl}', 'windowsdesktop-runtime-win-x64.exe', '');
  if NeedWinAppRuntime then DownloadPage.Add('{#WinAppRuntimeUrl}', 'WindowsAppRuntimeInstall-x64.exe', '');
  DownloadPage.Show;
  try
    try
      DownloadPage.Download;
      Error := InstallRuntimes;
    except
      if DownloadPage.AbortedByUser then
        Error := 'The download was cancelled.'
      else
        Error := 'Could not download from Microsoft: ' + GetExceptionMessage;
    end;
  finally
    DownloadPage.Hide;
  end;

  if Error <> '' then
  begin
    Log('Runtime setup problem: ' + Error);
    Result := AskContinueWithoutRuntimes(Error);
  end;
end;

function NeedRestart: Boolean;
begin
  Result := RestartNeeded;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  { Remove the login entry whether setup or the in-app switch created it. User data in
    %LOCALAPPDATA%\LumiLite (settings, encrypted sign-ins, crash.log) is left in place. }
  if CurUninstallStep = usUninstall then
    RegDeleteValue(HKEY_CURRENT_USER, '{#RunKey}', '{#RunValue}');
end;
