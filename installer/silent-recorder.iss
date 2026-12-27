; Silent Recorder setup program (Inno Setup).
; The VB-CABLE driver is NOT bundled here. When the user ticks the optional
; box on the "Ready to Install" page, the setup program runs sr-engine.exe
; with --install-driver, which downloads the official zip from vb-audio.com in the
; background, unpacks it, and starts the vendor setup (admin prompt included).

#define MyAppName "Silent Recorder"
#define MyAppExe "silent_recorder_ui.exe"
#define MyAppVersion "0.2.2"

[Setup]
AppId={{8F3A2C41-6D5E-4B92-A7C1-3E9D0F5B2746}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
; Show 0.2.2 in the setup file's Windows version information (FileVersion previously empty).
VersionInfoVersion=0.2.2.0
AppPublisher=Silent Recorder
DefaultDirName={autopf}\SilentRecorder
DefaultGroupName=Silent Recorder
DisableProgramGroupPage=yes
InfoBeforeFile=license-notice.txt
OutputDir=..\dist
OutputBaseFilename=SilentRecorder-Setup
Compression=lzma
SolidCompression=yes
WizardStyle=modern
SetupIconFile=..\flutter_app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExe}
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "installdriver"; Description: "Install the VB-CABLE virtual audio driver (optional, downloaded from vb-audio.com during setup). Recommended: without it, mute comes from the cable mode instead of the system output."; GroupDescription: "Optional dependency:"; Flags: unchecked

[Files]
; Flutter UI (current release in dist\flutter) + Rust engine + ffmpeg.
; The whole dist\flutter tree is copied as-is, so the installed app is
; byte-identical to the release folder that was tested.
Source: "..\dist\flutter\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Silent Recorder"; Filename: "{app}\{#MyAppExe}"
Name: "{group}\Uninstall Silent Recorder"; Filename: "{uninstallexe}"

[Run]
; Optional dependency: download and install VB-CABLE after the app itself.
; sr-engine.exe --install-driver does the work and prints the result.
Filename: "{app}\sr-engine.exe"; Parameters: "--install-driver"; Description: "Download and install the VB-CABLE virtual audio driver"; Flags: postinstall waituntilterminated; Tasks: installdriver

[UninstallRun]
; Leave the VB-CABLE driver in place on uninstall: other apps may use it too.
; Ask the engine to remove the saved settings (the script itself uses no
; per-user folder constant, because the uninstaller runs elevated).
Filename: "{app}\sr-engine.exe"; Parameters: "--remove-settings"; Flags: runhidden; RunOnceId: "RemoveSettings"
