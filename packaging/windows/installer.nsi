Unicode True
RequestExecutionLevel user
Name "Sky Relink"
Icon "${ICON}"
OutFile "${OUTPUT}"
SetCompress off
AutoCloseWindow true

Section
  InitPluginsDir
  SetOutPath "$PLUGINSDIR"
  File "/oname=SkyRelink.msi" "${MSI}"
  StrCpy $0 ""
  IfSilent 0 +2
  StrCpy $0 "/qn"
  ExecWait '"$SYSDIR\msiexec.exe" /i "$PLUGINSDIR\SkyRelink.msi" /norestart $0' $1
  IfErrors 0 +2
  StrCpy $1 1603
  SetErrorLevel $1
SectionEnd
