  spirv.func @ENTRY() "None" {
    %local_width = spirv.Constant @LOCAL_WIDTH : i32
    %gid = spirv.mlir.addressof @global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %gid : vector<3xi32>
    %i = spirv.FunctionCall @linea_dispatch_index(%ids, %local_width) : (vector<3xi32>, i32) -> i32
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>
    %idx0 = spirv.Constant 0 : i32
    %at0 = spirv.AccessChain %pc[%idx0] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %count = spirv.Load "PushConstant" %at0 : i32
    %inside = spirv.ULessThan %i, %count : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^body, ^done
    ^body:
      %idx1 = spirv.Constant 1 : i32
      %at1 = spirv.AccessChain %pc[%idx1] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %word1 = spirv.Load "PushConstant" %at1 : i32
      %idx2 = spirv.Constant 2 : i32
      %at2 = spirv.AccessChain %pc[%idx2] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %word2 = spirv.Load "PushConstant" %at2 : i32
      %idx3 = spirv.Constant 3 : i32
      %at3 = spirv.AccessChain %pc[%idx3] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %word3 = spirv.Load "PushConstant" %at3 : i32
      %idx4 = spirv.Constant 4 : i32
      %at4 = spirv.AccessChain %pc[%idx4] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %word4 = spirv.Load "PushConstant" %at4 : i32
      %idx5 = spirv.Constant 5 : i32
      %at5 = spirv.AccessChain %pc[%idx5] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %word5 = spirv.Load "PushConstant" %at5 : i32
      %idx6 = spirv.Constant 6 : i32
      %at6 = spirv.AccessChain %pc[%idx6] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %word6 = spirv.Load "PushConstant" %at6 : i32
      %idx7 = spirv.Constant 7 : i32
      %at7 = spirv.AccessChain %pc[%idx7] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %word7 = spirv.Load "PushConstant" %at7 : i32
      // LOAD_WORD
      %value = spirv.FunctionCall @ROOT(%i, @WORD_ARG%word1, %word2, %word3, %word4, %word5, %word6, %word7) : (@WORD_TYPEi32, i32, i32, i32, i32, i32, i32, i32) -> i32
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %to = spirv.AccessChain %out[%idx0, %i] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      spirv.Store "StorageBuffer" %to, %value : i32
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @ENTRY, @global, @dispatch_groups
  spirv.ExecutionMode @ENTRY "LocalSize", @LOCAL_WIDTH, 1, 1
