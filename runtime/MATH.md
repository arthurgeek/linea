# Binary64 math runtime

`math_runtime.h` is the internal C ABI consumed by scalar intrinsics. The
runtime implements square root, sine, cosine, natural logarithm, exponential
and binary power.

Floor, ceiling, truncation and ties-to-even rounding use binary64 bit
operations in `std/scalar/float.lin`. Square root uses the platform
square-root operation under nearest-even rounding.
Sine, cosine, logarithm, exponential and power use the platform `<math.h>`
implementation. Their ordinary finite precision, including rounding at
finite overflow and underflow boundaries, depends on that implementation.
There is no universal representable-step error guarantee.

The Linea methods in `std/scalar/float.lin` handle NaNs, infinities,
signed zeros, domains, power identities and exponent parity. The runtime
isolates calls to the platform math library.
Each platform calculation temporarily uses nearest-even rounding with gradual
underflow and masked exceptions, then restores the caller's complete floating
environment and `errno`. Operations allocate no memory.

The compiler lowers vector square roots lane by lane through the same
scalar operation. There is one result and environment contract for every
lane, including inactive lanes of predicated helpers.

The supported control-register paths are AArch64 (FPCR) and x86-64 (MXCSR).
C binary64 representation and evaluation assumptions are checked at compile
time; an unsupported architecture fails compilation. Linux links the system
math library with `-lm`; Darwin provides the functions through libSystem.
The math object uses the same runtime sanitizers as the other C objects, with
strict floating-point compilation and contraction disabled.

Gradient norms use the ordered compensated Float64 sum in `std/tensor/optimizer.lin`.

`zig build test-native-math` and `zig build test-native-math --release=safe`
exercise exact special values, hostile caller environments, and independent
reference samples. The conformance transcript in
`tests/cmd/rounding_reference.cmd` checks all 2,248 rounding results against
the same MPFR table through compiled Linea at both optimization levels.
See [reference generation](../tests/tools/README.md)
for the optional offline oracle. Its dependencies are absent from runtime and
ordinary development builds.
