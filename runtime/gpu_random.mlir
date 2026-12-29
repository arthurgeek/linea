// A work item emits one Philox4x32-10 block. Both halves of each product
// stay in i32 words, so the shader needs no 64-bit integer capability.
spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {
  spirv.GlobalVariable @output bind(0, 1) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>
  spirv.GlobalVariable @global built_in("GlobalInvocationId") : !spirv.ptr<vector<3xi32>, Input>
  spirv.GlobalVariable @groups built_in("NumWorkgroups") : !spirv.ptr<vector<3xi32>, Input>

  spirv.func @philox(%block : i32, %block_hi : i32, %stream : i32, %seed_lo : i32, %seed_hi : i32) -> vector<4xi32> "None" {
    %state = spirv.Variable : !spirv.ptr<vector<4xi32>, Function>
    %low_key = spirv.Variable : !spirv.ptr<i32, Function>
    %high_key = spirv.Variable : !spirv.ptr<i32, Function>
    %round = spirv.Variable : !spirv.ptr<i32, Function>
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %ten = spirv.Constant 10 : i32
    %mul0 = spirv.Constant -766435501 : i32
    %mul1 = spirv.Constant -845247145 : i32
    %step0 = spirv.Constant -1640531527 : i32
    %step1 = spirv.Constant -1150833019 : i32
    %initial = spirv.CompositeConstruct %block, %block_hi, %stream, %zero : (i32, i32, i32, i32) -> vector<4xi32>
    spirv.Store "Function" %state, %initial : vector<4xi32>
    spirv.Store "Function" %low_key, %seed_lo : i32
    spirv.Store "Function" %high_key, %seed_hi : i32
    spirv.Store "Function" %round, %zero : i32
    spirv.mlir.loop {
      spirv.Branch ^header
    ^header:
      %at = spirv.Load "Function" %round : i32
      %more = spirv.ULessThan %at, %ten : i32
      spirv.BranchConditional %more, ^body, ^done
    ^body:
      %counter = spirv.Load "Function" %state : vector<4xi32>
      %x0 = spirv.CompositeExtract %counter[0 : i32] : vector<4xi32>
      %x1 = spirv.CompositeExtract %counter[1 : i32] : vector<4xi32>
      %x2 = spirv.CompositeExtract %counter[2 : i32] : vector<4xi32>
      %x3 = spirv.CompositeExtract %counter[3 : i32] : vector<4xi32>
      %k0 = spirv.Load "Function" %low_key : i32
      %k1 = spirv.Load "Function" %high_key : i32
      %p0 = "spirv.UMulExtended"(%x0, %mul0) : (i32, i32) -> !spirv.struct<(i32, i32)>
      %p1 = "spirv.UMulExtended"(%x2, %mul1) : (i32, i32) -> !spirv.struct<(i32, i32)>
      %lo0 = spirv.CompositeExtract %p0[0 : i32] : !spirv.struct<(i32, i32)>
      %hi0 = spirv.CompositeExtract %p0[1 : i32] : !spirv.struct<(i32, i32)>
      %lo1 = spirv.CompositeExtract %p1[0 : i32] : !spirv.struct<(i32, i32)>
      %hi1 = spirv.CompositeExtract %p1[1 : i32] : !spirv.struct<(i32, i32)>
      %mix0 = spirv.BitwiseXor %hi1, %x1 : i32
      %mix1 = spirv.BitwiseXor %hi0, %x3 : i32
      %a = spirv.BitwiseXor %mix0, %k0 : i32
      %c = spirv.BitwiseXor %mix1, %k1 : i32
      %next_state = spirv.CompositeConstruct %a, %lo1, %c, %lo0 : (i32, i32, i32, i32) -> vector<4xi32>
      %next_k0 = spirv.IAdd %k0, %step0 : i32
      %next_k1 = spirv.IAdd %k1, %step1 : i32
      spirv.Store "Function" %state, %next_state : vector<4xi32>
      spirv.Store "Function" %low_key, %next_k0 : i32
      spirv.Store "Function" %high_key, %next_k1 : i32
      spirv.Branch ^continue
    ^continue:
      %next = spirv.IAdd %at, %one : i32
      spirv.Store "Function" %round, %next : i32
      spirv.Branch ^header
    ^done:
      spirv.mlir.merge
    }
    %words = spirv.Load "Function" %state : vector<4xi32>
    spirv.ReturnValue %words : vector<4xi32>
  }

  spirv.func @random_output(%count : i32, %seed_lo : i32, %seed_hi : i32, %stream : i32, %start_lo : i32, %start_hi : i32, %skip : i32, %blocks : i32, %threshold : i32, %multiplier : i32) "None" {
    %lane_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %four = spirv.Constant 4 : i32
    %eight = spirv.Constant 8 : i32
    %uniform_tag = spirv.Constant -1 : i32
    %width = spirv.Constant 64 : i32
    %scale = spirv.Constant 5.9604644775390625e-8 : f32
    %invocation = spirv.mlir.addressof @global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %invocation : vector<3xi32>
    %x = spirv.CompositeExtract %ids[0 : i32] : vector<3xi32>
    %y = spirv.CompositeExtract %ids[1 : i32] : vector<3xi32>
    %grid_ptr = spirv.mlir.addressof @groups : !spirv.ptr<vector<3xi32>, Input>
    %grid = spirv.Load "Input" %grid_ptr : vector<3xi32>
    %groups_x = spirv.CompositeExtract %grid[0 : i32] : vector<3xi32>
    %row_width = spirv.IMul %groups_x, %width : i32
    %row_start = spirv.IMul %y, %row_width : i32
    %block = spirv.IAdd %row_start, %x : i32
    %inside = spirv.ULessThan %block, %blocks : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^generate, ^done
    ^generate:
      %low = spirv.IAdd %start_lo, %block : i32
      %wrapped = spirv.ULessThan %low, %start_lo : i32
      %carry = spirv.Select %wrapped, %one, %zero : i1, i32
      %high = spirv.IAdd %start_hi, %carry : i32
      %words = spirv.FunctionCall @philox(%low, %high, %stream, %seed_lo, %seed_hi) : (i32, i32, i32, i32, i32) -> vector<4xi32>
      // Only the first counter can have unused leading lanes. Arithmetic
      // modulo 2^32 also covers block 2^30 when count + skip exceeds 2^32.
      %initial = spirv.IEqual %block, %zero : i32
      %first = spirv.Select %initial, %skip, %zero : i1, i32
      %raw = spirv.IMul %block, %four : i32
      %base = spirv.ISub %raw, %skip : i32
      %begin = spirv.IAdd %base, %first : i32
      %remaining = spirv.ISub %count, %begin : i32
      %available = spirv.ISub %four, %first : i32
      %partial = spirv.ULessThan %remaining, %available : i32
      %take = spirv.Select %partial, %remaining, %available : i1, i32
      %length = spirv.IAdd %first, %take : i32
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      spirv.Store "Function" %lane_slot, %first : i32
      spirv.mlir.loop {
        spirv.Branch ^header
      ^header:
        %lane = spirv.Load "Function" %lane_slot : i32
        %more = spirv.ULessThan %lane, %length : i32
        spirv.BranchConditional %more, ^store, ^stored
      ^store:
        %word = spirv.VectorExtractDynamic %words[%lane] : vector<4xi32>, i32
        %upper = spirv.ShiftRightLogical %word, %eight : i32, i32
        %as_float = spirv.ConvertUToF %upper : i32 to f32
        %sample = spirv.FMul %as_float, %scale : f32
        %uniform_bits = spirv.Bitcast %sample : f32 to i32
        %discard = spirv.ULessThan %upper, %threshold : i32
        %mask_bits = spirv.Select %discard, %zero, %multiplier : i1, i32
        %uniform = spirv.IEqual %threshold, %uniform_tag : i32
        %bits = spirv.Select %uniform, %uniform_bits, %mask_bits : i1, i32
        %index = spirv.IAdd %base, %lane : i32
        %destination = spirv.AccessChain %out[%zero, %index] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        spirv.Store "StorageBuffer" %destination, %bits : i32
        spirv.Branch ^continue
      ^continue:
        %next = spirv.IAdd %lane, %one : i32
        spirv.Store "Function" %lane_slot, %next : i32
        spirv.Branch ^header
      ^stored:
        spirv.mlir.merge
      }
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }

  spirv.func @linea_random_uniform() "None" {
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>
    %idx0 = spirv.Constant 0 : i32
    %at0 = spirv.AccessChain %pc[%idx0] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %word0 = spirv.Load "PushConstant" %at0 : i32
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
    %uniform_tag = spirv.Constant -1 : i32
    spirv.FunctionCall @random_output(%word0, %word1, %word2, %word3, %word4, %word5, %word6, %word7, %uniform_tag, %idx0) : (i32, i32, i32, i32, i32, i32, i32, i32, i32, i32) -> ()
    spirv.Return
  }

  spirv.func @linea_random_dropout_mask() "None" {
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>
    %idx0 = spirv.Constant 0 : i32
    %at0 = spirv.AccessChain %pc[%idx0] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12], i32 [16], i32 [20], i32 [24], i32 [28])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %word0 = spirv.Load "PushConstant" %at0 : i32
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
    %thirty = spirv.Constant 30 : i32
    %start_lo_low = spirv.ShiftRightLogical %word4, %idx2 : i32, i32
    %start_lo_high = spirv.ShiftLeftLogical %word5, %thirty : i32, i32
    %start_lo = spirv.BitwiseOr %start_lo_low, %start_lo_high : i32
    %start_hi = spirv.ShiftRightLogical %word5, %idx2 : i32, i32
    %skip = spirv.BitwiseAnd %word4, %idx3 : i32
    %whole = spirv.ShiftRightLogical %word0, %idx2 : i32, i32
    %tail = spirv.BitwiseAnd %word0, %idx3 : i32
    %partial = spirv.IAdd %tail, %skip : i32
    %rounded = spirv.IAdd %partial, %idx3 : i32
    %extra = spirv.ShiftRightLogical %rounded, %idx2 : i32, i32
    %blocks = spirv.IAdd %whole, %extra : i32
    spirv.FunctionCall @random_output(%word0, %word1, %word2, %word3, %start_lo, %start_hi, %skip, %blocks, %word6, %word7) : (i32, i32, i32, i32, i32, i32, i32, i32, i32, i32) -> ()
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_random_uniform, @global, @groups
  spirv.ExecutionMode @linea_random_uniform "LocalSize", 64, 1, 1
  spirv.EntryPoint "GLCompute" @linea_random_dropout_mask, @global, @groups
  spirv.ExecutionMode @linea_random_dropout_mask "LocalSize", 64, 1, 1
}
