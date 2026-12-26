; Build with: ISCC.exe /DMyAppVersion=3.0.1 tool\windows\installer.iss
#ifndef MyAppVersion
  #define MyAppVersion "0.0.0"
#endif

[Setup]
AppId={{A27D9263-2AE6-4E06-B2C5-CFA9ADFE8B2F}
AppName=DailyCalendar
AppVersion={#MyAppVersion}
AppPublisher=littlebit0
DefaultDirName={autopf}\DailyCalendar
DefaultGroupName=DailyCalendar
UninstallDisplayIcon={app}\DailyCalendar.exe
OutputDir=..\..\dist
OutputBaseFilename=daily-windows-{#MyAppVersion}-setup
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
; The app's deferred updater waits while this exists (app_update_service.dart).
SetupMutex=DailyCalendarSetup,Global\DailyCalendarSetup
RestartApplications=no
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "바탕 화면에 바로가기 만들기"; Flags: unchecked

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; Excludes: "\data\flutter_assets\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\..\build\windows\x64\runner\Release\data\flutter_assets\*"; DestDir: "{app}\data\flutter_assets"; Flags: ignoreversion recursesubdirs createallsubdirs; AfterInstall: RememberAsset

[InstallDelete]
Type: files; Name: "{app}\daily.exe"

[Icons]
Name: "{autoprograms}\DailyCalendar"; Filename: "{app}\DailyCalendar.exe"
Name: "{autodesktop}\DailyCalendar"; Filename: "{app}\DailyCalendar.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\DailyCalendar.exe"; Description: "DailyCalendar 실행"; Flags: nowait postinstall skipifsilent

[Code]
const
  // The app holds this while it runs (windows/runner/app_identity.h).
  AppRunningMutex = 'DailyCalendar.SingleInstance';
  ReparsePoint = $400;

var
  // Every file this version put into data\flutter_assets.
  NewAssets: TStringList;

function InitializeSetup(): Boolean;
begin
  NewAssets := TStringList.Create;
  Result := True;
end;

procedure RememberAsset();
begin
  NewAssets.Add(Lowercase(ExpandConstant(CurrentFilename)));
end;

// The app's own updater starts setup with this switch (app_update_service.dart).
function StartedByAppUpdate(): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if CompareText(ParamStr(I), '/NOCLOSEAPPLICATIONS') = 0 then
      Result := True;
end;

// Runs before any file changes. Only the app's updater, which may not close the
// app, stops here. A manual install must go on: CloseApplications closes the app
// after this point.
function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if StartedByAppUpdate() and CheckForMutexes(AppRunningMutex) then
    Result := 'DailyCalendar가 켜져 있어 업데이트하지 않았어요. 앱을 끈 뒤 다시 시도해 주세요.';
end;

procedure DeleteOldAssets(const Folder: String);
var
  Item: TFindRec;
  Path: String;
begin
  if not FindFirst(Folder + '\*', Item) then
    Exit;
  try
    repeat
      Path := Folder + '\' + Item.Name;
      if (Item.Name = '.') or (Item.Name = '..') or (Item.Attributes and ReparsePoint <> 0) then
        Continue;
      if Item.Attributes and FILE_ATTRIBUTE_DIRECTORY <> 0 then
      begin
        DeleteOldAssets(Path);
        // Fails, as it should, unless the folder is empty now.
        RemoveDir(Path);
      end
      else if NewAssets.IndexOf(Lowercase(Path)) < 0 then
        if DeleteFile(Path) then
          Log('Deleted a file of an older version: ' + Path)
        else
          Log('Could not delete a file of an older version: ' + Path);
    until not FindNext(Item);
  finally
    FindClose(Item);
  end;
end;

// Files are only added and replaced above, so what an older version left behind
// goes last, once every new file is in place. A failure here changes nothing for
// the new version.
procedure CurStepChanged(CurStep: TSetupStep);
begin
  if (CurStep = ssPostInstall) and (NewAssets.Count > 0) then
    try
      DeleteOldAssets(ExpandConstant('{app}\data\flutter_assets'));
    except
      Log('Could not finish deleting old files: ' + GetExceptionMessage);
    end;
end;
