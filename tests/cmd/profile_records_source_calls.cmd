Profiling builds the optimized program, records authored call sites and returns
the program's status. A trace belongs to one execution; an existing trace is
never overwritten. The ordinary run command keeps its execution contract.

  $ printf 'fn twice(value: UInt8) -> UInt8 { value * 2 }\nfn main() -> UInt8 { twice(3) }\n' > main.lin
  $ linea profile -O3 main.lin --trace trace.json
  [6]
  $ grep -q '"schema":2' trace.json
  $ grep -Fq '"shader_images":[]' trace.json
  $ grep -q '"name":"[^"]*twice[^"]*"' trace.json
  $ grep -q '"file":"main.lin"' trace.json
  $ grep -q '"line":2' trace.json
  $ cp trace.json initial.json
  $ linea profile -O3 main.lin --trace trace.json 2> /dev/null
  [1]
  $ cmp trace.json initial.json
  $ linea run -O3 main.lin
  [6]

The nested call carries an invocation identity and the identity of its parent.

  $ printf 'fn leaf(value: UInt8) -> UInt8 { value + 1 }\nfn middle(value: UInt8) -> UInt8 { leaf(value) }\nfn main() -> UInt8 { middle(4) }\n' > nested.lin
  $ linea profile -O3 nested.lin --trace nested.json
  [5]
  $ parent=$(sed -n '/"name":"[^"]*middle[^"]*"/s/.*"call_id":\([0-9][0-9]*\),"parent_call_id":0.*/\1/p' nested.json)
  $ test -n "$parent"
  $ grep '"name":"[^"]*leaf[^"]*"' nested.json | grep -q '"parent_call_id":'"$parent"'[,}]'

The program status is independent of trace completeness. A full buffer
must disclose the lost host event so the trace cannot imply full attribution.

  $ LINEA_PROFILE_CAPACITY=1 linea profile -O3 nested.lin --trace bounded.json
  [5]
  $ grep -q '"dropped_events":1,"dropped_host_events":1,"dropped_gpu_events":0' bounded.json
  $ grep -q '"dropped_events":0,"dropped_host_events":0,"dropped_gpu_events":0' nested.json

An origin survives the recording call and can associate later invocation
scopes with its source. Ordinary optimized code contains no runtime calls
for these diagnostic operations.

  $ cat > origin.lin <<'LINEA'
  > import std.profile
  > fn record() -> profile.Origin { profile.capture() }
  > fn work(value: UInt8) -> UInt8 { value + 1 }
  > fn replay(origin: profile.Origin) -> UInt8 {
  >     let previous = profile.link(origin)
  >     defer profile.restore(previous)
  >     work(4)
  > }
  > fn main() -> UInt8 {
  >     let origin = record()
  >     let previous = profile.link(origin)
  >     defer profile.restore(previous)
  >     replay(origin)
  > }
  > LINEA
  $ linea profile -O3 origin.lin --trace origin.json
  [5]
  $ recorded=$(sed -n '/"name":"[^"]*record[^"]*"/s/.*"call_id":\([0-9][0-9]*\),"parent_call_id":0.*/\1/p' origin.json)
  $ test -n "$recorded"
  $ grep '"name":"[^"]*work[^"]*"' origin.json | grep -q '"origin_call_id":'"$recorded"'[,}]'
  $ linea dump-llvm -O3 --scope=all origin.lin > ordinary.ll
  $ if grep -E 'call.*linea_profile_(enabled|capture_origin|link_origin)' ordinary.ll; then exit 1; fi
  $ linea run -O3 origin.lin
  [5]

Profiling-only UInt64 runtime operations are elided in ordinary builds,
including unoptimized code. Profiling explicitly enables the same program's
diagnostic scope.

  $ cat > profile_switch.lin <<'LINEA'
  > import std.profile
  > fn main() -> UInt8 {
  >     let origin = profile.capture()
  >     let previous = profile.link(origin)
  >     defer profile.restore(previous)
  >     if profile.enabled() { 7 } else { 0 }
  > }
  > LINEA
  $ linea run -O0 profile_switch.lin
  $ linea dump-llvm -O0 --scope=all profile_switch.lin > ordinary-switch.ll
  $ if grep -E 'call.*linea_profile_(enabled|capture_origin|link_origin)' ordinary-switch.ll; then exit 1; fi
  $ linea profile -O3 profile_switch.lin --trace switch.json
  [7]

Explicit call filters add normally omitted standard-library calls, including
nested calls. They keep the normal authored boundaries and are repeatable.

  $ cat > selected.lin <<'LINEA'
  > import std.mem
  > fn main() -> UInt8 {
  >     defer var words: mem.Vec[UInt8] = mem.Vec.new()
  >     &words.append_slice([UInt8(4), 5].as_slice()).unwrap()
  >     words[1]
  > }
  > LINEA
  $ linea profile -O3 selected.lin --trace selected-default.json
  [5]
  $ if grep -q '"callee":"[^"]*append_slice' selected-default.json; then exit 1; fi
  $ linea profile -O3 selected.lin --trace selected.json --include-call append_slice --include-call reserve
  [5]
  $ grep -q '"callee":"[^"]*append_slice' selected.json
  $ grep -q '"callee":"[^"]*reserve' selected.json
  $ grep '"callee":"[^"]*reserve' selected.json | grep -q '"file":"std/mem/vec.lin"'
  $ linea profile -O3 selected.lin --trace empty-filter.json --include-call '' 2> /dev/null
  [64]
  $ test ! -e empty-filter.json

Neural-network operations are authored numerical boundaries too. Recording
through a layer or graph wrapper retains its own invocation rather than the
whole model's outer recording scope.

  $ cat > neural.lin <<'LINEA'
  > import std.nn
  > import std.profile
  > fn observed(value: Float32) -> UInt8 { if value == 5.0 { 0 } else { 1 } }
  > fn main() -> UInt8 {
  >     var scope = nn.GraphScope.new()
  >     defer var graph = &scope.record()
  >     let a = &graph.input([Float32(2.0)].as_slice(), [UInt64(1), 1]).unwrap()
  >     let b = &graph.input([Float32(3.0)].as_slice(), [UInt64(1), 1]).unwrap()
  >     let result = &graph.add(a, b).unwrap()
  >     let node = graph.node_id(result).unwrap()
  >     defer let program = graph.recording().matrix_program(node).unwrap()
  >     let previous = profile.link(program.origin(program.output()))
  >     defer profile.restore(previous)
  >     observed(graph.recording().value_slice(node, [UInt64(1), 1]).unwrap()[0])
  > }
  > LINEA
  $ linea profile -O3 neural.lin --trace neural.json
  $ recorded=$(sed -n '/"name":"[^"]*Graph[^"]*add[^"]*"/s/.*"call_id":\([0-9][0-9]*\),"parent_call_id":0.*/\1/p' neural.json)
  $ test -n "$recorded"
  $ grep '"name":"[^"]*observed[^"]*"' neural.json | grep -q '"origin_call_id":'"$recorded"'[,}]'

Parallel continuations have distinct stable trace lanes, while nested calls
remain on their parent lane. Native carrier observations are separate from
logical lanes.

  $ cat > parallel.lin <<'LINEA'
  > import std.task
  > fn leaf(value: UInt8) -> UInt8 { value + 1 }
  > fn work(value: UInt8) -> UInt8 { leaf(value) }
  > fn main() -> UInt8 {
  >     let (left, right) = task.join(sink [] || work(2), sink [] || work(3), policy: .Threads(2))
  >     left + right
  > }
  > LINEA
  $ linea profile -O3 parallel.lin --trace parallel.json
  [7]
  $ lanes=$(sed -n '/"name":"[^"]*work[^"]*"/s/.*"tid":\([0-9][0-9]*\),.*/\1/p' parallel.json | sort -u | wc -l | tr -d ' ')
  $ test "$lanes" = 2
  $ grep '"name":"[^"]*leaf[^"]*"' parallel.json | grep -q '"start_carrier":"[1-9]'
  $ grep '"name":"[^"]*leaf[^"]*"' parallel.json | grep -q '"logical_lane":[2-9]'
