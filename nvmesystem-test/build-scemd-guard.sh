#!/bin/sh
# Build into a new directory; installation and recipe updates are separate.
set -eu
src=$(CDPATH='' cd -- "$(dirname -- "$0")/src" && pwd)
out=$(mktemp -d "${TMPDIR:-/tmp}/nvme-scemd-guard.XXXXXX")
docker run --rm --platform linux/amd64 \
  -v "$src:/src:ro" -v "$out:/out" alpine:3.21 \
  sh -c 'set -eu
    apk add --no-cache -q build-base capstone-dev capstone-static=5.0.3-r0
    cc -static -Os -Wall -Wextra -Werror -ffunction-sections -fdata-sections \
      -Wl,--gc-sections -s -march=x86-64 -mtune=generic \
      /src/scemd-guard.c -lcapstone -o /out/scemd-guard
    apk list -I musl capstone-static
  '
printf 'Built: %s/scemd-guard\n' "$out"
shasum -a 256 "$out/scemd-guard"
