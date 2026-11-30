@echo off
rem ---------------------------------------------------------------------------
rem  L10N editor launcher
rem  Finds a Python that actually has tkinter (the bundled WorkBuddy python does
rem  not ship tcl/tk), then starts the editor against this repository.
rem ---------------------------------------------------------------------------
setlocal enabledelayedexpansion
cd /d "%~dp0.."

set "PY="
for %%C in (py python) do (
    if not defined PY (
        %%C -c "import tkinter" >nul 2>&1 && set "PY=%%C"
    )
)

if not defined PY (
    for %%P in ("D:\PYTHON3139\python.exe" "%LOCALAPPDATA%\Programs\Python\Python313\python.exe" "%LOCALAPPDATA%\Programs\Python\Python312\python.exe") do (
        if not defined PY if exist %%P (
            %%P -c "import tkinter" >nul 2>&1 && set "PY=%%~fP"
        )
    )
)

if not defined PY (
    echo.
    echo   No Python with tkinter found.
    echo   Install Python 3.10+ from python.org and keep the "tcl/tk and IDLE"
    echo   option checked, then run this file again.
    echo.
    pause
    exit /b 1
)

rem Prefer pythonw so no console window sits behind the editor.
set "PYW="
for %%I in ("%PY%") do (
    if exist "%%~dpIpythonw.exe" set "PYW=%%~dpIpythonw.exe"
)

if defined PYW (
    start "" "%PYW%" "%~dp0l10n_editor.py" %*
) else (
    "%PY%" "%~dp0l10n_editor.py" %*
)
