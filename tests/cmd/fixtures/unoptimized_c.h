#ifndef LINEA_TEST_UNOPTIMIZED_C_H
#define LINEA_TEST_UNOPTIMIZED_C_H

/* glibc fortification requires optimisation. Nix can append its definition
 * after command-line flags, so remove it before system headers in O0 oracle
 * builds only. Optimised builds retain their configured fortification. */
#if !defined(__OPTIMIZE__)
#undef _FORTIFY_SOURCE
#endif

#endif
