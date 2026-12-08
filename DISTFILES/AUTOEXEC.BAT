@ECHO OFF
SET PATH=A:\DOS;A:\NET;A:\WEB

REM Load mouse driver
CTMOUSE

REM Create the RAM disk on O:
SET TEMP=
A:\DOS\TDSK.EXE 8
IF ERRORLEVEL 252 GOTO NORAM
IF NOT EXIST O:\NUL GOTO NORAM
SET TEMP=O:
GOTO SHOWHELP

:NORAM
ECHO RAM disk O: setup failed.
ECHO Dialling requires a working RAM disk.

:SHOWHELP
CALL HELP.BAT
