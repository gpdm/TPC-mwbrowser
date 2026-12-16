REM Browse script for MicroWeb
REM Checks for connection and required files before running MicroWeb
REM As I found a way to sqeeze all files even onto a single 360K floppy disk,
REM the more sophisticated logic of this script is currently not needed.
REM I keep it anyway around, for reference and potential future use.
REM At this time, it's not included into any of the dist builds.

@ECHO OFF

IF NOT "%VCONNECTED%"=="1" GOTO NOCONN
IF "%MTCPCFG%"=="" GOTO NOCONN
IF NOT EXIST %MTCPCFG% GOTO NOCONN

:CHECKDISK
IF EXIST A:\WEB\MICROWEB.EXE GOTO PRERUN
ECHO Current disk:
VOL A:
ECHO Some runtime files are missing. Please switch disks.
PAUSE
GOTO CHECKDISK

:MWERROR
ECHO MicroWeb encountered an error.
ECHO.
ECHO If you see a message about missing DAT files,
ECHO you probably selected a high resolution graphics mode
ECHO which is not supported by this distribution.
ECHO Please try again with a different graphics mode.
ECHO.
ECHO Other errors may also have occurred.
ECHO.
PAUSE
GOTO RUN

:PRERUN
REM MicroWeb must run from its working directory
REM or else it won't find its runtime files
A:
cd \WEB

REM flag availability for graphics modes
SET LOWRES=available
SET CGA=available
SET EGA=available
SET VGA=available
IF NOT EXIST LOWRES.DAT SET LOWRES=unavailable
IF NOT EXIST CGA.DAT SET CGA=unavailable
IF NOT EXIST EGA.DAT SET EGA=unavailable
IF NOT EXIST DEFAULT.DAT SET VGA=unavailable

:RUN
ECHO Supported graphic modes
ECHO ----
ECHO Low-Res: %LOWRES%
ECHO CGA:     %CGA%
ECHO EGA:     %EGA%
ECHO VGA:     %VGA%
MICROWEB http://www.visp.test
IF ERRORLEVEL 1 GOTO MWERROR
GOTO END

:NOCONN
ECHO Not currently connected.
CALL HELP.BAT

:END
cd \