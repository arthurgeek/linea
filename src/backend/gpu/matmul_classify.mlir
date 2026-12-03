// Binding 1 is the submission's indirect command buffer for this entry.
// The runtime initializes both grids and places the exact grid's X count
// at word 6. One lane per rejecting workgroup writes the two arguments.
spirv.GlobalVariable @matrix_rejected : !spirv.ptr<i32, Workgroup>
spirv.func @linea_matmul_admits(%word: i32) -> i1 "None" attributes {sym_visibility = "private"} {
  %mask = spirv.Constant 2147483647 : i32
  %one = spirv.Constant 1 : i32
  %threshold = spirv.Constant $minimum_minus_one : i32
  %magnitude = spirv.BitwiseAnd %word, %mask : i32
  // Unsigned wrap admits either zero. The first nonzero admitted value is
  // 0x26800000 (2^-50). Infinities and NaNs also pass.
  %below = spirv.ISub %magnitude, %one : i32
  %ok = spirv.UGreaterThanEqual %below, %threshold : i32
  spirv.ReturnValue %ok : i1
}

spirv.func @linea_matmul_classify() "None" {
  %failed = spirv.Variable : !spirv.ptr<i1, Function>
  %zero = spirv.Constant 0 : i32
  %one = spirv.Constant 1 : i32
  %three = spirv.Constant 3 : i32
  %six = spirv.Constant 6 : i32
  %width = spirv.Constant 64 : i32
  %false = spirv.Constant false
  spirv.Store "Function" %failed, %false : i1
  %gid = spirv.mlir.addressof @global : !spirv.ptr<vector<3xi32>, Input>
  %ids = spirv.Load "Input" %gid : vector<3xi32>
  %local_width = spirv.Constant 64 : i32
  %i = spirv.FunctionCall @linea_dispatch_index(%ids, %local_width) : (vector<3xi32>, i32) -> i32
  %lane = spirv.UMod %i, %width : i32
  %leader = spirv.IEqual %lane, %zero : i32
  %rejected = spirv.mlir.addressof @matrix_rejected : !spirv.ptr<i32, Workgroup>
  spirv.mlir.selection {
    spirv.BranchConditional %leader, ^clear, ^done
  ^clear:
    spirv.Store "Workgroup" %rejected, %zero : i32
    spirv.Branch ^done
  ^done:
    spirv.mlir.merge
  }
  spirv.ControlBarrier <Workgroup>, <Workgroup>, <AcquireRelease|WorkgroupMemory>
  %pc = spirv.mlir.addressof @count : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
  %acp = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
  %bcp = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
  %ac = spirv.Load "PushConstant" %acp : i32
  %bc = spirv.Load "PushConstant" %bcp : i32
  %input = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  %right = spirv.mlir.addressof @right : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  %in_a = spirv.ULessThan %i, %ac : i32
  spirv.mlir.selection {
    spirv.BranchConditional %in_a, ^read, ^done
  ^read:
    %ap = spirv.AccessChain %input[%zero, %i] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
    %a = spirv.Load "StorageBuffer" %ap : i32
    %a_ok = spirv.FunctionCall @linea_matmul_admits(%a) : (i32) -> i1
    %a_bad = spirv.LogicalNot %a_ok : i1
    spirv.Store "Function" %failed, %a_bad : i1
    spirv.Branch ^done
  ^done:
    spirv.mlir.merge
  }
  %in_b = spirv.ULessThan %i, %bc : i32
  spirv.mlir.selection {
    spirv.BranchConditional %in_b, ^read, ^done
  ^read:
    %bp = spirv.AccessChain %right[%zero, %i] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
    %b = spirv.Load "StorageBuffer" %bp : i32
    %b_ok = spirv.FunctionCall @linea_matmul_admits(%b) : (i32) -> i1
    %b_bad = spirv.LogicalNot %b_ok : i1
    %a_bad = spirv.Load "Function" %failed : i1
    %bad = spirv.LogicalOr %a_bad, %b_bad : i1
    spirv.Store "Function" %failed, %bad : i1
    spirv.Branch ^done
  ^done:
    spirv.mlir.merge
  }
  %bad = spirv.Load "Function" %failed : i1
  spirv.mlir.selection {
    spirv.BranchConditional %bad, ^reject, ^done
  ^reject:
    %old = spirv.AtomicOr <Workgroup> <None> %rejected, %one : !spirv.ptr<i32, Workgroup>
    spirv.Branch ^done
  ^done:
    spirv.mlir.merge
  }
  spirv.ControlBarrier <Workgroup>, <Workgroup>, <AcquireRelease|WorkgroupMemory>
  %rejected_word = spirv.Load "Workgroup" %rejected : i32
  %any_bad = spirv.INotEqual %rejected_word, %zero : i32
  %write = spirv.LogicalAnd %leader, %any_bad : i1
  spirv.mlir.selection {
    spirv.BranchConditional %write, ^select_exact, ^done
  ^select_exact:
    %args = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
    %fast_x = spirv.AccessChain %args[%zero, %zero] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
    %exact_x = spirv.AccessChain %args[%zero, %three] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
    %saved = spirv.AccessChain %args[%zero, %six] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
    %groups = spirv.Load "StorageBuffer" %saved : i32
    %old_fast = spirv.AtomicExchange <Device> <None> %fast_x, %zero : !spirv.ptr<i32, StorageBuffer>
    %old_exact = spirv.AtomicExchange <Device> <None> %exact_x, %groups : !spirv.ptr<i32, StorageBuffer>
    spirv.Branch ^done
  ^done:
    spirv.mlir.merge
  }
  spirv.Return
}
spirv.EntryPoint "GLCompute" @linea_matmul_classify, @global, @dispatch_groups
spirv.ExecutionMode @linea_matmul_classify "LocalSize", 64, 1, 1
