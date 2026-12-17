@echo off
title Remove the demo users
cd /d "%~dp0"
echo This deletes the three demo users (Sara, Eve, Dr. Demo) from Firebase.
choice /m "Delete them"
if errorlevel 2 exit /b
..\api\.venv\Scripts\python.exe demo.py remove
pause
