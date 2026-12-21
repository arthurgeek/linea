# Numerical tensors on CPU and GPU

`std.tensor` provides shaped computations on CPU or GPU storage. You choose
a device, upload a shaped array, submit work and download when the CPU needs the
result. The numerical functions are ordinary Linea functions; they need no GPU
attributes or separate kernel language.

A tensor's type fixes its rank. Its dimensions are runtime values: a
`tensor.Tensor[Float32, 1, S]` is a vector backed by storage `S`, rank two
is a matrix, and rank zero is a scalar. Upload checks that the product of the
dimensions matches the number of values. A zero dimension makes the tensor empty.
Rank does not prove the dimensions: two rank-two tensors can have different
sizes. Matrix inner dimensions and elementwise shape compatibility are checked
at runtime and reported as errors.

## Reshape a tensor and broadcast a column bias

`reshape` moves an owned tensor to a compatible shape without copying its
elements. On failure its `Err` contains the original tensor. `broadcast_to`
aligns the trailing axes and expands singleton axes into an owned tensor.
The result uses the input's allocator or device. `zip_with` still expects equal
shapes, so the example expands the bias explicitly before adding it.

```linea
import std.io
import std.tensor

fn add(left: Float32, right: Float32) -> Float32 {
    left + right
}

fn main() -> UInt8 {
    let values = [Float32(1.0), 2.0, 3.0, 4.0, 5.0, 6.0]
    let flat = tensor.from_slice(values.as_slice(), [UInt64(6)]).unwrap()
    defer let matrix = flat.reshape([UInt64(2), 3]).unwrap()

    let offsets = [Float32(10.0), 20.0, 30.0]
    let bias = tensor.from_slice(offsets.as_slice(), [UInt64(3)]).unwrap()
    defer let row = bias.reshape([UInt64(1), 3]).unwrap()
    defer let expanded = row.broadcast_to(matrix.dimensions()).unwrap()
    defer let answer = matrix.zip_with(expanded, add).unwrap()
    let result = answer.values()
    io.println("[{result[0]}, {result[1]}, {result[2]}]").unwrap()
    io.println("[{result[3]}, {result[4]}, {result[5]}]").unwrap()
    0
}
```

```text
[11.0, 22.0, 33.0]
[14.0, 25.0, 36.0]
```

To let `zip_broadcast` determine the common shape, replace the four lines
from `let bias` through `defer let answer` together. The original `reshape`
consumes `bias`. Here `zip_broadcast` borrows it, so `defer` releases it.

<!-- guide: edit 14-17 let bias = tensor.from_slice(offsets.as_slice(), [UInt64(3)]).unwrap() … defer let answer = matrix.zip_with(expanded, add).unwrap() -->
```linea
    defer let bias = tensor.from_slice(offsets.as_slice(), [UInt64(3)]).unwrap()
    let combined: Result[tensor.Matrix[Float32, tensor.Cpu], tensor.CpuError] = matrix.zip_broadcast(bias, add)
    defer let answer = combined.unwrap()
```

```text
[11.0, 22.0, 33.0]
[14.0, 25.0, 36.0]
```

The expected `tensor.Matrix[Float32, tensor.Cpu]` supplies rank two, the
larger of the matrix and vector ranks. The bias shape `[3]` aligns with the
last axis of `[2, 3]`, so both rows receive the same three offsets. Aligned
extents must match or one must be `1`. Pairing `1` with `0` gives `0`.
The result uses the left input's storage domain.

## Permute tensor axes

The axis list names the input axis for each output axis. For a matrix, `[1, 0]`
exchanges columns and rows. The result is owned and stays on the input's
allocator or device. Its element values keep their exact bits.

<!-- guide: excerpt examples/tensor_axis_permutation.lin -->
```linea
fn transpose[T, S: tensor.PermutationStorage[T]](values: tensor.Matrix[T, S]) -> Result[tensor.Matrix[T, S], S.Error] where carries(.Ok: values) {
    values.permute_axes([UInt64(1), 0])
}
```

The [transpose example](../../examples/tensor_axis_permutation.lin) checks that
a matrix with rows `[1, 2, 3]` and `[4, 5, 6]` produces rows
`[1, 4]`, `[2, 5]`, and `[3, 6]`. The same function runs on device buffers and
arena-backed buffers in the example's device test.
Run `zig build test-gpu-tensor-permutation` in the Nix shell to require
the device tests. They check wide integer bits across arena resets and
the Float32 layout change from `[batch, sequence, heads, width]` to
`[batch, heads, sequence, width]`.

## Reduce along an axis

An axis reduction groups the input by its other coordinates. Keeping
dimensions leaves a singleton axis where the reduction happened, which makes
the result compatible with broadcasting back over the input. Each group folds
its values in row-major order from the supplied seed.

<!-- guide: excerpt examples/tensor_axis_reduction.lin -->
```linea
fn centered[S: tensor.AxisReductionStorage[Float32] + tensor.BroadcastStorage[Float32]](input: tensor.Matrix[Float32, S]) -> Result[tensor.Matrix[Float32, S], S.Error] where carries(.Ok: input) {
    defer let averages = input.mean_keep_dims([UInt64(1)])?
    defer let rows = averages.broadcast_to(input.dimensions())?
    input.zip_with(rows, subtract)
}
```

The [row-centering example](../../examples/tensor_axis_reduction.lin) reduces
each row with `mean_keep_dims`, which divides the row-major Float32 sum by
the group width converted to Float32. Empty groups yield canonical NaN. The example then
broadcasts and subtracts each row mean.
Its device test uses the same function over a device arena and compares the
complete result with independently calculated values.
Run `zig build test-gpu-axis-reductions` in the Nix shell to require the
resident checks at `-O3`, including rejection of a forwarded plan whose
input shape has a different element count from its backing storage.
Run `zig build test-gpu-named-reductions` to require the Float32 `sum` and
`max` tests on a device. They check row-major rounding, signed zero, NaN,
nonadjacent axes, and empty groups.

### Scan along an axis

A scan keeps the input shape and produces an inclusive prefix at each
position by default. For example, `cumulative_sum(1)` on the rows `[[1.0, 2.0, 3.0],
[4.0, 7.0, 10.0]]` gives `[[1.0, 3.0, 6.0], [4.0, 11.0, 21.0]]`.
Pass `exclusive: true` to omit the current element and get
`[[0.0, 1.0, 3.0], [0.0, 4.0, 11.0]]`.
Each row starts a new prefix. `cumulative_max` computes running maxima.
Both named scans use Float32. For other CPU element types, use
`scan_axis` with a seed and combiner of the element type. CPU and GPU
storage fold each line in increasing axis order.

## Typed CPU elements

`tensor.from_slice_typed` infers the element type from a Float32, Float64,
Int32, UInt32, Int64, UInt64, or Bool slice. A typed CPU tensor supports the
same shape, broadcast, permutation, map, and matrix operations as the
default Float32 tensor. Float64 tensors offer
`to_float32` and Float32 tensors offer `to_float64`. For integer or mixed
conversions, `map_to` accepts a function returning the supported destination
element type. These operations allocate the result in the
input's allocation domain. Pass a named function or a captureless lambda to
`map_to` and `zip_to`. The default Float32 `map` also accepts closures that
capture local values.

For a resident tensor, use `gpu.cast(input)` and annotate the result with
the destination tensor type. It supports conversions between Float32 and
Float64, from Int32, UInt32, Int64 and UInt64 to either float type, from Int32
and UInt32 to Int64, and from UInt32 to UInt64. It keeps the original dimensions
and allocates in the same device or arena. Float-width changes and
integer-to-float conversions use ordinary scalar rounding. Float64 and
64-bit integer conversions require the device
capabilities used by the corresponding scalar operations.

A CPU `zip_to` applies a typed binary function to tensors with equal
shapes. For example, a comparison between Float32 and Float64 elements
can produce a Bool mask. The result uses the left allocator. A Boolean
matrix product uses conjunction for products and disjunction for sums.

Use `cast_exact[U]()` to convert a tensor to a supported destination type
with the same dimensions. Int32, UInt32, Int64, and UInt64 can convert to one
another when the value fits the destination range. They can convert to
Float32 or Float64 when the result represents the integer exactly. Float32
widens to Float64 with the scalar conversion rules. Float64 narrows to Float32
only when widening the result back reproduces the original Float64 bits,
including the sign of zero. Float-width conversions canonicalize NaNs.
Widening uses that scalar rule, and the bit check during narrowing rejects
a Float64 NaN with a noncanonical representation.

Float32 and Float64 can also convert exactly to Int32, UInt32, Int64, or
UInt64. The value must be finite, integral, and within the destination's
range. Both floating-point zeros become integer zero.

Use `zip_promoted` with a common callback input type to apply these conversions
to corresponding elements before arithmetic. Both operations visit elements
in row-major order and report the first failed conversion as
`CpuPromotionError.Inexact` with its flat index. A zip callback may have run
for earlier pairs. The output uses the input allocator for a cast and the
left allocator for a zip. The inputs remain available after either call.
Use `zip_promoted_broadcast_to(right, shape, body)` to apply the same exact
conversions to broadcast pairs from tensors of possibly different ranks.
The requested shape follows the trailing-axis rules of `broadcast_to`.
Only the result is allocated. An inexact conversion reports its flat
index in the result shape.
Bind the callback to a typed `fn` value to let the call infer the common
promotion type and result type from its signature.

## Copy a tensor window

`slice(origin, extent)` copies a rectangular window and keeps the input rank.
Origins start at zero. A zero extent can begin at the end of its axis.
The result owns its storage, so you can release the input before reading
the window. When the input is resident on a device, the result stays there.

```linea
import std.io
import std.tensor

fn main() -> UInt8 {
    let input = tensor.matrix([[Float32(1.0), 2.0, 3.0], [4.0, 5.0, 6.0]]).unwrap()
    let window = input.slice([UInt64(0), 1], [UInt64(2), 2])
    input.release()
    defer let answer = window.unwrap()
    let values = answer.values()
    io.println("[{values[0]}, {values[1]}, {values[2]}, {values[3]}]").unwrap()
    0
}
```

```text
[2.0, 3.0, 5.0, 6.0]
```

## Gather rows using token IDs

`gather_rows` reads one matrix row per host index. Repeated indices produce
repeated rows in the result. Invalid indices report a shape error before
the result is allocated. The same method accepts a resident matrix.
`gpu.submit_gather_rows` stages the indices and returns a pending tensor
that can feed a device computation before you wait for the result.

```linea
import std.io
import std.mem
import std.tensor

use mem.Lender

fn main() -> UInt8 {
    defer let table = tensor.matrix([[Float32(1.0), 2.0], [3.0, 4.0], [5.0, 6.0]]).unwrap()
    let ids = [UInt32(2), 0, 2]
    defer let rows = table.gather_rows(ids.as_slice()).unwrap()
    let values = rows.values()
    io.println("[{values[0]}, {values[1]}, {values[2]}, {values[3]}, {values[4]}, {values[5]}]").unwrap()
    0
}
```

```text
[5.0, 6.0, 1.0, 2.0, 5.0, 6.0]
```

`scatter_add_rows(indices, rows)` takes one destination index for each input
row. It starts with a zero tensor and adds repeated contributions in source
order. This is the backward operation for a row gather when the target is
an embedding table's gradient. A pending Float32 tensor can queue the same
operation through `then_scatter_add_rows`.

```linea
import std.io
import std.mem
import std.tensor

use mem.Lender

fn main() -> UInt8 {
    defer let updates = tensor.matrix([[Float32(2.0), 3.0], [1.0, 5.0], [4.0, 6.0]]).unwrap()
    let ids = [UInt32(1), 0, 1]
    defer let gradient = updates.scatter_add_rows(ids.as_slice(), 3).unwrap()
    let values = gradient.values()
    io.println("[{values[0]}, {values[1]}, {values[2]}, {values[3]}, {values[4]}, {values[5]}]").unwrap()
    0
}
```

```text
[1.0, 5.0, 6.0, 9.0, 0.0, 0.0]
```

`argmax(axis)` returns the first maximal coordinate in each line as UInt64.
It accepts Float32, Float64, Int32, UInt32, Int64, UInt64, and Bool on CPU,
and Float32, Int32, and UInt32 on a device. For Bool, `true` is greater
than `false`. `argmax_keep_dims(axis)` keeps the selected axis at
length one. When a line contains a NaN, its first NaN wins. A line of length
zero has no coordinate and reports `Shape`. Device results stay resident and
can be downloaded as UInt64 values.

Use `tensor.sort_axis(axis)` to sort each line independently while keeping
the shape. Pass `descending: true` for descending order. Floating-point
sorts use total order, which distinguishes negative zero from positive zero
and orders NaN encodings. Float32 device tensors stay resident. On CPU,
`sort_axis_by(axis, less)` lets you supply a stable sort's comparison.

`tensor.top_k(axis, count)` returns the greatest values and their original
coordinates along that axis. For example, the top two values of
`[7, 2, 7, 3]` are `[7, 7]` at coordinates `[0, 2]`. Both output shapes
keep the input rank, with the selected extent set to `count`.

`tensor.random_uniform(key, shape)` generates reproducible Float32 values
between zero inclusive and one exclusive. Obtain a key with
`tensor.RandomKey.from_seed(seed)` and use `key.with_stream(stream)` to
give different computations separate streams. With
`tensor.random_uniform_in(device, key, shape)`, the generator runs on the
device and produces the same Float32 bits.

CPU Float32 and Float64 tensors use separate real and imaginary components
for Fourier transforms. Call `real.fft(imaginary, axis)` to get the two
spectral components with the same shape. Call `spectrum_real.ifft(spectrum_imaginary, axis)`
to return to the original domain. Prime and composite lengths are supported.
Use `real.fft_axes(imaginary, [UInt64(0), 1])` for a two-dimensional
transform. The same two result buffers hold the intermediate values
between axes. `ifft_axes` applies the inverse along the selected axes.
The transforms rescale very large or tiny lines internally. Each line has
its own scale, so a large signal in one row cannot drown out a small
signal in another. Within a line, widely different magnitudes can still
lose precision, and the final values must fit the chosen element type.

For a real signal, `samples.rfft(axis)` returns the real and imaginary
parts of the nonnegative frequencies. A line of length five stores three
bins, as does a line of length four. Pass the original length to
`spectrum_real.irfft(spectrum_imaginary, axis, length)` to recover
the real samples.

Use `left.concat(right, axis)` to join tensors whose other axes match.
Joining two matrices along axis zero appends rows. Joining them along axis one
appends columns in each row. The result uses the left allocation domain and
retains the input element type, order, and bits. Resident operands must share
a device.

Use `tensor.pad(low, high, value)` to place a tensor inside a larger shape.
The two arrays give the added extents at the lower and upper ends of each
axis. Original values keep their bits and every added cell receives `value`.
The result is owned in the source allocation domain.

`tensor.max_pool(window, strides)` selects the maximum of each complete
Float32 window on CPU or device. The window and stride arrays give one
positive value per axis. Call `pad` first when windows need added edge cells.
An oversized window yields an empty result on that axis.
`tensor.mean_pool(window, strides)` uses the same windows and computes each
mean with a row-major Float32 sum followed by division.

`tensor.convolve(kernel, strides)` uses the kernel's shape as the window. It
walks the kernel in row-major order and reads each sample from the opposite
coordinate in the input window. Pad the source first when a window
should include values outside the original extent. CPU and device Float32
convolution preserve the same multiplication and addition order.

## Solve linear systems

CPU Float32 and Float64 matrices support `a.solve(b)` for the system
`A X = B`. Each column of `b` is a right-hand side. If you need to solve
several systems with the same matrix, compute `a.lu()` once and reuse
`factor.solve(b)`. The factor also provides `lower()`, `upper()`, and the
original row coordinates in `row_permutation()`.
Call `factor.solve(b, transposed: true)` to solve `Aᵀ X = B` with the
same factor. For a rank-one right-hand side, use
`factor.solve_vector(b, transposed: true)`.

For a finite, symmetric positive-definite CPU matrix, `a.cholesky()`
returns a lower-triangular matrix whose product with its transpose
reconstructs the input up to rounding. It supports Float32 and Float64
and allocates in the input's domain. The two triangles must agree.
The shared `LinearError` enum adds `NotSymmetric` for unequal triangles
and `NotPositiveDefinite(index)` for a nonpositive rounded diagonal update.
The index is zero-based. Exhaustive matches on earlier versions of
`LinearError` need both new cases, even when handling an LU result.
At or near singularity, roundoff can change the sign of a diagonal update.
Use `a.factor_cholesky()` to retain the decomposition for repeated solves.
Call `factor.solve(b)` for one right-hand side per column or
`factor.solve_vector(b)` for a single rank-one input. Each solution uses
the factor's allocation domain and keeps the shape of the right-hand side.

Use `a.qr()` to factor a rectangular CPU Float32 or Float64 matrix.
The result has two matrices, `q` and `r`. For a `3 × 2` input, `q` has
shape `3 × 2` and orthonormal columns, and `r` is upper triangular
with shape `2 × 2`. Their product reconstructs the original matrix
up to rounding. Both factors use the input's allocation domain.

## Upload, compute and download

This program uploads four values, maps a function, reduces the resident result
and downloads the scalar. Its `?` operators propagate errors through `main`,
which reports the error and exits unsuccessfully.
The example is checked rather than run by the guide gate because it needs a GPU.

<!-- guide: check requires an available GPU device -->
```linea
import std.gpu

fn adjust(value: Float32) -> Float32 {
    if value < 0.0 { -value } else { value * 0.5 }
}

fn add(left: Float32, right: Float32) -> Float32 {
    left + right
}

fn main() -> Result[UInt8, gpu.GpuError] {
    let values: [Float32; 4] = [-2.0, 4.0, 6.0, 8.0]
    defer let device = gpu.Device.open()?
    defer let input = device.upload(values.as_slice(), [UInt64(4)])?

    defer let resident = input.map(adjust)?

    defer let scalar = resident.reduce(0.0, add)?
    defer let host = gpu.download(scalar)?
    .Ok(if host.length() == 1 && host[0] == 11.0 { 0 } else { 1 })
}
```

Upload copies immediately, so the tensor does not borrow the source array.
Download immediately returns a separate host Vec. Map and reduce keep their
results on the device. The two functions above can also be called normally on
the CPU.

Each operation returns a completed tensor or an error. Waiting suspends the
calling fiber through its existing executor. Independent device storage is linear:
`defer let` releases its allocation. CPU storage preserves its allocator's
settlement and borrowing rules. There are no implicit transfers or CPU fallbacks.
Use ordinary tasks when operations should run concurrently.

## Produce a typed GPU result

`gpu.map` applies an ordinary unary function to every element of a device
tensor. `gpu.zip_with` applies a binary function to corresponding elements of
two device tensors of the same shape. `gpu.outer_map` visits every pair
from two device vectors, with one result row per element of its second
input. Each operation infers the output element type from the callable.
Device inputs and results can be Float32, Float64, Int32, UInt32, Int64,
UInt64 or Bool. A comparison passed to `gpu.zip_with` can produce a Bool
tensor, and a later `gpu.map` or `gpu.zip_with` can use those Boolean values
directly. Use `gpu.reduce_map` to reduce a resident Boolean mask. The compiler checks the callable's operations, including bounds for
checked integer arithmetic. The typed GPU operations can change the result
element type. The shared tensor methods preserve the input element type.
Dispatch with Int64 or UInt64 elements requires shader Int64 support. Float64
arithmetic requires a device that meets its numerical requirements.

<!-- guide: check requires an available GPU device -->
```linea
import std.gpu

fn difference(column: Float32, row: Float32) -> Float32 {
    column - row
}

fn encode(value: Float32) -> UInt32 {
    value.to_bits()
}

fn main() -> Result[UInt8, gpu.GpuError] {
    let columns = [Float32(2.0), 4.0]
    let rows = [Float32(1.0), 2.0, 3.0]
    defer let device = gpu.Device.open()?
    defer let x = device.upload(columns.as_slice(), [columns.length()])?
    defer let y = device.upload(rows.as_slice(), [rows.length()])?
    let pipeline = gpu.prepare_outer(x, y, |column, row| encode(difference(column, row)))?
    defer let resident = pipeline.complete()?
    defer let bits = gpu.download(resident)?
    .Ok(if resident.dimensions() == [UInt64(3), 2] && bits[2] == UInt32(0) { 0 } else { 1 })
}
```

The captureless lambda calls two ordinary functions. Preparing the pipeline
validates the whole call graph and retains the inputs. When `complete()` runs,
one GPU dispatch calls both functions and stores the final UInt32 results.
Use `gpu.outer_map` with the same callable for immediate completion.

Use `gpu.elementwise(body)` to select a callable once for several pairs of
inputs. Its `prepare_zip` and `prepare_outer` methods create independent
plans. Each plan observes the inputs supplied to that call, through its own
completion or discard.
Call `operation.run_zip(left, right)` to complete a pair immediately or
use `then_zip_compiled(right, operation)` in a pending or deferred chain.

## Upload and compute over columnar rows

Project a column from a growable `@soa` collection to pass a contiguous
slice to `Device.upload`. To compute from two columns at once,
`gpu.submit_rows` accepts a qualified slice, `gpu.submit_vector_rows` a
qualified vector, and `gpu.submit_view_rows` a qualified writable range.
Pass a named numerical function that reads two scalar fields of one row. The
compiler identifies the columns, and the submission copies only their
selected live rows. Call `wait()` to obtain the device tensor and
`gpu.download` when the CPU needs its values.

The GPU test in `examples/growable_soa.lin` submits a narrowed range and
checks the downloaded values against the same numerical function on the CPU.
A row function that needs the entire record or fails device admission returns
`.UnsupportedFunction` at submission.

## The same operations on the CPU

CPU-backed tensors use the same rank, shape and operation rules. This program
needs no device. The matrix constructor supplies Float32 context to its numeric
literals. `uniform` passes a runtime parameter to the ordinary `scale` function;
`zip_with` combines corresponding elements and requires identical dimensions.

```linea
import std.tensor

fn scale(value: Float32, factor: Float32) -> Float32 { value * factor }
fn add(left: Float32, right: Float32) -> Float32 { left + right }

fn main() -> Result[UInt8, tensor.CpuError] {
    defer let input = tensor.matrix([[1.0, 2.0], [3.0, 4.0]])?
    defer let scaled = input.map(tensor.uniform(scale, 0.5))?
    defer let combined = input.zip_with(scaled, add)?
    let values = combined.values()
    .Ok(if values[0] == 1.5 && values[3] == 6.0 { 0 } else { 1 })
}
```

`values()` borrows CPU storage. GPU storage requires an explicit download.
`tensor.matrix_in(allocator, values)` and `tensor.from_slice_in(allocator,
values, shape)` select storage through the first argument. Pass a host
allocator to copy the data into CPU storage, an open `gpu.Device` for independent
device storage, or `arena.handle()` for storage borrowing a device arena. A host arena's tensor borrows the arena and can be discarded
with it. System CPU and device tensors own allocations that must be settled.
A device tensor can allocate further results after its original device owner
has been released.

A numerical algorithm can be generic over storage rather than fixed to a GPU.
The public `examples/tensor_pipeline.lin` example calls one `compute` function on
CPU storage, then explicitly opens a device and uploads the same inputs through
the shared constructors. It also runs twice in an explicit device arena. It
reports an unavailable capability at that call site; other GPU errors propagate.
The CPU computation is an independent demonstration, not a fallback for a failed
GPU request.

<!-- guide: excerpt examples/tensor_pipeline.lin -->
```linea
// Run one numerical pipeline on host, system-device and arena-device storage.
import std.gpu
import std.io
import std.tensor
import std.testing

use io.IoError
use io.println

@derive(Display, Release, From[tensor.CpuError], From[gpu.GpuError], From[IoError])
enum PipelineError {
    Cpu(tensor.CpuError),
    Gpu(gpu.GpuError),
    Output(IoError),
}

fn scale(value: Float32, factor: Float32) -> Float32 {
    value * factor
}

fn add(left: Float32, right: Float32) -> Float32 {
    left + right
}

fn compute[S: tensor.Storage[Float32]](left: tensor.Matrix[Float32, S], right: tensor.Matrix[Float32, S]) -> Result[tensor.Scalar[Float32, S], S.Error] where carries(.Ok: left, right) {
    defer let product = left.matmul(right)?
    defer let scaled = product.map(tensor.uniform(scale, 0.5))?
    defer let combined = scaled.zip_with(product, add)?
    combined.reduce(0.0, add)
}

fn biased_product[S: tensor.BroadcastStorage[Float32]](left: tensor.Matrix[Float32, S], right: tensor.Matrix[Float32, S], sink bias: tensor.Vector[Float32, S]) -> Result[tensor.Matrix[Float32, S], S.Error] where carries(.Ok: left, right, bias) {
    let columns = bias.dimensions()[0]
    defer let row = bias.reshape([UInt64(1), columns]) else |original| {
        original.release()
        return .Err(S.shape_error())
    }
    defer let product = left.matmul(right)?
    defer let expanded = row.broadcast_to(product.dimensions())?
    product.zip_with(expanded, add)
}

fn main() -> Result[UInt8, PipelineError] {
    defer let host_left = tensor.matrix([[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]])?
    defer let host_right = tensor.matrix([[7.0, 8.0], [9.0, 10.0], [11.0, 12.0]])?
    defer let cpu = compute(host_left, host_right)?
    let reference = cpu.values()[0]
    println("CPU: {reference}")?
    let bias_values = [Float32(10.0), -2.0]
    let expected = [Float32(68.0), 62.0, 149.0, 152.0]
    let host_bias = tensor.from_slice(bias_values.as_slice(), [UInt64(2)])?
    defer let biased_cpu = biased_product(host_left, host_right, host_bias)?
    let biased = biased_cpu.values()
    if biased != expected.as_slice() {
        return .Ok(3)
    }
    println("CPU with column bias: [{biased[0]}, {biased[1]}], [{biased[2]}, {biased[3]}]")?

    defer let device = match gpu.Device.open() {
        Ok(device) => device,
        Err(Unavailable) => {
            println("GPU: unavailable")?
            return .Ok(0)
        },
        Err(error) => return .Err(.Gpu(error)),
    }
    defer let left = tensor.from_slice_in(device, host_left.values(), host_left.dimensions())?
    defer let right = tensor.from_slice_in(device, host_right.values(), host_right.dimensions())?
    defer let result = compute(left, right)?
    defer let values = gpu.download(result)?
    println("GPU: {values[0]}")?
    if values[0].to_bits() != reference.to_bits() {
        return .Ok(1)
    }
    let bias = device.upload(bias_values.as_slice(), [UInt64(2)])?
    defer let biased_gpu = biased_product(left, right, bias)?
    defer let biased_values = gpu.download(biased_gpu)?
    if biased_values.as_slice() != expected.as_slice() {
        return .Ok(4)
    }

    defer var arena = gpu.Arena.open(device, byte_limit: 1048576)?
    for epoch in UInt64(0)..2 {
        let arena_left = tensor.matrix_in(arena.handle(), [[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]])?
        let arena_right = tensor.matrix_in(arena.handle(), [[7.0, 8.0], [9.0, 10.0], [11.0, 12.0]])?
        let answer = compute(arena_left, arena_right)?
        defer let host = gpu.download(answer)?
        println("Arena epoch {epoch + 1}: {host[0]}")?
        if host[0].to_bits() != reference.to_bits() {
            return .Ok(2)
        }
        let arena_bias = tensor.from_slice_in(arena.handle(), bias_values.as_slice(), [UInt64(2)])?
        let biased_arena = biased_product(arena_left, arena_right, arena_bias)?
        defer let biased_host = gpu.download(biased_arena)?
        if biased_host.as_slice() != expected.as_slice() {
            return .Ok(5)
        }
        &arena.reset()?
    }
    .Ok(0)
}
```

The CPU, device, and both arena epochs produce `622.5` on a supported device.
They also apply the same flat column bias to the product using `biased_product`
and check the result against `[68.0, 62.0, 149.0, 152.0]`. When the device is
unavailable, the program verifies both CPU results and prints
`GPU: unavailable`. Construction and observation select placement. The
numerical functions use the same operations on every backend.

## Reuse a compiled tensor operation

Use `tensor.compile_pointwise_chain[I, M, T](first, second)` for two CPU conversions.
Call the plan's `run(input)` to apply both functions per element and store
only the final values, using the input's shape and allocator.

For a reusable binary CPU expression, select the callable with
`tensor.elementwise(body)` and apply the plan with `run_zip(left, right)`.
Each call pairs equally shaped tensors and allocates the output in the
left input's domain. The same plan accepts a different shape or rank on
another call.

Use `tensor.compile_zip_map[L, R, M, T](zip, map)` to compose a CPU binary
expression with a scalar map. `run(left, right)` calls the map with each
result of the zip and allocates only the final tensor in the left input's
domain.

Use `tensor.compile_map_reduce[I, T](map, combine)` to map and reduce a
CPU tensor. Call `compiled.run(input, seed)` to obtain a scalar in the
input's allocation domain. The reducer maps values as it visits them and
allocates only that scalar. Reuse the same plan with another shape, rank,
or seed.

Use `tensor.compile_matmul_map[I, T](body)` to apply a CPU epilogue to
each completed matrix product element. The contraction still uses type
`I`. The epilogue can write type `T` directly into the output matrix
allocated by the left operand.
Use `run_batched(left, right)` on the same plan to multiply one pair of
matrices per leading coordinate. The leading dimensions must match.
Each rounded matrix element goes directly to the epilogue, with one
allocation for the full output batch.

Use `gpu.compile_pointwise(body)` when a single scalar function composes
several admitted helpers. Values passed between those helpers stay inside
each device invocation.

For two resident inputs, pass a scalar function that calls both helpers to
`gpu.elementwise`. A nonempty `run_zip(left, right)` allocates only the
output and submits one dispatch. You can also bind the same inputs with
`prepare_zip(left, right)` and run the prepared operation with `complete()`.

Compile two pointwise functions together when the second only needs the
first result for the same element. The intermediate stays inside the
device invocation. Here the same compiled value accepts tensors of
different ranks.

On macOS with MoltenVK available, `nix develop --command zig build
test-gpu-pointwise-fusion` checks the actual Vulkan calls for both forms.
Each run requires one compute dispatch and one queue submission. A unary
chain uses two device buffers and two allocations, one for the input and
one for the result. A zip uses three of each for its two inputs and result.

<!-- guide: check requires an available GPU device -->
```linea
import std.gpu

fn double(value: Float32) -> Float32 {
    value * 2.0
}

fn shift(value: Float32) -> Float32 {
    value + 1.0
}

fn main() -> Result[UInt8, gpu.GpuError] {
    let operation = gpu.compile_pointwise_chain[Float32, Float32, Float32](double, shift)?
    defer let device = gpu.Device.open()?
    defer let vector = device.upload([Float32(3.0), 5.0].as_slice(), [UInt64(2)])?
    defer let matrix = device.upload([Float32(3.0), 5.0].as_slice(), [UInt64(1), 2])?
    defer let vector_result = operation.run(vector)?
    defer let matrix_result = operation.run(matrix)?
    defer let vector_values = gpu.download(vector_result)?
    defer let matrix_values = gpu.download(matrix_result)?
    let expected = [Float32(7.0), 11.0]
    if vector_values.as_slice() != expected.as_slice() || matrix_values.as_slice() != expected.as_slice() {
        return .Ok(1)
    }
    .Ok(0)
}
```

`gpu.compile_zip_map[L, R, M, T](zip, map)` compiles a binary operation
followed by a scalar map. Call `run_zip(left, right)` on equal-shaped inputs
or `prepare_zip(left, right)` to defer submission. For nonempty inputs, both
stages run in one dispatch and allocate only the final tensor in the left
input's domain.

`gpu.compile_map_reduce[I, T](map, combine)` admits a map and reduction once.
Call `compiled.run(tensor, seed)` to supply the resident input and its seed.
Use `then_reduce_compiled(seed, compiled)` to reuse the same kernel in a
pending chain or deferred plan.
For a Float32 or Float64 matrix product followed by a pointwise operation,
use `gpu.compile_matmul_map[I, T](body)` and call `compiled.run(left, right)`.
The matrix epilogue sees the rounded product elements and can write a
different admitted element type. Use `then_matmul_compiled(right, compiled)`
when the left matrix comes from a pending chain or deferred plan.

Compilation selects a kernel without binding a device or allocating tensor
storage. Running it validates the input shapes and allocates the result in
the input allocation domain. The same compiled value accepts different
compatible shapes. Both forms use the reduction and rounding rules of the
corresponding eager operations.

## Differentiate a CPU tensor calculation

A `tensor.GradientTape[Float32, rank]` or `GradientTape[Float64, rank]`
records inputs and numerical operations and returns node numbers. Prepend
singleton dimensions to include a lower-rank input in the same tape.
`tape.value(node)` recovers a forward value. For an output with one
element, `tape.backward(node)` starts with a gradient of one. For a tensor
output, `tape.backward_seeded(node, seed)` takes the gradient of each
output element from a tensor with the same dimensions.
Use `gradients.value(input_node)` to recover an input's gradient.
Use `&tape.reshape(node, shape)` to change a node's dimensions without copying
its forward values. The shape must keep the tape's rank and the node's element
count. In `&tape.permute_axes(node, axes)`, each entry names the input axis
for that output position. For example, `[1, 2, 0]` changes shape `[2, 3, 4]`
to `[3, 4, 2]`. Backward evaluation returns contributions to the original
coordinates for both operations.
Use `&tape.binary(left, right, .Divide)` to divide corresponding values.
Use `&tape.binary_broadcast(left, right, .Divide)` to divide by a row of
values. It records one node for the operation. During backward evaluation,
the gradient of the divisor sums the contributions from each row that used it.

```linea
import std.tensor

fn main() -> UInt8 {
    defer let input = tensor.matrix([[Float32(6.0), 4.0], [10.0, 8.0]]).unwrap()
    defer let divisor = tensor.matrix([[Float32(2.0), 4.0]]).unwrap()
    defer var tape: tensor.GradientTape[Float32, 2] = tensor.GradientTape.new()
    let left = &tape.input(input).unwrap()
    let right = &tape.input(divisor).unwrap()
    let divided = &tape.binary_broadcast(left, right, .Divide).unwrap()
    let loss = &tape.sum(divided).unwrap()
    defer let gradients = tape.backward(loss).unwrap()
    defer let gradient = gradients.value(right).unwrap()
    if gradient.values() != [Float32(-4.0), -0.75].as_slice() {
        return 1
    }
    0
}
```

`&tape.sum_axis_keep_dims(node, axis)` sums each line on one axis and
keeps that axis at extent one. For an input of shape `[2, 3, 2]`,
summing axis one gives shape `[2, 1, 2]`. During backward evaluation,
the gradient at each output coordinate is added to the gradients at all
three contributing input coordinates. Use `&tape.sum_axes_keep_dims(node, axes)`
to sum over several axes at once. On the same input, selecting axes zero
and two yields shape `[1, 3, 1]` and broadcasts each output gradient to the
corresponding four input coordinates. An empty group sums to zero and has
no input gradients. Use `&tape.mean_axes_keep_dims(node, axes)` to average
the same groups. Each input receives its group's output gradient divided
by the number of input elements in the group.
Use `&tape.max_axes_keep_dims(node, axes)` to keep each group's maximum.
The seed goes to the first greatest input in each group. When a group's
maximum is NaN or infinite, backward reports `UnsupportedDerivative` for
nonempty groups even when their seed is zero. Empty groups have no input
gradients.
`&tape.batched_matmul(left, right)` uses the last two axes for the
matrix product. The leading axes must match. A seed applies independently to
the product at each leading coordinate during backward evaluation.
Use `&tape.gather_rows(table, ids)` for an embedding lookup on a rank-two
node. The tape snapshots the `UInt32` indices it needs. When an index occurs
more than once, its source row receives the sum of those gradient contributions
in selection order.
For a CPU tensor of any rank with a valid axis, `input.gather_axis(1, ids)`
selects coordinates along axis one in the order supplied by the UInt32 slice.
For shape `[2, 3, 4]` and indices `[2, 0, 2, 1]`, the result has shape
`[2, 4, 4]`. The corresponding tape operation is `&tape.gather_axis(node, 1, ids)`.
The two selections of coordinate two both contribute to its gradient.
Use `updates.scatter_add_axis(1, ids, extent)` to add each CPU update to its
indexed destination along axis one. Repeated destinations add in input order,
and destinations without updates start and stay at zero.
`&tape.scatter_add_axis(node, 1, ids, extent)` gives each update the gradient
of its destination, including when another update used that destination.
`&tape.scatter_add_rows(updates, ids, row_count)` adds updates into a fresh output
in source order. Backward gives each update the gradient of its destination row,
even when several updates share that destination.
`&tape.exp(node)` records elementwise exponentiation. Backward multiplies
each incoming gradient by the corresponding forward value.
`&tape.ln(node)` records the natural logarithm. Backward divides each
incoming gradient by the original input and requires that input to be finite
and positive.
`&tape.sqrt(node)` records the elementwise square root. For finite positive
inputs, backward divides each incoming gradient by twice the recorded root.
Use it with reductions and broadcasting to express normalization.
`&tape.concat(left, right, axis)` joins tensors along an axis. Backward routes
each incoming gradient to the operand that supplied its element. Using the
same node twice adds both contributions to that node.
`&tape.softmax(logits, axis)` records stable normalization along one axis.
Backward uses the recorded probabilities to compute a vector–Jacobian product
on each line. Compensated sums keep small contributions in the normalization
and in the weighted gradient. The tape never constructs a full Jacobian matrix.
Use `&tape.log_softmax(logits, axis)` for log probabilities or
`&tape.cross_entropy(logits, axis, targets)` for one loss per line.
Cross-entropy takes one UInt32 class index per line and keeps the class
axis at length one. Sum or average the losses before calling `backward`,
or supply line weights through `backward_seeded`.
Use `&tape.map_with_derivative(node, body)` to supply a derivative for a
custom pointwise function. For example, a squaring function returns
`(x * x, 2.0 * x)`. The tape saves both values and uses the slope during
backward. An ordinary function recorded with `tape.map` supplies a forward
value. Differentiating a result that depends on it reports
`UnsupportedDerivative`.

## Bounded device arenas

`gpu.Arena.open(device, byte_limit)` owns blocks independently of the public
device owner. Its byte limit counts actual committed device memory, including
driver rounding and alignment, so usable tensor bytes can be smaller. Opening
commits no memory; capacity grows lazily and an allocation that cannot fit returns
`GpuError.Allocation`. An empty tensor still reserves four descriptor bytes, so
a zero-capacity arena cannot hold even an empty tensor. If an upload fails after
reservation, that range may stay occupied until reset.

The repeated-batch part of the pipeline allocates temporaries through the handle
and resets after each download:

<!-- guide: excerpt examples/tensor_pipeline.lin -->
```linea
defer var arena = gpu.Arena.open(device, byte_limit: 1048576)?
for epoch in UInt64(0)..2 {
    let arena_left = tensor.matrix_in(arena.handle(), [[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]])?
    let arena_right = tensor.matrix_in(arena.handle(), [[7.0, 8.0], [9.0, 10.0], [11.0, 12.0]])?
    let answer = compute(arena_left, arena_right)?
    defer let host = gpu.download(answer)?
    println("Arena epoch {epoch + 1}: {host[0]}")?
    if host[0].to_bits() != reference.to_bits() {
        return .Ok(2)
    }
    let arena_bias = tensor.from_slice_in(arena.handle(), bias_values.as_slice(), [UInt64(2)])?
    let biased_arena = biased_product(arena_left, arena_right, arena_bias)?
    defer let biased_host = gpu.download(biased_arena)?
    if biased_host.as_slice() != expected.as_slice() {
        return .Ok(5)
    }
    &arena.reset()?
}
```

`arena.handle()` borrows the arena. Every tensor built with it, and the results
of its operations, preserve that borrow. The arena owns the reservations, so
these tensors are affine: the example uses `let` for them. Copying a handle keeps
the same borrow and does not create another arena. Inputs from different arenas
of one device can be combined; the result allocates from the left input's arena.

`&arena.reset()?` requires exclusive access. Resetting, moving or releasing an
arena while a tensor or handle is used afterwards is rejected by the ownership
checker. After the final observation, reset waits for native use by parking the
calling fiber, then invalidates the old reservations and rewinds its retained
blocks. Reset retains the arena's high-water physical allocation for the next
epoch; releasing the arena frees it. Downloads are independent host vectors, so
their lifetime does not prevent reset. Handles observing the unshareable arena
cannot cross into another task; an unobserved arena owner can move into a task.

Use `defer let value = operation()?` for a linear result that stays in the scope.
Generic code also uses it so one algorithm accepts both storage families.
The `defer` settles it on success and early returns; `?` propagates allocation,
shape and execution failures. A `main` returning `Result[UInt8, E]` reports its
error through the ordinary `Display` implementation. Match an error only when
the caller can recover, as the capability branch does here. These operations
lend their inputs, so failure leaves those owners with the caller and `?` is
sufficient here. APIs that hand an owned input back use the existing
[settling pattern](03-errors.md#failures-that-hand-a-value-back); tensors
introduce no separate error-handling style.

Ordinary functions pass directly to map, zip and reduction: no wrapper struct or
`impl MapBody` is needed. For runtime scalar arguments on both CPU and GPU, use
`tensor.uniform(scale, factor)`. For CPU-only code, an ordinary captured closure
such as `[factor] |value: Float32| value * factor` is also a map body. Captures
and uniform parameters are not interchangeable on the current GPU profile.
Custom `MapBody` and `BinaryBody` implementations remain CPU extension points;
the device adapter admits ordinary numerical functions and the uniform adapter.

## Which functions run on the device?

`gpu.map(input, body)` admits ordinary unary functions whose parameter and
result are device element types. The shared `input.map(body)` and
`input.reduce(initial, body)` keep the input element type and use the storage's
callable adapters. A device body may use floating-point arithmetic, comparisons,
Boolean locals, mutation, `if`, `while`, early returns and statically named
numerical helpers. Int32 comparisons use signed order. Checked integer
arithmetic and conversions require the compiler to prove that every possible
operand is safe. Converting Int32 to Float32 rounds to nearest with ties to
even. Converting Int32 to Float64 is exact. Recursion, heap allocation, host I/O,
`inout`, indirect calls within the body and captured closures are outside the
current profile.

You can choose an ordinary named root function at runtime. The compiler includes
the admitted device implementations ahead of time; an unsupported choice returns
`GpuError.UnsupportedFunction`. It does not fall back to CPU execution.

Float32 operations preserve the CPU rules: each arithmetic operation rounds to
nearest with ties to even, subnormals survive and computed NaNs are canonical.
Comparisons handle signed zero and NaNs the same way too. Float64 arithmetic
requires a device profile that preserves the corresponding Float64 rules.
Reduction uses a specified parallel tree, so its result need not equal a
sequential fold. The initial value is applied once, last. Empty input returns
its bits unchanged.

Use `gpu.reduce_map(input, initial, map, combine)` to apply an ordinary
function to every input of an ordered GPU reduction in one dispatch. Pass
the same mapper and combiner you would use in the eager sequence. The GPU
uses the ordered reduction's existing fold and tree, returning the initial
value unchanged for empty input. The compiler selects the callable pair
from reached direct calls.

`Float32.exp()` computes the natural exponential on the host or inside a
resident tensor map. A single ordinary numerical function works for both
placements.

<!-- guide: excerpt examples/float32_exp.lin -->
```linea
fn exponential(x: Float32) -> Float32 {
    x.exp()
}
```

The [runnable exponential example](../../examples/float32_exp.lin) compares
host results with a high-precision reference and checks that the device
returns the same bits. The check includes subnormal results and the
boundaries for rounding to zero and infinity.

## Keep a matrix product on the device

For rank-two tensors, `left.matmul(right)` checks that the left column count
equals the right row count and returns the completed output matrix or an error.
Storage is row-major. Each output starts at positive zero and visits the shared
dimension in order, rounding each product and sum separately. A zero shared
dimension produces positive zeros; zero output rows or columns produce an empty
matrix.

Use `batched_matmul` to multiply independent pairs of matrices. Both operands
must have the same leading dimensions. For attention, dimensions such as
`[batch, heads, time, width]` and `[batch, heads, width, time]` produce one
`[time, time]` matrix for each batch and head. One device dispatch computes
a nonempty resident product for Float32 or for Float64 on devices that
support it. Resident integer tensors return `UnsupportedFunction`.

```linea
import std.io
import std.mem
import std.tensor

use mem.Lender

fn main() -> UInt8 {
    let a = [Float32(1.0), 2.0, 3.0, 4.0]
    let b = [Float32(2.0), 3.0, 4.0, 5.0]
    defer let left = tensor.from_slice(a.as_slice(), [UInt64(2), 1, 2]).unwrap()
    defer let right = tensor.from_slice(b.as_slice(), [UInt64(2), 2, 1]).unwrap()
    defer let result = left.batched_matmul(right).unwrap()
    io.println("Products: {result.values()[0]}, {result.values()[1]}.").unwrap()
    0
}
```

```text
Products: 8.0, 32.0.
```

Use `gpu.matmul_map(left, right, body)` when every completed dot product
immediately feeds the same ordinary unary function. Each dot product rounds
as in `matmul` and then becomes the function's argument. The function's
return type determines the output element type. The GPU stores the mapped
elements directly without allocating a matrix for the intermediate dot
products.

The [complete matrix example](../../examples/gpu_matrix.lin) multiplies two
matrices, maps over the resident product, and downloads once. Its CPU test
checks the ordinary `half` function. A separate GPU test uploads both matrices,
executes the product and map, downloads and checks all four results:

<!-- guide: excerpt examples/gpu_matrix.lin -->
```linea
// Multiply row-major matrices while their buffers stay on the GPU.
import std.gpu
import std.io
import std.tensor
import std.testing

use io.IoError
use io.println

@derive(Display, Release, From[gpu.GpuError], From[IoError])
enum MatrixError {
    Gpu(gpu.GpuError),
    Output(IoError),
}

fn half(value: Float32) -> Float32 {
    value * 0.5
}

test "halving preserves small Float32 readings" {
    let smallest = Float32.from_bits(2)
    testing.assert_eq(half(smallest).to_bits(), 1, "halving should preserve subnormal values")?
}

fn main() -> Result[UInt8, MatrixError] {
    defer let device = gpu.Device.open()?
    defer let left = tensor.matrix_in(device, [[1.0, 2.0], [3.0, 4.0]])?
    defer let right = tensor.matrix_in(device, [[2.0, 0.0], [0.0, 3.0]])?
    defer let product = left.matmul(right)?
    defer let result = product.map(half)?
    defer let host = gpu.download(result)?
    if host.length() != 4 {
        return .Ok(1)
    }
    println("[{host[0]}, {host[1]}]")?
    println("[{host[2]}, {host[3]}]")?
    .Ok(0)
}

test "GPU computation returns the expected values" {
    defer let device = match gpu.Device.open() {
        Ok(value) => value,
        Err(error) => {
            testing.assert_eq(error, gpu.GpuError.Unavailable, "GPU device opening failed")?
            return .Err(testing.skip("GPU device unavailable"))
        },
    }
    defer let left = device.matrix([[Float32(1.0), 2.0], [3.0, 4.0]]).unwrap()
    defer let right = device.matrix([[Float32(2.0), 0.0], [0.0, 3.0]]).unwrap()
    defer let product = left.matmul(right).unwrap()
    defer let result = product.map(half).unwrap()
    defer let host = gpu.download(result).unwrap()
    testing.assert_eq(host.as_slice(), [Float32(1.0), 3.0, 3.0, 6.0].as_slice(), "GPU matrix product and map")?
}
```

Constructors infer rank from the shape or nested array dimensions. Both input
owners remain
available after `matmul`; `product` owns a separate allocation, and `result`
owns the mapped one. Only `download` moves the final values back to host memory.

## Compose GPU work with tasks and handle errors

GPU operations inherit an existing task's execution context. Here a numerical
task and an independent CPU task share a loop with one carrier. The numerical
task calls `compute`; its map needs no explicit `on` because it inherits that
loop. Waiting for the result lets other tasks progress.

`compute` uses `?` to propagate device and numerical errors. The ordinary outer
task sends that Result to `main`, which reports it:

<!-- guide: excerpt runtime/tests/gpu_runtime/numerical_tasks.lin -->
```linea
import std.gpu
import std.io
import std.session
import std.task

use session.Chan
use session.End
use session.Send

fn half(value: Float32) -> Float32 {
    value * 0.5
}

fn compute() -> Result[Float32, gpu.GpuError] {
    let values = [Float32(4.0), 8.0]
    defer let device = gpu.Device.open()?
    defer let input = device.upload(values.as_slice(), [UInt64(2)])?
    defer let output = input.map(half)?
    defer let host = gpu.download(output)?
    .Ok(host[0])
}

fn main() -> Result[UInt8, io.IoError] {
    let execution = io.Loop.open(carriers: 1)?
    let numerical = sink [] |sink me: Chan[Send[Result[Float32, gpu.GpuError], End]]| {
        me.send(compute()).close()
    }
    let independent = sink [] |sink me: Chan[Send[UInt64, End]]| {
        me.send(6 * 7).close()
    }
    let pending = task.start(numerical, on: execution).unwrap()
    let cpu = task.start(independent, on: execution).unwrap()
    let (answer, done) = pending.recv()
    done.close()
    let (cpu_value, cpu_done) = cpu.recv()
    cpu_done.close()
    io.println("CPU result: {cpu_value}")?
    match answer {
        Ok(value) => {
            io.println("GPU result: {value}")?
            .Ok(0)
        },
        Err(reason) => {
            io.println("GPU failed: {reason}")?
            .Ok(1)
        },
    }
}
```

Task startup still uses `unwrap()` here; the preceding [tasks chapter](13-tasks-and-sessions.md)
shows how to handle its preparation failure. Device allocation, upload,
submission, completion and download errors all travel through the GPU Result.

Use `gpu.submit_map(input, body)` when the caller can keep working before
it needs the GPU result. The pending result owns its storage. Calling
`pending.then_map(next_body)` takes that pending result and queues another
ordinary numerical function on its output. Each of these calls infers the
pending element type from the callable's return type, so a single chain can
keep consecutive results in different representations.
`pending.then_zip(right, body)` queues a binary operation with a second resident
tensor of the same shape and carries any arena observation of that tensor
through subsequent stages.
`gpu.zip_pending(left, right, body)` joins two pending tensors of the same
shape and device. It queues the binary operation on both results and
retains their observations until completion. Its result uses the left
allocation domain.
Use `gpu.zip_pending_compiled(left, right, plan)` to reuse a compiled
elementwise plan at the join. A plan from `gpu.compile_zip_map` applies
both callables in that dispatch.
For a pending matrix, `pending.then_matmul_map(right, body)` queues a matrix
product with a resident right operand and maps each rounded result.
If both matrices are pending, use `gpu.matmul_pending(left, right, body)`
to queue the product without waiting for either input on the calling fiber.
Use `gpu.batched_matmul_pending(left, right)` for independent matrix products
on pending tensors with matching leading dimensions. The result can feed the
next pending operation before either input completes.
Use `gpu.matmul_pending_compiled(left, right, plan)` to reuse a compiled
matrix epilogue at that join.
`pending.then_reduce_map(initial, map, combine)` uses the same ordered
reduction as `gpu.reduce_map` and returns a
pending scalar tensor. Each call still submits its operation and can report
a submission error before returning its pending result.
Call `wait()` on the final pending value to take the finished tensor in the
original input's allocation domain. A failure in an earlier submission reaches
the final result even when a later fence completes.

Use `gpu.prepare_pipeline(input)` to describe a computation before submitting
device work. It borrows the input and starts with an empty description.
`plan.then_map(body)` appends a map.
`plan.then_reduce_map(initial, map, combine)` appends an ordered reduction.
It yields a scalar that another map can read. `plan.then_zip(right, body)`
appends a binary map over matching shapes, and
`plan.then_matmul_map(right, body)` appends a matrix product with a callable
on each rounded output. Any of these operations can be the first stage.
For a vector of columns, `plan.then_outer_map(rows, body)` pairs it with
a resident row vector and yields a row-major matrix. Later stages can map,
multiply or reduce that matrix in the same deferred plan.
The plan borrows right tensors until submission or release.
After at least one stage has been appended, `plan.submit()` takes the
final plan and returns a pending result. The runtime can record multiple
stages together and reuse private storage for intermediate tensors across
recordings. It can measure different complete recordings, including using a
separate parallel map for an ordered reduction or classifying a matrix for
tiled execution. The result bits and accumulation order stay the same.
The input remains borrowed until the plan is submitted or released.
`gpu.prepare_map(input, body)` starts with one map. The `prepare_pipeline_in`
and `prepare_map_in` forms take a host allocator for the descriptions.
It can be reclaimed after `submit()` returns.

`gpu.zip_deferred(left, right, body)` joins two nonempty deferred plans of
the same shape. `gpu.zip_deferred_compiled(left, right, plan)` reuses an admitted
elementwise plan at the join. Use `gpu.matmul_deferred(left, right, body)`
for a product of two deferred matrices. Its callable receives each rounded
dot product.
`gpu.matmul_deferred_compiled(left, right, plan)` joins the same descriptions
with a reusable compiled epilogue.
`gpu.outer_deferred(columns, rows, body)` forms a row-major matrix from two
deferred vectors. Its callable receives the column element first. Append
operations to the joined plan or use it as a branch of another join. One call to `submit()` queues the branches and their
consumer in device order. Each branch can still use batched recording, and
the joined output uses the left allocation domain.

## Errors and verification

`GpuError.Shape` reports inconsistent dimensions or a host-side size overflow.
`Unavailable` reports an unavailable GPU capability, `Allocation` reports
allocation failure, and `Runtime(code)` preserves other native failures.
`UnsupportedFunction` reports a missing device implementation.

Compute runs in the calling task. Pass `on: execution` to the ordinary task
startup operation to select another executor. Waiting on a fiber parks it so
other tasks on its carrier can progress; it does not create a private I/O loop.

The implemented hardware path is Vulkan, verified locally on an Apple GPU
through MoltenVK. CUDA and NVIDIA execution have not been verified. To run the
hardware checks, use `nix develop --command zig build test-gpu`. The
`test-gpu-checked-int64` target requires a device with Int64 shader support
and compares checked Int64 and UInt64 intermediate arithmetic against the
host. The
`test-gpu-compile` builds the same Linea programs and embeds their device images
without executing them. The `test-gpu-shaders` and `test-gpu-runtime` targets
also need no device;
`test-gpu-language`, `test-gpu-float32` and `test-gpu-numerical` execute on
hardware. Required-profile commands and the devices used to validate them
are listed in [GPU qualification](../gpu-qualification.md#physical-profile-availability-on-m1-pro).
The [language definition](../linea-semantics.md#device-tensors) gives
the exact reduction order, and [ADR 0308](../adr/0308-device-tensors-run-ordinary-numerical-functions.md)
records the device boundary. [ADR 0309](../adr/0309-tensors-separate-storage-from-numerical-operations.md)
records shared storage and completed-value operations.

## Test both available and unavailable devices

Run `linea test examples/gpu_matrix.lin` or `linea test std --filter "gpu."` for real-device
tests. They open a device and execute the operations they assert. Only
`GpuError.Unavailable` returns `.Err(testing.skip("GPU device unavailable"))`.
Allocation and runtime errors fail; a CPU scalar test does not establish GPU
execution. A skipped GPU test appears as `SKIP` with its original reason and
increments the skipped count, never the passed count.

For qualification, run `linea test --deny-skips std --filter "gpu."` and
`linea test --deny-skips examples/gpu_matrix.lin`. The `test-gpu-language`
build target also runs strict tests for the GPU library and examples, including
the complete host/device tensor pipeline and two arena reset epochs with distinct
expected results. It requires the intended test names to report `ok`, so an empty
selection cannot qualify. When running tests directly,
check that the expected tests appear: `--deny-skips` rejects skipped tests but
does not reject an empty selection. A portable example may succeed after
reporting that its device is unavailable; that is not hardware qualification.
These checks compile device images, upload, submit, wait and download; they cost
substantially more than scalar CPU tests. The compile-only target establishes
compilation, not execution.

Application tests can force the unavailable path without changing device
discovery globally. [The readings example](../../examples/gpu_readings.lin)
passes an opener and a computation into `compute_with_device`. Its deterministic
test supplies an opener answering `.Err(.Unavailable)`, then checks both the
original error and that the computation callback was never invoked. No device
is fabricated and the test needs no GPU. Its real GPU test independently checks
the calibrated total after upload, map, reduction and download.

## Confirm GPU execution

A readable IR dump proves what was compiled, not what hardware executed it.
The runtime requires an integrated or discrete GPU; on macOS it selects Apple
hardware. It never substitutes a CPU computation for a missing device or image.

MoltenVK can log the actual dispatch, queue submission and fence wait calls:

```sh
MVK_CONFIG_LOG_LEVEL=3 MVK_CONFIG_TRACE_VULKAN_CALLS=1 \
  linea run examples/gpu_matrix.lin
```

The device log identifies the GPU. The matrix example submits two compute
operations: matrix multiplication and map. For a capture that can be opened in
Xcode, set a fresh output path (MoltenVK does not overwrite an existing trace):

```sh
METAL_CAPTURE_ENABLED=1 MVK_CONFIG_AUTO_GPU_CAPTURE_SCOPE=1 \
MVK_CONFIG_AUTO_GPU_CAPTURE_OUTPUT_FILE="$PWD/gpu_matrix.gputrace" \
  linea run examples/gpu_matrix.lin
```

These settings are documented in the [MoltenVK runtime guide](https://github.com/KhronosGroup/MoltenVK/blob/main/Docs/MoltenVK_Runtime_UserGuide.md#debugging-your-moltenvk-application-using-metal-frame-capture).
A CPU-only compiler build reports unavailable capability instead; see the
[CPU-only build instructions](../cpu-only-build.md).
