# 328. Device Float32 selects qualified native operations

Status: Accepted — 2026-12-02. Supersedes the shader arithmetic implementation
in [0308](0308-device-tensors-run-ordinary-numerical-functions.md).

## Context

The integer implementation gives every supported GPU the same binary32
results. It also makes a device execute integer arithmetic for a product
such as `2.0 * 3.0` that its floating-point unit can compute exactly. The
M1 Pro advertises nearest-even rounding and signed-zero, infinity and NaN
preservation. Its driver can flush subnormals. Even two normal inputs can
subtract to the smallest subnormal.

## Decision

The compiler emits a portable integer image for each admitted kernel. For
kernels that can use native arithmetic it also emits images for two sets of
device capabilities. The runtime selects the image using Vulkan float controls
when the application dispatches its ordinary numerical function.

Both native images request nearest-even rounding, preserve special values,
and require separate rounding of written arithmetic operations. On devices
that also guarantee subnormal preservation, addition, subtraction,
multiplication and comparison use native instructions. On other qualifying
devices, the compiler uses a native instruction when operand bits prove that
flushing cannot affect the result. A known constant can discharge that proof.
Otherwise the shader checks the operands and takes the integer path when
needed. Division uses the integer implementation because Vulkan permits a
larger error than Linea's correctly rounded quotient.

A device can also use strict FMA encodings for either native profile when it
exposes `VK_KHR_shader_float_controls2` and float32 support in
`VK_KHR_shader_fma`. Each operation uses its own correctly rounded FMA with
an exact product for addition or subtraction, or a negative-zero addend for
multiplication. Written sequences still round separately. The flags forbid
implicit contraction and arithmetic reassociation. The same guards and
software helpers apply.

## Consequences

The additional images cost build time and executable space. They share the
same function, tensor representation and result-bit contract. Qualification
checks the emitted shader and compares results on hardware, including
underflow from normal inputs, signed zeros and computed NaNs.
[Device measurements](../gpu-qualification.md)

Native comparisons share the arithmetic image's device requirements.
Comparisons themselves need no rounding. A device that preserves special
values but lacks nearest-even support uses integer comparisons today.
A separate comparison image would increase build and executable costs for
kernels that mix comparisons with arithmetic. Its performance benefit on
that device class remains unmeasured.

## Alternatives considered

**Select one arithmetic implementation solely from device properties.**
Requiring denormal preservation for every operation would keep ordinary
normal-range calculations on the integer path on the M1 Pro. Allowing native
arithmetic everywhere else on that device would lose observable results.

**Use a successful device probe as a precision guarantee.** A finite set of
quotients or cancellation cases can detect regressions. It cannot establish
correct rounding for every operand pair a program may supply.
