// A cooperative tile stages 16 contraction positions. Each output retains
// its increasing-k sequence of separately rounded arithmetic, including the
// partial tail. The generator supplies the register and workgroup geometry.
spirv.GlobalVariable @matrix_left_tile$extent$$layout_suffix$ : !spirv.ptr<!spirv.array<$words$ x f32>, Workgroup>
spirv.GlobalVariable @matrix_right_tile$extent$$layout_suffix$ : !spirv.ptr<!spirv.array<$words$ x f32>, Workgroup>
spirv.func @$entry$() "None" {
$variables$
  %position = spirv.Variable : !spirv.ptr<i32, Function>
  %load_position = spirv.Variable : !spirv.ptr<i32, Function>
  %chunk = spirv.Variable : !spirv.ptr<i32, Function>
  %zero = spirv.Constant 0 : i32
  %one = spirv.Constant 1 : i32
  %two = spirv.Constant 2 : i32
  %three = spirv.Constant 3 : i32
  %lane_columns = spirv.Constant $lane_columns$ : i32
  %sixteen = spirv.Constant 16 : i32
  %tile_extent = spirv.Constant $extent$ : i32
  %cells = spirv.Constant $cells$ : i32
  %width = spirv.Constant $lanes$ : i32
  %tile_words = spirv.Constant $words$ : i32
  %gid = spirv.mlir.addressof @global : !spirv.ptr<vector<3xi32>, Input>
  %ids = spirv.Load "Input" %gid : vector<3xi32>
  %i = spirv.FunctionCall @linea_dispatch_index(%ids, %width) : (vector<3xi32>, i32) -> i32
  %pc = spirv.mlir.addressof @count : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
  %np = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
  %n = spirv.Load "PushConstant" %np : i32
  %threads = spirv.UDiv %n, %cells : i32
  // The runtime admits only complete tiles. Any extra workgroup in a
  // rectangular dispatch takes this branch uniformly, outside all barriers.
  %inside = spirv.ULessThan %i, %threads : i32
  spirv.mlir.selection {
    spirv.BranchConditional %inside, ^calculate, ^done
  ^calculate:
    %kp = spirv.AccessChain %pc[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %cp = spirv.AccessChain %pc[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %inner = spirv.Load "PushConstant" %kp : i32
    %columns = spirv.Load "PushConstant" %cp : i32
    %tiles_x = spirv.UDiv %columns, %tile_extent : i32
    %tile = spirv.UDiv %i, %width : i32
    %lane = spirv.UMod %i, %width : i32
    %tile_row = spirv.UDiv %tile, %tiles_x : i32
    %tile_col = spirv.UMod %tile, %tiles_x : i32
    %row_base = spirv.IMul %tile_row, %tile_extent : i32
    %col_base = spirv.IMul %tile_col, %tile_extent : i32
    // The row base is flattened over independent planes. The runtime
    // admits only row-aligned tiles, so the right base is uniform per tile.
    %rp = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %rows = spirv.Load "PushConstant" %rp : i32
    %batch = spirv.UDiv %row_base, %rows : i32
    %right_size = spirv.IMul %inner, %columns : i32
    %right_base = spirv.IMul %batch, %right_size : i32
    %lane_row = spirv.UDiv %lane, %lane_columns : i32
    %lane_col = spirv.UMod %lane, %lane_columns : i32
$coordinates$
    %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
    %right = spirv.mlir.addressof @right : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
    %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
    %shared_left = spirv.mlir.addressof @matrix_left_tile$extent$$layout_suffix$ : !spirv.ptr<!spirv.array<$words$ x f32>, Workgroup>
    %shared_right = spirv.mlir.addressof @matrix_right_tile$extent$$layout_suffix$ : !spirv.ptr<!spirv.array<$words$ x f32>, Workgroup>
    %initial = spirv.Constant 0.0 : f32
$initialize$
    spirv.Store "Function" %chunk, %zero : i32
    spirv.mlir.loop {
      spirv.Branch ^header
    ^header:
      %base = spirv.Load "Function" %chunk : i32
      %has_chunk = spirv.ULessThan %base, %inner : i32
      spirv.BranchConditional %has_chunk, ^body, ^done
    ^body:
      %remaining = spirv.ISub %inner, %base : i32
      spirv.Store "Function" %load_position, %lane : i32
      spirv.mlir.loop {
        spirv.Branch ^load_header
      ^load_header:
        %item = spirv.Load "Function" %load_position : i32
        %has_item = spirv.ULessThan %item, %tile_words : i32
        spirv.BranchConditional %has_item, ^load_body, ^load_done
      ^load_body:
$left_load_coordinates$$right_load_coordinates$        %a_exists = spirv.ULessThan %ac, %remaining : i32
        spirv.mlir.selection {
          spirv.BranchConditional %a_exists, ^read_a, ^pad_a
        ^read_a:
$left_indices$          %ap = spirv.AccessChain %in[%zero, %ai] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
          %aw = spirv.Load "StorageBuffer" %ap : i32
          %aval = spirv.Bitcast %aw : i32 to f32
          spirv.Store "Workgroup" %left_slot, %aval : f32
          spirv.Branch ^a_done
        ^pad_a:
          spirv.Store "Workgroup" %left_slot, %initial : f32
          spirv.Branch ^a_done
        ^a_done:
          spirv.mlir.merge
        }
        %b_exists = spirv.ULessThan %br, %remaining : i32
        spirv.mlir.selection {
          spirv.BranchConditional %b_exists, ^read_b, ^pad_b
        ^read_b:
          %bk = spirv.IAdd %base, %br : i32
$right_indices$          %bp = spirv.AccessChain %right[%zero, %bi] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
          %bw = spirv.Load "StorageBuffer" %bp : i32
          %bval = spirv.Bitcast %bw : i32 to f32
          spirv.Store "Workgroup" %right_slot, %bval : f32
          spirv.Branch ^b_done
        ^pad_b:
          spirv.Store "Workgroup" %right_slot, %initial : f32
          spirv.Branch ^b_done
        ^b_done:
          spirv.mlir.merge
        }
        spirv.Branch ^load_continue
      ^load_continue:
        %load_next = spirv.IAdd %item, %width : i32
        spirv.Store "Function" %load_position, %load_next : i32
        spirv.Branch ^load_header
      ^load_done:
        spirv.mlir.merge
      }
      spirv.ControlBarrier <Workgroup>, <Workgroup>, <AcquireRelease|WorkgroupMemory>
      %short = spirv.ULessThan %remaining, %sixteen : i32
      %limit = spirv.Select %short, %remaining, %sixteen : i1, i32
      spirv.Store "Function" %position, %zero : i32
      spirv.mlir.loop {
        spirv.Branch ^contract_header
      ^contract_header:
        %k = spirv.Load "Function" %position : i32
        %more = spirv.ULessThan %k, %limit : i32
        spirv.BranchConditional %more, ^contract_body, ^contract_done
      ^contract_body:
$operands$
$step$
        spirv.Branch ^contract_continue
      ^contract_continue:
        %next = spirv.IAdd %k, %one : i32
        spirv.Store "Function" %position, %next : i32
        spirv.Branch ^contract_header
      ^contract_done:
        spirv.mlir.merge
      }
      spirv.ControlBarrier <Workgroup>, <Workgroup>, <AcquireRelease|WorkgroupMemory>
      spirv.Branch ^continue
    ^continue:
      %next_chunk = spirv.IAdd %base, %sixteen : i32
      spirv.Store "Function" %chunk, %next_chunk : i32
      spirv.Branch ^header
    ^done:
      spirv.mlir.merge
    }
    %canonical = spirv.Constant 2143289344 : i32
$output_rows$
$store$
    spirv.Branch ^done
  ^done:
    spirv.mlir.merge
  }
  spirv.Return
}
spirv.EntryPoint "GLCompute" @$entry$, @global, @dispatch_groups
spirv.ExecutionMode @$entry$ "LocalSize", $lanes$, 1, 1
