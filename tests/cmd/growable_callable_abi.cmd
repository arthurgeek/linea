A runtime-selected function carries the same columnar parameter and result
layout through a returned callable and a separate indirect caller. Both
functions return a borrowed subspan and preserve its backing dependency. The
second call goes through the fixed ABI of mem.Closure.

  $ printf 'import std.mem\n\n@(copyable, derive(Release))\nstruct Particle { tag: UInt8, speed: Float32 }\n\nalias Select = fn(read rows: @soa mem.Slice[Particle]) -> @soa mem.Slice[Particle] where carries(rows)\n\nfn first(rows: @soa mem.Slice[Particle]) -> @soa mem.Slice[Particle] where carries(rows) {\n    rows.subspan(start: 0, count: 1).unwrap()\n}\n\nfn tail(rows: @soa mem.Slice[Particle]) -> @soa mem.Slice[Particle] where carries(rows) {\n    rows.subspan(start: 1, count: 1).unwrap()\n}\n\nfn choose(front: Bool) -> Select {\n    if front { first } else { tail }\n}\n\nfn apply(select: Select, rows: @soa mem.Slice[Particle]) -> @soa mem.Slice[Particle] where carries(rows) {\n    select(rows)\n}\n\nfn main() -> UInt8 {\n    defer var rows: @soa mem.Vec[Particle] = mem.Vec.new()\n    &rows.push(.{ tag = 3, speed = 2.0 }).unwrap()\n    &rows.push(.{ tag = 5, speed = 7.25 }).unwrap()\n    let front = apply(choose(true), rows.as_slice())\n    let erased: mem.Closure[Select] = mem.Closure.open(choose(false)).unwrap()\n    let back = erased(rows.as_slice())\n    erased.release()\n    if front.length() == 1 && front[0].tag == 3 && front[0].speed == 2.0 &&\n       back.length() == 1 && back[0].tag == 5 && back[0].speed == 7.25 { 0 } else { 1 }\n}\n' > indirect.lin
  $ linea run --check-storage -O0 indirect.lin
  $ linea run --check-storage -O3 indirect.lin
  $ linea dump-mir indirect.lin > indirect.mir
  $ grep 'call_indirect' indirect.mir | grep -Fc ' : @soa Slice[Particle]'
  2

A contiguous slice cannot enter the same indirect ABI.

  $ sed -e 's/let back = erased(rows.as_slice())/let ordinary = [Particle { tag = 5, speed = 7.25 }]; let back = erased(ordinary.as_slice())/' indirect.lin > ordinary_argument.lin
  $ linea check ordinary_argument.lin 2> ordinary_argument.err
  [1]
  $ grep -Fq "this argument does not match the callable's columnar storage layout" ordinary_argument.err

The returned range keeps the owner's loan live across the indirect call.

  $ sed -e 's/erased.release()/erased.release(); \&rows.reserve(17).unwrap()/' indirect.lin > live_result.lin
  $ linea check live_result.lin 2> live_result.err
  [1]
  $ grep -Fq 'error[O-Borrow]' live_result.err

Sending a payload copies the bytes of ordinary slots. A columnar array
requires explicit relayout before the copy.

  $ source="$LINEA_ROOT/tests/tasks/a_session_receives_an_ordinary_record_array.lin"
  $ sed 's/let samples: Samples/let samples: @soa [Sample; 2]/' "$source" > columnar_session.lin
  $ linea check columnar_session.lin 2> columnar_session.err
  [1]
  $ grep -Fq 'a columnar array cannot cross this callable ABI' columnar_session.err
