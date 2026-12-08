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

MICROWEB
GOTO END

:NOCONN
ECHO Connect with DIAL first and ensure NETCFG succeeds.

:END
