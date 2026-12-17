@echo off
title EmpathOS security demo
cd /d "%~dp0"
set PY=..\api\.venv\Scripts\python.exe

curl -s -m 5 http://127.0.0.1:8000/health >nul || (echo The backend is not running. Start it first ^(see README.md, step 1^). & pause & exit /b 1)
curl -s -m 5 -o nul http://localhost:5173 || echo Note: the portal is not running. Start it for the browser attacks ^(README.md, step 1^).

echo Setting up the demo users...
%PY% demo.py reset || (echo That did not work. Is the internet on? & pause & exit /b 1)

start "Evil website" /min %PY% demo.py evil
start "" "tools\bruno\Bruno.exe" --user-data-dir="%~dp0tools\bruno-data"
start "" http://127.0.0.1:8666
