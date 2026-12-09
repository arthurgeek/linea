The typed allocation retains geometry and allocator ownership across a
vector round trip. Direct settlement remains last row first.

  $ cat > handoff.lin <<'PROGRAM'
  > import std.io
  > import std.mem
  > import std.testing
  > alias Tracking = testing.TestHandle[mem.SystemAllocator]
  > @copyable
  > struct Row { tag: UInt8, stamp: UInt64 }
  > impl Release for Row {
  >     fn release(sink self: Self) {
  >         io.println("{self.tag}").unwrap()
  >     }
  > }
  > fn main() -> UInt8 {
  >     defer let log = testing.TestAllocator.open(mem.system()).unwrap()
  >     var rows: mem.Vec[Row, Tracking] = mem.Vec.new_in(log.handle())
  >     &rows.reserve(7).unwrap()
  >     &rows.push(.{ tag = 11, stamp = 101 }).unwrap()
  >     &rows.push(.{ tag = 12, stamp = 102 }).unwrap()
  >     let row_owner = rows.into_row_allocation()
  >     let row_shape = row_owner.length() == 2 && row_owner.capacity() == 7 && row_owner.backing_extent() == 112
  >     let row_round_trip = row_owner.into_vec()
  >     let row_values = row_round_trip[0].stamp == 101 && row_round_trip[1].stamp == 102
  >     row_round_trip.into_row_allocation().release()
  >     var columns: @soa mem.Vec[Row, Tracking] = mem.Vec.new_in(log.handle())
  >     &columns.reserve(7).unwrap()
  >     &columns.push(.{ tag = 21, stamp = 201 }).unwrap()
  >     &columns.push(.{ tag = 22, stamp = 202 }).unwrap()
  >     let column_owner = columns.into_columnar_allocation()
  >     let column_shape = column_owner.length() == 2 && column_owner.capacity() == 7 && column_owner.backing_extent() == 64
  >     let column_round_trip: @soa mem.Vec[Row, Tracking] = column_owner.into_vec()
  >     let column_values = column_round_trip.stamp[0] == 201 && column_round_trip.stamp[1] == 202
  >     column_round_trip.into_columnar_allocation().release()
  >     if row_shape && row_values && column_shape && column_values && log.attempts() == 2 && log.outstanding() == 0 { 0 } else { 1 }
  > }
  > PROGRAM
  $ linea run -O0 handoff.lin
  12
  11
  22
  21
  $ linea run -O3 handoff.lin
  12
  11
  22
  21

An allocation whose rows implement no Release returns a live owner from
finish. Once its rows have been moved out, finish disposes the empty backing.

  $ cat > finish.lin <<'PROGRAM'
  > import std.mem
  > @copyable
  > struct Marker { code: UInt64 }
  > fn main() -> UInt8 {
  >     var columns: @soa mem.Vec[Marker] = mem.Vec.new()
  >     &columns.push(.{ code = 17 }).unwrap()
  >     let pending = columns.into_columnar_allocation().finish()
  >     let owner = match pending {
  >         Ok(_) => return 1,
  >         Err(still_live) => still_live,
  >     }
  >     var recovered: @soa mem.Vec[Marker] = owner.into_vec()
  >     let item = &recovered.pop().unwrap()
  >     match recovered.into_columnar_allocation().finish() {
  >         Ok(_) => if item.code == 17 { 0 } else { 2 },
  >         Err(_still_live) => panic("empty allocation remained live"),
  >     }
  > }
  > PROGRAM
  $ linea run -O3 finish.lin

A columnar vector cannot be handed off as a contiguous row allocation.

  $ cat > wrong_layout.lin <<'PROGRAM'
  > import std.mem
  > @(copyable, derive(Release))
  > struct Row { stamp: UInt64 }
  > fn main() -> UInt8 {
  >     let columns: @soa mem.Vec[Row] = mem.Vec.new()
  >     columns.into_row_allocation().release()
  >     0
  > }
  > PROGRAM
  $ linea check wrong_layout.lin 2> wrong_layout.err
  [1]
  $ grep -Fq 'this operation requires contiguous row storage' wrong_layout.err
