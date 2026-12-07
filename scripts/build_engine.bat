@echo off
setlocal
cd /d "%~dp0.."

where python >nul 2>nul
if errorlevel 1 (
  where py >nul 2>nul
  if errorlevel 1 (
    echo Python not found. Open a Miniforge Prompt or add Python to PATH.
    exit /b 1
  )
  py -3 "%~dp0build_engine.py" %*
) else (
  python "%~dp0build_engine.py" %*
)

if errorlevel 1 (
  echo.
  echo Engine build failed. Check the error above.
  exit /b 1
)

echo.
echo Engine build complete: assets\engine\opennote-engine.exe
