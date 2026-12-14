// Concatenate complete row-major blocks with one invocation per output word.
// All sizes are expressed in words, so both supported element widths preserve bits.
spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {
  spirv.GlobalVariable @left bind(0, 0) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @output bind(0, 1) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @right bind(0, 2) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>
  spirv.GlobalVariable @global built_in("GlobalInvocationId") : !spirv.ptr<vector<3xi32>, Input>
  spirv.GlobalVariable @groups built_in("NumWorkgroups") : !spirv.ptr<vector<3xi32>, Input>

  spirv.func @linea_concat() "None" {
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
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
    %word = spirv.IAdd %x, %row_start : i32
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>
    %count_ptr = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %count = spirv.Load "PushConstant" %count_ptr : i32
    %inside = spirv.ULessThan %word, %count : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^copy, ^merge
    ^copy:
      %left_ptr = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %left_length = spirv.Load "PushConstant" %left_ptr : i32
      %right_ptr = spirv.AccessChain %pc[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %right_length = spirv.Load "PushConstant" %right_ptr : i32
      %block_width = spirv.IAdd %left_length, %right_length : i32
      %block = spirv.UDiv %word, %block_width : i32
      %within = spirv.UMod %word, %block_width : i32
      %use_left = spirv.ULessThan %within, %left_length : i32
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %to = spirv.AccessChain %out[%zero, %word] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      spirv.mlir.selection {
        spirv.BranchConditional %use_left, ^from_left, ^from_right
      ^from_left:
        %left_start = spirv.IMul %block, %left_length : i32
        %left_offset = spirv.IAdd %left_start, %within : i32
        %left_buffer = spirv.mlir.addressof @left : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
        %left_word = spirv.AccessChain %left_buffer[%zero, %left_offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %left_value = spirv.Load "StorageBuffer" %left_word : i32
        spirv.Store "StorageBuffer" %to, %left_value : i32
        spirv.Branch ^selected
      ^from_right:
        %right_start = spirv.IMul %block, %right_length : i32
        %right_within = spirv.ISub %within, %left_length : i32
        %right_offset = spirv.IAdd %right_start, %right_within : i32
        %right_buffer = spirv.mlir.addressof @right : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
        %right_word = spirv.AccessChain %right_buffer[%zero, %right_offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %right_value = spirv.Load "StorageBuffer" %right_word : i32
        spirv.Store "StorageBuffer" %to, %right_value : i32
        spirv.Branch ^selected
      ^selected:
        spirv.mlir.merge
      }
      spirv.Branch ^merge
    ^merge:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_concat, @global, @groups
  spirv.ExecutionMode @linea_concat "LocalSize", 64, 1, 1
}
