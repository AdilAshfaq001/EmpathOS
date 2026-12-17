@echo off
title Dr. Demo: portal sign-in
cd /d "%~dp0"
..\api\.venv\Scripts\python.exe demo.py code
pause
