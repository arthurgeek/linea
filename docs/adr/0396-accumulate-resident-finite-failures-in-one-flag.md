# 396. Accumulate resident finite failures in one flag

Status: Accepted, 2026-12-20. Extends
[0392](0392-pair-resident-finite-checks-before-publication.md).

## Context

The paired finite reduction eliminates independent scans, but a collection
of parameter checks still submits one summary zip per contribution and a
final reduction. The resident V4 trainer checks 37 parameters and both
moments, producing 74 independent paired scans and 74 merge/reduction
commands per update. The result is an idempotent Boolean failure predicate.

## Decision

A native Metal collection beginning with an admitted paired check initializes
one resident Float32 flag in its first pair command. Further independent
checks use atomic integer OR to set its exponent field on any nonfinite
input. No subsequent command clears this flag. The first command initializes
the flag before later accepted commands execute on the same tracked Metal
queue. This preserves the exact finite predicate and exceptional words from
0392, with no extra upload, host readback or intermediate observation.

The private collection owns the flag and every accepted completion. A
submission pins both retained inputs and the flag through retirement. A
refused submission leaves the original producer references available for
settlement. The owner reserves completion storage before accepting work,
and observes every accepted completion before downloading the one scalar.
On failure or abandonment, dropping the owner releases its references while
accepted submissions retain their pins. Device failure propagates through
the existing runtime error model. A flag is never reused across collections.

The portable summary reductions continue to handle unsupported devices
and layouts. A portable contribution to an existing native collection can
be reduced to its compact summary, then included in the same flag. Device
and geometry compatibility are checked at submission.

## Evidence

The repeated-collection fixture uses 37 paired checks and a single-input
contribution, with no failure or failure at the first, middle or last pair.
The native baseline submitted 148 paired scans, 148 zips and eight axis
reductions across these four collections. The native candidate submitted
four initial scans, 148 atomic accumulation scans and four axis reductions,
with no zip and no dropped trace events. Both executions produce the same
Boolean results on physical Metal and Vulkan. Deterministic mock tests
exercise preparation refusal, two simultaneously pinned flag writes,
dropping the owner before retirement, successful completion and terminal
completion failure. The full mock runtime suite passes 638 isolated cases.

Five alternating V4 residual screens at six windows and context 128
measure 19.8955 ms/update against 12.47316675 ms/update for matched
PyTorch (paired median 1.595064×). Direct alternating Linea pairs give
0.927825× the preceding implementation. The complete 114-tensor payload
is byte-identical. In the separate 14-update production capture, commands
fall from 671 to 597 per update, with 14 initial flag scans, 1,022 atomic
contributions, 1,386 MPS admissions, and zero rejected products or dropped
events. The 1.50× acceptance ceiling remains open by 1.18575 ms/update.
