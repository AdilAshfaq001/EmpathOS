@echo off
title Reset the security demo
cd /d "%~dp0"
..\api\.venv\Scripts\python.exe demo.py reset
pause
