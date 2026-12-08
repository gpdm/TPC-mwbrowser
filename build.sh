#!/usr/bin/env bash
# TPC-mwbrowser, DOS browsing environment.

set -euo pipefail
export LC_ALL=C

VERSION="0.1.6"
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$PROJECT_DIR/BUILD"
CACHE_DIR="$BUILD_DIR/cache"
IMAGE_DIR="$BUILD_DIR/images"
PORTABLE_DIR="$BUILD_DIR/portable"
SOURCES_FILE="$PROJECT_DIR/sources.conf"
DISTFILES_DIR="$PROJECT_DIR/DISTFILES"
RESERVE=8192
REFRESH=ask
UPX_MODE=auto
SIZES=(360 720 1200 1440)

COMMON=(COMMAND.COM DOS/HELP.BAT NET/DIAL.BAT NET/NETCFG.BAT NET/HANGUP.BAT WEB/BROWSE.BAT)
BOOT_ONLY=(KERNEL.SYS FDCONFIG.SYS AUTOEXEC.BAT DOS/FDXMS286.SYS DOS/SRDUMMY.SYS DOS/TDSK.EXE DOS/CTMOUSE.EXE NET/EPPPD.EXE NET/CHAT.EXE NET/TERMIN.COM NET/PPPD.CFG NET/CHAT.SCR NET/MTCP.TPL)
APP_ONLY=(WEB/MICROWEB.EXE NET/PING.EXE)
DIST=(FDCONFIG.SYS AUTOEXEC.BAT DOS/HELP.BAT NET/PPPD.CFG NET/CHAT.SCR NET/MTCP.TPL NET/DIAL.BAT NET/NETCFG.BAT NET/HANGUP.BAT WEB/BROWSE.BAT)
BOOT=("${BOOT_ONLY[@]}" "${COMMON[@]}")
APP=("${COMMON[@]}" "${APP_ONLY[@]}")
ALL=("${BOOT[@]}" "${APP_ONLY[@]}")

PINS=()

# -----------------------
# Functions
# -----------------------

# Function: die
# Print a fatal error and stop the build.
# Parameters:
# - $*: Error message
die () {
  echo "ERROR: $*" >&2
  exit 1
}

# Function: usage
# Display the supported command line options.
usage () {
  cat <<'USAGE'
Usage: ./build.sh [--refresh | --no-refresh] [--disable-upx | --enable-upx]
       ./build.sh --version
       ./build.sh --help

  --refresh      Download all source archives again without asking.
  --no-refresh   Reuse verified cached archives; download missing or invalid ones.
  --disable-upx  Do not compress executables for any floppy format.
  --enable-upx   Compress executables for all floppy formats.
  --version      Display the builder version.
  --help         Display this help.

Without a refresh option, ask when cached ZIP archives already exist.
By default, UPX compression is applied only to the 360 KiB distribution.
All four floppy formats and the portable ZIP are built automatically.
The portable distribution retains the original upstream executables.
USAGE
}

# Function: parse_args
# Parse command line options and reject incompatible flags.
# Parameters:
# - $@: Command line arguments
parse_args () {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --refresh)
        [ "$REFRESH" != no ] || die 'conflicting refresh options'
        REFRESH=yes
        ;;
      --no-refresh)
        [ "$REFRESH" != yes ] || die 'conflicting refresh options'
        REFRESH=no
        ;;
      --disable-upx)
        UPX_MODE=no
        ;;
      --enable-upx)
        UPX_MODE=yes
        ;;
      --version)
        echo "TPC-mwbrowser $VERSION"
        exit 0
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "unknown option: $1"
        ;;
    esac
    shift
  done
}

# Function: check_tools
# Check the host utilities required for a complete image build.
check_tools () {
  local tool

  for tool in curl unzip zip dd mktemp awk wc tr cp upx mformat mcopy mdir mmd; do
    command -v "$tool" >/dev/null || die "required tool missing: $tool"
  done

  if ! command -v sha256sum >/dev/null && ! command -v shasum >/dev/null; then
    die 'sha256sum or shasum is required'
  fi

  if ! command -v sha1sum >/dev/null && ! command -v shasum >/dev/null; then
    die 'sha1sum or shasum is required'
  fi
}

# Function: load_sources
# Read and validate the external, pipe separated package source table.
load_sources () {
  local line id name url digest ver lic extra previous previous_id previous_name
  local required

  [ -f "$SOURCES_FILE" ] || die "missing source table: $SOURCES_FILE"

  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in
      ''|\#*) continue ;;
    esac

    IFS='|' read -r id name url digest ver lic extra <<< "$line"
    [[ "$id" =~ ^[a-z][a-z0-9_]*$ ]] || die "invalid component ID: $id"
    [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*\.zip$ ]] || die "invalid archive name: $name"
    [[ "$url" == https://* ]] || die "HTTPS URL required for $id"
    [[ "$digest" =~ ^[0-9a-f]{64}$ || "$digest" =~ ^sha1:[0-9a-f]{40}$ ]] || die "invalid checksum for $id"
    [ -n "$ver" ] && [ -n "$lic" ] && [ -z "$extra" ] || die "invalid source row: $id"

    # Bash 3.2 on macOS does not support associative arrays.
    for previous in ${PINS[@]+"${PINS[@]}"}; do
      IFS='|' read -r previous_id previous_name _ <<< "$previous"
      [ "$id" != "$previous_id" ] || die "duplicate component: $id"
      [ "$name" != "$previous_name" ] || die "duplicate archive: $name"
    done
    PINS+=("$line")
  done < "$SOURCES_FILE"

  for required in kernel freecom bootsector dosppp mtcp microweb ctmouse fdxms286 tdsk srdisk; do
    archive_name "$required" >/dev/null || die "missing source component: $required"
  done
}

# Function: archive_name
# Resolve a stable component ID to its configured cache filename.
# Parameters:
# - $1: Component ID
archive_name () {
  local row id name

  for row in ${PINS[@]+"${PINS[@]}"}; do
    IFS='|' read -r id name _ <<< "$row"
    if [ "$id" = "$1" ]; then
      printf '%s\n' "$name"
      return 0
    fi
  done

  return 1
}

# Function: choose_refresh
# Ask once whether to refresh an existing archive cache, unless overridden.
choose_refresh () {
  local file answer cached=no

  [ "$REFRESH" = ask ] || return 0

  for file in "$CACHE_DIR"/*.zip; do
    if [ -f "$file" ]; then
      cached=yes
      break
    fi
  done

  if [ "$cached" = no ]; then
    REFRESH=no
    return 0
  fi

  while true; do
    printf 'Refresh cached source archives? [y/N] '
    if ! IFS= read -r answer; then
      die 'no answer received; use --refresh or --no-refresh for unattended builds'
    fi
    case "$answer" in
      y|Y|yes|YES|Yes) REFRESH=yes; return 0 ;;
      ''|n|N|no|NO|No) REFRESH=no; return 0 ;;
      *) echo 'Please answer yes or no.' ;;
    esac
  done
}

# Function: sha256
# Calculate a file's SHA256 digest on Linux or macOS.
# Parameters:
# - $1: File path
sha256 () {
  if command -v sha256sum >/dev/null; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

# Function: check_digest
# Verify an archive against its configured checksum.
# Parameters:
# - $1: File path
# - $2: Expected digest (SHA256 or sha1:...)
check_digest () {
  local actual

  case "$2" in
    sha1:*)
      if command -v sha1sum >/dev/null; then
        actual="$(sha1sum "$1" | awk '{print $1}')" || return 1
      else
        actual="$(shasum -a 1 "$1" | awk '{print $1}')" || return 1
      fi
      [ "$actual" = "${2#sha1:}" ]
      ;;
    *)
      actual="$(sha256 "$1")" || return 1
      [ "$actual" = "$2" ]
      ;;
  esac
}

# Function: fetch
# Reuse a valid archive or download, verify and cache a replacement.
# Parameters:
# - $1: Cache filename
# - $2: Source URL
# - $3: Expected checksum
fetch () {
  local name="$1" url="$2" digest="$3"
  local dst="$CACHE_DIR/$name" tmp

  if [ "$REFRESH" = no ] && [ -f "$dst" ]; then
    if check_digest "$dst" "$digest" && unzip -tq "$dst" >/dev/null; then
      echo "cache : $name (checksum OK)"
      return 0
    fi
    echo "cache : $name invalid or outdated; downloading again"
  fi

  tmp="$(mktemp "$STAGE_DIR/dl.XXXXXX")"
  echo "fetch : $url"
  curl -fsSL --retry 2 -o "$tmp" "$url" || die "download failed: $url"
  check_digest "$tmp" "$digest" || die "checksum mismatch: $name"
  unzip -tq "$tmp" >/dev/null || die "invalid ZIP: $name"
  mv -f "$tmp" "$dst"
  echo "fetch : $name (checksum OK)"
}

# Function: fetch_sources
# Fetch all configured upstream packages.
fetch_sources () {
  local row id name url digest ver lic

  for row in "${PINS[@]}"; do
    IFS='|' read -r id name url digest ver lic <<< "$row"
    fetch "$name" "$url" "$digest"
  done
}

# Function: extract
# Extract a DOS file by case insensitive basename, preferring a unique BIN entry.
# Parameters:
# - $1: Component ID
# - $2: Filename
# - $3: Destination path
extract () {
  local component="$1" name="$2" out="$3"
  local archive zip list count

  archive="$(archive_name "$component")" || die "unknown component: $component"
  zip="$CACHE_DIR/$archive"
  list="$(unzip -Z1 "$zip" | awk -F/ -v n="$name" 'toupper($NF)==toupper(n) {print}')"
  [ -n "$list" ] || die "$name missing in $archive"

  count="$(printf '%s\n' "$list" | wc -l | tr -d ' ')"
  if [ "$count" != 1 ]; then
    list="$(printf '%s\n' "$list" | awk 'toupper($0) ~ /(^|\/)BIN\//')"
    [ -n "$list" ] || die "ambiguous $name in $archive"
    count="$(printf '%s\n' "$list" | wc -l | tr -d ' ')"
    [ "$count" = 1 ] || die "ambiguous $name in $archive"
  fi

  unzip -p "$zip" "$list" > "$out" || die "cannot extract $list"
  [ -s "$out" ] || die "empty file: $list"
}

# Function: prepare_payload
# Extract executables, copy DOS files, compress and prepare a split payload if needed.
prepare_payload () {
  local name kernel_archive freecom_archive

  kernel_archive="$(archive_name kernel)"
  freecom_archive="$(archive_name freecom)"
  unzip -p "$CACHE_DIR/$kernel_archive" bin/KERNEL.SYS > "$PAYLOAD_DIR/KERNEL.SYS"
  unzip -p "$CACHE_DIR/$freecom_archive" BIN/COMMAND.COM > "$PAYLOAD_DIR/COMMAND.COM"
  [ -s "$PAYLOAD_DIR/KERNEL.SYS" ] || die 'empty KERNEL.SYS'
  [ -s "$PAYLOAD_DIR/COMMAND.COM" ] || die 'empty COMMAND.COM'

  mkdir -p "$PAYLOAD_DIR/DOS" "$PAYLOAD_DIR/NET" "$PAYLOAD_DIR/WEB"
  extract fdxms286 FDXMS286.SYS "$PAYLOAD_DIR/DOS/FDXMS286.SYS"
  extract srdisk SRDUMMY.SYS "$PAYLOAD_DIR/DOS/SRDUMMY.SYS"
  extract tdsk TDSK.EXE "$PAYLOAD_DIR/DOS/TDSK.EXE"
  extract dosppp EPPPD.EXE "$PAYLOAD_DIR/NET/EPPPD.EXE"
  extract dosppp CHAT.EXE "$PAYLOAD_DIR/NET/CHAT.EXE"
  extract dosppp TERMIN.COM "$PAYLOAD_DIR/NET/TERMIN.COM"
  extract mtcp PING.EXE "$PAYLOAD_DIR/NET/PING.EXE"
  extract microweb MICROWEB.EXE "$PAYLOAD_DIR/WEB/MICROWEB.EXE"
  extract ctmouse CTMOUSE.EXE "$PAYLOAD_DIR/DOS/CTMOUSE.EXE"

  for name in "${DIST[@]}"; do
    [ -f "$DISTFILES_DIR/$name" ] || die "missing distribution file: $name"
    awk '{sub(/\r$/, ""); printf "%s\r\n", $0}' "$DISTFILES_DIR/$name" > "$PAYLOAD_DIR/$name"
  done

  if [ "$UPX_MODE" != no ]; then
    cp -R "$ORIGINAL_PAYLOAD_DIR" "$UPX_PAYLOAD_DIR"
    PAYLOAD_DIR="$UPX_PAYLOAD_DIR"
    compress_payload
  fi

  select_payload 360
  geometry 360
  if ! fits "${ALL[@]}"; then
    prepare_split_payload
  fi
}

# Function: compress_payload
# Compress the selected executables using 8086 compatible UPX compression.
compress_payload () {
  local file

  for file in COMMAND.COM DOS/TDSK.EXE NET/EPPPD.EXE NET/CHAT.EXE; do
    upx --8086 --best "$PAYLOAD_DIR/$file"
    upx -t "$PAYLOAD_DIR/$file"
  done
}

# Function: select_payload
# Select the original or compressed payload for a floppy format.
# Parameters:
# - $1: Nominal floppy capacity in KiB
select_payload () {
  PAYLOAD_DIR="$ORIGINAL_PAYLOAD_DIR"
  if [ "$UPX_MODE" = yes ] || { [ "$UPX_MODE" = auto ] && [ "$1" = 360 ]; }; then
    PAYLOAD_DIR="$UPX_PAYLOAD_DIR"
  fi
}

# Function: prepare_split_payload
# Add disk instructions to the staged split distribution only.
prepare_split_payload () {
  cp -R "$PAYLOAD_DIR" "$SPLIT_PAYLOAD_DIR"

  awk '{sub(/\r$/, ""); if ($0 ~ /^ECHO (DIAL |NETCFG |HANGUP )/) $0=$0 " (Disk 1)"; if ($0 ~ /^ECHO (BROWSE |PING )/) $0=$0 " (Disk 2)"; printf "%s\r\n", $0}' "$PAYLOAD_DIR/DOS/HELP.BAT" > "$SPLIT_PAYLOAD_DIR/DOS/HELP.BAT"
}

# Function: bytes
# Determine the exact length of a file.
# Parameters:
# - $1: File path
bytes () {
  wc -c < "$1" | tr -d ' '
}

# Function: geometry
# Set the usable FAT12 capacity and cluster size of a supported floppy format.
# Parameters:
# - $1: Nominal floppy capacity in KiB (360, 720, 1200 or 1440)
geometry () {
  case "$1" in
    360)
      CAP=362496
      CLUSTER=1024
      ;;
    720)
      CAP=730112
      CLUSTER=1024
      ;;
    1200)
      CAP=1213952
      CLUSTER=512
      ;;
    1440)
      CAP=1457664
      CLUSTER=512
      ;;
    *)
      die "unsupported geometry: $1"
      ;;
  esac
}

# Function: allocated
# Calculate FAT12 payload space including directory entries and cluster allocation.
# Parameters:
# - $1: Cluster size in bytes
# - $2 onwards: Payload filenames
allocated () {
  local cluster="$1" file n sub_dir entries total=0
  shift

  for file in "$@"; do
    n="$(bytes "$PAYLOAD_DIR/$file")" || return 1
    total=$((total + (n + cluster - 1) / cluster * cluster))
  done

  # The distribution only uses one level of subdirectories and 8.3 names.
  # Each directory also contains the . and .. entries.
  for sub_dir in DOS NET WEB; do
    entries=0
    for file in "$@"; do
      if [[ "$file" == "$sub_dir/"* ]]; then
        entries=$((entries + 1))
      fi
    done
    if [ "$entries" -gt 0 ]; then
      n=$(((entries + 2) * 32))
      total=$((total + (n + cluster - 1) / cluster * cluster))
    fi
  done

  echo "$total"
}

# Function: fits
# Check whether the payload fits the current geometry with the runtime reserve.
# Parameters:
# - $@: Payload filenames
fits () {
  local used

  used="$(allocated "$CLUSTER" "$@")" || die 'cannot calculate payload size'
  [ "$used" -le "$((CAP - RESERVE))" ]
}

# Function: prepare_boot_sector
# Extract the FreeDOS FAT12 boot sector from the pinned donor floppy image.
prepare_boot_sector () {
  local archive

  archive="$(archive_name bootsector)"
  unzip -p "$CACHE_DIR/$archive" 720k/x86BOOT.img > "$STAGE_DIR/x86BOOT.img"
  dd if="$STAGE_DIR/x86BOOT.img" bs=512 count=1 of="$STAGE_DIR/boot.bin" 2>/dev/null
  [ "$(bytes "$STAGE_DIR/boot.bin")" = 512 ] || die 'invalid boot sector'
}

# Function: prepare_archive_manifest
# Calculate upstream archive information once for all image manifests.
prepare_archive_manifest () {
  local row id name url digest ver lic verification

  {
    echo 'Upstream archives:'
    for row in "${PINS[@]}"; do
      IFS='|' read -r id name url digest ver lic <<< "$row"
      case "$digest" in
        sha1:*) verification="sha1 ${digest#sha1:}" ;;
        *) verification="sha256 $digest" ;;
      esac
      printf '%s\n  url: %s\n  sha256: %s\n  verification: %s\n  license: %s\n' \
        "$ver" "$url" "$(sha256 "$CACHE_DIR/$name")" "$verification" "$lic"
    done
  } > "$ARCHIVE_MANIFEST_FILE"
}

# Function: write_manifest
# Record the image identity, free space, archive provenance and payload hashes.
# Parameters:
# - $1: Image path
# - $2: Size in KiB
# - $3: Bootable (yes/no)
# - $4: Actual free bytes
# - $5 onwards: Payload filenames
write_manifest () {
  local img="$1" size="$2" boot="$3" actual="$4"
  local file
  shift 4

  {
    echo 'project: TPC-mwbrowser'
    echo "builder_version: $VERSION"
    echo "image: ${img##*/}"
    echo "geometry_kib: $size"
    echo "bootable_by_design: $boot"
    echo "free_bytes: $actual"
    echo "built_utc: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "image_sha256: $(sha256 "$img")"
    echo
    cat "$ARCHIVE_MANIFEST_FILE"
    echo
    echo 'Files (bytes, SHA256):'
    for file in "$@"; do
      printf '%s %s %s\n' "$file" "$(bytes "$PAYLOAD_DIR/$file")" "$(sha256 "$PAYLOAD_DIR/$file")"
    done
  } > "$img.meta"
}

# Function: make_image
# Format a staged floppy, copy its payload and check the actual free space.
# Parameters:
# - $1: Size in KiB
# - $2: Disk number
# - $3: Volume label
# - $4: Bootable (yes/no)
# - $5 onwards: Payload filenames
make_image () {
  local size="$1" number="$2" label="$3" boot="$4"
  local img file sub_dir actual
  shift 4

  img="$OUTPUT_DIR/$size/${size}_${number}.img"
  mkdir -p "$OUTPUT_DIR/$size"
  echo "format: ${img##*/} ($size KiB)"

  if [ "$boot" = yes ]; then
    mformat -i "$img" -C -f "$size" -B "$STAGE_DIR/boot.bin" -v "$label" ::
  else
    mformat -i "$img" -C -f "$size" -v "$label" ::
  fi

  for sub_dir in DOS NET WEB; do
    mmd -i "$img" "::$sub_dir"
  done

  for file in "$@"; do
    mcopy -i "$img" "$PAYLOAD_DIR/$file" "::$file"
  done

  [ "$(bytes "$img")" = "$((size * 1024))" ] || die "wrong image size: ${img##*/}"
  actual="$(mdir -i "$img" :: | awk '/bytes free/ {gsub(/[^0-9]/,"",$0); print $0}')"
  case "$actual" in
    ''|*[!0-9]*) die "cannot determine free space: ${img##*/}" ;;
  esac
  [ "$actual" -ge "$RESERVE" ] || die "runtime reserve not met: ${img##*/}"

  write_manifest "$img" "$size" "$boot" "$actual" "$@"
  mdir -i "$img" ::
}

# Function: build_images
# Report payload sizes and build all formats, splitting 360 KiB if necessary.
build_images () {
  local file size used previous_dir=""
  local PAYLOAD_DIR

  for size in "${SIZES[@]}"; do
    select_payload "$size"
    if [ "$PAYLOAD_DIR" != "$previous_dir" ]; then
      echo
      if [ "$PAYLOAD_DIR" = "$UPX_PAYLOAD_DIR" ]; then
        echo 'Compressed payload (bytes):'
      else
        echo 'Original payload (bytes):'
      fi
      for file in "${ALL[@]}"; do
        printf '%-14s %9d\n' "$file" "$(bytes "$PAYLOAD_DIR/$file")"
      done
      previous_dir="$PAYLOAD_DIR"
    fi

    geometry "$size"
    used="$(allocated "$CLUSTER" "${ALL[@]}")"
    printf '%4s KiB: allocated %d, capacity %d, remaining %d bytes (reserve %d)\n' \
      "$size" "$used" "$CAP" "$((CAP - used))" "$RESERVE"

    if [ "$used" -le "$((CAP - RESERVE))" ]; then
      make_image "$size" 1 "MWB$size" yes "${ALL[@]}"
    elif [ "$size" = 360 ]; then
      (
        PAYLOAD_DIR="$SPLIT_PAYLOAD_DIR"
        fits "${BOOT[@]}" && fits "${APP[@]}" || die '360 KiB split payload exceeds capacity'
        echo '      split required and both parts fit'
        make_image 360 1 MWB360DISK1 yes "${BOOT[@]}"
        make_image 360 2 MWB360DISK2 no "${APP[@]}"
      )
    else
      die "full payload does not fit $size KiB"
    fi
  done
}

# Function: build_portable
# Assemble a flat portable distribution from the original payload and portable batch files.
build_portable () {
  local file
  local portable_dir="$OUTPUT_DIR/portable/MWB"

  mkdir -p "$portable_dir"

  for file in NET/EPPPD.EXE NET/CHAT.EXE NET/TERMIN.COM NET/PPPD.CFG NET/CHAT.SCR NET/MTCP.TPL NET/PING.EXE WEB/MICROWEB.EXE DOS/CTMOUSE.EXE; do
    cp "$ORIGINAL_PAYLOAD_DIR/$file" "$portable_dir/${file##*/}"
  done

  for file in DIAL.BAT NETCFG.BAT HANGUP.BAT BROWSE.BAT HELP.BAT; do
    awk '{sub(/\r$/, ""); printf "%s\r\n", $0}' "$DISTFILES_DIR/PORTABLE/$file" > "$portable_dir/$file"
  done

  echo 'Package portable DOS distribution'
  (
    cd "$portable_dir"
    zip -q "$OUTPUT_DIR/portable/MWB.ZIP" *
  )
}

# Function: publish_outputs
# Publish the staged floppy images and portable distribution after the build.
publish_outputs () {
  local size file split=no

  if [ -f "$OUTPUT_DIR/360/360_2.img" ]; then
    split=yes
  fi

  for size in "${SIZES[@]}"; do
    mkdir -p "$IMAGE_DIR/$size"
    for file in "$OUTPUT_DIR/$size/"*; do
      mv -f "$file" "$IMAGE_DIR/$size/"
    done
  done

  # Only disk 2 of the 360 KiB set is optional.
  if [ "$split" = no ]; then
    rm -f "$IMAGE_DIR/360/360_2.img" "$IMAGE_DIR/360/360_2.img.meta"
  fi

  mkdir -p "$PORTABLE_DIR"
  rm -rf "$PORTABLE_DIR/MWB"
  mv -f "$OUTPUT_DIR/portable/MWB" "$OUTPUT_DIR/portable/MWB.ZIP" "$PORTABLE_DIR/"
}

# Function: exit_function
# Remove the temporary build directory on exit.
exit_function () {
  rm -rf "$STAGE_DIR"
}

# -----------------------
# Init
# -----------------------

  parse_args "$@"
  check_tools
  load_sources
  choose_refresh

  mkdir -p "$CACHE_DIR" "$IMAGE_DIR"
  STAGE_DIR="$(mktemp -d "$BUILD_DIR/stage.XXXXXX")"

  OUTPUT_DIR="$STAGE_DIR/out"
  ARCHIVE_MANIFEST_FILE="$STAGE_DIR/archives.meta"
  ORIGINAL_PAYLOAD_DIR="$STAGE_DIR/payload"
  UPX_PAYLOAD_DIR="$STAGE_DIR/upx-payload"
  SPLIT_PAYLOAD_DIR="$STAGE_DIR/split-payload"
  PAYLOAD_DIR="$ORIGINAL_PAYLOAD_DIR"

  mkdir -p "$PAYLOAD_DIR" "$OUTPUT_DIR"

# -----------------------
# Main
# -----------------------

  trap exit_function EXIT

  fetch_sources
  prepare_archive_manifest
  prepare_payload
  prepare_boot_sector
  build_images
  build_portable
  publish_outputs

  echo "Images and manifests: $IMAGE_DIR"
  echo "Portable distribution: $PORTABLE_DIR"
