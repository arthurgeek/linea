# Numerical values

Use a fixed array for a small mathematical vector. Its element type and length
are part of the type. Arithmetic follows the scalar rules at each position;
integer overflow remains checked, and floating operations retain their normal
rounding. An ordinary array does not promise a SIMD register.

```linea
import std.io

fn advance(position: [Float32; 3], velocity: [Float32; 3], time: Float32) -> [Float32; 3] {
    position + velocity * time
}

fn main() -> Result[UInt8, io.IoError] {
    var point = advance([2.0, 3.0, 4.0], [1.0, 2.0, 3.0], 2.0)
    point.xy = point.yx
    io.println("[{point.x}, {point.y}, {point.z}]")?
    .Ok(0)
}
```

```text
[7.0, 4.0, 10.0]
```

The parameter types supply Float32 context to the array arguments. An explicitly
written Float32 element also supplies context to the rest of that array literal.
Both operands evaluate once. Array operations observe their inputs and produce
an independent result, so the caller can continue using the original values.
Components are read after both operands finish evaluating. If a later operand
mutates an input, bind `copy(input)` beforehand to keep its earlier contents.

Component names `x`, `y`, `z`, `w` select positions zero through three. Color
names `r`, `g`, `b`, `a` select the same positions; choose one family within a
selection. Reading multiple components gathers a new array. Repetition is useful
when reading: `point.xx` makes two copies of the first component.

The assignment `point.xy = point.yx` swaps two components. The right-hand side
is read completely before any destination component changes. Assignment must
name distinct destinations; `point.xx = ...` is refused. A gathered array is
not a contiguous view of its source: bind it before borrowing or mutably lending
it. A scalar selection such as `point.x` remains an ordinary scalar place.

Arrays preserve their existing allocation and ownership behavior. These numeric
values require no explicit heap allocation. Resident tensors, their explicit
transfers, and device selection are covered in [GPU tensors](15-gpu-tensors.md).

The [knight routes example](../../examples/knight_moves.lin) stores each move as
a two-component signed array. Adding it to the current `[row, column]` produces
the next position; `.x` and `.y` select its coordinates before the board's bounds
are checked. Keeping both offsets together avoids parallel tables whose indexes
must stay aligned.

## Mapping a scalar function

Import `std.num` and bring `num.Mappable` into scope to map a scalar function
over a fixed array. The result has the same element type and length; mapping
observes the source and produces an independent array. The element type must
be `Copyable`. Calls visit elements in increasing index order, and an empty
array never invokes the body.

The result keeps the observations carried by its elements and callback. Their
owners must remain alive, as with other containers; mapping does not extend an
owner's lifetime. See [Borrowing](06-borrowing.md) for observation contracts and
the difference between observing a captured binding and moving its value into
a closure.

```linea
import std.io
import std.num

use num.Mappable

fn double(value: Float32) -> Float32 {
    value * 2.0
}

fn main() -> Result[UInt8, io.IoError] {
    let values: [Float32; 3] = [1.0, 2.0, 3.0]
    let doubled = values.map(double)
    io.println("[{doubled[0]}, {doubled[1]}, {doubled[2]}]")?
    .Ok(0)
}
```

```text
[2.0, 4.0, 6.0]
```

Array mapping performs no heap allocation. A tensor's `map` uses its storage
backend and can fail, so tensor calls return a `Result`. Both accept an
ordinary scalar numerical function; the [execution benchmark](17-benchmarks.md)
shows that function running on CPU arrays and a GPU tensor.

## Explicit SIMD through ordinary array functions

Qualify an array type with `@simd` to request SIMD arithmetic. Its element
storage, alignment, indexing and ownership stay those of an ordinary array.
Library functions keep ordinary array signatures: the compiler specializes a
statically known call for its qualified arguments and preserves that information
through the result.

```linea
import std.io

fn twice(values: [Float32; 4]) -> [Float32; 4] {
    values * 2.0
}

fn main() -> Result[UInt8, io.IoError] {
    let ordinary: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
    let packed: @simd [Float32; 4] = copy(ordinary)
    let first = twice(ordinary)
    let second = twice(packed)
    io.println("ordinary: [{first[0]}, {first[1]}, {first[2]}, {first[3]}]")?
    io.println("SIMD: [{second[0]}, {second[1]}, {second[2]}, {second[3]}]")?
    .Ok(0)
}
```

```text
ordinary: [2.0, 4.0, 6.0, 8.0]
SIMD: [2.0, 4.0, 6.0, 8.0]
```

The same `twice` body handles both calls. The qualifier selects vector lowering
for supported lane-wise operations; it preserves scalar overflow checks,
separate floating-point rounding and computed-NaN canonicalization. Float32,
Float64 and the fixed-width integer types are supported. Widths are portable:
the backend splits larger or odd-sized arrays into bounded chunks and exact
tails rather than changing their storage extent.

Generic callbacks can preserve a concrete source closure too. The callback's
array signature stays ordinary:

<!-- guide: excerpt tests/cmd/fixtures/simd_callback_boundary/main.lin -->
```linea
fn apply_known[F: Owned + Copyable + fn(values: [Float32; 4]) -> [Float32; 4]](transform: F, values: [Float32; 4]) -> [Float32; 4] {
    transform(values)
}
```

In the checked callback example, `input` is ordinary and `qualified` is SIMD.
The same concrete lambda and helper handle all three calls:

<!-- guide: excerpt tests/cmd/fixtures/simd_callback_boundary/main.lin -->
```linea
let known = |values: [Float32; 4]| {
    twice_known(values)
}
let before = apply_known(known, input)
let packed = apply_known(known, qualified)
let after = apply_known(known, input)
```

Specialization follows retained source identity. A value typed as an ordinary
`fn(...)` function pointer uses its declared ABI, including when passed to a
generic callback. An opaque external call also uses its declared ABI without a
runtime representation tag. GPU residency and
transfers remain the separate tensor capabilities described in the
[GPU tensor chapter](15-gpu-tensors.md). The
[SIMD arrays example](../../examples/simd_arrays.lin) also checks negative zero,
subnormal values, infinity and canonical computed NaNs by their exact bits.

An alias can carry the execution request. With
`alias Packed = @simd [Float32; _]`, each binding annotated with `Packed`
counts its own array literal and requests SIMD for admitted computations.

The [interactive Mandelbrot example](../../examples/mandelbrot/) selects SIMD
at the renderer boundary by qualifying the borrowed coordinate arrays.
Its numerical loops use ordinary arrays, and worker tasks fill disjoint
mutable views of the framebuffer. The same window can switch to ordinary
CPU or Vulkan execution while keeping its viewport.

## Columnar arrays

A fixed array normally keeps each complete record together in memory. With
`@soa`, each top-level field forms a contiguous column. The same ordinary
function can update either layout through indexed fields.

<!-- guide: excerpt examples/soa_particles.lin -->

```linea
fn advance[let count: UInt64](inout particles: [Particle; count], dt: Float32) {
    for i in UInt64(0)..count {
        particles[i].x = particles[i].x + dt * particles[i].velocity
        particles[i].age = particles[i].age + 1
    }
}
```

On explicitly qualified storage, `particles.x` is the contiguous array of
positions. You can borrow a field or column. For a whole row, use an owned
value such as `copy(particles[0])`. A whole-row borrow requires contiguous
row storage. Use `mem.to_soa` or `mem.to_aos` to convert an owned fixed array.
An existing SIMD computation can use a column array independently of the
record array's storage layout.

An alias can name a fixed-array layout that you use in several places.
For example, `alias ParticleColumns[let n: UInt64] = @soa [Particle; n]`
lets a simulation declare a field as `ParticleColumns[128]`.

Use `_` in an array alias when the binding's initializer can supply the
length. Each binding counts its own array literal. This works for ordinary
arrays and for columnar arrays. In this example, `short` holds one byte,
`long` holds three, and `particles.x` holds two positions.

```linea
import std.io

@(copyable)
struct Particle {
    x: Float32,
    id: UInt8,
}

alias Bytes = [UInt8; _]
alias Particles = @soa [Particle; _]

fn main() -> Result[UInt8, io.IoError] {
    let short: Bytes = [7]
    let long: Bytes = [1, 2, 9]
    let particles: Particles = [.{ x = 0.5, id = 1 }, .{ x = 2.0, id = 2 }]
    io.println("{short[0]}, {long[2]}, {particles.x[1]}")?
    .Ok(0)
}
```

```text
7, 9, 2.0
```

Write an explicit length when using an alias in a field or signature,
where there is no binding initializer to count. See the
[particle example](../../examples/soa_particles.lin) for a complete
comparison of the two layouts.

## Fixed matrices

`num.matrix` constructs a fixed-size matrix from nested rows. The array types
settle the element type and both dimensions. Index with a row and column;
assignment checks both bounds and follows ordinary binding mutability.

```linea
import std.io
import std.num

fn main() -> Result[UInt8, io.IoError] {
    var grid = num.matrix([[1.0, 2.0], [3.0, 4.0]])
    grid[0, 1] = 9.0
    io.println("{grid[0, 0]}, {grid[0, 1]}")?
    .Ok(0)
}
```

```text
1.0, 9.0
```

Its type is `num.Matrix[Float64, 2, 2]`: without another floating-point context,
these literals take Float64. An expected `num.Matrix[Float32, 2, 2]` supplies
Float32 context to the same constructor. Numerical matrices store their elements
inline and require no allocator. The implementation uses contiguous rows;
column-major storage is not inherently faster for every vector operation. The
[layout measurements](../matrix-layout-measurements.md) explain the CPU/GPU
tradeoffs and preserve ordinary nested-array layout. Their copyability follows their elements;
`copy(grid)` makes an independent value.

The dimensions are static and the row/column expressions are checked at access.
Literal integer components take the compatible key type from `Index`; a component
whose type is already known keeps that type. With several compatible integer
keys, write explicit component types. Nested arrays retain their usual one-index
per level access; a matrix uses the tuple-key Index protocol.

## Products and scaling

Matrix multiplication contracts the left columns with the right rows. For
`Matrix[T, r, k] * Matrix[T, k, c]` the result is `Matrix[T, r, c]`. A matrix
can also multiply a column vector on its right or a row vector on its left.
These operations observe both inputs and create independent results.

```linea
import std.io
import std.num

fn main() -> Result[UInt8, io.IoError] {
    let transform = num.matrix([[1.0, 0.0, 7.0], [0.0, 1.0, 4.0]])
    let position = transform * [1.0, 2.0, 1.0]
    io.println("{position.x}, {position.y}")?
    let brightness = [2.0, 3.0] * 0.5
    io.println("{brightness.x}, {brightness.y}")?
    io.println("dot: {num.dot(position, brightness)}")?
    .Ok(0)
}
```

```text
8.0, 6.0
1.0, 1.5
dot: 17.0
```

An array product is componentwise. Use `num.dot(a, b)` for a dot product;
use `num.hadamard(a, b)` for componentwise matrix multiplication. Matrices
support addition and subtraction with identical matrix types, negation, and
scalar multiplication on either side. They do not support scalar addition or
division. Arrays support scalar addition, subtraction, multiplication and
division on either side.

Each built-in matrix product starts its sum at positive zero and visits the
inner dimension in increasing order. Multiplication and addition round separately,
including for Float32; contraction into a fused operation is forbidden. An empty
inner dimension produces zero in every result cell. Integer intermediates retain
the scalar overflow checks. `num.dot` uses the same order through the existing
`Additive` and `Multiplicative` contracts.

## Local values inside a GPU function

Fixed arrays and matrices are small values inside a function; a resident tensor
owns a device allocation. Mapping an ordinary Float32 function over a tensor can
use local array arithmetic, swizzles and fixed matrix products. The same function
remains callable on the CPU, with the same scalar semantics.

This example keeps the input and output tensors on the explicitly opened device.
`project` accepts and returns a fixed array; its matrix is local to each function
invocation. The CPU unit test calls `calibrate` normally. After download, `main`
compares every result's bits with the CPU call before printing it.

<!-- guide: excerpt examples/numerical_gpu.lin -->
```linea
// Reuse ordinary fixed-value arithmetic inside a resident tensor map.
import std.gpu
import std.io
import std.num
import std.testing

@derive(Display, Release, From[gpu.GpuError], From[io.IoError])
enum ExampleError {
    Gpu(gpu.GpuError),
    Output(io.IoError),
}

fn project(point: [Float32; 2]) -> [Float32; 2] {
    let transform: num.Matrix[Float32, 2, 2] = num.matrix([[2.0, 1.0], [-1.0, 3.0]])
    transform * point
}

fn calibrate(value: Float32) -> Float32 {
    let projected = project([value, 1.0])
    projected.x + projected.y
}

test "calibration uses the same ordinary CPU function" {
    testing.assert_eq(calibrate(-2.0), 2.0, "negative input")?
    testing.assert_eq(calibrate(2.0), 6.0, "positive input")?
}

fn main() -> Result[UInt8, ExampleError] {
    let values: [Float32; 3] = [-2.0, 0.0, 2.0]
    defer let device = gpu.Device.open()?
    defer let input = device.upload(values.as_slice(), [UInt64(3)])?
    defer let result = input.map(calibrate)?
    defer let host = gpu.download(result)?
    for index in UInt64(0)..3 {
        if host[index].to_bits() != calibrate(values[index]).to_bits() {
            return .Ok(1)
        }
    }
    io.println("{host[0]}, {host[1]}, {host[2]}")?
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
    let values: [Float32; 3] = [-2.0, 0.0, 2.0]
    defer let input = device.upload(values.as_slice(), [UInt64(3)]).unwrap()
    defer let result = input.map(calibrate).unwrap()
    defer let host = gpu.download(result).unwrap()
    for index in UInt64(0)..3 {
        testing.assert_eq(host[index].to_bits(), calibrate(values[index]).to_bits(), "GPU and CPU calibration disagree")?
    }
}

// These are fixed numerical Matrix products inside the ordinary map body,
// rather than the tensor storage backend's separate matmul kernel.
fn keep_zero_columns(sink matrix: num.Matrix[Float32, 2, 0], value: Float32) -> Float32 {
    let _ = matrix
    value
}

fn zero_columns(value: Float32) -> Float32 {
    let left = num.matrix([[value, 1.0], [2.0, 3.0]])
    let right: num.Matrix[Float32, 2, 0] = num.matrix([[], []])
    keep_zero_columns(left * right, value)
}

fn keep_zero_rows(sink matrix: num.Matrix[Float32, 0, 2], value: Float32) -> Float32 {
    let _ = matrix
    value
}

fn zero_rows(value: Float32) -> Float32 {
    let left: num.Matrix[Float32, 0, 2] = num.matrix([])
    let right = num.matrix([[value, 1.0], [2.0, 3.0]])
    keep_zero_rows(left * right, value)
}

fn zero_inner_product() -> num.Matrix[Float32, 2, 3] {
    let left: num.Matrix[Float32, 2, 0] = num.matrix([[], []])
    let right: num.Matrix[Float32, 0, 3] = num.matrix([])
    left * right
}

fn zero_inner_cell(selector: Float32) -> Float32 {
    let result = zero_inner_product()
    if selector < 1.0 {
        result[0, 0]
    } else if selector < 2.0 {
        result[0, 1]
    } else if selector < 3.0 {
        result[0, 2]
    } else if selector < 4.0 {
        result[1, 0]
    } else if selector < 5.0 {
        result[1, 1]
    } else {
        result[1, 2]
    }
}

test "empty fixed matrix products preserve every CPU result bit" {
    let values = [Float32.from_bits(2147483648), 1.0, 2.0, 3.0, 4.0, Float32.from_bits(2139095041)]
    for index in UInt64(0)..6 {
        testing.assert_eq(zero_columns(values[index]).to_bits(), values[index].to_bits(), "zero columns changed its surviving input")?
        testing.assert_eq(zero_rows(values[index]).to_bits(), values[index].to_bits(), "zero rows changed its surviving input")?
        testing.assert_eq(zero_inner_cell(values[index]).to_bits(), UInt32(0), "zero inner dimension must initialize every component to positive zero")?
    }
}

test "GPU empty fixed matrix products preserve every component bit" {
    defer let device = match gpu.Device.open() {
        Ok(value) => value,
        Err(error) => {
            testing.assert_eq(error, gpu.GpuError.Unavailable, "GPU device opening failed")?
            return .Err(testing.skip("GPU device unavailable"))
        },
    }
    let values = [Float32.from_bits(2147483648), 1.0, 2.0, 3.0, 4.0, Float32.from_bits(2139095041)]
    defer let input = device.upload(values.as_slice(), [UInt64(6)]).unwrap()
    defer let columns = input.map(zero_columns).unwrap()
    defer let rows = input.map(zero_rows).unwrap()
    defer let inner = input.map(zero_inner_cell).unwrap()
    defer let columns_host = gpu.download(columns).unwrap()
    defer let rows_host = gpu.download(rows).unwrap()
    defer let inner_host = gpu.download(inner).unwrap()
    testing.assert_eq(columns_host.length(), UInt64(6), "zero-column map lost output lanes")?
    testing.assert_eq(rows_host.length(), UInt64(6), "zero-row map lost output lanes")?
    testing.assert_eq(inner_host.length(), UInt64(6), "zero-inner map lost output lanes")?
    for index in UInt64(0)..6 {
        testing.assert_eq(columns_host[index].to_bits(), values[index].to_bits(), "zero-column GPU product changed its surviving input")?
        testing.assert_eq(rows_host[index].to_bits(), values[index].to_bits(), "zero-row GPU product changed its surviving input")?
        testing.assert_eq(inner_host[index].to_bits(), UInt32(0), "zero-inner GPU product did not initialize every component to positive zero")?
    }
}
```

On a supported device, run `linea run examples/numerical_gpu.lin` to print
`2.0, 4.0, 6.0`. A missing GPU is an error; this program never falls back to CPU
execution. The ordinary CPU test runs with `linea test examples/numerical_gpu.lin`.

Device admission is a checked subset of ordinary functions. Local Float32 arrays
and fixed matrices, direct numeric helper calls, and compiler-generated bounded
arithmetic loops are supported. Arbitrary UInt64 indexes, aggregate `inout`
parameters and ordinary range-iterator state remain outside this subset. In
particular, the library implementations of `num.dot` and `num.hadamard` use
ordinary iterators and currently return `UnsupportedFunction` when selected for
device execution. They remain ordinary CPU operations; an unsupported function
never acquires different arithmetic or an implicit CPU fallback.


`std.simd.load_partial` and `store_partial` declare the ordinary function
requirement `where requires(active <= lanes)`. A direct call with a known false
count relation is a compiler error; a dynamic count is checked at function entry.
Source and destination span bounds remain separate checks before element access.
These requirements also work on ordinary user functions; they are independent
of the array's `@simd` lowering request. See [Requiring valid inputs](01-linea-in-an-hour.md#requiring-valid-inputs).
