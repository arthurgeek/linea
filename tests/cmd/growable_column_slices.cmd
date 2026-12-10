A column slice uses the narrowed live range, preserving its absolute origin.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\n\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    &particles.push(.{ id = 7, mass = 4.5 }).unwrap()\n    let tail: @soa mem.Slice[Particle] = particles.as_slice().subspan(start: 1, count: 1).unwrap()\n    let masses: mem.Slice[Float64] = tail.mass\n    if masses.length() == 1 && masses[0] == 4.5 { 0 } else { 1 }\n}\n' > narrowed.lin
  $ linea run -O0 narrowed.lin
  $ linea run -O3 narrowed.lin
  $ linea dump-mir narrowed.lin > narrowed.mir
  $ grep -Fq 'columnar_slice Slice[Float64]' narrowed.mir

An empty column projects an empty slice even without backing storage.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\n\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    let ids = particles.id\n    if ids.length() == 0 { 0 } else { 1 }\n}\n' > empty.lin
  $ linea run -O3 empty.lin

Growth cannot invalidate a column slice while it is still used.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\n\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    &particles.push(.{ id = 7, mass = 4.5 }).unwrap()\n    let masses = particles.mass\n    &particles.reserve(1).unwrap()\n    if masses[0] == 2.5 { 0 } else { 1 }\n}\n' > live.lin
  $ linea check live.lin 2> live.err
  [1]
  $ grep -Fq 'error[O-Borrow]' live.err

Growth can proceed after the column's last use.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\n\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    &particles.push(.{ id = 7, mass = 4.5 }).unwrap()\n    let masses = particles.mass\n    let saved = masses[0]\n    &particles.reserve(10).unwrap()\n    if saved == 2.5 && particles.mass[1] == 4.5 { 0 } else { 1 }\n}\n' > ended.lin
  $ linea run -O3 ended.lin

A write to an indexed row overlaps a live slice of the same field.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\n\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    &particles.push(.{ id = 7, mass = 4.5 }).unwrap()\n    let masses = particles.mass\n    particles[0].mass = 3.0\n    if masses[0] == 2.5 { 0 } else { 1 }\n}\n' > same.lin
  $ linea check same.lin 2> same.err
  [1]
  $ grep -Fq 'error[O-Borrow]' same.err

A write to a different field can proceed while the slice is live.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\n\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    &particles.push(.{ id = 7, mass = 4.5 }).unwrap()\n    let masses = particles.mass\n    particles[0].id = 3\n    if masses[0] == 2.5 { 0 } else { 1 }\n}\n' > disjoint.lin
  $ linea run -O0 disjoint.lin
  $ linea run -O3 disjoint.lin

Narrowing a borrowed range and projecting a column preserve the backing loan.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\n\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    &particles.push(.{ id = 7, mass = 4.5 }).unwrap()\n    let tail: @soa mem.Slice[Particle] = particles.as_slice().subspan(start: 1, count: 1).unwrap()\n    let masses: mem.Slice[Float64] = tail.mass\n    &particles.reserve(9).unwrap()\n    if masses.length() == 1 && masses[0] == 4.5 { 0 } else { 1 }\n}\n' > narrowed_live.lin
  $ linea check narrowed_live.lin 2> narrowed_live.err
  [1]
  $ grep -Fq 'error[O-Borrow]' narrowed_live.err

A writable row range can lend a read-only slice of a named column.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\n\nfn check_tail(rows: @soa mem.View[Particle]) {\n    let masses = rows.mass\n    if masses.length() != 1 || masses[0] != 4.5 { panic("wrong projected column") }\n}\n\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    &particles.push(.{ id = 7, mass = 4.5 }).unwrap()\n    var check = inout [] |inout left: mem.View[Particle], inout right: mem.View[Particle]| {\n        if left.length() != 1 { panic("wrong split length") }\n        check_tail(right)\n    }\n    &particles.split(1, &check)\n    0\n}\n' > writable.lin
  $ linea run -O3 writable.lin

A column of qualified arrays cannot be presented as ordinary elements.

  $ printf 'import std.mem\n@copyable\nstruct Cell { value: UInt8 }\n@(copyable, derive(Release))\nstruct Row { cells: @soa [Cell; 4] }\nfn main() -> UInt8 {\n    defer let rows: @soa mem.Vec[Row] = mem.Vec.new()\n    if rows.cells.length() == 0 { 0 } else { 1 }\n}\n' > nested.lin
  $ linea check nested.lin 2> nested.err
  [1]
  $ grep -Fq "this column's elements require a nonordinary layout" nested.err
