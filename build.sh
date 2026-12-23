#!/usr/bin/env bash
# TPC-mwbrowser, DOS browsing environment.
# build script for floppy images and flat file distribution.

set -euo pipefail
export LC_ALL=C

VERSION="0.3"
PROJECT_NAME="TPC-mwbrowser"
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$PROJECT_DIR/BUILD"
CACHE_DIR="$BUILD_DIR/cache"
IMAGE_DIR="$BUILD_DIR/images"
PORTABLE_DIR="$BUILD_DIR/portable"
SOURCES_FILE="$PROJECT_DIR/sources.conf"
FILES_FILE="$PROJECT_DIR/files.conf"
DISTFILES_DIR="$PROJECT_DIR/DISTFILES"
RESERVE=3072
REFRESH=ask
UPX_MODE=auto
UPX=upx
STANDARD_SIZES=(720 1200 1440)

PINS=()
FILE_ROWS=()
PAYLOAD_FILES=()
BOOT_FILES=()
APP_FILES=()

source "$PROJECT_DIR/lib/build/common.sh"

# -----------------------
# Functions
# -----------------------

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

* Without a refresh option, asks to refresh already cached ZIP archives.
* By default, UPX compression is applied only to the 360 KiB distribution.
* All four floppy formats and the portable ZIP are built automatically.
* The portable distribution retains the original upstream executables.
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

  for tool in curl unzip zip dd mktemp awk wc tr cp mformat mcopy mdir mmd upx shasum find tee deark; do
    command -v "$tool" >/dev/null || die "required tool missing: $tool"
  done
}

# Function: load_files
# Read the distribution file table and validate its upstream component IDs.
load_files () {
  local line file component member targets upx extra target
  local target_list

  [ -f "$FILES_FILE" ] || die "missing file table: $FILES_FILE"

  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in
      ''|\#*) continue ;;
    esac

    IFS='|' read -r file component member targets upx extra <<< "$line"
    [ -n "$file" ] && [ -n "$component" ] && [ -n "$targets" ] && [ -z "$extra" ] || die "invalid file row: $line"
    [[ "$file" != /* && "$file" != */ && "/$file/" != */../* && "/$file/" != */./* ]] || die "invalid destination: $file"
    case "$upx" in
      yes|no) ;;
      *) die "invalid UPX flag: $file" ;;
    esac

    IFS=, read -r -a target_list <<< "$targets"
    for target in "${target_list[@]}"; do
      case "$target" in
        360boot|360app|standard|portable) ;;
        *) die "invalid build target: $target ($file)" ;;
      esac
    done

    if [ "$component" != dist ]; then
      archive_name "$component" >/dev/null || die "missing source component: $component"
    fi
    FILE_ROWS+=("$line")
  done < "$FILES_FILE"

  [ "${#FILE_ROWS[@]}" -gt 0 ] || die "empty file table: $FILES_FILE"
}

# Function: prepare_payload
# Assemble the selected edition from the central distribution file table.
# Populate the file lists used for image creation and the 360 KiB split.
# Parameters:
# - $1: Payload directory
# - $2: Floppy format in KiB or PORTABLE
prepare_payload () {
  local payload="$1" format="$2"
  local row file component member targets upx dest out

  PAYLOAD_FILES=()
  BOOT_FILES=()
  APP_FILES=()
  mkdir -p "$payload"

  for row in "${FILE_ROWS[@]}"; do
    IFS='|' read -r file component member targets upx <<< "$row"

    case "$format" in
      360) [[ ",$targets," == *,360boot,* || ",$targets," == *,360app,* ]] || continue ;;
      PORTABLE) [[ ",$targets," == *,portable,* ]] || continue ;;
      *) [[ ",$targets," == *,standard,* ]] || continue ;;
    esac

    dest="$file"
    if [ "$format" = PORTABLE ]; then
      dest="${file##*/}"
    fi
    out="$payload/$dest"
    [ ! -e "$out" ] || die "duplicate destination: $dest ($format)"
    mkdir -p "${out%/*}"

    if [ "$component" = dist ]; then
      copy_distfile "$file" "$out" "$format"
    else
      extract "$component" "${member:-${file##*/}}" "$out"
    fi

    if [ "$upx" = yes ] && [ "$format" != PORTABLE ]; then
      if [ "$UPX_MODE" = yes ] || { [ "$format" = 360 ] && [ "$UPX_MODE" = auto ]; }; then
        compress_payload "$payload" "$dest"
      fi
    fi

    PAYLOAD_FILES+=("$dest")
    if [ "$format" = 360 ]; then
      if [[ ",$targets," == *,360boot,* ]]; then
        BOOT_FILES+=("$dest")
      fi
      if [[ ",$targets," == *,360app,* ]]; then
        APP_FILES+=("$dest")
      fi
    fi
  done

  [ "${#PAYLOAD_FILES[@]}" -gt 0 ] || die "no files selected for $format"
}

# Function: prepare_split_payload
# Add disk instructions to HELP.BAT in the staged 360 KiB payload.
# Parameters:
# - $1: Payload directory
prepare_split_payload () {
  local help="$1/DOS/HELP.BAT"

  awk '{
    sub(/\r$/, "")
    if ($0 ~ /^ECHO (DIAL |NETCFG |HANGUP )/) $0=$0 " (Disk 1)"
    if ($0 ~ /^ECHO (BROWSE |PING )/) $0=$0 " (Disk 2)"
    printf "%s\r\n", $0
  }' "$help" > "$help.tmp"
  mv -f "$help.tmp" "$help"
}

# Function: make_image
# Format a staged floppy, copy its payload and check the actual free space.
# Return 1 if the payload cannot fit while retaining the runtime reserve.
# Other failures stop the build.
# Parameters:
# - $1: Payload directory
# - $2: Size in KiB
# - $3: Disk number
# - $4: Volume label
# - $5: Bootable (yes/no)
# - $6 onwards: Payload filenames
make_image () {
  local payload="$1" size="$2" number="$3" label="$4" boot="$5"
  local img file sub_dir actual n
  shift 5

  img="$OUTPUT_DIR/$size/${size}_${number}.img"
  mkdir -p "$OUTPUT_DIR/$size" || die "cannot create output directory: $size"
  rm -f "$img" || die "cannot remove staged image: $img"

  if [ "$boot" = yes ]; then
    mformat -i "$img" -C -f "$size" -B "$STAGE_DIR/boot.bin" -v "$label" :: || die "cannot format $img"
  else
    mformat -i "$img" -C -f "$size" -v "$label" :: || die "cannot format $img"
  fi

  # Create the staged directory tree, including any new application directories.
  find "$payload" -mindepth 1 -type d | while IFS= read -r sub_dir; do
    sub_dir="${sub_dir#"$payload/"}"
    mmd -i "$img" "::$sub_dir" || die "cannot create directory $sub_dir in $img"
  done || die "cannot create directory tree in $img"

  # Check actual free space before copying each file, so unrelated copy
  # errors cannot be mistaken for insufficient floppy capacity.
  actual="$(free_bytes "$img")" || die "cannot determine free space: ${img##*/}"
  for file in "$@"; do
    n="$(bytes "$payload/$file")" || die "cannot read file size: $file"
    if [ "$actual" -lt "$((n + RESERVE))" ]; then
      echo "Insufficient space for $file (reserve $RESERVE bytes): ${img##*/}"
      return 1
    fi
    mcopy -i "$img" "$payload/$file" "::$file" || die "cannot copy $file to $img"
    actual="$(free_bytes "$img")" || die "cannot determine free space: ${img##*/}"
  done

  [ "$(bytes "$img")" = "$((size * 1024))" ] || die "wrong image size: ${img##*/}"
  if [ "$actual" -lt "$RESERVE" ]; then
    echo "Runtime reserve not met: ${img##*/}"
    return 1
  fi

  write_manifest "$payload" "$img" "$size" "$boot" "$actual" "$@" || die "cannot write manifest: $img"
  {
    echo
    echo "$size KiB payload (bytes):"
    report_payload "$payload" "$@"
    echo "format: ${img##*/} ($size KiB)"
    mdir -i "$img" :: || die "cannot list image: $img"
  } | tee -a "$img.manifest.txt" || die "cannot write image report: $img"
}

# Function: build_360
# Build the optimized 360 KiB edition, splitting it across two disks if necessary.
build_360 () {
  local payload="$STAGE_DIR/payload-360"

  prepare_payload "$payload" 360

  if ! make_image "$payload" 360 1 MWB360 yes "${PAYLOAD_FILES[@]}"; then
    echo '      split required'
    prepare_split_payload "$payload"
    make_image "$payload" 360 1 MWB360DISK1 yes "${BOOT_FILES[@]}" || die '360 KiB disk 1 exceeds capacity'
    make_image "$payload" 360 2 MWB360DISK2 no "${APP_FILES[@]}" || die '360 KiB disk 2 exceeds capacity'
  fi
}

# Function: build_standard_images
# Build the 720, 1200 and 1440 KiB editions from the file table.
build_standard_images () {
  local payload size

  for size in "${STANDARD_SIZES[@]}"; do
    payload="$STAGE_DIR/payload-$size"
    prepare_payload "$payload" "$size"

    make_image "$payload" "$size" 1 "MWB$size" yes "${PAYLOAD_FILES[@]}" || die "full payload does not fit $size KiB"
  done
}

# Function: build_portable
# Assemble a flat portable distribution using the same file table and overrides.
build_portable () {
  local portable_dir="$OUTPUT_DIR/portable/MWB"
  local archive="$OUTPUT_DIR/portable/MWB.ZIP"

  prepare_payload "$portable_dir" PORTABLE

  echo 'Package portable DOS distribution'
  (
    cd "$portable_dir"
    zip -q "$archive" "${PAYLOAD_FILES[@]}"
  )

  write_manifest "$portable_dir" "$archive" PORTABLE no "" "${PAYLOAD_FILES[@]}" || die "cannot write manifest: $archive"

  {
    echo
    echo 'Portable payload (bytes):'
    report_payload "$portable_dir" "${PAYLOAD_FILES[@]}"
    echo "format: ${archive##*/} ($(bytes "$archive") bytes)"
    (cd "${archive%/*}" && unzip -l "${archive##*/}") || die "cannot list archive: $archive"
  } | tee -a "$archive.manifest.txt" || die "cannot write archive report: $archive"
}

# Function: publish_outputs
# Publish the staged floppy images and portable distribution after the build.
publish_outputs () {
  local size split=no

  if [ -f "$OUTPUT_DIR/360/360_2.img" ]; then
    split=yes
  fi

  for size in 360 "${STANDARD_SIZES[@]}"; do
    mkdir -p "$IMAGE_DIR/$size"
    mv -f "$OUTPUT_DIR/$size/"* "$IMAGE_DIR/$size/"
  done

  # Only disk 2 of the 360 KiB set is optional.
  if [ "$split" = no ]; then
    rm -f "$IMAGE_DIR/360/360_2.img" "$IMAGE_DIR/360/360_2.img.manifest.txt"
  fi

  mkdir -p "$PORTABLE_DIR"
  rm -rf "$PORTABLE_DIR/MWB"
  mv -f "$OUTPUT_DIR/portable/MWB" "$OUTPUT_DIR/portable/MWB.ZIP" "$OUTPUT_DIR/portable/MWB.ZIP.manifest.txt" "$PORTABLE_DIR/"
}

# -----------------------
# Init
# -----------------------

parse_args "$@"
check_tools

mkdir -p "$CACHE_DIR" "$IMAGE_DIR"
STAGE_DIR="$(mktemp -d "$BUILD_DIR/stage.XXXXXX")"
trap exit_function EXIT

OUTPUT_DIR="$STAGE_DIR/out"
ARCHIVE_MANIFEST_FILE="$STAGE_DIR/archives.manifest.txt"

mkdir -p "$OUTPUT_DIR"

# -----------------------
# Main
# -----------------------

load_sources
load_files
fetch_sources
prepare_archive_manifest
prepare_boot_sector

build_portable
build_360
build_standard_images
publish_outputs

echo "Images and manifests: $IMAGE_DIR"
echo "Portable distribution: $PORTABLE_DIR"
