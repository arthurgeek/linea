The layout operations consume growable vectors and still accept fixed arrays
with inferred or explicit generic arguments.

  $ cat > relayout.lin <<'PROGRAM'
  > import std.mem
  > @(copyable, derive(Release))
  > struct Particle { id: UInt8, mass: Float64 }
  > fn main() -> UInt8 {
  >     let empty_result: Result[mem.Vec[Particle], mem.PushFailure[mem.Vec[Particle]]] = mem.to_soa(mem.Vec.new())
  >     defer let empty: @soa mem.Vec[Particle] = empty_result.unwrap()
  >     if empty.length() != 0 { return 1 }
  >     var ordinary: mem.Vec[Particle] = mem.Vec.new()
  >     &ordinary.push(.{ id = 17, mass = 9.5 }).unwrap()
  >     let columnar: @soa mem.Vec[Particle] = mem.to_soa(values: ordinary).unwrap()
  >     defer let rows = mem.to_aos(columnar).unwrap()
  >     if rows.length() != 1 || rows[0].id != 17 || rows[0].mass != 9.5 { return 2 }
  >     let fixed: @soa [Particle; 1] = mem.to_soa([.{ id = 7, mass = 4.5 }])
  >     let explicit_rows = mem.to_aos[Particle, 1](copy(fixed))
  >     let inferred_rows = mem.to_aos(fixed)
  >     if explicit_rows[0].id != 7 || inferred_rows[0].mass != 4.5 { return 3 }
  >     0
  > }
  > PROGRAM
  $ linea run -O0 relayout.lin
  $ linea run -O3 relayout.lin
