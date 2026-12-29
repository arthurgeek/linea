// One checked UInt32 column coordinate per row. Pick, exclude or place
// one Float32 element without materializing a dense selector.
spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {
  spirv.GlobalVariable @input bind(0, 0) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @output bind(0, 1) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @indices bind(0, 2) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>
  spirv.GlobalVariable @global built_in("GlobalInvocationId") : !spirv.ptr<vector<3xi32>, Input>
  spirv.GlobalVariable @groups built_in("NumWorkgroups") : !spirv.ptr<vector<3xi32>, Input>

  spirv.func @linea_indexed_columns() "None" {
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %width = spirv.Constant 64 : i32
    %gid = spirv.mlir.addressof @global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %gid : vector<3xi32>
    %x = spirv.CompositeExtract %ids[0 : i32] : vector<3xi32>
    %y = spirv.CompositeExtract %ids[1 : i32] : vector<3xi32>
    %groups_ptr = spirv.mlir.addressof @groups : !spirv.ptr<vector<3xi32>, Input>
    %grid = spirv.Load "Input" %groups_ptr : vector<3xi32>
    %groups_x = spirv.CompositeExtract %grid[0 : i32] : vector<3xi32>
    %row_width = spirv.IMul %groups_x, %width : i32
    %row_start = spirv.IMul %y, %row_width : i32
    %word = spirv.IAdd %x, %row_start : i32
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>
    %count_ptr = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %count = spirv.Load "PushConstant" %count_ptr : i32
    %inside = spirv.ULessThan %word, %count : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^copy, ^merge
    ^copy:
      %columns_ptr = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %columns = spirv.Load "PushConstant" %columns_ptr : i32
      %two = spirv.Constant 2 : i32
      %mode_ptr = spirv.AccessChain %pc[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %mode = spirv.Load "PushConstant" %mode_ptr : i32
      %pick = spirv.IEqual %mode, %zero : i32
      %exclude = spirv.IEqual %mode, %one : i32
      %matrix_row = spirv.UDiv %word, %columns : i32
      %row = spirv.Select %pick, %word, %matrix_row : i1, i32
      %column = spirv.UMod %word, %columns : i32
      %table = spirv.mlir.addressof @indices : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %index_ptr = spirv.AccessChain %table[%zero, %row] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %index = spirv.Load "StorageBuffer" %index_ptr : i32
      %valid = spirv.ULessThan %index, %columns : i32
      %bounded = spirv.Select %valid, %index, %zero : i1, i32
      %base = spirv.IMul %row, %columns : i32
      %offset = spirv.IAdd %base, %bounded : i32
      %other = spirv.Select %exclude, %word, %row : i1, i32
      %source = spirv.Select %pick, %offset, %other : i1, i32
      %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %from = spirv.AccessChain %in[%zero, %source] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %to = spirv.AccessChain %out[%zero, %word] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %value = spirv.Load "StorageBuffer" %from : i32
      %hit = spirv.IEqual %index, %column : i32
      %place = spirv.Select %hit, %value, %zero : i1, i32
      // Preserve nonfinite input when excluding the sole class in a row.
      %mask = spirv.Constant 2147483647 : i32
      %infinity = spirv.Constant 2139095040 : i32
      %abs = spirv.BitwiseAnd %value, %mask : i32
      %finite = spirv.ULessThan %abs, %infinity : i32
      %clear = spirv.LogicalAnd %finite, %hit : i1
      %excluded = spirv.Select %clear, %zero, %value : i1, i32
      %matrix = spirv.Select %exclude, %excluded, %place : i1, i32
      %selected = spirv.Select %pick, %value, %matrix : i1, i32
      %nan = spirv.Constant 2143289344 : i32
      %result = spirv.Select %valid, %selected, %nan : i1, i32
      spirv.Store "StorageBuffer" %to, %result : i32
      spirv.Branch ^merge
    ^merge:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_indexed_columns, @global, @groups
  spirv.ExecutionMode @linea_indexed_columns "LocalSize", 64, 1, 1
}
