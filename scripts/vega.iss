; Compile with Inno Setup 6.3+ via release.py. Only install the staged runtime.
; ISCC.exe may have a zero PE FileVersion. Check the running compiler instead.
#if VER < EncodeVer(6,3,0)
  #error Inno Setup 6.3 or newer required
#endif

[Setup]
AppId=local.vega.cockpit
AppName=VEGA
AppVersion={#Version}
VersionInfoVersion={#Version}
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\VEGA
DisableProgramGroupPage=yes
OutputBaseFilename=VEGA-{#Version}-Windows-x64-Setup
UninstallDisplayIcon={app}\cockpit.exe
Compression=lzma2
SolidCompression=yes

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\VEGA"; Filename: "{app}\cockpit.exe"
