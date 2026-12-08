#!/bin/sh
exec "$LINEA_REAL_CC" "$@" -fno-vectorize -fno-slp-vectorize
