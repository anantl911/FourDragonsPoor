@echo off
setlocal
for /f "delims=" %%I in ('wsl.exe wslpath -a "%~dp0.."') do set "WSL_DIR=%%I"
if not defined WSL_DIR (
  echo Could not resolve this project folder inside WSL.
  exit /b 1
)
wsl.exe bash -lc "cd '%WSL_DIR%' && chmod +x scripts/*.sh && ./scripts/setup.sh"
exit /b %ERRORLEVEL%
