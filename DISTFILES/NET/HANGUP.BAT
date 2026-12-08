@ECHO OFF

:CHECKDISK
IF EXIST A:\NET\TERMIN.COM GOTO RUN
ECHO Current disk:
VOL A:
ECHO Some runtime files are missing. Please switch disks.
PAUSE
GOTO CHECKDISK

:RUN
TERMIN 0x60
IF ERRORLEVEL 1 ECHO TERMIN reported an error. Check EPPPD state before redialling.

SET VCONNECTED=
SET MYIP=
SET REMIP=
SET MTCPCFG=

:END
