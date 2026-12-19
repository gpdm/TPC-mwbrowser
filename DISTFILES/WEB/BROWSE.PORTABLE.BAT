@ECHO OFF

IF NOT "%VCONNECTED%"=="1" GOTO NOCONN
IF "%MTCPCFG%"=="" GOTO NOCONN
IF NOT EXIST %MTCPCFG% GOTO NOCONN

REM Unlike the floppy edition, the portable edition
REM does not load CTMOUSE from AUTOEXEC.BAT.
REM Load it only if no mouse driver is already present.
CTMOUSE /B

MICROWEB http://www.visp.test
GOTO END

:NOCONN
ECHO Not currently connected.
CALL HELP.BAT

:END
