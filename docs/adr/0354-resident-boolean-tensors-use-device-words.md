# 354. Resident Boolean tensors use device words

Status: Accepted. Extends [0329](0329-device-tensors-preserve-their-element-type.md).

## Context

A comparison can produce a Boolean mask for a later device computation.
Host Bool occupies one byte. SPIR-V logical Boolean values are available
inside shader invocations. Vulkan storage of byte-sized elements requires
a separate device capability.

## Decision

`gpu.Storage[Bool]` and `gpu.ArenaStorage[Bool]` store one unsigned 32-bit
word per element. Upload and shader results encode false as zero and true
as one. Shader inputs and typed host downloads decode zero as false and
nonzero as true. Raw byte downloads expose the device words.

The existing typed buffer contract selects the transport codec. Shader
entry adapters convert the words at the interface and use logical Booleans
inside ordinary functions. The dispatch, shape and ownership contracts of
typed tensors also apply to Boolean masks.

## Consequences

A comparison can publish a resident Boolean tensor and a later dispatch
can use it directly as a mask. Each Boolean takes four bytes of device
storage. The codecs run during the existing upload and download and
perform no extra allocation for conversion.

## Alternatives considered

Byte-sized bindings would reduce storage and transfer traffic and require
8-bit storage support. Packing several elements per word would require a
shared write protocol or a different dispatch model when different
invocations write adjacent Boolean values.
