# 344. Row gathers stage checked host indices

Status: Accepted, 2026-12-10. Extends
[0309](0309-tensors-separate-storage-from-numerical-operations.md) and
[0329](0329-device-tensors-preserve-their-element-type.md).
Extended by [0345](0345-row-scatter-retains-source-order.md).

## Context

An embedding lookup selects rows from a tensor using token IDs prepared by
the host. An input window can repeat a token, and invalid IDs must be
reported before reading the corresponding storage.

## Decision

`gather_rows` takes a host slice of `UInt32` indices and validates every
index and the result's shape before output allocation. It produces one
owned output row for each ID, in the supplied order. Repeated IDs produce
repeated rows. Results use the input's allocation domain.

The device path copies a fresh table of checked IDs into a device buffer.
The kernel copies raw words from the resident matrix into the resident
result. Submission retains both inputs until the copy completes.
`gpu.submit_gather_rows` returns a pending result after staging the IDs, so
following device computations can be queued before settlement. The result
retains the source allocation domain and has no dependency on the host slice.

## Alternatives considered

Accepting a device index buffer requires device-side bounds validation and
a way to propagate index errors through pending operations. Host-prepared
token batches already expose their indices for validation. Staging those IDs
allows the same shape contract on CPU and on the device without reading
resident tensor data back to the host.
