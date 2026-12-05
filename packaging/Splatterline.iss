; Inno Setup script for Splatterline. Built by tools\package_windows_release.ps1
; which passes /DAppVersion=... and /DSourceDir=<dist\portable_x64>.

#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\dist\portable_x64"
#endif

[Setup]
AppId={{6A0D1C43-5B7E-4B8F-9C1E-3F2A7D5E8B10}
AppName=Splatterline
AppVersion={#AppVersion}
AppPublisher=Splatterline
DefaultDirName={autopf}\Splatterline
DefaultGroupName=Splatterline
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequiredOverridesAllowed=dialog
OutputBaseFilename=Splatterline-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\Splatterline.exe

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Splatterline"; Filename: "{app}\Splatterline.exe"
Name: "{autodesktop}\Splatterline"; Filename: "{app}\Splatterline.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Splatterline.exe"; Description: "{cm:LaunchProgram,Splatterline}"; Flags: nowait postinstall skipifsilent
