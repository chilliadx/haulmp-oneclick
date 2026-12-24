#!/usr/bin/env bash
# Rebuilds haulmp-discord.exe. Needs clang, lld and Wine's import libraries.
set -eu
cd "$(dirname "$0")"
lib=${WINE_LIB:-/usr/lib/wine/x86_64-windows}
clang --target=x86_64-pc-windows-gnu -Os -Wall -ffreestanding -fno-stack-protector -mno-stack-arg-probe \
  -fno-asynchronous-unwind-tables -fno-ident -nostdlib -fuse-ld=lld -s \
  -Wl,-e,start -Wl,--subsystem,windows -Wl,--no-insert-timestamp \
  -o haulmp-discord.exe haulmp-discord.c "$lib/libkernel32.a" "$lib/libws2_32.a"
sha256sum haulmp-discord.exe
