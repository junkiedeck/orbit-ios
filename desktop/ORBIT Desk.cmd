@echo off
rem ORBIT Desk: opens the desktop app with no console window. Add --max (maximized) or --full (full screen).
start "" pythonw "%~dp0orbit_desktop.py" %*
