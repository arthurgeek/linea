# Binary64 math runtime

`math_runtime.h` is the internal C ABI consumed by scalar intrinsics. The
runtime implements square root, floor, ceiling, truncation, ties-to-even
rounding, sine, cosine, natural logarithm, exponential and binary power.

Integral rounding uses binary64 bit operations. Square root uses the platform
square-root instruction or C implementation under nearest-even rounding. On
AArch64, when FPCR is zero, the positive finite path executes `fsqrt` between
a save and restore of FPSR in one ordered assembly block. This preserves
exception status without calling libc or changing `errno`. Other control
words use the general environment boundary.
Sine, cosine, logarithm, exponential and power use the platform `<math.h>`
implementation. Their ordinary finite precision, including rounding at
finite overflow and underflow boundaries, depends on that implementation.
There is no universal representable-step error guarantee.

The runtime handles NaNs, infinities, signed zeros, domains and power identity
priority before calling the platform library. It determines power exponent
parity from binary64 bits, without converting an unbounded value to an integer.
Each platform calculation temporarily uses nearest-even rounding with gradual
underflow and masked exceptions, then restores the caller's complete floating
environment and `errno`. Operations allocate no memory.

The compiler-owned `linea_math_sqrt_packet` entry accepts initialized binary64
source and destination ranges proved disjoint or identical by the compiler,
and preserves the same environment and result contract. It uses packed
hardware square-root instructions on AArch64 and x86-64, canonicalizes NaN
results and handles any scalar tail. The compiler selects the packet width
from target information and owns the scratch lifetime. A complete admitted
contiguous square-root map can use the same operation over its exact interval.
For AArch64 default
FPCR it saves and restores FPSR once per packet. Other environments use the
full boundary once per packet. All lanes, including inactive lanes of a
predicated helper, have defined square-root results and no observable
floating exception side effects.

The supported control-register paths are AArch64 (FPCR) and x86-64 (MXCSR).
C binary64 representation and evaluation assumptions are checked at compile
time; an unsupported architecture fails compilation. Linux links the system
math library with `-lm`; Darwin provides the functions through libSystem.
The math object uses the same runtime sanitizers as the other C objects, with
strict floating-point compilation and contraction disabled.

The internal CPU squared-sum entry reads a checked Float32 slice and carries
an ordered compensated Float64 sum and correction across slices. It rejects
nonfinite operands by their binary32 exponent and commits both state words
only after processing the complete slice. Binary32 widening and squaring are
exact in binary64. Each compensation operation uses independently rounded
binary64 arithmetic with contraction disabled. A nonfinite intermediate
propagates to the carried sum or correction, so a nonfinite final state
refuses the native result and leaves the original state for the scalar
implementation. The call preserves the caller's environment and allocates
no storage.

`zig build test-native-math` and `zig build test-native-math --release=safe`
exercise exact special values, rounding, hostile caller environments, and
independent reference samples. See [reference generation](../tests/tools/README.md)
for the optional offline oracle. Its dependencies are absent from runtime and
ordinary development builds.
