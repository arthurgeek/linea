# 386. Executable identity is bound to the running image

Status: Accepted, 2026-12-19.

## Context

Execution provenance used the first process argument as a filename to hash.
The first argument may be an alias, a basename found through PATH, or any
string chosen by the process launcher. Reopening that name can also identify
a different file after replacement.

## Decision

`env.executable_identity()` opens a descriptor bound to the running image
through the operating system. Linux opens `/proc/self/exe`. macOS obtains the
file identity of the main executable's mapped image and checks the opened
file's device and inode against that identity. A separately linked image-identity runtime object has a startup constructor
that records the original file size and
modification/change timestamps, since Darwin permits in-place changes to an
executing file. These observations are compared before and after hashing. An unavailable or changed image answers an error. A process argument is
never used to establish execution identity.

The standard library streams the descriptor through `hash.Sha256`. The same
incremental implementation provides the existing one-shot `hash.sha256` API.
The digest accepts a checked message length and retains one partial block;
file observation uses a fixed-size host buffer. Descriptor acquisition,
read and close failures remain explicit.

## Consequences

Relative, absolute, symbolic-link and PATH invocations of an unchanged
executable establish the same identity. An image the operating system cannot
identify cannot establish exact replay provenance. The reference checkpoint
loader uses the verified digest as part of its existing compatibility check.
The hashing occurs before measured training updates.

## Alternatives considered

Resolving the process argument through the working directory or PATH cannot
prove that the resulting file is the mapped image. Reading the whole file at
once imposes an unnecessary memory cost and arbitrary file-size limit.
