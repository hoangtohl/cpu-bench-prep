@echo off
setlocal
title CPU Benchmark Prep
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0CpuBenchPrep.ps1" %*
exit /b %errorlevel%
