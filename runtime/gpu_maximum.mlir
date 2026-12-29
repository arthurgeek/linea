// Argmax and maximum pooling compare raw Float32 encodings so subnormal and
// signed-zero ordering agrees across device floating-point execution modes.
spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {
  spirv.GlobalVariable @input bind(0, 0) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @output bind(0, 1) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @window_geometry bind(0, 2) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
  spirv.GlobalVariable @global built_in("GlobalInvocationId") : !spirv.ptr<vector<3xi32>, Input>
  spirv.GlobalVariable @groups built_in("NumWorkgroups") : !spirv.ptr<vector<3xi32>, Input>

  spirv.GlobalVariable @class_keys : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>
  spirv.GlobalVariable @class_indices : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>

  // Strict Float32 functions

  spirv.func @maximum_order_key(%bits : i32, %order : i32) -> i32 "None" {
    %zero = spirv.Constant 0 : i32
    %sign = spirv.Constant -2147483648 : i32
    %magnitude_mask = spirv.Constant 2147483647 : i32
    %infinity = spirv.Constant 2139095040 : i32
    %all_bits = spirv.Constant -1 : i32
    %magnitude = spirv.BitwiseAnd %bits, %magnitude_mask : i32
    %is_nan = spirv.UGreaterThan %magnitude, %infinity : i32
    %is_zero = spirv.IEqual %magnitude, %zero : i32
    %negative = spirv.UGreaterThanEqual %bits, %sign : i32
    %mask = spirv.Select %negative, %all_bits, %sign : i1, i32
    %ordered = spirv.BitwiseXor %bits, %mask : i32
    %numeric = spirv.Select %is_zero, %sign, %ordered : i1, i32
    %float_key = spirv.Select %is_nan, %all_bits, %numeric : i1, i32
    %signed_key = spirv.BitwiseXor %bits, %sign : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %signed = spirv.IEqual %order, %one : i32
    %unsigned = spirv.IEqual %order, %two : i32
    %signed_or_float = spirv.Select %signed, %signed_key, %float_key : i1, i32
    %key = spirv.Select %unsigned, %bits, %signed_or_float : i1, i32
    spirv.ReturnValue %key : i32
  }

  // One workgroup per row. Key zero is below every finite encoding, and
  // the largest key flags any nonfinite value, even one below the maximum.
  // NaN, positive infinity and negative infinity all win this comparison.
  spirv.func @linea_classify_rows() "None" {
    %index_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %best_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %key_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %three = spirv.Constant 3 : i32
    %four = spirv.Constant 4 : i32
    %invalid = spirv.Constant -1 : i32
    %infinity = spirv.Constant 2139095040 : i32
    %magnitude_mask = spirv.Constant 2147483647 : i32
    %local_width = spirv.Constant 64 : i32
    %ids_ptr = spirv.mlir.addressof @global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %ids_ptr : vector<3xi32>
    %x = spirv.CompositeExtract %ids[0 : i32] : vector<3xi32>
    %y = spirv.CompositeExtract %ids[1 : i32] : vector<3xi32>
    %groups_ptr = spirv.mlir.addressof @groups : !spirv.ptr<vector<3xi32>, Input>
    %grid = spirv.Load "Input" %groups_ptr : vector<3xi32>
    %groups_x = spirv.CompositeExtract %grid[0 : i32] : vector<3xi32>
    %row_width = spirv.IMul %groups_x, %local_width : i32
    %row_start = spirv.IMul %y, %row_width : i32
    %line = spirv.IAdd %x, %row_start : i32
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
    %count_ptr = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %count = spirv.Load "PushConstant" %count_ptr : i32
    %row = spirv.UDiv %line, %local_width : i32
    %lane = spirv.UMod %line, %local_width : i32
    %inside = spirv.ULessThan %row, %count : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^scan, ^merge
    ^scan:
      %width_ptr = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %width = spirv.Load "PushConstant" %width_ptr : i32
      %order_ptr = spirv.AccessChain %pc[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %order = spirv.Load "PushConstant" %order_ptr : i32
      %last = spirv.IEqual %order, %four : i32
      %start = spirv.IMul %row, %width : i32
      %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      spirv.Store "Function" %key_slot, %zero : i32
      spirv.Store "Function" %best_slot, %zero : i32
      spirv.Store "Function" %index_slot, %lane : i32
      spirv.mlir.loop {
        spirv.Branch ^header
      ^header:
        %index = spirv.Load "Function" %index_slot : i32
        %more = spirv.ULessThan %index, %width : i32
        spirv.BranchConditional %more, ^body, ^done
      ^body:
        %offset = spirv.IAdd %start, %index : i32
        %from = spirv.AccessChain %in[%zero, %offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %bits = spirv.Load "StorageBuffer" %from : i32
        %magnitude = spirv.BitwiseAnd %bits, %magnitude_mask : i32
        %bad = spirv.UGreaterThanEqual %magnitude, %infinity : i32
        %numeric = spirv.FunctionCall @maximum_order_key(%bits, %zero) : (i32, i32) -> i32
        %key = spirv.Select %bad, %invalid, %numeric : i1, i32
        %old_key = spirv.Load "Function" %key_slot : i32
        %old_best = spirv.Load "Function" %best_slot : i32
        %greater = spirv.UGreaterThan %key, %old_key : i32
        %tie = spirv.IEqual %key, %old_key : i32
        %prefer = spirv.LogicalAnd %last, %tie : i1
        %take = spirv.LogicalOr %greater, %prefer : i1
        %best = spirv.Select %take, %index, %old_best : i1, i32
        %best_key = spirv.Select %take, %key, %old_key : i1, i32
        spirv.Store "Function" %best_slot, %best : i32
        spirv.Store "Function" %key_slot, %best_key : i32
        spirv.Branch ^continue
      ^continue:
        // Clamp the final step to the row end. A full stride could wrap
        // past UInt32.max and visit the first classes again.
        %remaining = spirv.ISub %width, %index : i32
        %tail = spirv.ULessThan %remaining, %local_width : i32
        %step = spirv.Select %tail, %remaining, %local_width : i1, i32
        %next = spirv.IAdd %index, %step : i32
        spirv.Store "Function" %index_slot, %next : i32
        spirv.Branch ^header
      ^done:
        spirv.mlir.merge
      }
      %keys = spirv.mlir.addressof @class_keys : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>
      %indices = spirv.mlir.addressof @class_indices : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>
      %mine = spirv.AccessChain %keys[%lane] : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>, i32 -> !spirv.ptr<i32, Workgroup>
      %mine_index = spirv.AccessChain %indices[%lane] : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>, i32 -> !spirv.ptr<i32, Workgroup>
      %local_key = spirv.Load "Function" %key_slot : i32
      %local_index = spirv.Load "Function" %best_slot : i32
      spirv.Store "Workgroup" %mine, %local_key : i32
      spirv.Store "Workgroup" %mine_index, %local_index : i32
      spirv.ControlBarrier <Workgroup>, <Workgroup>, <AcquireRelease|WorkgroupMemory>
      %half = spirv.UDiv %local_width, %two : i32
      spirv.Store "Function" %index_slot, %half : i32
      spirv.mlir.loop {
        spirv.Branch ^header
      ^header:
        %stride = spirv.Load "Function" %index_slot : i32
        %more = spirv.INotEqual %stride, %zero : i32
        spirv.BranchConditional %more, ^body, ^done
      ^body:
        %active = spirv.ULessThan %lane, %stride : i32
        spirv.mlir.selection {
          spirv.BranchConditional %active, ^combine, ^merged
        ^combine:
          %partner = spirv.IAdd %lane, %stride : i32
          %other = spirv.AccessChain %keys[%partner] : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>, i32 -> !spirv.ptr<i32, Workgroup>
          %other_index = spirv.AccessChain %indices[%partner] : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>, i32 -> !spirv.ptr<i32, Workgroup>
          %left_key = spirv.Load "Workgroup" %mine : i32
          %right_key = spirv.Load "Workgroup" %other : i32
          %left_index = spirv.Load "Workgroup" %mine_index : i32
          %right_index = spirv.Load "Workgroup" %other_index : i32
          %greater = spirv.UGreaterThan %right_key, %left_key : i32
          %tie = spirv.IEqual %right_key, %left_key : i32
          %later = spirv.UGreaterThan %right_index, %left_index : i32
          %earlier = spirv.ULessThan %right_index, %left_index : i32
          %favour = spirv.Select %last, %later, %earlier : i1, i1
          %prefer = spirv.LogicalAnd %tie, %favour : i1
          %take = spirv.LogicalOr %greater, %prefer : i1
          %key = spirv.Select %take, %right_key, %left_key : i1, i32
          %winner = spirv.Select %take, %right_index, %left_index : i1, i32
          spirv.Store "Workgroup" %mine, %key : i32
          spirv.Store "Workgroup" %mine_index, %winner : i32
          spirv.Branch ^merged
        ^merged:
          spirv.mlir.merge
        }
        spirv.ControlBarrier <Workgroup>, <Workgroup>, <AcquireRelease|WorkgroupMemory>
        spirv.Branch ^continue
      ^continue:
        %next = spirv.UDiv %stride, %two : i32
        spirv.Store "Function" %index_slot, %next : i32
        spirv.Branch ^header
      ^done:
        spirv.mlir.merge
      }
      %leader = spirv.IEqual %lane, %zero : i32
      spirv.mlir.selection {
        spirv.BranchConditional %leader, ^publish, ^published
      ^publish:
        %value = spirv.Load "Workgroup" %mine : i32
        %winner = spirv.Load "Workgroup" %mine_index : i32
        %nonfinite = spirv.IEqual %value, %invalid : i32
        %result = spirv.Select %nonfinite, %invalid, %winner : i1, i32
        %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
        %slot = spirv.AccessChain %out[%zero, %row] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        spirv.Store "StorageBuffer" %slot, %result : i32
        spirv.Branch ^published
      ^published:
        spirv.mlir.merge
      }
      spirv.Branch ^merge
    ^merge:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_classify_rows, @global, @groups
  spirv.ExecutionMode @linea_classify_rows "LocalSize", 64, 1, 1

  spirv.func @linea_argmax() "None" {
    %index_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %best_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %key_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %three = spirv.Constant 3 : i32
    %local_width = spirv.Constant 64 : i32
    %ids_ptr = spirv.mlir.addressof @global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %ids_ptr : vector<3xi32>
    %x = spirv.CompositeExtract %ids[0 : i32] : vector<3xi32>
    %y = spirv.CompositeExtract %ids[1 : i32] : vector<3xi32>
    %groups_ptr = spirv.mlir.addressof @groups : !spirv.ptr<vector<3xi32>, Input>
    %grid = spirv.Load "Input" %groups_ptr : vector<3xi32>
    %groups_x = spirv.CompositeExtract %grid[0 : i32] : vector<3xi32>
    %row_width = spirv.IMul %groups_x, %local_width : i32
    %row_start = spirv.IMul %y, %row_width : i32
    %line = spirv.IAdd %x, %row_start : i32
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
    %count_ptr = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %count = spirv.Load "PushConstant" %count_ptr : i32
    %inside = spirv.ULessThan %line, %count : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^scan, ^merge
    ^scan:
      %width_ptr = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %width = spirv.Load "PushConstant" %width_ptr : i32
      %stride_ptr = spirv.AccessChain %pc[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %stride = spirv.Load "PushConstant" %stride_ptr : i32
      %order_ptr = spirv.AccessChain %pc[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %order = spirv.Load "PushConstant" %order_ptr : i32
      %group = spirv.UDiv %line, %stride : i32
      %suffix = spirv.UMod %line, %stride : i32
      %group_width = spirv.IMul %width, %stride : i32
      %group_start = spirv.IMul %group, %group_width : i32
      %start = spirv.IAdd %group_start, %suffix : i32
      %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %first = spirv.AccessChain %in[%zero, %start] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %initial = spirv.Load "StorageBuffer" %first : i32
      %initial_key = spirv.FunctionCall @maximum_order_key(%initial, %order) : (i32, i32) -> i32
      spirv.Store "Function" %key_slot, %initial_key : i32
      spirv.Store "Function" %best_slot, %zero : i32
      spirv.Store "Function" %index_slot, %one : i32
      spirv.mlir.loop {
        spirv.Branch ^header
      ^header:
        %index = spirv.Load "Function" %index_slot : i32
        %more = spirv.ULessThan %index, %width : i32
        spirv.BranchConditional %more, ^body, ^done
      ^body:
        %delta = spirv.IMul %index, %stride : i32
        %offset = spirv.IAdd %start, %delta : i32
        %from = spirv.AccessChain %in[%zero, %offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %bits = spirv.Load "StorageBuffer" %from : i32
        %key = spirv.FunctionCall @maximum_order_key(%bits, %order) : (i32, i32) -> i32
        %old_key = spirv.Load "Function" %key_slot : i32
        %old_best = spirv.Load "Function" %best_slot : i32
        %larger = spirv.UGreaterThan %key, %old_key : i32
        %best = spirv.Select %larger, %index, %old_best : i1, i32
        %best_key = spirv.Select %larger, %key, %old_key : i1, i32
        spirv.Store "Function" %best_slot, %best : i32
        spirv.Store "Function" %key_slot, %best_key : i32
        spirv.Branch ^continue
      ^continue:
        %next = spirv.IAdd %index, %one : i32
        spirv.Store "Function" %index_slot, %next : i32
        spirv.Branch ^header
      ^done:
        spirv.mlir.merge
      }
      %best = spirv.Load "Function" %best_slot : i32
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %low = spirv.IMul %line, %two : i32
      %high = spirv.IAdd %low, %one : i32
      %low_ptr = spirv.AccessChain %out[%zero, %low] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %high_ptr = spirv.AccessChain %out[%zero, %high] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      spirv.Store "StorageBuffer" %low_ptr, %best : i32
      spirv.Store "StorageBuffer" %high_ptr, %zero : i32
      spirv.Branch ^merge
    ^merge:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_argmax, @global, @groups
  spirv.ExecutionMode @linea_argmax "LocalSize", 64, 1, 1

  // The runtime packs (output extent, window extent, step, source stride)
  // from the innermost axis outwards. Decode either an origin or a tap.
  spirv.func @pool_offset(%index : i32, %rank : i32, %origin : i1) -> i32 "None" {
    %axis_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %remaining_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %offset_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %three = spirv.Constant 3 : i32
    %four = spirv.Constant 4 : i32
    %metadata = spirv.mlir.addressof @window_geometry : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
    spirv.Store "Function" %axis_slot, %zero : i32
    spirv.Store "Function" %remaining_slot, %index : i32
    spirv.Store "Function" %offset_slot, %zero : i32
    spirv.mlir.loop {
      spirv.Branch ^header
    ^header:
      %axis = spirv.Load "Function" %axis_slot : i32
      %more = spirv.ULessThan %axis, %rank : i32
      spirv.BranchConditional %more, ^body, ^done
    ^body:
      %field = spirv.IMul %axis, %four : i32
      %tap_extent_field = spirv.IAdd %field, %one : i32
      %extent_field = spirv.Select %origin, %field, %tap_extent_field : i1, i32
      %step_field = spirv.IAdd %field, %two : i32
      %stride_field = spirv.IAdd %field, %three : i32
      %extent_ptr = spirv.AccessChain %metadata[%zero, %extent_field] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %step_ptr = spirv.AccessChain %metadata[%zero, %step_field] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %stride_ptr = spirv.AccessChain %metadata[%zero, %stride_field] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %extent = spirv.Load "StorageBuffer" %extent_ptr : i32
      %origin_step = spirv.Load "StorageBuffer" %step_ptr : i32
      %stride = spirv.Load "StorageBuffer" %stride_ptr : i32
      %step = spirv.Select %origin, %origin_step, %one : i1, i32
      %remaining = spirv.Load "Function" %remaining_slot : i32
      %coordinate = spirv.UMod %remaining, %extent : i32
      %distance = spirv.IMul %coordinate, %step : i32
      %delta = spirv.IMul %distance, %stride : i32
      %previous_offset = spirv.Load "Function" %offset_slot : i32
      %next_offset = spirv.IAdd %previous_offset, %delta : i32
      %next_remaining = spirv.UDiv %remaining, %extent : i32
      spirv.Store "Function" %remaining_slot, %next_remaining : i32
      spirv.Store "Function" %offset_slot, %next_offset : i32
      spirv.Branch ^continue
    ^continue:
      %next_axis = spirv.IAdd %axis, %one : i32
      spirv.Store "Function" %axis_slot, %next_axis : i32
      spirv.Branch ^header
    ^done:
      spirv.mlir.merge
    }
    %offset = spirv.Load "Function" %offset_slot : i32
    spirv.ReturnValue %offset : i32
  }

  spirv.func @linea_window_pool() "None" {
    %tap_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %best_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %key_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %three = spirv.Constant 3 : i32
    %local_width = spirv.Constant 64 : i32
    %is_origin = spirv.Constant true
    %is_tap = spirv.Constant false
    %ids_ptr = spirv.mlir.addressof @global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %ids_ptr : vector<3xi32>
    %x = spirv.CompositeExtract %ids[0 : i32] : vector<3xi32>
    %y = spirv.CompositeExtract %ids[1 : i32] : vector<3xi32>
    %groups_ptr = spirv.mlir.addressof @groups : !spirv.ptr<vector<3xi32>, Input>
    %grid = spirv.Load "Input" %groups_ptr : vector<3xi32>
    %groups_x = spirv.CompositeExtract %grid[0 : i32] : vector<3xi32>
    %row_width = spirv.IMul %groups_x, %local_width : i32
    %row_start = spirv.IMul %y, %row_width : i32
    %index = spirv.IAdd %x, %row_start : i32
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
    %count_ptr = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %count = spirv.Load "PushConstant" %count_ptr : i32
    %inside = spirv.ULessThan %index, %count : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^scan, ^merge
    ^scan:
      %rank_ptr = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %taps_ptr = spirv.AccessChain %pc[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %mean_ptr = spirv.AccessChain %pc[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %rank = spirv.Load "PushConstant" %rank_ptr : i32
      %taps = spirv.Load "PushConstant" %taps_ptr : i32
      %mean_flag = spirv.Load "PushConstant" %mean_ptr : i32
      %mean = spirv.INotEqual %mean_flag, %zero : i32
      %origin = spirv.FunctionCall @pool_offset(%index, %rank, %is_origin) : (i32, i32, i1) -> i32
      %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %first = spirv.AccessChain %in[%zero, %origin] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %initial = spirv.Load "StorageBuffer" %first : i32
      %initial_key = spirv.FunctionCall @maximum_order_key(%initial, %zero) : (i32, i32) -> i32
      spirv.Store "Function" %key_slot, %initial_key : i32
      %initial_value = spirv.Select %mean, %zero, %initial : i1, i32
      %first_tap = spirv.Select %mean, %zero, %one : i1, i32
      spirv.Store "Function" %best_slot, %initial_value : i32
      spirv.Store "Function" %tap_slot, %first_tap : i32
      spirv.mlir.loop {
        spirv.Branch ^header
      ^header:
        %tap = spirv.Load "Function" %tap_slot : i32
        %more = spirv.ULessThan %tap, %taps : i32
        spirv.BranchConditional %more, ^body, ^done
      ^body:
        %delta = spirv.FunctionCall @pool_offset(%tap, %rank, %is_tap) : (i32, i32, i1) -> i32
        %offset = spirv.IAdd %origin, %delta : i32
        %from = spirv.AccessChain %in[%zero, %offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %bits = spirv.Load "StorageBuffer" %from : i32
        %old_best = spirv.Load "Function" %best_slot : i32
        spirv.mlir.selection {
          spirv.BranchConditional %mean, ^accumulate, ^choose
        ^accumulate:
          %sum = spirv.FunctionCall @linea_f32_add(%old_best, %bits) : (i32, i32) -> i32
          spirv.Store "Function" %best_slot, %sum : i32
          spirv.Branch ^combined
        ^choose:
          %key = spirv.FunctionCall @maximum_order_key(%bits, %zero) : (i32, i32) -> i32
          %old_key = spirv.Load "Function" %key_slot : i32
          %larger = spirv.UGreaterThan %key, %old_key : i32
          %best = spirv.Select %larger, %bits, %old_best : i1, i32
          %best_key = spirv.Select %larger, %key, %old_key : i1, i32
          spirv.Store "Function" %best_slot, %best : i32
          spirv.Store "Function" %key_slot, %best_key : i32
          spirv.Branch ^combined
        ^combined:
          spirv.mlir.merge
        }
        spirv.Branch ^continue
      ^continue:
        %next = spirv.IAdd %tap, %one : i32
        spirv.Store "Function" %tap_slot, %next : i32
        spirv.Branch ^header
      ^done:
        spirv.mlir.merge
      }
      spirv.mlir.selection {
        spirv.BranchConditional %mean, ^divide, ^reduced
      ^divide:
        %sum = spirv.Load "Function" %best_slot : i32
        %divisor = spirv.FunctionCall @linea_u32_to_f32(%taps) : (i32) -> i32
        %average = spirv.FunctionCall @linea_f32_div(%sum, %divisor) : (i32, i32) -> i32
        spirv.Store "Function" %best_slot, %average : i32
        spirv.Branch ^reduced
      ^reduced:
        spirv.mlir.merge
      }
      %best = spirv.Load "Function" %best_slot : i32
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %to = spirv.AccessChain %out[%zero, %index] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      spirv.Store "StorageBuffer" %to, %best : i32
      spirv.Branch ^merge
    ^merge:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_window_pool, @global, @groups
  spirv.ExecutionMode @linea_window_pool "LocalSize", 64, 1, 1

  spirv.func @linea_reversed_windows() "None" {
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %local_width = spirv.Constant 64 : i32
    %is_origin = spirv.Constant true
    %is_tap = spirv.Constant false
    %ids_ptr = spirv.mlir.addressof @global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %ids_ptr : vector<3xi32>
    %x = spirv.CompositeExtract %ids[0 : i32] : vector<3xi32>
    %y = spirv.CompositeExtract %ids[1 : i32] : vector<3xi32>
    %groups_ptr = spirv.mlir.addressof @groups : !spirv.ptr<vector<3xi32>, Input>
    %grid = spirv.Load "Input" %groups_ptr : vector<3xi32>
    %groups_x = spirv.CompositeExtract %grid[0 : i32] : vector<3xi32>
    %row_width = spirv.IMul %groups_x, %local_width : i32
    %row_start = spirv.IMul %y, %row_width : i32
    %index = spirv.IAdd %x, %row_start : i32
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
    %count_ptr = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %count = spirv.Load "PushConstant" %count_ptr : i32
    %inside = spirv.ULessThan %index, %count : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^copy, ^merge
    ^copy:
      %rank_ptr = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %taps_ptr = spirv.AccessChain %pc[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %rank = spirv.Load "PushConstant" %rank_ptr : i32
      %taps = spirv.Load "PushConstant" %taps_ptr : i32
      %window = spirv.UDiv %index, %taps : i32
      %tap = spirv.UMod %index, %taps : i32
      %last = spirv.ISub %taps, %one : i32
      %reversed = spirv.ISub %last, %tap : i32
      %origin = spirv.FunctionCall @pool_offset(%window, %rank, %is_origin) : (i32, i32, i1) -> i32
      %delta = spirv.FunctionCall @pool_offset(%reversed, %rank, %is_tap) : (i32, i32, i1) -> i32
      %offset = spirv.IAdd %origin, %delta : i32
      %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %from = spirv.AccessChain %in[%zero, %offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %to = spirv.AccessChain %out[%zero, %index] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %bits = spirv.Load "StorageBuffer" %from : i32
      spirv.Store "StorageBuffer" %to, %bits : i32
      spirv.Branch ^merge
    ^merge:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_reversed_windows, @global, @groups
  spirv.ExecutionMode @linea_reversed_windows "LocalSize", 64, 1, 1
}
