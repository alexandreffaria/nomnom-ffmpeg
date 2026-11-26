#!/usr/bin/env bash
# Builds nomnom's lean LGPL FFmpeg (decision card 202611269jib) for one
# target, inside the image scripts/ffmpeg-build/Dockerfile describes;
# build-in-docker.sh runs it there. Not for running on a host.
#
#   build.sh <linux64|win64> <downloads> <out>
#
# FFmpeg 9.0 with all of its own code, and of everything else only:
# hardware decoding (D3D11VA, D3D12VA, NVDEC and Vulkan on Windows; VAAPI,
# NVDEC and Vulkan on Linux), zlib and dav1d (AV1). Autodetection is off,
# so nothing on the build machine slips in; check-build.sh then proves what
# configure enabled and what the binaries load.
#
# <downloads> caches sources.txt's files, each checked against its
# SHA-256 (downloaded when missing). <out> receives:
#   <name>.zip (win64) or <name>.tar.xz (linux64)
#       the build, laid out like BtbN's (bin, lib, include, LICENSE.txt)
#       plus licenses/ and BUILDINFO.txt, in one folder named <name>
#   ffmpeg-n<version>-<revision>-source.tar.xz
#       what both targets' libraries are built from: every "source" in
#       sources.txt as downloaded, and this recipe; the same file from
#       either target's build
#   SHA256SUMS-<target>.txt
# where <name> is ffmpeg-n<version>-<revision>-<target>-lgpl-shared-<major.minor>.
#
# JOBS sets how many compiles run at once (default: every CPU); they run
# at the lowest priority, so a build doesn't take the machine from its
# user. Every file in the archives is dated by FFmpeg's release, so the
# same inputs pack the same way.
set -euo pipefail

if [ $# -ne 3 ]; then
  echo "usage: $0 <linux64|win64> <downloads> <out>" >&2
  exit 2
fi
target=$1
downloads=$2
out=$3
case $target in
  linux64 | win64) ;;
  *) echo "$0: unknown target $target (linux64 or win64)" >&2; exit 2 ;;
esac

recipe=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
revision=$(tr -d '[:space:]' <"$recipe/REVISION")
jobs=${JOBS:-$(nproc)}
work=/work
src=$work/src
prefix=$work/prefix
tools=$work/tools
mkdir -p "$downloads" "$out" "$src" "$prefix/include" "$prefix/lib/pkgconfig" "$tools" "$work/logs"

# Runs step $1 with its output in logs/$1.log, printing the end of that
# when the step fails
logged() {
  local log=$work/logs/$1.log
  shift
  if ! "$@" >"$log" 2>&1; then
    tail -n 40 "$log" >&2
    echo "failed: $*" >&2
    exit 1
  fi
}
# The same for a compile, at the lowest priority
low() {
  local step=$1
  shift
  logged "$step" nice -n 19 "$@"
}

# sources.txt's entries, one per line: kind, targets, file, sha256, url
all_entries() {
  grep -v '^[[:space:]]*\(#\|$\)' "$recipe/sources.txt"
}

# The entries this build needs: its target's, and every source (the
# source archive holds both targets')
needed_entries() {
  all_entries | awk -v target="$target" '
    $1 == "source" { print; next }
    { n = split($2, t, ","); for (i = 1; i <= n; i++) if (t[i] == target) print }'
}

# The file of the one entry whose file name starts with $1
file_of() {
  local files
  files=$(all_entries | awk -v stem="$1" 'index($3, stem) == 1 { print $3 }')
  if [ -z "$files" ] || [ "$(printf '%s\n' "$files" | wc -l)" -ne 1 ]; then
    echo "sources.txt needs exactly one $1 entry" >&2
    exit 1
  fi
  printf '%s' "$files"
}

# Fetches each needed entry once, refusing a file whose checksum doesn't
# match its pin
fetch() {
  local kind targets file sha url
  while read -r kind targets file sha url; do
    if [ -f "$downloads/$file" ] && echo "$sha  $downloads/$file" | sha256sum --check --status; then
      continue
    fi
    echo "Downloading $file"
    curl --fail --silent --show-error --location --output "$downloads/$file.part" "$url"
    if ! echo "$sha  $downloads/$file.part" | sha256sum --check --status; then
      echo "$file doesn't match its pinned SHA-256" >&2
      exit 1
    fi
    mv "$downloads/$file.part" "$downloads/$file"
  done < <(needed_entries)
}

# Unpacks the downloaded $1 into $2, without its top folder
unpack() {
  mkdir -p "$2"
  tar --extract --no-same-owner --file "$downloads/$1" --directory "$2" --strip-components=1
}

fetch

ffmpeg_file=$(file_of ffmpeg-)
version=${ffmpeg_file#ffmpeg-}
version=${version%.tar.xz}
major_minor=$(echo "$version" | cut -d. -f1-2)
name=ffmpeg-n$version-$revision-$target-lgpl-shared-$major_minor
source_name=ffmpeg-n$version-$revision-source

for stem in ffmpeg dav1d zlib nv-codec-headers Vulkan-Headers SPIRV-Headers; do
  unpack "$(file_of "$stem-")" "$src/$stem"
done
# FFmpeg's release date, from its tarball: the date every packed file gets
epoch=$(stat -c %Y "$src/ffmpeg/RELEASE")
# glslang's release has no top folder
mkdir -p "$tools/glslang"
tar --extract --no-same-owner --file "$downloads/$(file_of glslang-)" --directory "$tools/glslang"
export PATH=$tools/glslang/bin:$PATH

# pkg-config sees only what is built here (and, on Linux, libdrm below)
export PKG_CONFIG_LIBDIR=$prefix/lib/pkgconfig
export PKG_CONFIG_PATH=
if [ "$target" = win64 ]; then
  unpack "$(file_of llvm-mingw-)" "$tools/llvm-mingw"
  export PATH=$tools/llvm-mingw/bin:$PATH
  host=x86_64-w64-mingw32
  cat >"$work/cross.meson" <<EOF
[binaries]
c = '$host-clang'
cpp = '$host-clang++'
ar = '$host-ar'
strip = '$host-strip'
windres = '$host-windres'
pkg-config = 'pkg-config'

[host_machine]
system = 'windows'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF
  meson_cross=(--cross-file "$work/cross.meson")
else
  unpack "$(file_of libva-)" "$src/libva"
  # And the system's libdrm, which libva-drm (VAAPI's DRM display, the
  # one FFmpeg opens) is built against and loads
  export PKG_CONFIG_LIBDIR=$PKG_CONFIG_LIBDIR:/usr/lib/x86_64-linux-gnu/pkgconfig:/usr/share/pkgconfig
  meson_cross=()
fi

echo "Headers: nv-codec-headers, Vulkan, SPIR-V"
logged nv-codec-headers make -C "$src/nv-codec-headers" PREFIX="$prefix" install
# Headers only: FFmpeg loads the Vulkan loader at run time
cp -r "$src/Vulkan-Headers/include/vulkan" "$src/Vulkan-Headers/include/vk_video" "$prefix/include/"
cp -r "$src/SPIRV-Headers/include/spirv" "$prefix/include/"

echo "zlib (static)"
if [ "$target" = win64 ]; then
  low zlib make -C "$src/zlib" -f win32/Makefile.gcc -j"$jobs" PREFIX=$host- CC=$host-clang libz.a
else
  logged zlib-configure env --chdir="$src/zlib" CFLAGS='-O2 -fPIC' ./configure --static --prefix="$prefix"
  low zlib make -C "$src/zlib" -j"$jobs" libz.a
fi
cp "$src/zlib/zlib.h" "$src/zlib/zconf.h" "$prefix/include/"
cp "$src/zlib/libz.a" "$prefix/lib/"

# Meson never downloads (--wrap-mode=nodownload): a subproject wrap the
# options reach fails the build instead of fetching an unpinned input
echo "dav1d (static)"
logged dav1d-setup meson setup "${meson_cross[@]}" "$work/dav1d" "$src/dav1d" \
  --prefix="$prefix" --libdir=lib --buildtype=release --default-library=static \
  --wrap-mode=nodownload \
  -Db_staticpic=true -Denable_tools=false -Denable_tests=false -Denable_examples=false
low dav1d ninja -C "$work/dav1d" -j"$jobs" install

if [ "$target" = linux64 ]; then
  echo "libva (shared, the fallback for systems without one)"
  # The drivers are the system's: the folders Debian and Ubuntu, Fedora,
  # and Arch keep them in, searched in that order
  logged libva-setup meson setup "$work/libva" "$src/libva" \
    --prefix="$prefix" --libdir=lib --buildtype=release --wrap-mode=nodownload \
    -Ddriverdir=/usr/lib/x86_64-linux-gnu/dri:/usr/lib64/dri:/usr/lib/dri:/usr/local/lib/dri \
    -Dwith_x11=no -Dwith_glx=no -Dwith_wayland=no -Denable_docs=false
  low libva ninja -C "$work/libva" -j"$jobs" install
fi

echo "FFmpeg $version"
configure=(
  --prefix="$prefix"
  --enable-shared --disable-static
  # Nothing found on the build machine is used unless enabled below
  --disable-autodetect
  # except iconv (subtitles' character sets), which configure still
  # enables where the C library has it, as glibc does
  --disable-iconv
  # avdevice (capture devices) and ffplay aren't anything nomnom uses
  --disable-debug --disable-doc --disable-ffplay --disable-avdevice
  --pkg-config=pkg-config --pkg-config-flags=--static
  --extra-cflags="-I$prefix/include" --extra-ldflags="-L$prefix/lib"
  --extra-version="$revision"
  --enable-zlib --enable-libdav1d
  --enable-ffnvcodec --enable-cuda --enable-nvdec
  --enable-vulkan
)
if [ "$target" = win64 ]; then
  configure+=(
    --target-os=mingw32 --arch=x86_64 --cross-prefix=$host-
    --cc=$host-clang --cxx=$host-clang++
    --enable-w32threads
    # No build time in the DLLs' headers, so the same inputs give the same
    # bytes
    --extra-ldflags=-Wl,--no-insert-timestamp
    --enable-d3d11va --enable-d3d12va
    # The screen-capture source is C++ and would make avfilter load the
    # toolchain's C++ runtime (libc++.dll), another library to ship
    --disable-filter=gfxcapture
  )
else
  configure+=(
    --enable-pthreads
    --enable-vaapi
  )
fi
mkdir -p "$work/ffmpeg"
cd "$work/ffmpeg"
if ! "$src/ffmpeg/configure" "${configure[@]}" >"$work/configure.txt" 2>&1; then
  tail -n 40 ffbuild/config.log >&2 || true
  echo "FFmpeg's configure failed" >&2
  exit 1
fi
bash "$recipe/check-build.sh" configure "$target" "$work/configure.txt" "$work/ffmpeg/config.h"
low ffmpeg make -j"$jobs"
logged ffmpeg-install make install
cd "$work"

stage=$work/stage/$name
mkdir -p "$stage/lib" "$stage/licenses"
cp -r "$prefix/bin" "$stage/"
# FFmpeg's own headers only: the build-only ones (zlib, dav1d, NVDEC,
# Vulkan, SPIR-V, libva) aren't part of what nomnom builds against
mkdir -p "$stage/include"
cp -r "$prefix"/include/libav* "$prefix"/include/libsw* "$stage/include/"
if [ "$target" = win64 ]; then
  # The import libraries (MSVC's .lib, which FFmpeg installs beside the
  # DLLs, and MinGW's .dll.a) and .def files, all in lib as in BtbN's
  mv "$stage"/bin/*.lib "$stage/lib/"
  cp "$prefix"/lib/*.dll.a "$prefix"/lib/*.def "$stage/lib/"
else
  cp -a "$prefix"/lib/libav*.so* "$prefix"/lib/libsw*.so* "$stage/lib/"
  # The programs find the libraries beside them wherever the build is
  # unpacked, and each library its neighbours
  patchelf --set-rpath "\$ORIGIN/../lib" "$stage/bin/ffmpeg" "$stage/bin/ffprobe"
  find "$stage/lib" -type f -name '*.so.*' -exec patchelf --set-rpath "\$ORIGIN" {} \;
  # libva is the system's whenever it has one: a system's libva loads the
  # drivers built for it, which a libva older than they are can't. So the
  # copy built here stays out of the folder RUNPATH searches, in
  # lib/libva-fallback, which whatever starts nomnom puts on the library
  # path only where no libva is installed (and so no VAAPI driver either:
  # the copy is there so FFmpeg loads, nomnom then decodes on the CPU).
  # FFmpeg is built against the oldest libva it may meet (sources.txt), so
  # it calls nothing a system's libva lacks.
  mkdir "$stage/lib/libva-fallback"
  cp -a "$prefix"/lib/libva.so* "$prefix"/lib/libva-drm.so* "$stage/lib/libva-fallback/"
  find "$stage/lib/libva-fallback" -type f -name '*.so.*' -exec patchelf --set-rpath "\$ORIGIN" {} \;
fi
bash "$recipe/check-build.sh" imports "$target" "$stage"

# FFmpeg is LGPL 2.1 or later as configured here; each library built in
# keeps its notice, which its licence asks to go with the binaries
cp "$src/ffmpeg/COPYING.LGPLv2.1" "$stage/LICENSE.txt"
cp "$src/dav1d/COPYING" "$stage/licenses/dav1d.txt"
cp "$src/zlib/LICENSE" "$stage/licenses/zlib.txt"
# nv-codec-headers' notice is in each header (MIT)
sed -n '2,/\*\//p' "$src/nv-codec-headers/include/ffnvcodec/dynlink_loader.h" |
  sed 's/^ \*\/\{0,1\} \{0,1\}//' >"$stage/licenses/nv-codec-headers.txt"
# Vulkan-Headers is Apache-2.0 or MIT; LICENSE.md only names them, the
# texts are in LICENSES/
cp "$src/Vulkan-Headers/LICENSE.md" "$stage/licenses/Vulkan-Headers.md"
cp "$src/Vulkan-Headers/LICENSES/Apache-2.0.txt" "$stage/licenses/Vulkan-Headers-Apache-2.0.txt"
cp "$src/Vulkan-Headers/LICENSES/MIT.txt" "$stage/licenses/Vulkan-Headers-MIT.txt"
cp "$src/SPIRV-Headers/LICENSE" "$stage/licenses/SPIRV-Headers.txt"
if [ "$target" = linux64 ]; then
  cp "$src/libva/COPYING" "$stage/licenses/libva.txt"
fi

# The configure line, as `ffmpeg -version` prints it (from config.h, as
# the Windows programs don't run here)
configure_line=$(sed -n 's/^#define FFMPEG_CONFIGURATION "\(.*\)"$/\1/p' "$work/ffmpeg/config.h")
{
  echo "$name"
  echo
  echo "nomnom's lean LGPL build of FFmpeg $version (decision card 202611269jib),"
  echo "made by scripts/ffmpeg-build/build.sh in nomnom's repository. Its"
  echo "complete source, with that recipe, is $source_name.tar.xz."
  echo
  echo "configuration: $configure_line"
  echo
  sed -n '/^License: /p' "$work/configure.txt"
  echo
  sed -n '/^External libraries:$/,/^$/p;/^External libraries providing hardware acceleration:$/,/^$/p' "$work/configure.txt"
  echo "Inputs (scripts/ffmpeg-build/sources.txt; source: built in, tool: only ran"
  echo "during the build):"
  needed_entries | awk '{ printf "  %-6s %s\n         sha256 %s\n", $1, $3, $4 }'
} >"$stage/BUILDINFO.txt"

# Archives that pack the same way every time: names sorted, owners and
# dates fixed
pack_tar() {
  tar --create --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$epoch" \
    --directory "$1" "$2" | xz -9 --threads=1 >"$3"
}

echo "Packing"
rm -f "$out/$name.zip" "$out/$name.tar.xz"
if [ "$target" = win64 ]; then
  archive=$name.zip
  find "$work/stage" -exec touch --no-dereference --date="@$epoch" {} +
  (cd "$work/stage" && find "$name" -print | LC_ALL=C sort | TZ=UTC zip -q -X "$out/$archive" -@)
else
  archive=$name.tar.xz
  pack_tar "$work/stage" "$name" "$out/$archive"
fi

# The source: every "source" input exactly as downloaded, and the recipe
source_stage=$work/source/$source_name
mkdir -p "$source_stage/sources" "$source_stage/recipe"
all_entries | awk '$1 == "source" { print $3 }' |
  while read -r file; do cp "$downloads/$file" "$source_stage/sources/"; done
cp "$recipe"/* "$source_stage/recipe/"
# Modes fixed too: copied from a mounted folder they are whatever the
# host's file system reports
chmod 644 "$source_stage"/sources/* "$source_stage"/recipe/*
chmod 755 "$source_stage"/recipe/*.sh
cat >"$source_stage/README.txt" <<EOF
The complete source of nomnom's FFmpeg $version builds ($revision) for
Windows x64 and Linux x86-64: the libraries named
ffmpeg-n$version-$revision-<target>-lgpl-shared-$major_minor.

sources/   every library built into them, as downloaded from upstream (each
           one's URL and SHA-256 are in recipe/sources.txt): FFmpeg, dav1d,
           zlib, nv-codec-headers, Vulkan-Headers and SPIRV-Headers, and
           libva for Linux
recipe/    how they are built: recipe/build.sh, run in the image
           recipe/Dockerfile describes, as recipe/build-in-docker.sh does
           (bash recipe/build-in-docker.sh all <out>); recipe/check-build.sh
           checks that each build is LGPL and links nothing else

FFmpeg is licensed under the GNU LGPL 2.1 or later; each other library's
licence is in its own tarball.
EOF
pack_tar "$work/source" "$source_name" "$out/$source_name.tar.xz.part"
mv "$out/$source_name.tar.xz.part" "$out/$source_name.tar.xz"

(cd "$out" && sha256sum "$archive" "$source_name.tar.xz" >"SHA256SUMS-$target.txt")
echo "Built $out/$archive"
