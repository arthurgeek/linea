// Metadata begins with the fill words, then (output extent, source extent,
// lower edge, source stride) tuples in reverse axis order.
spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {
  spirv.GlobalVariable @input bind(0, 0) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @output bind(0, 1) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @geometry bind(0, 2) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
  spirv.GlobalVariable @global built_in("GlobalInvocationId") : !spirv.ptr<vector<3xi32>, Input>
  spirv.GlobalVariable @groups built_in("NumWorkgroups") : !spirv.ptr<vector<3xi32>, Input>

  spirv.func @linea_pad() "None" {
    %axis_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %remaining_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %source_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %valid_slot = spirv.Variable : !spirv.ptr<i1, Function>
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %three = spirv.Constant 3 : i32
    %four = spirv.Constant 4 : i32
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
    %word = spirv.IAdd %row_start, %x : i32
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
    %count_ptr = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %count = spirv.Load "PushConstant" %count_ptr : i32
    %inside = spirv.ULessThan %word, %count : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^write, ^merge
    ^write:
      %rank_ptr = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %words_ptr = spirv.AccessChain %pc[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %live_ptr = spirv.AccessChain %pc[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %rank = spirv.Load "PushConstant" %rank_ptr : i32
      %words = spirv.Load "PushConstant" %words_ptr : i32
      %live = spirv.Load "PushConstant" %live_ptr : i32
      %has_source = spirv.INotEqual %live, %zero : i32
      %item = spirv.UDiv %word, %words : i32
      %lane = spirv.UMod %word, %words : i32
      %metadata = spirv.mlir.addressof @geometry : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      spirv.Store "Function" %axis_slot, %zero : i32
      spirv.Store "Function" %remaining_slot, %item : i32
      spirv.Store "Function" %source_slot, %zero : i32
      spirv.Store "Function" %valid_slot, %has_source : i1
      spirv.mlir.loop {
        spirv.Branch ^header
      ^header:
        %axis = spirv.Load "Function" %axis_slot : i32
        %more = spirv.ULessThan %axis, %rank : i32
        %valid = spirv.Load "Function" %valid_slot : i1
        %more_source = spirv.LogicalAnd %more, %valid : i1
        spirv.BranchConditional %more_source, ^body, ^done
      ^body:
        %offset = spirv.IMul %axis, %four : i32
        %output_field = spirv.IAdd %offset, %two : i32
        %input_field = spirv.IAdd %output_field, %one : i32
        %low_field = spirv.IAdd %output_field, %two : i32
        %stride_field = spirv.IAdd %output_field, %three : i32
        %output_ptr = spirv.AccessChain %metadata[%zero, %output_field] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %input_ptr = spirv.AccessChain %metadata[%zero, %input_field] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %low_ptr = spirv.AccessChain %metadata[%zero, %low_field] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %stride_ptr = spirv.AccessChain %metadata[%zero, %stride_field] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %output_extent = spirv.Load "StorageBuffer" %output_ptr : i32
        %input_extent = spirv.Load "StorageBuffer" %input_ptr : i32
        %low = spirv.Load "StorageBuffer" %low_ptr : i32
        %stride = spirv.Load "StorageBuffer" %stride_ptr : i32
        %remaining = spirv.Load "Function" %remaining_slot : i32
        %coordinate = spirv.UMod %remaining, %output_extent : i32
        %past_low = spirv.UGreaterThanEqual %coordinate, %low : i32
        %relative = spirv.ISub %coordinate, %low : i32
        %before_high = spirv.ULessThan %relative, %input_extent : i32
        %source_axis = spirv.LogicalAnd %past_low, %before_high : i1
        %safe_relative = spirv.Select %source_axis, %relative, %zero : i1, i32
        %step = spirv.IMul %safe_relative, %stride : i32
        %source = spirv.Load "Function" %source_slot : i32
        %next_source = spirv.IAdd %source, %step : i32
        %next_remaining = spirv.UDiv %remaining, %output_extent : i32
        spirv.Store "Function" %source_slot, %next_source : i32
        spirv.Store "Function" %remaining_slot, %next_remaining : i32
        spirv.Store "Function" %valid_slot, %source_axis : i1
        spirv.Branch ^continue
      ^continue:
        %next_axis = spirv.IAdd %axis, %one : i32
        spirv.Store "Function" %axis_slot, %next_axis : i32
        spirv.Branch ^header
      ^done:
        spirv.mlir.merge
      }
      %copy_source = spirv.Load "Function" %valid_slot : i1
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %to = spirv.AccessChain %out[%zero, %word] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      spirv.mlir.selection {
        spirv.BranchConditional %copy_source, ^from_source, ^from_fill
      ^from_source:
        %source_index = spirv.Load "Function" %source_slot : i32
        %source_start = spirv.IMul %source_index, %words : i32
        %source_word = spirv.IAdd %source_start, %lane : i32
        %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
        %from = spirv.AccessChain %in[%zero, %source_word] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %source_value = spirv.Load "StorageBuffer" %from : i32
        spirv.Store "StorageBuffer" %to, %source_value : i32
        spirv.Branch ^selected
      ^from_fill:
        %fill_ptr = spirv.AccessChain %metadata[%zero, %lane] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %fill_value = spirv.Load "StorageBuffer" %fill_ptr : i32
        spirv.Store "StorageBuffer" %to, %fill_value : i32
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
  spirv.EntryPoint "GLCompute" @linea_pad, @global, @groups
  spirv.ExecutionMode @linea_pad "LocalSize", 64, 1, 1
}
