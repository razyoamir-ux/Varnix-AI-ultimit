#define MyAppName "Varnix AI"
#define MyAppVersion "2.1.0"
#define MyAppPublisher "Varnix"
#define MyAppExeName "varnix_ai.exe"

[Setup]
AppId={{7E8A6B4C-19F5-4A38-91E2-6C0A2B0D21F7}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\Varnix AI
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
OutputDir=..\..\dist
OutputBaseFilename=Varnix-AI-Setup-2.1.0
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\{#MyAppExeName}

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Varnix AI"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\Varnix AI"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "ساخت میانبر روی دسکتاپ"; GroupDescription: "میانبرها:"

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "اجرای Varnix AI"; Flags: nowait postinstall skipifsilent
