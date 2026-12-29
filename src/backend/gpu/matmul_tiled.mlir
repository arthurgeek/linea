// 64 invocations cover a 16 by 16 tile. Each owns two rows and columns
// eight positions apart. Only aligned output shapes use this entry.
spirv.func @$entry$() "None" {
$variables$
  %position = spirv.Variable : !spirv.ptr<i32, Function>
  %zero = spirv.Constant 0 : i32
  %one = spirv.Constant 1 : i32
  %two = spirv.Constant 2 : i32
  %three = spirv.Constant 3 : i32
  %four = spirv.Constant 4 : i32
  %eight = spirv.Constant 8 : i32
  %sixteen = spirv.Constant 16 : i32
  %width = spirv.Constant 64 : i32
  %gid = spirv.mlir.addressof @global : !spirv.ptr<vector<3xi32>, Input>
  %ids = spirv.Load "Input" %gid : vector<3xi32>
  %local_width = spirv.Constant 64 : i32
  %i = spirv.FunctionCall @linea_dispatch_index(%ids, %local_width) : (vector<3xi32>, i32) -> i32
  %pc = spirv.mlir.addressof @count : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
  %np = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
  %n = spirv.Load "PushConstant" %np : i32
  %threads = spirv.UDiv %n, %four : i32
  %inside = spirv.ULessThan %i, %threads : i32
  spirv.mlir.selection {
    spirv.BranchConditional %inside, ^calculate, ^done
  ^calculate:
    %kp = spirv.AccessChain %pc[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %cp = spirv.AccessChain %pc[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %inner = spirv.Load "PushConstant" %kp : i32
    %columns = spirv.Load "PushConstant" %cp : i32
    %tiles_x = spirv.UDiv %columns, %sixteen : i32
    %tile = spirv.UDiv %i, %width : i32
    %lane = spirv.UMod %i, %width : i32
    %tile_row = spirv.UDiv %tile, %tiles_x : i32
    %tile_col = spirv.UMod %tile, %tiles_x : i32
    %row_base = spirv.IMul %tile_row, %sixteen : i32
    %col_base = spirv.IMul %tile_col, %sixteen : i32
    // The row base is flattened over independent planes. The runtime
    // admits only row-aligned tiles, so the right base is uniform per tile.
    %rp = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %rows = spirv.Load "PushConstant" %rp : i32
    %batch = spirv.UDiv %row_base, %rows : i32
    %right_size = spirv.IMul %inner, %columns : i32
    %right_base = spirv.IMul %batch, %right_size : i32
    %lane_row = spirv.UDiv %lane, %eight : i32
    %lane_col = spirv.UMod %lane, %eight : i32
    %row0 = spirv.IAdd %row_base, %lane_row : i32
    %col0 = spirv.IAdd %col_base, %lane_col : i32
    %row1 = spirv.IAdd %row0, %eight : i32
    %col1 = spirv.IAdd %col0, %eight : i32
    %left0 = spirv.IMul %row0, %inner : i32
    %left1 = spirv.IMul %row1, %inner : i32
    %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
    %right = spirv.mlir.addressof @right : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
    %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
    %initial = spirv.Constant 0.0 : f32
$initialize$
    spirv.Store "Function" %position, %zero : i32
    spirv.mlir.loop {
      spirv.Branch ^header
    ^header:
      %k = spirv.Load "Function" %position : i32
      %more = spirv.ULessThan %k, %inner : i32
      spirv.BranchConditional %more, ^body, ^done
    ^body:
$left_indices$$right_indices$      %ap0 = spirv.AccessChain %in[%zero, %ak0] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %ap1 = spirv.AccessChain %in[%zero, %ak1] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %bp0 = spirv.AccessChain %right[%zero, %bk0] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %bp1 = spirv.AccessChain %right[%zero, %bk1] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %aw0 = spirv.Load "StorageBuffer" %ap0 : i32
      %aw1 = spirv.Load "StorageBuffer" %ap1 : i32
      %bw0 = spirv.Load "StorageBuffer" %bp0 : i32
      %bw1 = spirv.Load "StorageBuffer" %bp1 : i32
      %a0 = spirv.Bitcast %aw0 : i32 to f32
      %a1 = spirv.Bitcast %aw1 : i32 to f32
      %b0 = spirv.Bitcast %bw0 : i32 to f32
      %b1 = spirv.Bitcast %bw1 : i32 to f32
$step$
      spirv.Branch ^continue
    ^continue:
      %next = spirv.IAdd %k, %one : i32
      spirv.Store "Function" %position, %next : i32
      spirv.Branch ^header
    ^done:
      spirv.mlir.merge
    }
    %out_row0 = spirv.IMul %row0, %columns : i32
    %out_row1 = spirv.IMul %row1, %columns : i32
    %canonical = spirv.Constant 2143289344 : i32
$store$
    spirv.Branch ^done
  ^done:
    spirv.mlir.merge
  }
  spirv.Return
}
spirv.EntryPoint "GLCompute" @$entry$, @global, @dispatch_groups
spirv.ExecutionMode @$entry$ "LocalSize", 64, 1, 1
