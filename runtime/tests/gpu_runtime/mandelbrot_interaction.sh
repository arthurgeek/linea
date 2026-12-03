#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/../../.." && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/linea-mandelbrot-interaction.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

cd "$root"
cp -R examples/mandelbrot "$scratch/app"
cp runtime/tests/gpu_runtime/mandelbrot_interaction.c "$scratch/app/sdl"
sed 's/"shim.c"/"mandelbrot_interaction.c"/' examples/mandelbrot/sdl/linea.json \
    > "$scratch/app/sdl/linea.json"
zig-out/bin/linea build -O3 -o "$scratch/mandelbrot" "$scratch/app"

if ! timeout 180s "$scratch/mandelbrot" > "$scratch/result.log" 2>&1; then
    cat "$scratch/result.log"
    exit 1
fi
cat "$scratch/result.log"
rg -q '^interaction: passed after ' "$scratch/result.log"
