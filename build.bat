@echo off
setlocal

cd /d "%~dp0"

set "QT_DIR=D:\qt\6.11.0\msvc2022_64"
set "PATH=%QT_DIR%\bin;%PATH%"

rem --- Mode selection ---
rem   (no flag) : Release build into build\, then package + run
rem   --dev     : Release build into build\, run from build\ (no packaging)
rem   --debug   : Debug build into build-debug\, run with output captured to a log
set "BUILD_TYPE=Release"
set "BUILD_DIR=build"
set "MODE=release"

if /i "%~1"=="--debug" (
    set "BUILD_TYPE=Debug"
    set "BUILD_DIR=build-debug"
    set "MODE=debug"
)
if /i "%~1"=="--dev" set "MODE=dev"

set "VCVARS="
for %%E in (Community Professional Enterprise BuildTools) do (
    if not defined VCVARS if exist "C:\Program Files\Microsoft Visual Studio\2022\%%E\VC\Auxiliary\Build\vcvars64.bat" set "VCVARS=C:\Program Files\Microsoft Visual Studio\2022\%%E\VC\Auxiliary\Build\vcvars64.bat"
)
if defined VCVARS call "%VCVARS%" >nul

rem Debug builds are console apps so runtime/QML errors reach stderr (and the
rem --debug log). Release/dev stay GUI apps. The flag is only applied at
rem configure time, so in debug mode always reconfigure: build-debug may already
rem have a cache from before this option existed.
set "CMAKE_EXTRA_CFG="
if /i "%MODE%"=="debug" set "CMAKE_EXTRA_CFG=-DGHD_CONSOLE_APP=ON"

if not exist "%BUILD_DIR%\CMakeCache.txt" goto :configure
if /i "%MODE%"=="debug" goto :configure
goto :after_configure

:configure
cmake -S . -B "%BUILD_DIR%" -G Ninja -DCMAKE_BUILD_TYPE=%BUILD_TYPE% %CMAKE_EXTRA_CFG%
if errorlevel 1 goto :fail

:after_configure

cmake --build "%BUILD_DIR%" --config %BUILD_TYPE%
if errorlevel 1 goto :fail

if "%MODE%"=="dev" goto :dev
if "%MODE%"=="debug" goto :debug

for /f %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd_HH-mm-ss"') do set "STAMP=%%i"

set "OUT_DIR=deploy\%STAMP%"
mkdir "%OUT_DIR%"
copy /y "%BUILD_DIR%\GHD_Launcher.exe" "%OUT_DIR%\" >nul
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
if exist "games.db" copy /y "games.db" "%BUILD_DIR%\" >nul
start "" /D "%BUILD_DIR%" "%BUILD_DIR%\GHD_Launcher.exe"
exit /b 0

:debug
if exist "games.db" copy /y "games.db" "%BUILD_DIR%\" >nul
echo.
echo [debug] Running Debug build from %BUILD_DIR%
echo [debug] App output is captured to %BUILD_DIR%\run_err.log and run_out.log
echo [debug] The script waits until the app exits, then prints the captured output.
echo.
powershell -NoProfile -Command "$p = Start-Process -FilePath '%~dp0%BUILD_DIR%\GHD_Launcher.exe' -WorkingDirectory '%~dp0%BUILD_DIR%' -RedirectStandardOutput '%~dp0%BUILD_DIR%\run_out.log' -RedirectStandardError '%~dp0%BUILD_DIR%\run_err.log' -Wait -PassThru; Write-Host ('[debug] App exited with code ' + $p.ExitCode)"
echo.
echo [debug] ---- captured stderr ----
type "%BUILD_DIR%\run_err.log" 2>nul
echo.
echo [debug] ---- captured stdout ----
type "%BUILD_DIR%\run_out.log" 2>nul
echo.
exit /b 0

:fail
echo.
echo Build failed.
exit /b 1