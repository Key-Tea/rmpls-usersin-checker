@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Get-UsersIn.ps1" %*
exit /b %ERRORLEVEL%
