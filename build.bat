@echo off
setlocal

cd /d "%~dp0"

set "QT_DIR=D:\qt\6.11.0\msvc2022_64"
set "PATH=%QT_DIR%\bin;%PATH%"

set "VCVARS="
for %%E in (Community Professional Enterprise BuildTools) do (
    if not defined VCVARS if exist "C:\Program Files\Microsoft Visual Studio\2022\%%E\VC\Auxiliary\Build\vcvars64.bat" set "VCVARS=C:\Program Files\Microsoft Visual Studio\2022\%%E\VC\Auxiliary\Build\vcvars64.bat"
)
if defined VCVARS call "%VCVARS%" >nul
if not exist "build\CMakeCache.txt" (
    cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
    if errorlevel 1 goto :fail
)

cmake --build build --config Release
if errorlevel 1 goto :fail

if "%~1"=="--dev" goto :dev

for /f %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd_HH-mm-ss"') do set "STAMP=%%i"

set "OUT_DIR=deploy\%STAMP%"
mkdir "%OUT_DIR%"
copy /y "build\GHD_Launcher.exe" "%OUT_DIR%\" >nul
if errorlevel 1 goto :fail

if exist "games.db" copy /y "games.db" "%OUT_DIR%\" >nul

pushd "%OUT_DIR%"
windeployqt GHD_Launcher.exe --qmldir "%~dp0ui"
if errorlevel 1 (
    popd
    goto :fail
)
popd

echo.
echo Build and packaging finished.
echo Release executable: %~dp0%OUT_DIR%\GHD_Launcher.exe

start "" /D "%OUT_DIR%" "%OUT_DIR%\GHD_Launcher.exe"
exit /b 0

:dev
if exist "games.db" copy /y "games.db" "build\" >nul
start "" /D "build" "build\GHD_Launcher.exe"
exit /b 0

:fail
echo.
echo Build failed.
exit /b 1