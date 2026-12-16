; Sessiya monitori - Windows installer (Inno Setup 6)
; Qo'lda emas, installer\build_installer.ps1 orqali yig'iladi: u versiyani va VC++ fayllarini beradi.

#define AppName "Sessiya Monitori"
#ifndef AppVersion
  #error AppVersion berilmagan: installer\build_installer.ps1 dan foydalaning
#endif
#define AppPublisher "Gulomjon Sulaymonov"
#define AppURL "https://github.com/Alfraganus/claude-session-monitor"
#define AppExe "session_monitor.exe"
#define SrcDir "..\build\windows\x64\runner\Release"

[Setup]
; AppId o'zgarmasin: yangilanish eski versiyani shu orqali topadi.
AppId={{7C0B6C1E-52C5-4E0B-9B7C-3B0D9E5A41F2}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}/issues
AppUpdatesURL={#AppURL}/releases
DefaultDirName={localappdata}\Programs\{#AppName}
DisableProgramGroupPage=yes
DisableDirPage=auto
; Administrator huquqi so'ralmaydi, aks holda fonda yangilanib bo'lmaydi.
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir=Output
OutputBaseFilename=SessiyaMonitori-Setup-{#AppVersion}-x64
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
WizardStyle=modern
Compression=lzma2/ultra64
SolidCompression=yes
CloseApplications=yes
RestartApplications=no
SetupMutex=uz.alfraganus.session_monitor.setup
VersionInfoVersion={#AppVersion}
VersionInfoProductName={#AppName}
VersionInfoDescription={#AppName} Setup

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SrcDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; MSVC runtime: Visual C++ o'rnatilmagan kompyuterda ham ilova ochilsin.
Source: "vcruntime\*.dll"; DestDir: "{app}"; Flags: ignoreversion
; AI qismi (..\..\ai, PyInstaller bilan yig'ilgan)
Source: "..\..\ai\dist\session_ai\*"; DestDir: "{app}\session_ai"; Flags: ignoreversion recursesubdirs createallsubdirs

[InstallDelete]
; Eski versiyaning kutubxonalari yangisiga aralashmasin
Type: filesandordirs; Name: "{app}\session_ai"

[UninstallDelete]
; Qidiruv indeksida suhbatlar matni bor, ilova bilan birga o'chadi
Type: files; Name: "{%USERPROFILE}\.claude-session-monitor-index.db*"

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
; Ilova ichidan yangilanganda qayta ochiladi.
Filename: "{app}\{#AppExe}"; Flags: nowait; Check: RelaunchRequested

[Code]
function RelaunchRequested: Boolean;
begin
  Result := ExpandConstant('{param:RELAUNCH|0}') = '1';
end;
