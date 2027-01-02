  spirv.func @ENTRY() "None" {
    %z = spirv.Constant 0 : i32
    %gid = spirv.mlir.addressof @element_global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %gid : vector<3xi32>
    %local_width = spirv.Constant @LOCAL_WIDTH : i32
    %i = spirv.FunctionCall @linea_dispatch_index(%ids, %local_width) : (vector<3xi32>, i32) -> i32
    %pc = spirv.mlir.addressof @count : !spirv.ptr<!spirv.struct<([[binary_push]])>, PushConstant>
    %np = spirv.AccessChain %pc[%z] : !spirv.ptr<!spirv.struct<([[binary_push]])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %n = spirv.Load "PushConstant" %np : i32
    %inside = spirv.ULessThan %i, %n : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^body, ^done
    ^body:
      %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[input_word]], stride=[[input_stride]]> [0])>, StorageBuffer>
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[output_word]], stride=[[output_stride]]> [0])>, StorageBuffer>
[[zip_index]]      %from = spirv.AccessChain %in[%z, [[zip_left]]] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[input_word]], stride=[[input_stride]]> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<[[input_word]], StorageBuffer>
      %to = spirv.AccessChain %out[%z, %i] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[output_word]], stride=[[output_stride]]> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<[[output_word]], StorageBuffer>
      %value = spirv.Load "StorageBuffer" %from : [[input_word]]
      %right = spirv.mlir.addressof @right : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[right_word]], stride=[[right_stride]]> [0])>, StorageBuffer>
      %argumentp = spirv.AccessChain %right[%z, %i] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[right_word]], stride=[[right_stride]]> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<[[right_word]], StorageBuffer>
      %argument = spirv.Load "StorageBuffer" %argumentp : [[right_word]]
[[zip_load]]      %mapped = spirv.FunctionCall @ROOT(%value, %argument[[zip_argument]]) : ([[input_word]], [[right_word]][[zip_type]]) -> [[output_word]]
      spirv.Store "StorageBuffer" %to, %mapped : [[output_word]]
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @ENTRY, @element_global, @dispatch_groups
  spirv.ExecutionMode @ENTRY "LocalSize", @LOCAL_WIDTH, 1, 1
