@ECHO OFF

IF NOT "%VCONNECTED%"=="1" GOTO NOCONN
IF "%MTCPCFG%"=="" GOTO NOCONN
IF NOT EXIST %MTCPCFG% GOTO NOCONN

:CHECKDISK
IF EXIST A:\WEB\MICROWEB.EXE GOTO RUN
ECHO Current disk:
VOL A:
ECHO Some runtime files are missing. Please switch disks.
PAUSE
GOTO CHECKDISK

:RUN
REM MicroWeb must run from its working directory
REM or else it won't find its runtime files
A:
cd \WEB
MICROWEB http://www.visp.test
GOTO END

:NOCONN
ECHO Not currently connected.
CALL HELP.BAT

:END
cd \