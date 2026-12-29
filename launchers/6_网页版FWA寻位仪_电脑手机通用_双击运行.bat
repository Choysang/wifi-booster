@echo off
chcp 65001 >nul
where py >nul 2>&1
if %errorlevel%==0 (
    py -3 "%~dp0..\scripts\fwa_web_finder.py"
) else (
    python "%~dp0..\scripts\fwa_web_finder.py"
)
pause
