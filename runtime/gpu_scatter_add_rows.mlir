// Metadata starts with the exclusive source-row offsets for each output row
// and ends with the source row ordinals in original order within each group.
spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {
  spirv.GlobalVariable @input bind(0, 0) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @output bind(0, 1) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @groups_by_row bind(0, 2) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>
  spirv.GlobalVariable @global built_in("GlobalInvocationId") : !spirv.ptr<vector<3xi32>, Input>
  spirv.GlobalVariable @groups built_in("NumWorkgroups") : !spirv.ptr<vector<3xi32>, Input>

  spirv.func @linea_scatter_add_rows() "None" {
    %cursor_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %sum_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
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
      spirv.BranchConditional %inside, ^accumulate, ^merge
    ^accumulate:
      %columns_ptr = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %columns = spirv.Load "PushConstant" %columns_ptr : i32
      %prefix_ptr = spirv.AccessChain %pc[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %prefix = spirv.Load "PushConstant" %prefix_ptr : i32
      %row = spirv.UDiv %word, %columns : i32
      %column = spirv.UMod %word, %columns : i32
      %next_row = spirv.IAdd %row, %one : i32
      %metadata = spirv.mlir.addressof @groups_by_row : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %first_ptr = spirv.AccessChain %metadata[%zero, %row] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %last_ptr = spirv.AccessChain %metadata[%zero, %next_row] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %first = spirv.Load "StorageBuffer" %first_ptr : i32
      %last = spirv.Load "StorageBuffer" %last_ptr : i32
      %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      spirv.Store "Function" %cursor_slot, %first : i32
      spirv.Store "Function" %sum_slot, %zero : i32
      spirv.mlir.loop {
        spirv.Branch ^header
      ^header:
        %cursor = spirv.Load "Function" %cursor_slot : i32
        %more = spirv.ULessThan %cursor, %last : i32
        spirv.BranchConditional %more, ^body, ^done
      ^body:
        %offset = spirv.IAdd %prefix, %cursor : i32
        %selected_ptr = spirv.AccessChain %metadata[%zero, %offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %selected = spirv.Load "StorageBuffer" %selected_ptr : i32
        %source_row = spirv.IMul %selected, %columns : i32
        %source = spirv.IAdd %source_row, %column : i32
        %from = spirv.AccessChain %in[%zero, %source] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %value = spirv.Load "StorageBuffer" %from : i32
        %old = spirv.Load "Function" %sum_slot : i32
        %next_sum = spirv.FunctionCall @linea_f32_add(%old, %value) : (i32, i32) -> i32
        spirv.Store "Function" %sum_slot, %next_sum : i32
        spirv.Branch ^step
      ^step:
        %next = spirv.IAdd %cursor, %one : i32
        spirv.Store "Function" %cursor_slot, %next : i32
        spirv.Branch ^header
      ^done:
        spirv.mlir.merge
      }
      %sum = spirv.Load "Function" %sum_slot : i32
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %to = spirv.AccessChain %out[%zero, %word] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      spirv.Store "StorageBuffer" %to, %sum : i32
      spirv.Branch ^merge
    ^merge:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_scatter_add_rows, @global, @groups
  spirv.ExecutionMode @linea_scatter_add_rows "LocalSize", 64, 1, 1
}
