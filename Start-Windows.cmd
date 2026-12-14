@echo off
setlocal
cd /d "%~dp0"
where py >nul 2>&1
if errorlevel 1 (
  python -I -B clashkit.py
) else (
  py -3 -I -B clashkit.py
)
pause
