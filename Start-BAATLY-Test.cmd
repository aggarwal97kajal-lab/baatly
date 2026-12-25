@echo off
cd /d "%~dp0"
node tooling\start-web-test.mjs
if errorlevel 1 pause
