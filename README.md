# nomnom-ffmpeg

The LGPL builds of [FFmpeg](https://ffmpeg.org) that nomnom, a raw-footage
cutter, links and ships. This repository holds only those builds and the
recipe that makes them; nomnom's own code isn't here.

## What a release holds

Each release is one build, tagged by FFmpeg's version and the recipe's
revision (`n9.0.2-lean.1`: FFmpeg 9.0.2, recipe revision 1):

| File | What it is |
| --- | --- |
| `ffmpeg-<tag>-win64-lgpl-shared-<major.minor>.zip` | Windows x64: DLLs, import libraries, headers |
| `ffmpeg-<tag>-linux64-lgpl-shared-<major.minor>.tar.xz` | Linux x86-64: shared libraries, headers |
| `ffmpeg-<tag>-source.tar.xz` | the complete source of both: every library built in, as downloaded from upstream, and this recipe |
| `SHA256SUMS-win64.txt`, `SHA256SUMS-linux64.txt` | SHA-256 of each file |

Each build is laid out like [BtbN's](https://github.com/BtbN/FFmpeg-Builds)
(`bin`, `lib`, `include`, `LICENSE.txt`), with `licenses/` and
`BUILDINFO.txt` (the configure line and the inputs' checksums) beside them.
Downloads need no login.

## What is built

FFmpeg with all of its own code, and of everything else only: hardware
decoding (D3D11VA, D3D12VA, NVDEC and Vulkan on Windows; VAAPI, NVDEC and
Vulkan on Linux), zlib and dav1d (AV1). Nothing GPL or non-free is enabled,
and autodetection is off, so nothing on the build machine slips in.
`scripts/ffmpeg-build/check-build.sh` proves what configure enabled and what
the binaries load.

## How it is built

```sh
scripts/ffmpeg-build/build-in-docker.sh all [out]
```

On any machine with Docker (Linux, or Windows from Git Bash with Docker
Desktop). Both targets build in one Ubuntu 22.04 image
(`scripts/ffmpeg-build/Dockerfile`), Windows cross-compiled with
llvm-mingw. Every input is pinned by SHA-256 in
`scripts/ffmpeg-build/sources.txt`; `build.sh` says what lands in `out`.
The archives pack the same way from the same inputs.

## Licence

The builds are FFmpeg under the
[GNU Lesser General Public License, version 2.1 or later](LICENSE.txt).
The libraries built into them keep their own licences, in
[`licenses/`](licenses) (dav1d: BSD-2-Clause; zlib: zlib; libva: MIT;
nv-codec-headers: MIT; Vulkan-Headers: Apache-2.0 or MIT; SPIRV-Headers:
MIT-style). Every release carries its complete source archive beside the
builds, so the source of each binary is where the binary is.
