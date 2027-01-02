; The Windows installer, built by tools/export_windows.sh:
;   makensis -DSOURCE="<folder of the program>" -DOUT=<setup.exe> -DVERSION=0.1.8 -DARCH=x64|arm64 installer.nsi
; For one user, without administrator rights, into %LOCALAPPDATA%\Programs\Table Imp. The app replaces its own files when it
; updates itself (core/app_update.gd); worlds and settings lie elsewhere and stay when the app is removed.
Unicode true
SetCompressor /SOLID lzma
RequestExecutionLevel user
ManifestDPIAware true

!include "MUI2.nsh"
!include "x64.nsh"
!include "WinVer.nsh"
!include "FileFunc.nsh"
!include "LogicLib.nsh"

!define APP "Table Imp"
!define EXE "Table Imp.exe"
!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\Table Imp"

Name "${APP}"
OutFile "${OUT}"
InstallDir "$LOCALAPPDATA\Programs\Table Imp"
InstallDirRegKey HKCU "${KEY}" "InstallLocation"
BrandingText "${APP} ${VERSION}"
VIProductVersion "${VERSION}.0"
VIAddVersionKey "ProductName" "${APP}"
VIAddVersionKey "FileDescription" "${APP} Setup"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" "github.com/Ga-Re/Table-Imp"

!define MUI_ICON "..\..\assets\app\icon.ico"
!define MUI_UNICON "..\..\assets\app\icon.ico"
!define MUI_ABORTWARNING
!define MUI_COMPONENTSPAGE_NODESC
!define MUI_FINISHPAGE_RUN "$INSTDIR\${EXE}"

!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "German"

LangString TXT_DESKTOP ${LANG_ENGLISH} "Shortcut on the desktop"
LangString TXT_DESKTOP ${LANG_GERMAN} "Verknüpfung auf dem Desktop"
LangString TXT_OLD ${LANG_ENGLISH} "${APP} needs Windows 10 or 11 (64 bit)."
LangString TXT_OLD ${LANG_GERMAN} "${APP} braucht Windows 10 oder 11 (64 Bit)."
LangString TXT_ARM ${LANG_ENGLISH} "This version is for computers with an ARM processor. Please download the x64 version."
LangString TXT_ARM ${LANG_GERMAN} "Diese Version ist für Computer mit ARM-Prozessor. Bitte lade die x64-Version herunter."
LangString TXT_X64 ${LANG_ENGLISH} "This computer has an ARM processor. The ARM64 version runs faster on it. Install the x64 version anyway?"
LangString TXT_X64 ${LANG_GERMAN} "Dieser Computer hat einen ARM-Prozessor. Darauf läuft die ARM64-Version schneller. Trotzdem die x64-Version installieren?"
LangString TXT_RUNS ${LANG_ENGLISH} "${APP} is running. Please close it, then continue."
LangString TXT_RUNS ${LANG_GERMAN} "${APP} läuft noch. Bitte beende die App, dann geht es weiter."
LangString TXT_KEPT ${LANG_ENGLISH} "${APP} was removed. Your worlds (the workspace folder) and your settings are still there."
LangString TXT_KEPT ${LANG_GERMAN} "${APP} wurde entfernt. Deine Welten (der Arbeitsordner) und deine Einstellungen sind noch da."

Function .onInit
  ${IfNot} ${AtLeastWin10}
  ${OrIfNot} ${RunningX64}
    MessageBox MB_ICONSTOP|MB_OK "$(TXT_OLD)" /SD IDOK
    Abort
  ${EndIf}
  !if "${ARCH}" == "arm64"
    ${IfNot} ${IsNativeARM64}
      MessageBox MB_ICONSTOP|MB_OK "$(TXT_ARM)" /SD IDOK
      Abort
    ${EndIf}
  !else
    ${If} ${IsNativeARM64}
      MessageBox MB_ICONQUESTION|MB_YESNO "$(TXT_X64)" /SD IDYES IDYES go
      Abort
      go:
    ${EndIf}
  !endif
FunctionEnd

; A running program cannot be replaced: wait until it is closed. Silent: give up.
!macro WAIT_CLOSED un
Function ${un}WaitClosed
  again:
  ${If} ${FileExists} "$INSTDIR\${EXE}"
    ClearErrors
    FileOpen $0 "$INSTDIR\${EXE}" a
    ${If} ${Errors}
      MessageBox MB_ICONEXCLAMATION|MB_RETRYCANCEL "$(TXT_RUNS)" /SD IDCANCEL IDRETRY again
      SetErrorLevel 2
      Quit
    ${EndIf}
    FileClose $0
  ${EndIf}
FunctionEnd
!macroend
!insertmacro WAIT_CLOSED ""
!insertmacro WAIT_CLOSED "un."

Section "${APP}" SEC_APP
  SectionIn RO
  Call WaitClosed
  SetOutPath "$INSTDIR"
  File /r "${SOURCE}\*.*"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\${APP}.lnk" "$INSTDIR\${EXE}"
  WriteRegStr HKCU "${KEY}" "DisplayName" "${APP}"
  WriteRegStr HKCU "${KEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${KEY}" "DisplayIcon" "$INSTDIR\${EXE}"
  WriteRegStr HKCU "${KEY}" "Publisher" "Table Imp"
  WriteRegStr HKCU "${KEY}" "URLInfoAbout" "https://github.com/Ga-Re/Table-Imp"
  WriteRegStr HKCU "${KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "${KEY}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKCU "${KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${KEY}" "NoRepair" 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKCU "${KEY}" "EstimatedSize" "$0"
SectionEnd

Section /o "$(TXT_DESKTOP)" SEC_DESKTOP
  CreateShortcut "$DESKTOP\${APP}.lnk" "$INSTDIR\${EXE}"
SectionEnd

; Only what belongs to the app: whoever chose a folder with other files in it keeps them.
Section "Uninstall"
  Call un.WaitClosed
  Delete "$INSTDIR\${EXE}"
  Delete "$INSTDIR\Table Imp.pck"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir /r "$INSTDIR\.table-imp-update"
  RMDir /r "$INSTDIR\.table-imp-old"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\${APP}.lnk"
  Delete "$DESKTOP\${APP}.lnk"
  DeleteRegKey HKCU "${KEY}"
  MessageBox MB_ICONINFORMATION|MB_OK "$(TXT_KEPT)" /SD IDOK
SectionEnd
