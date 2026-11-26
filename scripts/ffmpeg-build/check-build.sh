#!/usr/bin/env bash
# The checks that prove a lean FFmpeg build is what card 202611269jib
# allows: FFmpeg's own code, hardware decoding, zlib and dav1d (plus libva
# on Linux), under the LGPL, with nothing GPL or nonfree enabled. build.sh
# runs them on every build and refuses to pack one that fails;
# scripts/tests/ffmpeg-build-checks.sh runs them on made-up builds.
#
#   check-build.sh configure <target> <configure output> <config.h>
#       What configure reports: the licence, the external libraries and
#       the hardware ones (each exactly the expected list, so anything
#       added, by autodetection or by hand, fails), and config.h's GPL,
#       nonfree and version3 switches all off.
#   check-build.sh imports <target> <dir>
#       Every shared library and program in <dir> loads only FFmpeg's own
#       libraries, libva's (Linux) and the operating system's: nothing else
#       was linked in that would have to ship, or whose source would have to
#       be published. On Linux, the libva built here is only in
#       lib/libva-fallback, out of the folder FFmpeg's RUNPATH searches,
#       so a system's libva always wins over it.
#
# <target> is linux64 or win64. Exits non-zero, saying why, on a failure.
set -euo pipefail

# What configure lists under "External libraries:" and under "External
# libraries providing hardware acceleration:", sorted
external_expected="libdav1d zlib"
hardware_expected_win64="cuda d3d11va d3d12va ffnvcodec nvdec vulkan"
hardware_expected_linux64="cuda ffnvcodec nvdec vaapi vulkan"
license_expected="LGPL version 2.1 or later"

# What nomnom needs of FFmpeg, which configure must list as enabled
# (alongside everything else of FFmpeg's own): decoding the footage it
# cuts (H.264, HEVC, ProRes, AV1, VP9, AAC and PCM sound, in MOV, MP4 and
# Matroska), its proxies (MJPEG both ways), writing trimmed MOV and MP4,
# and each hardware decoder it opens for those codecs
needed_decoders="aac av1 h264 hevc libdav1d mjpeg pcm_s16le pcm_s24le prores vp9"
needed_encoders="mjpeg"
needed_demuxers="matroska mov"
needed_muxers="mov mp4"
needed_hwaccels_win64="av1_d3d11va av1_d3d12va av1_nvdec h264_d3d11va h264_d3d12va h264_nvdec hevc_d3d11va hevc_d3d12va hevc_nvdec prores_vulkan vp9_d3d11va vp9_d3d12va vp9_nvdec"
needed_hwaccels_linux64="av1_nvdec av1_vaapi h264_nvdec h264_vaapi hevc_nvdec hevc_vaapi prores_vulkan vp9_nvdec vp9_vaapi"

# Libraries a build's binaries may load besides FFmpeg's own: the
# operating system's. On Windows, DLLs every Windows 10 and 11 has (UCRT's
# api-ms-win-crt-* sets included); on Linux, glibc's, libva's (the
# system's, or the fallback that ships with FFmpeg) and libdrm (which
# libva-drm needs and every desktop with a GPU driver has).
own_win64='^(avcodec|avfilter|avformat|avutil|swresample|swscale)-[0-9]+\.dll$'
system_win64='^(advapi32|bcrypt|cfgmgr32|gdi32|kernel32|ole32|oleaut32|psapi|secur32|shell32|shlwapi|user32|ws2_32|api-ms-win-crt-[a-z0-9-]+)\.dll$'
own_linux64='^lib(avcodec|avfilter|avformat|avutil|swresample|swscale)\.so\.[0-9]+$'
system_linux64='^(libc\.so\.6|libm\.so\.6|libpthread\.so\.0|libdl\.so\.2|librt\.so\.1|ld-linux-x86-64\.so\.2|libva\.so\.2|libva-drm\.so\.2|libdrm\.so\.2)$'

fail() {
  echo "check-build: $*" >&2
  exit 1
}

usage() {
  echo "usage: $0 configure <linux64|win64> <configure output> <config.h>" >&2
  echo "       $0 imports <linux64|win64> <dir>" >&2
  exit 2
}

# The words configure printed under the heading $1, up to the next blank
# line, one per line and sorted
listed_under() {
  awk -v heading="$1" '
    $0 == heading { inside = 1; next }
    inside && NF == 0 { exit }
    inside { for (i = 1; i <= NF; i++) print $i }
  ' "$2" | sort
}

# Fails unless the words under heading $1 in $2 are exactly $3
expect_listed() {
  local heading=$1 output=$2 expected=$3 found
  grep -qxF "$heading" "$output" || fail "configure printed no \"$heading\" list"
  found=$(listed_under "$heading" "$output" | tr '\n' ' ' | sed 's/ $//')
  expected=$(printf '%s\n' $expected | sort | tr '\n' ' ' | sed 's/ $//')
  [ "$found" = "$expected" ] ||
    fail "configure's \"$heading\" is \"$found\", expected exactly \"$expected\""
}

# Fails unless every word of $3 is under heading $1 in $2
expect_enabled() {
  local heading=$1 output=$2 needed=$3 listed word
  grep -qxF "$heading" "$output" || fail "configure printed no \"$heading\" list"
  listed=$(listed_under "$heading" "$output")
  for word in $needed; do
    grep -qxF "$word" <<<"$listed" || fail "configure's \"$heading\" lacks $word, which nomnom needs"
  done
}

check_configure() {
  local target=$1 output=$2 config_h=$3 hardware hwaccels license
  case $target in
    win64) hardware=$hardware_expected_win64 hwaccels=$needed_hwaccels_win64 ;;
    linux64) hardware=$hardware_expected_linux64 hwaccels=$needed_hwaccels_linux64 ;;
    *) usage ;;
  esac
  [ -f "$output" ] || fail "no configure output at $output"
  [ -f "$config_h" ] || fail "no config.h at $config_h"

  license=$(sed -n 's/^License: //p' "$output")
  [ "$license" = "$license_expected" ] ||
    fail "configure's licence is \"$license\", expected \"$license_expected\""
  expect_listed "External libraries:" "$output" "$external_expected"
  expect_listed "External libraries providing hardware acceleration:" "$output" "$hardware"
  expect_enabled "Enabled decoders:" "$output" "$needed_decoders"
  expect_enabled "Enabled encoders:" "$output" "$needed_encoders"
  expect_enabled "Enabled demuxers:" "$output" "$needed_demuxers"
  expect_enabled "Enabled muxers:" "$output" "$needed_muxers"
  expect_enabled "Enabled hwaccels:" "$output" "$hwaccels"

  # The switches the licence comes from, as the library is compiled
  local switch
  for switch in GPL NONFREE VERSION3; do
    grep -qx "#define CONFIG_$switch 0" "$config_h" ||
      fail "config.h doesn't have CONFIG_$switch off"
  done
  echo "check-build: configure: $license_expected; external: $external_expected; hardware: $hardware"
}

# The libraries the binary $2 loads, one per line, as named in it
imports_of() {
  case $1 in
    win64)
      x86_64-w64-mingw32-objdump -p "$2" | sed -n 's/^[[:space:]]*DLL Name: //p'
      ;;
    linux64)
      readelf --dynamic --wide "$2" | sed -n 's/.*(NEEDED).*Shared library: \[\(.*\)\]/\1/p'
      ;;
  esac
}

check_imports() {
  local target=$1 dir=$2 own system binary import checked=0
  case $target in
    win64) own=$own_win64 system=$system_win64 ;;
    linux64) own=$own_linux64 system=$system_linux64 ;;
    *) usage ;;
  esac
  [ -d "$dir" ] || fail "no folder $dir"
  while IFS= read -r binary; do
    checked=$((checked + 1))
    while IFS= read -r import; do
      [ -n "$import" ] || continue
      # Windows names DLLs case-insensitively, and binaries spell them
      # either way
      local name=$import
      [ "$target" = win64 ] && name=$(printf '%s' "$import" | tr 'A-Z' 'a-z')
      [[ $name =~ $own || $name =~ $system ]] ||
        fail "$(basename "$binary") loads $import, which is neither FFmpeg's nor the system's"
    done < <(imports_of "$target" "$binary")
  done < <(
    case $target in
      win64) find "$dir" -type f \( -iname '*.dll' -o -iname '*.exe' \) ;;
      # Each library once (not its symlinks), and the programs
      linux64) find "$dir" -type f \( -name '*.so.*' -o -perm -u+x \) ;;
    esac | sort
  )
  [ "$checked" -gt 0 ] || fail "no binaries in $dir"
  if [ "$target" = linux64 ]; then
    local misplaced
    misplaced=$(find "$dir" -name 'libva*.so*' ! -path '*/lib/libva-fallback/*' | sort | head -n 1)
    [ -z "$misplaced" ] ||
      fail "$misplaced would win over the system's libva: it belongs in lib/libva-fallback"
  fi
  echo "check-build: imports: $checked binaries load only FFmpeg's and the system's libraries"
}

[ $# -ge 1 ] || usage
case $1 in
  configure) [ $# -eq 4 ] || usage; check_configure "$2" "$3" "$4" ;;
  imports) [ $# -eq 3 ] || usage; check_imports "$2" "$3" ;;
  *) usage ;;
esac
