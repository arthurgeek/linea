  spirv.func @ENTRY() "None" {
    %z = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %gid = spirv.mlir.addressof @element_global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %gid : vector<3xi32>
    %pc = spirv.mlir.addressof @count : !spirv.ptr<!spirv.struct<([[binary_push]])>, PushConstant>
    %wp = spirv.AccessChain %pc[%z] : !spirv.ptr<!spirv.struct<([[binary_push]])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %hp = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<([[binary_push]])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %width = spirv.Load "PushConstant" %wp : i32
    %height = spirv.Load "PushConstant" %hp : i32
    // LOAD_INDICES
    %valid_column = spirv.ULessThan %column, %width : i32
    %valid_row = spirv.ULessThan %row, %height : i32
    %inside = spirv.LogicalAnd %valid_column, %valid_row : i1
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^body, ^done
    ^body:
      %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[input_word]], stride=[[input_stride]]> [0])>, StorageBuffer>
      %right = spirv.mlir.addressof @right : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[right_word]], stride=[[right_stride]]> [0])>, StorageBuffer>
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[output_word]], stride=[[output_stride]]> [0])>, StorageBuffer>
      %from = spirv.AccessChain %in[%z, %column] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[input_word]], stride=[[input_stride]]> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<[[input_word]], StorageBuffer>
      %argumentp = spirv.AccessChain %right[%z, %row] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[right_word]], stride=[[right_stride]]> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<[[right_word]], StorageBuffer>
      %base = spirv.IMul %row, %width : i32
      %offset = spirv.IAdd %base, %column : i32
      %to = spirv.AccessChain %out[%z, %offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[output_word]], stride=[[output_stride]]> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<[[output_word]], StorageBuffer>
      %value = spirv.Load "StorageBuffer" %from : [[input_word]]
      %argument = spirv.Load "StorageBuffer" %argumentp : [[right_word]]
      %mapped = spirv.FunctionCall @ROOT(%value, %argument) : ([[input_word]], [[right_word]]) -> [[output_word]]
      spirv.Store "StorageBuffer" %to, %mapped : [[output_word]]
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @ENTRY, @element_global, @dispatch_groups
  spirv.ExecutionMode @ENTRY "LocalSize", @LOCAL_WIDTH, 1, 1
