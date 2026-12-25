#ifndef StagingDir
  #error Supply the staged application directory with /DStagingDir
#endif

[Setup]
AppId={{8AC8B1AA-870B-41B2-B6AF-D41BE32C3619}
AppName=Nori
AppVersion=0.10.0
AppPublisher=mk-tdev
AppPublisherURL=https://github.com/mk-tdev/nori
DefaultDirName={autopf}\Nori
DefaultGroupName=Nori
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0.19041
WizardStyle=modern dynamic
SetupIconFile={#StagingDir}\Nori.ico
UninstallDisplayIcon={app}\Nori.exe
Compression=lzma2
SolidCompression=yes
OutputBaseFilename=Nori-0.10.0-windows-x64-setup
VersionInfoVersion=0.10.0.0
VersionInfoDescription=Nori Windows Setup

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "{#StagingDir}\Nori.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#StagingDir}\windows\*"; DestDir: "{app}\windows"; Flags: ignoreversion
Source: "{#StagingDir}\Assets\*"; DestDir: "{app}\Assets"; Flags: ignoreversion
Source: "{#StagingDir}\sensor\*"; DestDir: "{app}\sensor"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#StagingDir}\NOTICE.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\Nori"; Filename: "{app}\Nori.exe"; WorkingDir: "{app}"; IconFilename: "{app}\Assets\Nori.ico"; AppUserModelID: "mk-tdev.Nori"
Name: "{autodesktop}\Nori"; Filename: "{app}\Nori.exe"; WorkingDir: "{app}"; IconFilename: "{app}\Assets\Nori.ico"; AppUserModelID: "mk-tdev.Nori"; Tasks: desktopicon

[Registry]
Root: HKLM64; Subkey: "Software\mk-tdev\Nori"; ValueType: string; ValueName: "Workspace"; ValueData: "{code:GetWorkspace}"; Flags: uninsdeletevalue uninsdeletekeyifempty

[Run]
Filename: "{app}\Nori.exe"; Description: "Open Nori"; Flags: nowait postinstall skipifsilent runasoriginaluser

[UninstallRun]
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; Parameters: "-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File ""{app}\windows\SensorTask.ps1"" -Action Remove -InstallDirectory ""{app}"""; Flags: runhidden waituntilterminated; RunOnceId: "NoriSensorTask"

[UninstallDelete]
Type: files; Name: "{app}\sensor\LibreHardwareMonitorLog-*.csv"
Type: files; Name: "{app}\sensor\LibreHardwareMonitor.config.backup"

[Code]
var
  WorkspacePage: TInputDirWizardPage;

procedure InitializeWizard;
var
  DefaultWorkspace: String;
begin
  WorkspacePage := CreateInputDirPage(wpSelectDir, 'Choose your workspace',
    'Select the folder that contains your project checkouts.',
    'Nori discovers project folders and developer profiles in this workspace.', False, '');
  WorkspacePage.Add('Workspace folder:');
  DefaultWorkspace := GetPreviousData('Workspace', '');
  if DefaultWorkspace = '' then DefaultWorkspace := ExpandConstant('{userdocs}');
  WorkspacePage.Values[0] := ExpandConstant('{param:WORKSPACE|}');
  if WorkspacePage.Values[0] = '' then WorkspacePage.Values[0] := DefaultWorkspace;
end;

function GetWorkspace(Param: String): String;
begin
  Result := WorkspacePage.Values[0];
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if (CurPageID = WorkspacePage.ID) and (not DirExists(WorkspacePage.Values[0])) then
  begin
    MsgBox('Choose an existing workspace folder.', mbError, MB_OK);
    Result := False;
  end;
end;

procedure RegisterPreviousData(PreviousDataKey: Integer);
begin
  SetPreviousData(PreviousDataKey, 'Workspace', WorkspacePage.Values[0]);
end;

function RunSensorTask(const Action: String): Boolean;
var
  ResultCode: Integer;
begin
  ResultCode := -1;
  Result := Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    '-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "' +
    ExpandConstant('{app}\windows\SensorTask.ps1') + '" -Action ' + Action +
    ' -InstallDirectory "' + ExpandConstant('{app}') + '"', ExpandConstant('{app}'),
    SW_HIDE, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0);
  Log('Sensor task ' + Action + ' exit status ' + IntToStr(ResultCode));
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  DriverInstaller: String;
  ResultCode: Integer;
begin
  Result := '';
  if CompareText(ExpandFileName(ExpandConstant('{app}')), ExpandFileName(ExpandConstant('{autopf}\Nori'))) <> 0 then
  begin
    Result := 'Nori requires its protected Program Files installation folder.';
    Exit;
  end;
  if not DirExists(WorkspacePage.Values[0]) then
  begin
    Result := 'The selected workspace folder does not exist.';
    Exit;
  end;
  if FileExists(ExpandConstant('{app}\windows\SensorTask.ps1')) and not RunSensorTask('Stop') then
  begin
    Result := 'Quit Nori and the installed temperature provider before updating.';
    Exit;
  end;
  if not RegKeyExists(HKLM, 'SYSTEM\CurrentControlSet\Services\PawnIO') then
  begin
    try
      DownloadTemporaryFile('https://github.com/namazso/PawnIO.Setup/releases/download/2.2.0/PawnIO_setup.exe',
        'PawnIO_setup.exe', '1f519a22e47187f70a1379a48ca604981c4fcf694f4e65b734aaa74a9fba3032', nil);
      DriverInstaller := ExpandConstant('{tmp}\PawnIO_setup.exe');
      ResultCode := -1;
      if not Exec(DriverInstaller, '-install -silent', ExpandConstant('{tmp}'), SW_HIDE, ewWaitUntilTerminated, ResultCode) then
        Result := 'Setup could not start the PawnIO driver installer.'
      else if ResultCode = 3010 then
      begin
        NeedsRestart := True;
        Result := 'Windows needs to restart to finish installing PawnIO. Restart and then run Nori Setup again.';
      end
      else if ResultCode <> 0 then
        Result := 'PawnIO setup returned error ' + IntToStr(ResultCode) + '.';
    except
      Result := 'Setup could not download and verify the PawnIO driver. ' + GetExceptionMessage;
    end;
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
  begin
    if not RunSensorTask('Install') then
    begin
      Log('Automatic sensor task could not be registered. Nori will request elevation when starting the provider.');
      SuppressibleMsgBox('Nori installed. Windows may ask for permission when opening the temperature provider.',
        mbInformation, MB_OK, IDOK);
    end;
  end;
end;
