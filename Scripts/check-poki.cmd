@echo off
setlocal
pushd "%~dp0" || exit /b 1
if "%~1"=="" (
    python -X utf8 "%~dp0check_poki.py"
) else (
    python -X utf8 "%~dp0check_poki.py" --source "%~f1"
)
set "rc=%ERRORLEVEL%"
popd
if not "%rc%"=="0" echo No new report was confirmed. Check the error above.
pause
exit /b %rc%
