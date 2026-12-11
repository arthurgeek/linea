// A work item emits one Philox4x32-10 block. Both halves of each product
// stay in i32 words, so the shader needs no 64-bit integer capability.
spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {
  spirv.GlobalVariable @output bind(0, 1) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
  spirv.GlobalVariable @global built_in("GlobalInvocationId") : !spirv.ptr<vector<3xi32>, Input>
  spirv.GlobalVariable @groups built_in("NumWorkgroups") : !spirv.ptr<vector<3xi32>, Input>

  spirv.func @philox(%block : i32, %stream : i32, %seed_lo : i32, %seed_hi : i32) -> vector<4xi32> "None" {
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
    %initial = spirv.CompositeConstruct %block, %zero, %stream, %zero : (i32, i32, i32, i32) -> vector<4xi32>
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

  spirv.func @linea_random_uniform() "None" {
    %lane_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %three = spirv.Constant 3 : i32
    %four = spirv.Constant 4 : i32
    %eight = spirv.Constant 8 : i32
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
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
    %count_at = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %count = spirv.Load "PushConstant" %count_at : i32
    %complete = spirv.UDiv %count, %four : i32
    %tail = spirv.UMod %count, %four : i32
    %partial = spirv.INotEqual %tail, %zero : i32
    %extra = spirv.Select %partial, %one, %zero : i1, i32
    %blocks = spirv.IAdd %complete, %extra : i32
    %inside = spirv.ULessThan %block, %blocks : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^generate, ^done
    ^generate:
      %seed_lo_at = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %seed_hi_at = spirv.AccessChain %pc[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %stream_at = spirv.AccessChain %pc[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %seed_lo = spirv.Load "PushConstant" %seed_lo_at : i32
      %seed_hi = spirv.Load "PushConstant" %seed_hi_at : i32
      %stream = spirv.Load "PushConstant" %stream_at : i32
      %words = spirv.FunctionCall @philox(%block, %stream, %seed_lo, %seed_hi) : (i32, i32, i32, i32) -> vector<4xi32>
      %base = spirv.IMul %block, %four : i32
      %last_partial = spirv.IEqual %block, %complete : i32
      %length = spirv.Select %last_partial, %tail, %four : i1, i32
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      spirv.Store "Function" %lane_slot, %zero : i32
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
        %bits = spirv.Bitcast %sample : f32 to i32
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
  spirv.EntryPoint "GLCompute" @linea_random_uniform, @global, @groups
  spirv.ExecutionMode @linea_random_uniform "LocalSize", 64, 1, 1
}
