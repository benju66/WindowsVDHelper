@echo off
rem Starts a Windows Sandbox for Claude on its own virtual desktop (see Documentation\ClaudeSandbox.md)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Scripts\claude-sandbox.ps1" %*
echo.
pause
