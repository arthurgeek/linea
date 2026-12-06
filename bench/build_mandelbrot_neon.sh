#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "usage: $0 OUTPUT" >&2
    exit 2
fi

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
stage=$(mktemp -d "${TMPDIR:-/tmp}/linea-neon.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
trap 'exit 1' HUP INT TERM
cp -R "$root/examples/mandelbrot/." "$stage/"
sed 's/^fn main(/fn app_main(/' "$root/examples/mandelbrot/main.lin" > "$stage/main.lin"
cp "$root/bench/mandelbrot_neon.lin.in" "$stage/native_benchmark.lin"
cp "$root/bench/mandelbrot_neon.c" "$stage/"
cat > "$stage/linea.json" <<'JSON'
{
    "dependencies": { "sdl": { "path": "sdl", "extern": true } },
    "extern": ["."],
    "native": ["mandelbrot_neon.c"]
}
JSON
"${LINEA_COMPILER:-$root/zig-out/bin/linea}" build -O3 "$stage/main.lin" -o "$1"
