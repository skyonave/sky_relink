Unicode True
!include "MUI2.nsh"
!include "x64.nsh"
!include "FileFunc.nsh"
!include "nsDialogs.nsh"
!include "LogicLib.nsh"

!define UninstallKey "Software\Microsoft\Windows\CurrentVersion\Uninstall\SkyRelink"
!ifdef FIXTURE_ROOT
  RequestExecutionLevel user
  !define InstallRoot "${FIXTURE_ROOT}\Program Files"
  !define StartMenu "${FIXTURE_ROOT}\StartMenu"
  !define FixtureArgs '-FixtureRoot "${FIXTURE_ROOT}"'
!else
  RequestExecutionLevel admin
  !define InstallRoot "$PROGRAMFILES64"
  !define StartMenu "$SMPROGRAMS"
  !define FixtureArgs ""
!endif

Name "Sky Relink"
Caption "Sky Relink ${VERSION}"
OutFile "${OUTPUT}"
InstallDir "${InstallRoot}\Sky Relink"
SetCompressor /SOLID lzma
ShowInstDetails nevershow
ShowUninstDetails nevershow
SetOverwrite on

Var CleanCache
Var CleanData
Var CacheBox
Var DataBox

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
UninstPage custom un.OptionsCreate un.OptionsLeave
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "Russian"

!macro SetDefaults
  StrCpy $INSTDIR "${InstallRoot}\Sky Relink"
  SetShellVarContext all
  SetRegView 64
!macroend

Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP "Для Sky Relink требуется 64-битная Windows."
    Abort
  ${EndIf}
  !insertmacro SetDefaults
FunctionEnd

Function un.onInit
  !insertmacro SetDefaults
  StrCpy $CleanCache 1
  StrCpy $CleanData 1
  ${GetParameters} $0
  ClearErrors
  ${GetOptions} $0 "/KEEPCACHE" $1
  ${IfNot} ${Errors}
    StrCpy $CleanCache 0
  ${EndIf}
  ClearErrors
  ${GetOptions} $0 "/KEEPDATA" $1
  ${IfNot} ${Errors}
    StrCpy $CleanData 0
  ${EndIf}
FunctionEnd

Function un.OptionsCreate
  !insertmacro MUI_HEADER_TEXT "Данные Sky Relink" "Выберите, что удалить вместе с программой."
  nsDialogs::Create 1018
  Pop $0
  ${If} $0 == error
    Abort
  ${EndIf}
  ${NSD_CreateCheckbox} 0 10u 100% 13u "Очистить кэш"
  Pop $CacheBox
  ${NSD_SetState} $CacheBox $CleanCache
  ${NSD_CreateCheckbox} 0 31u 100% 13u "Удалить профили, правила и настройки"
  Pop $DataBox
  ${NSD_SetState} $DataBox $CleanData
  nsDialogs::Show
FunctionEnd

Function un.OptionsLeave
  ${NSD_GetState} $CacheBox $CleanCache
  ${NSD_GetState} $DataBox $CleanData
FunctionEnd

!macro Maintenance OP
  InitPluginsDir
  SetOutPath "$PLUGINSDIR"
  File "/oname=relink-maintenance.ps1" "${__FILEDIR__}\relink-maintenance.ps1"
  nsExec::ExecToStack /TIMEOUT=40000 '"$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PLUGINSDIR\relink-maintenance.ps1" -Operation ${OP} -CleanCache $CleanCache -CleanData $CleanData ${FixtureArgs}'
  Pop $0
  Pop $1
  ${If} $0 != 0
    SetErrorLevel 1
    MessageBox MB_ICONSTOP "Не удалось завершить операцию Sky Relink. Закройте Relink через трей и повторите.$\r$\n$1" /SD IDOK
    Abort
  ${EndIf}
!macroend

Section "Sky Relink"
  StrCpy $CleanCache 1
  StrCpy $CleanData 1
  !insertmacro Maintenance PrepareInstall
  SetOutPath "$INSTDIR"
  File "${PAYLOAD}\sky_relink.exe"
  File "${PAYLOAD}\relink_awg_worker.exe"
  File "${PAYLOAD}\flutter_windows.dll"
  SetOutPath "$INSTDIR\data"
  File /r "${PAYLOAD}\data\*"
  SetOutPath "$INSTDIR\engines"
  File /r "${PAYLOAD}\engines\*"
  SetOutPath "$INSTDIR"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateDirectory "${StartMenu}"
  CreateShortcut "${StartMenu}\Sky Relink.lnk" "$INSTDIR\sky_relink.exe"
!ifndef FIXTURE_ROOT
  WriteRegStr HKLM "${UninstallKey}" "DisplayName" "Sky Relink"
  WriteRegStr HKLM "${UninstallKey}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKLM "${UninstallKey}" "DisplayIcon" "$INSTDIR\sky_relink.exe"
  WriteRegStr HKLM "${UninstallKey}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKLM "${UninstallKey}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKLM "${UninstallKey}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKLM "${UninstallKey}" "NoModify" 1
  WriteRegDWORD HKLM "${UninstallKey}" "NoRepair" 1
!endif
SectionEnd

Section "Uninstall"
  !insertmacro Maintenance Remove
  Delete "${StartMenu}\Sky Relink.lnk"
!ifndef FIXTURE_ROOT
  DeleteRegKey HKLM "${UninstallKey}"
!endif
SectionEnd
