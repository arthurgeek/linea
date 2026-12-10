A record can own a qualified vector and settle it through ordinary release.
A field following a qualified borrowed descriptor uses its physical offset.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle {\n    id: UInt8,\n    mass: Float64,\n}\n\n@derive(Release)\nstruct Simulation {\n    particles: @soa mem.Vec[Particle],\n    tick: UInt64,\n}\n\nfn make() -> Simulation {\n    var particles: @soa mem.Vec[Particle] = mem.Vec.new()\n    &particles.push(.{ id = 7, mass = 4.5 }).unwrap()\n    .{ particles = particles, tick = 23 }\n}\n\nfn main() -> UInt8 {\n    defer let simulation = make()\n    if simulation.particles[0].id == 7 &&\n       simulation.particles[0].mass == 4.5 &&\n       simulation.tick == 23 { 0 } else { 1 }\n}\n' > simulation.lin
  $ linea run -O0 simulation.lin
  $ linea run -O3 simulation.lin

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\n\nstruct Window[T] {\n    rows: @soa mem.Slice[T],\n    tick: UInt64,\n}\n\nfn main() -> UInt8 {\n    defer var owner: @soa mem.Vec[Particle] = mem.Vec.new()\n    &owner.push(.{ id = 1, mass = 2.5 }).unwrap()\n    &owner.push(.{ id = 7, mass = 4.5 }).unwrap()\n    let tail = owner.as_slice().subspan(start: 1, count: 1).unwrap()\n    let original = Window[Particle] { rows = tail, tick = 23 }\n    let boxed: Option[Window[Particle]] = .Some(original)\n    let window = boxed.unwrap()\n    if window.rows.length() == 1 && window.rows[0].id == 7 &&\n       window.rows[0].mass == 4.5 && window.tick == 23 { 0 } else { 1 }\n}\n' > window.lin
  $ linea run -O0 window.lin
  $ linea run -O3 window.lin
  $ linea dump-mir window.lin > window.mir
  $ grep -Fq 'field_addr @soa Slice[Particle]' window.mir
  $ awk '/move_value @soa Slice\[Particle\]/ { recent = NR } /constant UInt64 value computation=i64 32$/ && recent == NR - 1 { if (getline && /field_addr UInt64/) found = 1 } END { exit !found }' window.mir

An ordinary borrowed range cannot initialize a qualified field.

  $ printf 'import std.mem\n\n@copyable\nstruct Particle { id: UInt8, mass: Float64 }\n\nstruct Window {\n    rows: @soa mem.Slice[Particle],\n    tick: UInt64,\n}\n\nfn main() -> UInt8 {\n    let owner = [Particle { id = 7, mass = 4.5 }]\n    let window = Window { rows = owner.as_slice(), tick = 23 }\n    if window.rows.length() == 1 && window.tick == 23 { 0 } else { 1 }\n}\n' > ordinary_field.lin
  $ linea check ordinary_field.lin 2> ordinary_field.err
  [1]
  $ grep -Fq 'this field initializer does not match its declared collection layout' ordinary_field.err

A generic field needs an admissible row after substitution.

  $ printf 'import std.mem\nstruct Window[T] { rows: @soa mem.Slice[T] }\nfn main() -> UInt8 {\n    let owner = [UInt8(7)]\n    let window = Window[UInt8] { rows = owner.as_slice() }\n    if window.rows.length() == 1 { 0 } else { 1 }\n}\n' > scalar_field.lin
  $ linea check scalar_field.lin 2> scalar_field.err
  [1]
  $ grep -Fq 'this qualified field requires owned, copyable records with a representable column layout' scalar_field.err

An enclosing record retains the dependency on the vector's live storage.

  $ printf 'import std.mem\n@(copyable, derive(Release))\nstruct Particle { id: UInt8, mass: Float64 }\nstruct Window { rows: @soa mem.Slice[Particle] }\nfn main() -> UInt8 {\n    defer var owner: @soa mem.Vec[Particle] = mem.Vec.new()\n    &owner.push(.{ id = 7, mass = 4.5 }).unwrap()\n    let window = Window { rows = owner.as_slice() }\n    &owner.reserve(1).unwrap()\n    if window.rows[0].id == 7 { 0 } else { 1 }\n}\n' > live_field.lin
  $ linea check live_field.lin 2> live_field.err
  [1]
  $ grep -Fq 'error[O-Borrow]' live_field.err

Fresh empty values in ordinary record fields keep the same layout whether
the variant name is qualified or inferred from the field.

  $ printf 'import std.mem\n@(copyable, derive(Release))\nstruct Reading { value: UInt64 }\nalias Selection = Option[mem.Slice[Reading]]\nstruct Cursor { selection: Selection }\nfn main() -> UInt8 {\n    defer let rows: @soa mem.Vec[Reading] = mem.Vec.new()\n    let named = Cursor { selection = Selection.None }\n    let inferred = Cursor { selection = .None }\n    if rows.length() == 0 && named.selection.is_none() && inferred.selection.is_none() { 0 } else { 1 }\n}\n' > empty_variants.lin
  $ linea run --check-storage -O0 empty_variants.lin
  $ linea run --check-storage -O3 empty_variants.lin
