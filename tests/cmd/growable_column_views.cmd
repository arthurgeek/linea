A writable row range can lend two independent columns to an ordinary function.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\n\nfn update(inout masses: mem.View[Float64], inout ids: mem.View[UInt8]) {\n    masses[0] = 9.5\n    ids[0] = 11\n}\n\nfn edit_rows(inout rows: @soa mem.View[Particle]) {\n    update(&rows.mass, &rows.id)\n}\n\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    &particles.push(.{ id = 7, mass = 4.5 }).unwrap()\n    var edit = inout [] |inout left: mem.View[Particle], inout right: mem.View[Particle]| {\n        if left.length() != 1 { panic("wrong split length") }\n        edit_rows(&right)\n    }\n    &particles.split(1, &edit)\n    if particles[0].mass == 2.5 && particles[1].mass == 9.5 &&\n       particles[1].id == 11 { 0 } else { 1 }\n}\n' > exclusive.lin
  $ linea run -O0 exclusive.lin
  $ linea run -O3 exclusive.lin
  $ linea dump-mir exclusive.lin > exclusive.mir
  $ grep -Fq 'columnar_view View[Float64]' exclusive.mir

A vector can lend an exclusive column without exposing its allocation.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\n\nfn update(inout masses: mem.View[Float64], inout ids: mem.View[UInt8]) {\n    masses[0] = 9.5\n    ids[0] = 11\n}\n\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    update(&particles.mass, &particles.id)\n    if particles.length() == 1 && particles[0].mass == 9.5 &&\n       particles[0].id == 11 { 0 } else { 1 }\n}\n' > vector.lin
  $ linea run -O3 vector.lin

Two exclusive arguments cannot lend the same column.

  $ printf 'import std.mem\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    edit(&particles.mass, &particles.mass)\n    0\n}\nfn edit(inout a: mem.View[Float64], inout b: mem.View[Float64]) {\n    a[0] = 3.5\n    b[0] = 4.5\n}\n' > aliased.lin
  $ linea check aliased.lin 2> aliased.err
  [1]
  $ grep -Fq 'error[N-Aliased]' aliased.err

A read-only row range cannot lend a writable column.

  $ printf 'import std.mem\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    var rows: @soa mem.Slice[Particle] = particles.as_slice()\n    edit(&rows.mass)\n    0\n}\nfn edit(inout a: mem.View[Float64]) { a[0] = 3.5 }\n' > readonly.lin
  $ linea check readonly.lin 2> readonly.err
  [1]
  $ grep -Fq 'an exclusive column loan requires a writable owner' readonly.err

An exclusive loan cannot overwrite a column that still has a reader.

  $ printf 'import std.mem\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    let prior = particles.mass\n    edit(&particles.mass)\n    if prior[0] == 2.5 { 0 } else { 1 }\n}\nfn edit(inout values: mem.View[Float64]) { values[0] = 3.5 }\n' > observed.lin
  $ linea check observed.lin 2> observed.err
  [1]
  $ grep -Fq 'error[O-Borrow]' observed.err

The temporary writable descriptor cannot be borrowed beyond its call statement.

  $ printf 'import std.mem\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\nfn address_of(inout column: mem.View[Float64]) -> borrow mem.View[Float64] where borrows(column) {\n    borrow column\n}\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    let retained = address_of(&particles.mass)\n    if (*retained).length() == 1 { 0 } else { 1 }\n}\n' > escaped.lin
  $ linea check escaped.lin 2> escaped.err
  [1]
  $ grep -Fq 'error[O-Temporary]' escaped.err

The same field of two disjoint runtime row ranges can be lent together.

  $ printf 'import std.env\nimport std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\nfn change(inout a: mem.View[Float64], inout b: mem.View[Float64]) {\n    a[0] = 15.0\n    b[0] = 25.0\n}\nfn partition(inout left: @soa mem.View[Particle], inout right: @soa mem.View[Particle]) {\n    change(&left.mass, &right.mass)\n}\nfn main() -> UInt8 {\n    defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 1, mass = 2.5 }).unwrap()\n    &particles.push(.{ id = 7, mass = 4.5 }).unwrap()\n    var edit = inout [] |inout left: mem.View[Particle], inout right: mem.View[Particle]| {\n        partition(&left, &right)\n    }\n    &particles.split(env.args().count(), &edit)\n    if particles[0].mass == 15.0 && particles[1].mass == 25.0 { 0 } else { 1 }\n}\n' > partition.lin
  $ linea run -O0 partition.lin
  $ linea run -O3 partition.lin
