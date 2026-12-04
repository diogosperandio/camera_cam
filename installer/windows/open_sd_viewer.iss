; Instalador do OpenSD Viewer para Windows (Inno Setup 6.3 ou superior).
; Gerado por tool/build_windows_installer.ps1; não compile à mão sem os /D abaixo:
;   /DAppVersion=1.2.3  /DSourceDir=<bundle Release>  /DRepoRoot=<raiz do repositório>
;   /DOutputDir=<pasta de saída>  /DOutputBaseFilename=<nome sem .exe>
;
; Instala por usuário (%LOCALAPPDATA%\Programs\OpenSD Viewer), sem pedir administrador.
; A pasta precisa aceitar escrita para a atualização automática do app funcionar,
; por isso a instalação em "Arquivos de Programas" não é oferecida.

#ifndef AppVersion
  #error Informe /DAppVersion=X.Y.Z
#endif
#ifndef SourceDir
  #error Informe /DSourceDir=<pasta do build Release>
#endif
#ifndef RepoRoot
  #error Informe /DRepoRoot=<raiz do repositório>
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif
#ifndef OutputBaseFilename
  #define OutputBaseFilename "open_sd_viewer-setup"
#endif

#define AppName "OpenSD Viewer"
#define AppExe "open_sd_viewer.exe"
#define AppPublisher "Diogo Sperandio"
#define AppUrl "https://github.com/diogosperandio/camera_cam"

[Setup]
; Não altere o AppId: é ele que faz uma versão nova substituir a anterior.
AppId={{31470A28-93B5-458E-BF23-BF8AEB71D564}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppUrl}
AppSupportURL={#AppUrl}/issues
AppUpdatesURL={#AppUrl}/releases
VersionInfoVersion={#AppVersion}
VersionInfoCompany={#AppPublisher}
VersionInfoProductName={#AppName}
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBaseFilename}
SetupIconFile={#RepoRoot}\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "brazilianportuguese"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; Inclui portable.txt e o auxiliar de atualização, que já estão no bundle.
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; A atualização automática troca arquivos sem passar pelo instalador; remove a pasta inteira.
Type: filesandordirs; Name: "{app}"
