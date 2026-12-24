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
UPX_MODE=SELECT
UPX_SELECTION=(360)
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

# Function: build_360
# Build the optimized 360 KiB edition, splitting it across two disks if necessary.
build_360 () {
  local payload="$STAGE_DIR/payload-360"

  prepare_payload "$payload" 360 360boot 360app 360
  select_payload_files 360boot 360
  BOOT_FILES=(${SELECTED_FILES[@]+"${SELECTED_FILES[@]}"})
  select_payload_files 360app 360
  APP_FILES=(${SELECTED_FILES[@]+"${SELECTED_FILES[@]}"})

  validate_boot_payload "${PAYLOAD_FILES[@]}"
  make_image "$OUTPUT_DIR/360/360_1.img" 360 MWB360 yes
  if ! copy_payload "$payload" "$OUTPUT_DIR/360/360_1.img" "${PAYLOAD_FILES[@]}"; then
    echo '      split required'
    validate_boot_payload ${BOOT_FILES[@]+"${BOOT_FILES[@]}"}
    prepare_split_payload "$payload"
    make_image "$OUTPUT_DIR/360/360_1.img" 360 MWB360DISK1 yes
    copy_payload "$payload" "$OUTPUT_DIR/360/360_1.img" "${BOOT_FILES[@]}" || die '360 KiB disk 1 exceeds capacity'
    finish_image "$payload" "$OUTPUT_DIR/360/360_1.img" 360 yes "${BOOT_FILES[@]}"
    make_image "$OUTPUT_DIR/360/360_2.img" 360 MWB360DISK2 no
    copy_payload "$payload" "$OUTPUT_DIR/360/360_2.img" "${APP_FILES[@]}" || die '360 KiB disk 2 exceeds capacity'
    finish_image "$payload" "$OUTPUT_DIR/360/360_2.img" 360 no "${APP_FILES[@]}"
  else
    finish_image "$payload" "$OUTPUT_DIR/360/360_1.img" 360 yes "${PAYLOAD_FILES[@]}"
  fi
}

# Function: build_standard_images
# Build the 720, 1200 and 1440 KiB editions from the file table.
build_standard_images () {
  local payload size

  for size in "${STANDARD_SIZES[@]}"; do
    payload="$STAGE_DIR/payload-$size"
    prepare_payload "$payload" "$size" standard "$size"

    validate_boot_payload "${PAYLOAD_FILES[@]}"
    make_image "$OUTPUT_DIR/$size/${size}_1.img" "$size" "MWB$size" yes
    copy_payload "$payload" "$OUTPUT_DIR/$size/${size}_1.img" "${PAYLOAD_FILES[@]}" || die "full payload does not fit $size KiB"
    finish_image "$payload" "$OUTPUT_DIR/$size/${size}_1.img" "$size" yes "${PAYLOAD_FILES[@]}"
  done
}

# Function: build_portable
# Assemble a flat portable distribution using the same file table and overrides.
build_portable () {
  local portable_dir="$STAGE_DIR/portable/MWB"
  local archive="$STAGE_DIR/portable/MWB.ZIP" archive_bytes

  prepare_payload "$portable_dir" PORTABLE portable

  echo 'Package portable DOS distribution'
  (
    cd "$portable_dir"
    zip -q "$archive" "${PAYLOAD_FILES[@]}"
  )

  write_manifest "$portable_dir" "$archive" PORTABLE no "" "${PAYLOAD_FILES[@]}" || die "cannot write manifest: $archive"

  {
    echo
    echo 'Portable payload (bytes):'
    report_payload "$portable_dir" "${PAYLOAD_FILES[@]}" || die "cannot write payload report: $archive"
    archive_bytes="$(bytes "$archive")" || die "cannot read archive size: $archive"
    echo "format: ${archive##*/} ($archive_bytes bytes)"
    (cd "${archive%/*}" && unzip -l "${archive##*/}") || die "cannot list archive: $archive"
  } | tee -a "$archive.manifest.txt" || die "cannot write archive report: $archive"
}

# Function: publish_outputs
# Publish the staged floppy images and portable distribution after the build.
publish_outputs () {
  publish_images

  mkdir -p "$PORTABLE_DIR"
  rm -rf "$PORTABLE_DIR/MWB"
  mv -f "$STAGE_DIR/portable/MWB" "$STAGE_DIR/portable/MWB.ZIP" "$STAGE_DIR/portable/MWB.ZIP.manifest.txt" "$PORTABLE_DIR/"
}

# -----------------------
# Init
# -----------------------

parse_args "$@"
check_tools zip mmd
check_metadata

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
load_files 360boot 360app standard portable 360 "${STANDARD_SIZES[@]}"
fetch_sources
prepare_archive_manifest
prepare_boot_sector

build_portable
build_360
build_standard_images
publish_outputs

echo "Images and manifests: $IMAGE_DIR"
echo "Portable distribution: $PORTABLE_DIR"
