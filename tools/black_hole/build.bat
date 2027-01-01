@echo off
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat" >nul
cl /nologo /O2 /fp:fast /openmp /EHsc /arch:AVX2 bh.cpp /Fe:bh.exe
