// One 64-lane workgroup folds each strided lane from its first input.
// Only positions within the input prefix participate in the tree.
  spirv.func @linea_reduce() "None" {
    %acc = spirv.Variable : !spirv.ptr<[[output_word]], Function>
    %position = spirv.Variable : !spirv.ptr<i32, Function>
$packet$
    %z = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %width = spirv.Constant 64 : i32
    %gid = spirv.mlir.addressof @global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %gid : vector<3xi32>
    %lane = spirv.CompositeExtract %ids[0 : i32] : vector<3xi32>
    %pc = spirv.mlir.addressof @count : !spirv.ptr<!spirv.struct<([[result_push]])>, PushConstant>
    %np = spirv.AccessChain %pc[%z] : !spirv.ptr<!spirv.struct<([[result_push]])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %n = spirv.Load "PushConstant" %np : i32
[[result_initial]]
    %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[input_word]], stride=[[input_stride]]> [0])>, StorageBuffer>
    %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[output_word]], stride=[[output_stride]]> [0])>, StorageBuffer>
[[result_zero_definition]]    spirv.Store "Function" %acc, %[[result_zero_word]] : [[output_word]]
    %exists = spirv.ULessThan %lane, %n : i32
    spirv.mlir.selection {
      spirv.BranchConditional %exists, ^first, ^done
    ^first:
    %firstp = spirv.AccessChain %in[%z, %lane] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[input_word]], stride=[[input_stride]]> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<[[input_word]], StorageBuffer>
    %first = spirv.Load "StorageBuffer" %firstp : [[input_word]]
$first$
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    %start = spirv.IAdd %lane, %width : i32
    spirv.Store "Function" %position, %start : i32
$prefetch$
    spirv.mlir.loop {
      spirv.Branch ^header
    ^header:
      %at = spirv.Load "Function" %position : i32
      %inside = spirv.ULessThan %at, %n : i32
      spirv.BranchConditional %inside, ^body, ^done
    ^body:
      %nextp = spirv.AccessChain %in[%z, %at] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[input_word]], stride=[[input_stride]]> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<[[input_word]], StorageBuffer>
      %next = spirv.Load "StorageBuffer" %nextp : [[input_word]]
      %old = spirv.Load "Function" %acc : [[output_word]]
$tail$
      spirv.Store "Function" %acc, %folded : [[output_word]]
      spirv.Branch ^continue
    ^continue:
      %after = spirv.IAdd %at, %width : i32
      spirv.Store "Function" %position, %after : i32
      spirv.Branch ^header
    ^done:
      spirv.mlir.merge
    }
    %shared = spirv.mlir.addressof @partial : !spirv.ptr<!spirv.array<64 x [[output_word]]>, Workgroup>
    %mine = spirv.AccessChain %shared[%lane] : !spirv.ptr<!spirv.array<64 x [[output_word]]>, Workgroup>, i32 -> !spirv.ptr<[[output_word]], Workgroup>
    %value = spirv.Load "Function" %acc : [[output_word]]
    spirv.Store "Workgroup" %mine, %value : [[output_word]]
    spirv.ControlBarrier <Workgroup>, <Workgroup>, <AcquireRelease|WorkgroupMemory>
$tree$
    %isfirst = spirv.IEqual %lane, %z : i32
    spirv.mlir.selection {
      spirv.BranchConditional %isfirst, ^finish, ^done
    ^finish:
      %tree = spirv.Load "Workgroup" %mine : [[output_word]]
      %nonempty = spirv.INotEqual %n, %z : i32
      spirv.Store "Function" %acc, %initial : [[output_word]]
      spirv.mlir.selection {
        spirv.BranchConditional %nonempty, ^apply, ^done
      ^apply:
$initial$
        spirv.Store "Function" %acc, %withinitial : [[output_word]]
        spirv.Branch ^done
      ^done:
        spirv.mlir.merge
      }
      %answer = spirv.Load "Function" %acc : [[output_word]]
    %result = spirv.AccessChain %out[%z, %z] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<[[output_word]], stride=[[output_stride]]> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<[[output_word]], StorageBuffer>
      spirv.Store "StorageBuffer" %result, %answer : [[output_word]]
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_reduce, @global
  spirv.ExecutionMode @linea_reduce "LocalSize", 64, 1, 1
