#ifndef Rid
  #error Rid is required (win-x64 or win-arm64)
#endif
#ifndef Payload
  #error Payload is required
#endif
#ifndef Output
  #error Output is required
#endif
[Setup]
AppId={{C20B895B-6366-44F5-A03E-7BFB6389A7DE}
AppName=Kinwall Free time (proof of concept)
AppVersion=0.0.0
AppPublisher=Kinwall
DefaultDirName={autopf}\KinwallPoC
DisableDirPage=yes
PrivilegesRequired=admin
MinVersion=10.0.22000
#if Rid == "win-arm64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#else
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
#endif
OutputDir={#Output}
OutputBaseFilename=Kinwall-Free-time-PoC-{#Rid}-unsigned
Compression=lzma2
SolidCompression=yes
UninstallDisplayName=Kinwall Free time (proof of concept)
UninstallDisplayIcon={app}\Agent\Kinwall.Agent.exe
CloseApplications=no
RestartApplications=no
WizardStyle=modern
SetupLogging=yes

[Files]
Source: "{#Payload}\Service\*"; DestDir: "{app}\Service"; Flags: recursesubdirs ignoreversion
Source: "{#Payload}\Agent\*"; DestDir: "{app}\Agent"; Flags: recursesubdirs ignoreversion
Source: "lifecycle.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "lifecycle.ps1"; Flags: dontcopy

[Icons]
Name: "{commonprograms}\Kinwall Preview (proof of concept)"; Filename: "{app}\Agent\Kinwall.Agent.exe"; Parameters: "--preview"

[Registry]
; HKLM inherits Windows' administrator-write/user-read ACL. Preserve a grown-up's
; configured value on upgrade; no child-writable launch/config IPC is introduced.
Root: HKLM; Subkey: "SOFTWARE\Kinwall\FreeTimePoC"; ValueType: string; ValueName: "ServerUrl"; ValueData: "https://app.kinwall.family"; Flags: createvalueifdoesntexist uninsdeletevalue uninsdeletekeyifempty

[Code]
var LifecycleFailed: Boolean;

function Lifecycle(Script, Action: String): Boolean;
var Code: Integer;
begin
  Result := Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + Script + '" -Action ' + Action + ' -InstallRoot "' + ExpandConstant('{app}') + '"',
    '', SW_HIDE, ewWaitUntilTerminated, Code) and (Code = 0);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  ExtractTemporaryFile('lifecycle.ps1');
  if not Lifecycle(ExpandConstant('{tmp}\lifecycle.ps1'), 'Stop') then
    Result := 'Could not stop the existing proof of concept. Close Preview and try again. No apps will be terminated.';
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
    if not Lifecycle(ExpandConstant('{app}\lifecycle.ps1'), 'Install') then begin
      LifecycleFailed := True;
      RaiseException('Service installation failed. See the setup log; uninstall this proof of concept before trying again.');
    end;
end;

function GetCustomSetupExitCode(): Integer;
begin
  if LifecycleFailed then Result := 1 else Result := 0;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    if not Lifecycle(ExpandConstant('{app}\lifecycle.ps1'), 'Remove') then
      RaiseException('Could not remove the service. Close Preview and try again. No apps will be terminated.');
end;
