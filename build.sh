#!/usr/bin/env bash
# TPC-mwbrowser, DOS browsing environment.
# build script for floppy images and flat file distribution.

set -euo pipefail
export LC_ALL=C

VERSION="0.3"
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
STANDARD_SIZES=(720 1200 1440)

PINS=()
FILE_ROWS=()
PAYLOAD_FILES=()
BOOT_FILES=()
APP_FILES=()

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

# Function: load_sources
# Read and validate the external, pipe separated package source table.
load_sources () {
  local line id name url digest ver lic extra previous previous_id previous_name

  [ -f "$SOURCES_FILE" ] || die "missing source table: $SOURCES_FILE"

  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in
      ''|\#*) continue ;;
    esac

    IFS='|' read -r id name url digest ver lic extra <<< "$line"
    [[ "$id" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "invalid component ID: $id"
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

  archive_name bootsector >/dev/null || die "missing source component: bootsector"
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

# Function: checksum
# Calculate a SHA1 or SHA256 digest on Linux or macOS.
# Parameters:
# - $1: SHA algorithm (1 or 256)
# - $2: File path
checksum () {
  local algorithm="$1" filename="$2"
  
  shasum -a $algorithm "$filename" | awk '{print $1}'
}

# Function: check_digest
# Verify an archive against its configured checksum.
# Parameters:
# - $1: File path
# - $2: Expected digest (SHA256 or sha1:...)
check_digest () {
  local algorithm=256 expected="$2"

  if [[ "$expected" == sha1:* ]]; then
    algorithm=1
    expected="${expected#sha1:}"
  fi
  shasum -a $algorithm -c -s <<< "$expected  $1"
}

# Function: fetch
# Reuse a valid archive or download, verify and cache a replacement.
# Parameters:
# - $1: Cache filename
# - $2: Source URL
# - $3: Expected checksum
fetch () (
  local name="$1" url="$2" digest="$3"
  local dst="$CACHE_DIR/$name" tmp

  if [ "$REFRESH" = no ] && [ -f "$dst" ]; then
    if check_digest "$dst" "$digest"; then
      echo "cache : $name (checksum OK)"
      return 0
    fi
    echo "cache : $name invalid or outdated; downloading again"
  fi

  # Download outside the synced project directory.
  tmp="$(mktemp "${TMPDIR:-/tmp}/download.XXXXXXXX")"
  trap 'rm -f "$tmp"' EXIT

  echo "fetch : $url"
  curl -fsSL --retry 2 -o "$tmp" "$url" || die "download failed: $url"

  cp "$tmp" "$STAGE_DIR/$name"
  check_digest "$STAGE_DIR/$name" "$digest" || die "checksum mismatch: $name"
  mv -f "$STAGE_DIR/$name" "$dst"

  echo "fetch : $name (checksum OK)"
)

# Function: fetch_sources
# Fetch all configured upstream packages.
fetch_sources () {
  local row id name url digest ver lic

  choose_refresh

  for row in "${PINS[@]}"; do
    IFS='|' read -r id name url digest ver lic <<< "$row"
    fetch "$name" "$url" "$digest"
  done
}

# Function: extract
# Extract a ZIP member by exact archive path or case insensitive basename,
# preferring a unique BIN entry when multiple basenames match.
# Parameters:
# - $1: Component ID
# - $2: Filename or exact archive path
# - $3: Destination path
extract () {
  local component="$1" name="$2" out="$3"
  local archive zip list

  archive="$(archive_name "$component")" || die "unknown component: $component"
  zip="$CACHE_DIR/$archive"

  list="$name"
  if [[ "$name" != */* ]]; then
    list="$(unzip -Z1 "$zip" | awk -F/ -v n="$name" 'toupper($NF)==toupper(n) {print}')"
    if [[ "$list" == *$'\n'* ]]; then
      list="$(printf '%s\n' "$list" | awk 'toupper($0) ~ /(^|\/)BIN\//')"
      [ -n "$list" ] || die "ambiguous $name in $archive"
    fi
    [ -n "$list" ] || die "$name missing in $archive"
    [[ "$list" != *$'\n'* ]] || die "ambiguous $name in $archive"
  fi

  unzip -p "$zip" "$list" > "$out" || die "cannot extract $list"
  [ -s "$out" ] || die "empty file: $list"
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

# Function: copy_distfile
# Copy a local distribution file, preferring the build specific variant.
# Parameters:
# - $1: Relative source path in DISTFILES
# - $2: Destination path
# - $3: Floppy format in KiB or PORTABLE
copy_distfile () {
  local file="$1" out="$2" format="$3"
  local source="$DISTFILES_DIR/$file"
  local variant="$DISTFILES_DIR/${file%.*}.${format}.${file##*.}"

  if [ -f "$variant" ]; then
    source="$variant"
  fi
  cp "$source" "$out"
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

# Function: compress_payload
# Compress the selected executables using 8086 compatible UPX compression.
# Parameters:
# - $1: Payload directory
# - $2 onwards: Payload filenames
compress_payload () {
  local payload="$1" file
  shift

  for file in "$@"; do
    if deark -l "$payload/$file" 2>&1 |
      grep -F 'compressed with PKLITE' >/dev/null; then

      echo "Decompress PKLITE: $file"

      deark -m pklite -od "$STAGE_DIR" "$payload/$file"
      mv -f "$STAGE_DIR/output.000.exe" "$payload/$file"
    fi

    upx --8086 --best "$payload/$file"
    upx -t "$payload/$file"
  done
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

# Function: bytes
# Determine the exact length of a file.
# Parameters:
# - $1: File path
bytes () {
  wc -c < "$1" | tr -d ' '
}

# Function: free_bytes
# Obtain the actual free space of a formatted floppy image using mtools.
# Parameters:
# - $1: Image path
free_bytes () {
  local actual

  actual="$(mdir -i "$1" :: | awk '/bytes free/ {gsub(/[^0-9]/,"",$0); print $0}')" || return 1
  case "$actual" in
    ''|*[!0-9]*) return 1 ;;
  esac
  printf '%s\n' "$actual"
}

# Function: prepare_boot_sector
# Extract the FreeDOS FAT12 boot sector from the pinned donor floppy image.
prepare_boot_sector () {
  extract bootsector 720k/x86BOOT.img "$STAGE_DIR/x86BOOT.img"
  dd if="$STAGE_DIR/x86BOOT.img" bs=512 count=1 of="$STAGE_DIR/boot.bin" 2>/dev/null
  [ "$(bytes "$STAGE_DIR/boot.bin")" = 512 ] || die 'invalid boot sector'
}

# Function: prepare_archive_manifest
# Calculate upstream archive information once for all image manifests.
prepare_archive_manifest () {
  local row id name url digest ver lic verification

  # I keep my local repos on OneDrive, which is sync'ed across multiple machines.
  # However, that causes sometimes issue du to delays when synchronization occurs.
  # Adding this little sleep here helps to avoid race conditions with OneDrive synchronization.
  # It's totally not needed when you don't use OneDrive for your local repositories.
  sleep 1

  {
    echo 'Upstream archives:'
    for row in "${PINS[@]}"; do
      IFS='|' read -r id name url digest ver lic <<< "$row"
      case "$digest" in
        sha1:*) verification="sha1 ${digest#sha1:}" ;;
        *) verification="sha256 $digest" ;;
      esac
      printf '%s\n  url: %s\n  sha256: %s\n  verification: %s\n  license: %s\n' \
        "$ver" "$url" "$(checksum 256 "$CACHE_DIR/$name")" "$verification" "$lic"
    done
  } > "$ARCHIVE_MANIFEST_FILE"
}

# Function: write_manifest
# Record the distribution identity, archive provenance and payload hashes.
# Parameters:
# - $1: Payload directory
# - $2: Image or ZIP archive path
# - $3: Size in KiB or PORTABLE
# - $4: Bootable (yes/no)
# - $5: Actual free bytes (empty for PORTABLE)
# - $6 onwards: Payload filenames
write_manifest () {
  local payload="$1" artifact="$2" size="$3" boot="$4" actual="$5"
  local file kind=image
  shift 5

  if [ "$size" = PORTABLE ]; then
    kind=archive
  fi

  {
    echo 'project: TPC-mwbrowser'
    echo "builder_version: $VERSION"
    echo "$kind: ${artifact##*/}"
    if [ "$kind" = image ]; then
      echo "geometry_kib: $size"
      echo "bootable_by_design: $boot"
      echo "free_bytes: $actual"
    else
      echo "archive_bytes: $(bytes "$artifact")"
      echo "bootable_by_design: $boot"
    fi
    echo "built_utc: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "${kind}_sha256: $(checksum 256 "$artifact")"
    echo
    cat "$ARCHIVE_MANIFEST_FILE"
    echo
    echo 'Files (bytes, SHA256):'
    for file in "$@"; do
      printf '%s %s %s\n' "$file" "$(bytes "$payload/$file")" "$(checksum 256 "$payload/$file")"
    done
  } > "$artifact.manifest.txt"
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

# Function: report_payload
# Display the size of each file in a payload.
# Parameters:
# - $1: Payload directory
# - $2 onwards: Payload filenames
report_payload () {
  local payload="$1" file
  shift

  for file in "$@"; do
    printf '%-14s %9d\n' "$file" "$(bytes "$payload/$file")"
  done | sort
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
