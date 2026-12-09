@ECHO OFF

REM Set default COM port and baud rate if not already defined
IF "%COMPORT%/"=="/" SET COMPORT=COM1
IF "%BAUD%/"=="/" SET BAUD=38400

IF "%VCONNECTED%"=="1" GOTO ALREADY
IF "%TEMP%"=="" GOTO NORAM

:CHECKDISK
IF EXIST A:\NET\EPPPD.EXE GOTO RUN
ECHO Current disk:
VOL A:
ECHO Some runtime files are missing. Please switch disks.
PAUSE
GOTO CHECKDISK

:RUN

REM Dial from the RAM disk so it can create the temporary files there
%TEMP%
CD \

IF EXIST IP-UP.BAT DEL IP-UP.BAT

EPPPD %COMPORT% %BAUD% connect "CHAT -f A:\NET\CHAT.SCR"
IF ERRORLEVEL 1 GOTO FAILED
SET VCONNECTED=1
IF NOT EXIST IP-UP.BAT GOTO FAILED

CALL IP-UP.BAT
CALL NETCFG.BAT
IF "%MTCPCFG%"=="" GOTO END

ECHO PPP parameters received.
ECHO Type BROWSE to launch MicroWeb.
GOTO END

:ALREADY
ECHO Connection already active. Use HANGUP first.
GOTO END

:NORAM
ECHO Runtime RAM disk is unavailable.
GOTO END

:FAILED
ECHO PPP connection failed. Use HANGUP before retrying if EPPPD is resident.

:END
A:
