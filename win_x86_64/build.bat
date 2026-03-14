@echo off
echo ===================================
echo Building Pure ASM Discord Bot...
echo ===================================

echo [1/2] Compiling Assembly Logic using NASM...
nasm -f win64 main.asm -o main.obj
if %errorlevel% neq 0 (
    echo [Error] Failed to compile logic.asm
    exit /b %errorlevel%
)

echo [2/2] Linking with GCC (No C++ File Required)...
gcc main.obj -o main.exe -lwinhttp -lkernel32
if %errorlevel% neq 0 (
    echo [Error] Failed to link main.exe
    exit /b %errorlevel%
)

echo ===================================
echo Build Successful! Run main.exe
echo ===================================
