#!/bin/sh
# Observe the real native optimizer invocation without modifying its arguments.
set -eu
: "${LINEA_REAL_CC:?}" "${LINEA_NATIVE_FLAGS:?}" "${LINEA_NATIVE_INPUT:?}"
printf '%s\n' "$@" > "$LINEA_NATIVE_FLAGS"
for argument do
    case "$argument" in
        *.ll) if [ -f "$argument" ]; then cp "$argument" "$LINEA_NATIVE_INPUT"; fi ;;
    esac
done
exec "$LINEA_REAL_CC" "$@"
