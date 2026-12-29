; The small file people download. It brings the whole app (about 108 MB) and installs it.
Unicode true
!include LogicLib.nsh
!addplugindir /x86-unicode "${PLUG}"
!define FROM "https://github.com/aggarwal97kajal-lab/baatly/releases/download/desktop/BAATLY-Installer.exe"
Name "BAATLY"
Caption "Installing BAATLY"
BrandingText " "
OutFile "dist\BAATLY-Setup.exe"
Icon "art\icon.ico"
SetCompressor /SOLID lzma
RequestExecutionLevel user
ManifestDPIAware true
AutoCloseWindow true
ShowInstDetails nevershow
XPStyle on
VIProductVersion "${VERSION}.0"
VIAddVersionKey "ProductName" "BAATLY"
VIAddVersionKey "CompanyName" "BAATLY"
VIAddVersionKey "FileDescription" "BAATLY Installer"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" "BAATLY"
Page instfiles

Function .onInit
  ; Opened twice by an impatient hand: one is enough.
  System::Call 'kernel32::CreateMutex(p 0, i 0, t "BaatlySetup") p .r1 ?e'
  Pop $R0
  ${If} $R0 = 183
    Abort
  ${EndIf}
FunctionEnd

Section
  InitPluginsDir
again:
  DetailPrint "Downloading BAATLY..."
  inetc::get /RESUME "The internet connection was lost. Try again?" "${FROM}" "$PLUGINSDIR\BAATLY-Installer.exe" /END
  Pop $0
  ${If} $0 == "Cancelled"
    Quit
  ${EndIf}
  ${If} $0 != "OK"
    MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "BAATLY couldn't be downloaded. Check your internet and try again.$\r$\n$\r$\n($0)" /SD IDCANCEL IDRETRY again
    SetErrorLevel 2
    Quit
  ${EndIf}
  DetailPrint "Installing BAATLY..."
  SetDetailsPrint none
  ExecWait '"$PLUGINSDIR\BAATLY-Installer.exe" /S --force-run' $1
  ${If} $1 <> 0
    MessageBox MB_OK|MB_ICONEXCLAMATION "BAATLY couldn't be installed. Restart your computer and try again." /SD IDOK
    SetErrorLevel 3
    Quit
  ${EndIf}
SectionEnd
