#!/usr/bin/env bash
# Builds nomnom's lean LGPL FFmpeg (decision card 202611269jib) in Docker,
# from the pinned sources in sources.txt beside this script.
#
#   scripts/ffmpeg-build/build-in-docker.sh <linux64|win64|all> [out]
#
# Runs on any machine with Docker: Linux, or Windows from Git Bash (Docker
# Desktop). Both targets build in the same Ubuntu 22.04 image (Dockerfile
# here), Windows cross-compiled with llvm-mingw; build.sh says what is
# built and what lands in [out] (default: target/ffmpeg-build in the
# current folder), where downloads/ caches the sources.
#
# A build takes about 10-25 minutes per target with the default 8 CPUs. It
# is made to run while the machine is in use: the container gets JOBS CPUs
# (default 8) and compiles at the lowest priority, and nothing opens a
# window.
set -euo pipefail

recipe=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
image=nomnom-ffmpeg-build
jobs=${JOBS:-8}

if [ $# -lt 1 ] || [ $# -gt 2 ]; then
  echo "usage: $0 <linux64|win64|all> [out]" >&2
  exit 2
fi
case $1 in
  linux64 | win64) targets=$1 ;;
  all) targets="linux64 win64" ;;
  *) echo "$0: unknown target $1 (linux64, win64 or all)" >&2; exit 2 ;;
esac
out=${2:-target/ffmpeg-build}
mkdir -p "$out/downloads"
out=$(cd "$out" && pwd)

# Docker Desktop on Windows takes Windows paths; Git Bash would otherwise
# rewrite the container's paths as Windows ones too
host_path() {
  if command -v cygpath >/dev/null; then cygpath -w "$1"; else printf '%s' "$1"; fi
}
export MSYS_NO_PATHCONV=1

docker build --quiet --tag "$image" "$(host_path "$recipe")" >/dev/null

for target in $targets; do
  echo "Building FFmpeg for $target (JOBS=$jobs)"
  # Each run starts from a fresh container: only downloads/ persists. The
  # recipe runs from a copy taken at the start, so editing it meanwhile
  # can't change a build half-way (bash reads a script as it goes)
  docker run --rm --cpus "$jobs" --env JOBS="$jobs" \
    --volume "$(host_path "$recipe"):/recipe:ro" \
    --volume "$(host_path "$out"):/out" \
    "$image" bash -c 'cp -r /recipe /work-recipe && exec bash /work-recipe/build.sh "$@"' build \
    "$target" /out/downloads /out
done
