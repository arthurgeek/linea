Physical qualification follows the resolved collection declaration. A user
record spelled Vec cannot acquire the standard vector's physical layout.

  $ printf 'struct Vec[T] { value: T }\nfn main() -> UInt8 { let _v: @soa Vec[UInt8] = .{ value = 0 }; 0 }\n' > lookalike.lin
  $ linea check lookalike.lin 2> lookalike.err
  [1]
  $ grep -Fq 'SoA qualification requires a fixed array or std.mem Vec, Slice, or View' lookalike.err

Check all three standard-library collection identities before physical ABI
admission. Scalar rows cannot use columnar storage.

  $ printf 'import std.mem\npub fn vector(_value: @soa mem.Vec[UInt8]) {}\npub fn slice(_value: @soa mem.Slice[UInt8]) {}\npub fn view(_value: @soa mem.View[UInt8]) {}\nfn main() -> UInt8 { 0 }\n' > scalar_rows.lin
  $ linea check scalar_rows.lin 2> scalar_rows.err
  [1]
  $ grep -Fc 'a columnar collection requires an owned, copyable struct row' scalar_rows.err
  3

A qualified function parameter requires a columnar argument.

  $ printf 'import std.mem\n@copyable\nstruct Particle { x: Float32 }\nfn only_columnar(rows: @soa mem.Slice[Particle]) -> UInt64 { rows.length() }\nfn main() -> UInt8 {\n    let rows = [Particle { x = 3.0 }]\n    if only_columnar(rows.as_slice()) == 1 { 0 } else { 1 }\n}\n' > record_rows.lin
  $ linea check record_rows.lin 2> record_rows.err
  [1]
  $ grep -Fq 'this parameter requires a columnar row range' record_rows.err

The annotation establishes columnar storage for the two canonical constructors.
Ordinary makers retain their own result representation.

  $ printf 'import std.mem\n@(copyable, derive(Release))\nstruct Particle { tag: UInt8, speed: Float32 }\nfn first(particles: mem.Vec[Particle]) -> Float32 { particles[0].speed }\nfn main() -> UInt8 {\n    defer var direct: @soa mem.Vec[Particle] = mem.Vec.new()\n    defer var explicit: @soa mem.Vec[Particle] = mem.Vec.new_in(mem.system())\n    &direct.push(.{ tag = 3, speed = 1.25 }).unwrap()\n    &explicit.push(.{ tag = 7, speed = 5.5 }).unwrap()\n    let first_row = explicit.as_slice().subspan(start: 0, count: 1).unwrap()\n    if first(direct) == 1.25 && first_row[0].tag == 7 && first_row[0].speed == 5.5 { 0 } else { 1 }\n}\n' > formed.lin
  $ linea run -O0 formed.lin
  $ linea run -O3 formed.lin
  $ linea dump-mir formed.lin > formed.mir
  $ grep -Fq '@soa Vec[Particle' formed.mir

  $ printf 'import std.mem\n@(copyable, derive(Release))\nstruct Particle { x: Float32 }\nfn make() -> mem.Vec[Particle] { mem.Vec.new() }\nfn main() -> UInt8 {\n    defer let _other: @soa mem.Vec[Particle] = make()\n    0\n}\n' > constructors.lin
  $ linea check constructors.lin 2> constructors.err
  [1]
  $ grep -Fc 'this binding requires a columnar vector' constructors.err
  1
  $ grep -Fc 'error[' constructors.err
  1

Bulk append currently requires contiguous rows.

  $ printf 'import std.mem\n@(copyable, derive(Release))\nstruct Particle { x: Float32 }\nfn main() -> UInt8 {\n    defer var columnar: @soa mem.Vec[Particle] = mem.Vec.new()\n    &columnar.append_slice([Particle { x = 3.0 }].as_slice()).unwrap()\n    0\n}\n' > append.lin
  $ linea check append.lin 2> append.err
  [1]
  $ grep -Fq 'this operation requires contiguous row storage' append.err

A qualified slice binding checks the storage the initializer supplies.

  $ printf 'import std.mem\n@(copyable, derive(Release))\nstruct Particle { tag: UInt8, speed: Float32 }\nfn main() -> UInt8 {\n    defer var source: @soa mem.Vec[Particle] = mem.Vec.new()\n    &source.push(.{ tag = 4, speed = 2.0 }).unwrap()\n    &source.push(.{ tag = 7, speed = 5.5 }).unwrap()\n    let tail: @soa mem.Slice[Particle] = source.as_slice().subspan(start: 1, count: 1).unwrap()\n    if tail.length() == 1 && tail[0].tag == 7 && tail[0].speed == 5.5 { 0 } else { 1 }\n}\n' > qualified_slice.lin
  $ linea run -O0 qualified_slice.lin
  $ linea run -O3 qualified_slice.lin

  $ printf 'import std.mem\n@copyable\nstruct Particle { speed: Float32 }\nfn main() -> UInt8 {\n    let rows = [Particle { speed = 3.0 }]\n    let _slice: @soa mem.Slice[Particle] = rows.as_slice()\n    0\n}\n' > ordinary_slice.lin
  $ linea check ordinary_slice.lin 2> ordinary_slice.err
  [1]
  $ grep -Fq 'this binding requires a columnar row range' ordinary_slice.err

A qualified function result retains the borrowed row range through a call.

  $ printf 'import std.mem\n@(copyable, derive(Release))\nstruct Particle { x: Float32 }\nfn tail(rows: @soa mem.Slice[Particle]) -> @soa mem.Slice[Particle] where carries(rows) {\n    rows.subspan(start: 1, count: 1).unwrap()\n}\nfn main() -> UInt8 {\n    defer var source: @soa mem.Vec[Particle] = mem.Vec.new()\n    &source.push(Particle { x = 2.0 }).unwrap()\n    &source.push(Particle { x = 5.5 }).unwrap()\n    let result = tail(source.as_slice())\n    if result.length() == 1 && result[0].x == 5.5 { 0 } else { 1 }\n}\n' > qualified_call.lin
  $ linea run -O0 qualified_call.lin
  $ linea run -O3 qualified_call.lin
  $ linea dump-mir qualified_call.lin > qualified_call.mir
  $ grep -Fq 'result @soa Slice[Particle' qualified_call.mir

  $ printf 'import std.mem\n@copyable\nstruct Particle { x: Float32 }\nfn forward(rows: mem.Slice[Particle]) -> @soa mem.Slice[Particle] where carries(rows) { copy(rows) }\nfn main() -> UInt8 {\n    let rows = [Particle { x = 3.0 }]\n    if forward(rows.as_slice()).length() == 1 { 0 } else { 1 }\n}\n' > ordinary_result.lin
  $ linea check ordinary_result.lin 2> ordinary_result.err
  [1]
  $ grep -Fq 'this result requires a columnar row range on every returning path' ordinary_result.err

The written result provides a construction context for either canonical
constructor. A caller can bind the resulting vector with the same qualifier.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, speed: Float32 }\n\nfn make(with_allocator: Bool) -> @soa mem.Vec[Particle] {\n    if with_allocator {\n        return mem.Vec.new_in(mem.system())\n    }\n    mem.Vec.new()\n}\n\nfn main() -> UInt8 {\n    defer var first: @soa mem.Vec[Particle] = make(false)\n    defer var second: @soa mem.Vec[Particle] = make(true)\n    &first.push(.{ id = 2, speed = 1.25 }).unwrap()\n    &second.push(.{ id = 4, speed = 5.5 }).unwrap()\n    if first[0].id == 2 && first[0].speed == 1.25 &&\n       second[0].id == 4 && second[0].speed == 5.5 { 0 } else { 1 }\n}\n' > qualified_vector_result.lin
  $ linea run -O0 qualified_vector_result.lin
  $ linea run -O3 qualified_vector_result.lin
  $ linea dump-mir qualified_vector_result.lin > qualified_vector_result.mir
  $ grep -Fq 'result @soa Vec[Particle' qualified_vector_result.mir

A qualified result cannot change the layout of a different function's fresh
ordinary vector.

  $ printf 'import std.mem\n@(copyable, derive(Release))\nstruct Particle { x: Float32 }\nfn ordinary() -> mem.Vec[Particle] { mem.Vec.new() }\nfn wrong() -> @soa mem.Vec[Particle] { ordinary() }\nfn main() -> UInt8 {\n    defer let _rows = wrong()\n    0\n}\n' > ordinary_vector_result.lin
  $ linea check ordinary_vector_result.lin 2> ordinary_vector_result.err
  [1]
  $ grep -Fq 'this result requires a columnar vector on every returning path' ordinary_vector_result.err
