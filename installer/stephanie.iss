; Instalador da Stephanie (Inno Setup 6).
; Gerado por tools\release.ps1:  ISCC /DAppVersion=1.1.0 installer\stephanie.iss
;
; Instala só para o usuário atual (sem pedir administrador), em
; %LOCALAPPDATA%\Programs\Stephanie, com atalho no menu Iniciar,
; desinstalador e a opção de iniciar com o Windows.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
AppId={{7B3E2F1A-5C4D-4E8B-9A6F-2D1C0B9E8A71}
AppName=Stephanie
AppVersion={#AppVersion}
AppVerName=Stephanie {#AppVersion}
AppPublisher=Tech Lab Development
AppPublisherURL=https://github.com/VitorFreire0806/stephanie
AppSupportURL=https://github.com/VitorFreire0806/stephanie/issues
AppUpdatesURL=https://github.com/VitorFreire0806/stephanie/releases
DefaultDirName={localappdata}\Programs\Stephanie
DefaultGroupName=Stephanie
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=..\dist
OutputBaseFilename=Stephanie-Setup-x64
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\stephanie.exe
UninstallDisplayName=Stephanie
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Fecha a Stephanie aberta (inclusive na bandeja) antes de atualizar.
AppMutex=TechLab.Stephanie.Instance
CloseApplications=yes
RestartApplications=no
LicenseFile=..\LICENSE

[Languages]
Name: "ptbr"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"
Name: "pt"; MessagesFile: "compiler:Languages\Portuguese.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Criar atalho na área de trabalho"; Flags: unchecked
Name: "autostart"; Description: "Iniciar a Stephanie com o Windows (fica na bandeja)"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Stephanie"; Filename: "{app}\stephanie.exe"
Name: "{group}\Desinstalar a Stephanie"; Filename: "{uninstallexe}"
Name: "{userdesktop}\Stephanie"; Filename: "{app}\stephanie.exe"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "Stephanie"; ValueData: """{app}\stephanie.exe"" --hidden"; Flags: uninsdeletevalue; Tasks: autostart

[Run]
Filename: "{app}\stephanie.exe"; Description: "Abrir a Stephanie agora"; Flags: nowait postinstall skipifsilent


[UninstallDelete]
; As configurações, conversas e modelos baixados ficam em %APPDATA%\TechLab\Stephanie
; (não são apagados: reinstalar mantém tudo).
Type: dirifempty; Name: "{app}"

[Code]
// A Stephanie pode estar aberta na bandeja: fecha antes de desinstalar
// (senão a desinstalação silenciosa desiste por causa do AppMutex).
function InitializeUninstall(): Boolean;
var
  ResultCode: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/IM stephanie.exe /F', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Sleep(800);
  Result := True;
end;