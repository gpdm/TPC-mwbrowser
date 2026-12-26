# TPC-mwbrowser

TPC-mwbrowser is a compact, bootable DOS Internet browsing environment for vintage PCs, designed as a companion project to [TPC-VModem](https://github.com/gpdm/TPC-VModem). It targets the original IBM PC and compatible systems, including 8086 and 8088 machines.

It combines [FreeDOS](https://www.freedos.org/), [DOSPPP](https://www.ibiblio.org/pub/micro/pc-stuff/freedos/files/net/dosppp/), [mTCP](https://www.brutman.com/mTCP/) PING or [WatTCP](https://ftp.funet.fi/pub/files/index/msdos/communications/networking/wattcp/apps.zip) PING respectively (only for the 360 distro), [CuteMouse](https://cutemouse.sourceforge.net/) and [MicroWeb](https://github.com/jhhoward/MicroWeb).

TPC-mwbrowser is neither a fork of MicroWeb nor an official MicroWeb distribution.

## MicroWeb already provides bootable floppy images, so why another distribution?

MicroWeb itself provides bootable FreeDOS floppy images, as described in its [Getting Started section](https://github.com/jhhoward/MicroWeb#getting-started). These images are configured for NE2000 network adapters and assume that such an adapter, or its emulated equivalent, is available.

However, they do not include a PPP dialer for establishing an Internet connection via a serial modem.

This is where TPC-mwbrowser comes in. It provides a similarly compact, bootable DOS environment, but is specifically adapted and preconfigured to work with TPC-VModem, using a serial connection and PPP instead of an Ethernet network adapter.

While primarily designed as a companion to TPC-VModem, the distribution can also be configured to work with other PPP providers.

## Download and use

Ready to use floppy images are provided in the [Releases](https://github.com/gpdm/TPC-mwbrowser/releases) section in 360, 720, 1200 and 1440 KiB formats.

Write the image to a floppy disk or attach it to an emulator, then boot from drive A:. Select the startup option with or without XMS, depending on your hardware. CuteMouse is loaded automatically and an 8 KiB RAM disk on `O:` holds the runtime configuration.

The default TPC-VModem configuration uses COM1 at 57600 baud, and implies hardware flow control and a fully wired serial cable.
For direct integration with TPC-VModem, the DNS server and HTTP proxy are preconfigured already.

Although designed as a companion to TPC-VModem, this distribution can also be used with other PPP providers.
Edit `NET/PPPD.CFG`, `NET/CHAT.SCR` and, if necessary, `NET/NETCFG.BAT` to match your requirements.

Some example usage:

```dos
DIAL
PING 100.64.255.153
BROWSE
HANGUP
```

* `DIAL` establishes the PPP connection using `EPPPD` and calls `NETCFG` to generate the network configuration.
* `LSDIAL` does the same as `DIAL`, but uses `LSPPP` instead
* `BROWSE` launches MicroWeb.
* `HANGUP` disconnects.
* `HELP` lists the available commands.

### 360 KiB floppy edition

The 360 KiB edition is specifically designed for early IBM PC and XT class machines equipped with 360 KiB floppy drives.

To accommodate the entire distribution on a single floppy disk, several optimizations have been made:

* UPX executable compression to reduce the disk footprint.
* SvarCOM as a lightweight alternative to the FreeCOM command interpreter.
* Reduced MicroWeb graphics support, retaining only the CGA and LOWRES data packs.
* Bundles only `LSPPP` and `LSDIAL` as default dialer, `EPPPD` and `DIAL` are intentionally omitted

Higher resolution graphics modes have been omitted to save disk space. This should not be a significant limitation given the intended hardware.

When built without UPX compression, the distribution may require two floppy disks, in which case the startup procedure will prompt you to switch disks as required.

The larger floppy editions retain the full set of MicroWeb graphics data packs.

### Serial port and baud rate configuration

By default, `DIAL` uses COM1 at 57600 baud, as this is also the default of `TPC-VModem`.
Both settings can be overridden using DOS environment variables, without modifying any configuration files.

For example:

```dos
SET COMPORT=COM2
SET BAUD=9600
DIAL
```

### Portable DOS distribution

Extract `MWB.ZIP` into a writable directory on an existing DOS installation, for example `C:\MWB`. All files reside in that directory. No boot files, RAM disk or additional system drivers are included. Simply use your existing DOS environment.
For convenience, CTMOUSE is bundled along.

Change to the application directory, i.e. `CD C:\MWB`, and run the included commands, such as `HELP.BAT`, from the current working directory.

No further changes to your running system are required.

## Build on UNIX/Linux

### Prerequisites

Requirements: Bash, curl, unzip, standard shell and checksum utilities, mtools and UPX.

Install extra dependencies, e.g.

```sh
# macOS
brew install mtools upx

# Debian or compatible Linux, where these packages are available
sudo apt install mtools upx-ucl curl unzip
```

### Build

`build.sh` always builds all disk formats.

```sh
./build.sh
```

The builder downloads and verifies the upstream archives listed in `sources.conf`, combines them with the configuration in `DISTFILES/` and creates the floppy images. Cached downloads are stored in `BUILD/cache/`. When a cache already exists, the builder asks whether to refresh it.

| Option | Description |
| --- | --- |
| `--refresh` | Download all source archives again without asking. |
| `--no-refresh` | Reuse verified cached archives and download missing or invalid ones. |
| `--disable-upx` | Do not apply additional UPX compression to any disk format. |
| `--enable-upx` | Apply UPX compression to all disk formats. |
| `--version` | Display the builder version. |
| `--help` | Display the available options. |

The images and their accompanying manifests are written to `BUILD/images/`, grouped by floppy size.
Disk 1 is always bootable; Disk 2 is created only when required.

#### 360 KiB Distribution and UPX Compression

By default, the builder applies 8086 compatible UPX compression
to selected executables in the 360 KiB distribution only.
Larger formats retain the original upstream executables.

The 360 KiB image provided in GitHub Releases uses compression
to fit everything onto a single floppy. This may cause compatibility
issues in some corner cases.

To build without additional compression:

```sh
./build.sh --disable-upx
```

If the complete 360 KiB payload does not fit, the builder
automatically creates a two disk set.

To apply compression to all disk formats:

```sh
./build.sh --enable-upx
```

## Sources and licensing

The original TPC-mwbrowser scripts, configuration files and
documentation are licensed under the MIT [License](LICENSE).

All third party components retain their respective licenses.
The upstream packages, versions, checksums and source URLs
are listed in [sources.conf](sources.conf).

See [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt) for further details.
