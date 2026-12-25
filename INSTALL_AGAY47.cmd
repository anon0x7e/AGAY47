@echo off
setlocal
set "ROOT=%LOCALAPPDATA%\VODKA"
set "MODS=%ROOT%\mods"
set "DEST=%MODS%\scripts\AGAY47"
echo AGAY47 v0.9.3 PUBLIC BETA TEST
echo Close the game and Vodka fully before continuing.
echo IMPORTANT: Use matching ViceHook AND ViceLua 0.31.0 or newer.
pause
if not exist "%MODS%\ViceHook.dll" (
 echo ViceHook.dll not found. Check your mods path.
 pause
 exit /b 1
)
if not exist "%MODS%\ViceLua.asi" (
 echo ViceLua.asi not found. Install the matching ViceHook 0.31.0+ Lua plugin.
 pause
 exit /b 1
)
if not exist "%~dp0scripts\AGAY47\main.lua" (
 echo Extract the entire archive first.
 pause
 exit /b 1
)
if exist "%MODS%\scripts\CAT47\main.lua" (
 echo Old CAT47 detected. Move its folder outside mods before installing AGAY47.
 pause
 exit /b 1
)
if not exist "%DEST%\main.lua" goto install
set "BACKUP=%ROOT%\AGAY47-backup-%RANDOM%-%RANDOM%"
if exist "%BACKUP%" (
 echo Backup already exists. Nothing changed.
 pause
 exit /b 1
)
xcopy "%DEST%\*" "%BACKUP%\" /E /I /Y /Q
if errorlevel 1 (
 echo Backup failed. No update performed.
 pause
 exit /b 1
)
echo Backup saved at "%BACKUP%"
:install
xcopy "%~dp0scripts\AGAY47\*" "%DEST%\" /E /I /Y /Q
if errorlevel 1 (
 echo Copy failed. Inspect the destination before retrying.
 pause
 exit /b 1
)
echo AGAY47 v0.9.3 installed. Equip the standard KZ-59.
echo Press Page Up and wait for AGAY47 READY; aim and hold fire.
pause
