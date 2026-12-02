@echo off
rem Scheduled-run entry point: appends one reading to data\users_in.csv, then rebuilds chart.html
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Get-UsersIn.ps1" -CsvPath "%~dp0data\users_in.csv" -MaxJitterSeconds 30 %*
set RC=%ERRORLEVEL%
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Build-Chart.ps1"
exit /b %RC%
