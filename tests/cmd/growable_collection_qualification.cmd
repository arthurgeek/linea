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

A suitable row reaches the representation gate.

  $ printf 'import std.mem\n@copyable\nstruct Particle { x: Float32 }\npub fn vector(_value: @soa mem.Vec[Particle]) {}\nfn main() -> UInt8 { 0 }\n' > record_rows.lin
  $ linea check record_rows.lin 2> record_rows.err
  [1]
  $ grep -Fq 'this collection type use has no verified columnar representation' record_rows.err

The annotation still gives `Vec.new` its row type while physical construction
is gated. Ordinary makers retain their own result representation.

  $ printf 'import std.mem\n@copyable\nstruct Particle { x: Float32 }\nfn make() -> mem.Vec[Particle] { mem.Vec.new() }\nfn main() -> UInt8 {\n    defer let _direct: @soa mem.Vec[Particle] = mem.Vec.new()\n    defer let _explicit: @soa mem.Vec[Particle] = mem.Vec.new_in(mem.system())\n    defer let _other: @soa mem.Vec[Particle] = make()\n    0\n}\n' > constructors.lin
  $ linea check constructors.lin 2> constructors.err
  [1]
  $ grep -Fc 'this vector constructor has no verified columnar representation' constructors.err
  2
  $ grep -Fc 'this call cannot take its vector layout from the binding' constructors.err
  1
  $ grep -Fc 'error[' constructors.err
  3
