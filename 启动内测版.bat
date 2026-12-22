@echo off
chcp 65001 >nul
setlocal
set "PORT=8765"
set "URL=http://127.0.0.1:%PORT%/prototype.html?demo=1"

netstat -ano | findstr ":%PORT% " >nul
if errorlevel 1 (
  wscript "%~dp0start-server.vbs"
  timeout /t 2 >nul
)

set "EDGE=C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
if not exist "%EDGE%" set "EDGE=C:\Program Files\Microsoft\Edge\Application\msedge.exe"
start "" "%EDGE%" --app="%URL%" --window-size=440,920

endlocal
