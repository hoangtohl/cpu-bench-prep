@echo off
setlocal
title CPU Benchmark Prep - Restore
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0CpuBenchPrep.ps1" -Restore %*
exit /b %errorlevel%
