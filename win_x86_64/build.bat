@echo off
echo ===================================
echo Building Dissembly...
echo ===================================

echo [1/2] Compiling Assembly Logic using NASM...
nasm -f win64 -Wno-error=label-redef-late main.asm -o main.obj
if %errorlevel% neq 0 (
    echo [Error] Failed to compile main.asm
    exit /b %errorlevel%
)

echo [2/2] Linking with GCC (No C++ File Required)...
if exist dissembly.exe del dissembly.exe
gcc -mcmodel=large -Wl,--image-base=0x100000000 main.obj -o dissembly.exe -lwinhttp -lkernel32
if %errorlevel% neq 0 (
    echo [Error] Failed to link main.exe
    exit /b %errorlevel%
)

echo ===================================
echo Build Successful! Run main.exe
echo ===================================
