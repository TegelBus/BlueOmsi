; Inno Setup script for the BlueOmsi installer (per user, no administrator rights).
; The release workflow (.github/workflows/blueomsi.yml) builds it from dist\windows:
;   ISCC /DDistDir=... /DVersion=... /DOutputDir=... /DOutputName=... scripts\windows\blueomsi.iss

#ifndef DistDir
  #define DistDir "..\..\dist\windows"
#endif
#ifndef Version
  #define Version "0.0.0"
#endif
#ifndef OutputDir
  #define OutputDir "..\..\out"
#endif
#ifndef OutputName
  #define OutputName "BlueOmsi-setup"
#endif
#define Icons "..\..\assets\icons\app"

[Setup]
AppName=BlueOmsi
; Kept stable across versions: a newer setup updates the same installation.
AppId={{6C1E2B4A-9F3D-4B7E-A1C5-B10E0A5D2E46}
AppVersion={#Version}
AppVerName=BlueOmsi {#Version}
AppPublisher=TegelBus
AppPublisherURL=https://tegelbus.github.io/BlueOmsi/
AppSupportURL=https://github.com/TegelBus/BlueOmsi/issues
AppUpdatesURL=https://github.com/TegelBus/BlueOmsi/releases/latest
AppCopyright=BlueOmsi, a fork of openOMSI (GNU AGPL v3)
VersionInfoVersion={#Version}
VersionInfoProductName=BlueOmsi
VersionInfoDescription=BlueOmsi Setup
; A folder the player can write to: the launcher updates BlueOmsi in place.
DefaultDirName={userpf}\BlueOmsi
DefaultGroupName=BlueOmsi
DisableProgramGroupPage=yes
DisableDirPage=auto
UsePreviousAppDir=yes
UninstallDisplayName=BlueOmsi
UninstallDisplayIcon={app}\BlueOmsi.exe
SetupIconFile={#Icons}\openomsi.ico
WizardImageFile={#Icons}\blueomsi-wizard.bmp
WizardSmallImageFile={#Icons}\blueomsi-wizard-small.bmp
WizardImageStretch=yes
LicenseFile={#DistDir}\LICENSE
Compression=lzma2/max
SolidCompression=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
CloseApplications=yes
OutputDir={#OutputDir}
OutputBaseFilename={#OutputName}
WizardStyle=modern

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "dutch"; MessagesFile: "compiler:Languages\Dutch.isl"
Name: "german"; MessagesFile: "compiler:Languages\German.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: checkedonce

[Files]
; Everything in the prepared release folder. The updater's state and leftovers stay
; outside the installation log: uninstalling must not remove a player's mods or saves.
Source: "{#DistDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: ".openomsi-files,.openomsi-previous,\.openomsi-update\*,*.old-update,*.bad-update,*.lnk"

[Icons]
Name: "{group}\BlueOmsi"; Filename: "{app}\BlueOmsi.exe"; WorkingDir: "{app}"
Name: "{group}\{cm:UninstallProgram,BlueOmsi}"; Filename: "{uninstallexe}"
Name: "{userdesktop}\BlueOmsi"; Filename: "{app}\BlueOmsi.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\BlueOmsi.exe"; Description: "{cm:LaunchProgram,BlueOmsi}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Files the launcher may have added after the install: the optional NVIDIA DLLs and
; the updater's working files. Player content is deliberately not listed here.
Type: files; Name: "{app}\sl.interposer.dll"
Type: files; Name: "{app}\sl.common.dll"
Type: files; Name: "{app}\sl.dlss.dll"
Type: files; Name: "{app}\nvngx_dlss.dll"
Type: files; Name: "{app}\sl.dlss_g.dll"
Type: files; Name: "{app}\nvngx_dlssg.dll"
Type: files; Name: "{app}\sl.reflex.dll"
Type: files; Name: "{app}\sl.pcl.dll"
Type: files; Name: "{app}\reflex.license.txt"
Type: files; Name: "{app}\nvngx_dlss.license.txt"
Type: files; Name: "{app}\NVIDIA-Streamline-LICENSE.txt"
Type: files; Name: "{app}\NVIDIA-Streamline-NOTICE.txt"
Type: files; Name: "{app}\*.old-update"
Type: files; Name: "{app}\*.bad-update"
Type: files; Name: "{app}\.openomsi-files"
Type: files; Name: "{app}\.openomsi-previous"
Type: filesandordirs; Name: "{app}\.openomsi-update"

[Code]
// Files added by in-app updates are not in Inno's uninstall log. The launcher lists them in
// .openomsi-files; remove them here just as installer.nsi does. Entries with a path separator
// are skipped, so a bad manifest cannot delete anything outside the game folder.
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Manifest: string;
  Names: TArrayOfString;
  I: Integer;
  Name: string;
begin
  if CurUninstallStep <> usUninstall then
    Exit;
  Manifest := ExpandConstant('{app}\.openomsi-files');
  if not FileExists(Manifest) then
    Exit;
  if not LoadStringsFromFile(Manifest, Names) then
    Exit;
  for I := 0 to GetArrayLength(Names) - 1 do
  begin
    Name := Trim(Names[I]);
    if (Name <> '') and (Name <> '.') and (Name <> '..') and
       (Pos('\', Name) = 0) and (Pos('/', Name) = 0) then
      DeleteFile(ExpandConstant('{app}\') + Name);
  end;
end;
