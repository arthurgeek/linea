// Each invocation returns the coordinate of the first maximum in one line.
// Compare integer keys. For Float32, the raw encoding preserves
// subnormal ordering and makes the two zeros tie on every device.
spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {
  spirv.GlobalVariable @input bind(0, 0) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @output bind(0, 1) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
  spirv.GlobalVariable @global built_in("GlobalInvocationId") : !spirv.ptr<vector<3xi32>, Input>
  spirv.GlobalVariable @groups built_in("NumWorkgroups") : !spirv.ptr<vector<3xi32>, Input>

  spirv.func @argmax_order_key(%bits : i32, %order : i32) -> i32 "None" {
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
      %initial_key = spirv.FunctionCall @argmax_order_key(%initial, %order) : (i32, i32) -> i32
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
        %key = spirv.FunctionCall @argmax_order_key(%bits, %order) : (i32, i32) -> i32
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
}
