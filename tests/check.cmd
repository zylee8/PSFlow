@echo off
setlocal
pushd "%~dp0"
for %%T in (Adaptive Targets timeline queue capture ps5_packets core-smoke decoder) do (
    echo [PSFlow] %%T
    "tests\%%T.exe"
    if errorlevel 1 goto fail
    if not errorlevel 0 goto fail
)
echo [PSFlow] Direct3D 11 offline WARP check
start "" /wait "%~dp0PSFlow.exe" --self-test
if errorlevel 1 goto fail
if not errorlevel 0 goto fail
echo PASS - Offline tests completed. Physical devices and networking were not tested.
popd
pause
exit /b 0
:fail
echo FAIL - The last check returned %errorlevel%.
popd
pause
exit /b 1
