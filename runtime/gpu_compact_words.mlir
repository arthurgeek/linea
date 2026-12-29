// Inclusive prefix counts advance once for each kept word. Each advancing
// lane owns one destination; the compacted order is the original order.
spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {
  spirv.GlobalVariable @input bind(0, 2) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @output bind(0, 1) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @ranks bind(0, 0) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4])>, PushConstant>
  spirv.GlobalVariable @global built_in("GlobalInvocationId") : !spirv.ptr<vector<3xi32>, Input>
  spirv.GlobalVariable @groups built_in("NumWorkgroups") : !spirv.ptr<vector<3xi32>, Input>

  // The terminal command follows the scatter and reads its saved rank
  // producer at binding 2. A single invocation publishes the final count.
  spirv.func @linea_compact_count() "None" {
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %global = spirv.mlir.addressof @global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %global : vector<3xi32>
    %lane = spirv.CompositeExtract %ids[0 : i32] : vector<3xi32>
    %first = spirv.IEqual %lane, %zero : i32
    spirv.mlir.selection {
      spirv.BranchConditional %first, ^write, ^done
    ^write:
      %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4])>, PushConstant>
      %count_ptr = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %count = spirv.Load "PushConstant" %count_ptr : i32
      %last = spirv.ISub %count, %one : i32
      %table = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %src = spirv.AccessChain %table[%zero, %last] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %used = spirv.Load "StorageBuffer" %src : i32
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %dst = spirv.AccessChain %out[%zero, %zero] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      spirv.Store "StorageBuffer" %dst, %used : i32
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_compact_count, @global
  spirv.ExecutionMode @linea_compact_count "LocalSize", 64, 1, 1

  spirv.func @linea_compact_words() "None" {
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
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
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4])>, PushConstant>
    %count_ptr = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %count = spirv.Load "PushConstant" %count_ptr : i32
    %inside = spirv.ULessThan %word, %count : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^copy, ^merge
    ^copy:
      %size_ptr = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %size = spirv.Load "PushConstant" %size_ptr : i32
      %table = spirv.mlir.addressof @ranks : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %out = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      // The capacity form must initialize the unused suffix. Only ranks
      // below the final count are written by the selection pass.
      %capacity = spirv.IEqual %count, %size : i32
      spirv.mlir.selection {
        spirv.BranchConditional %capacity, ^pad, ^padded
      ^pad:
        %last = spirv.ISub %count, %one : i32
        %last_ptr = spirv.AccessChain %table[%zero, %last] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %used = spirv.Load "StorageBuffer" %last_ptr : i32
        %unused = spirv.UGreaterThanEqual %word, %used : i32
        spirv.mlir.selection {
          spirv.BranchConditional %unused, ^clear, ^cleared
        ^clear:
          %tail = spirv.AccessChain %out[%zero, %word] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
          spirv.Store "StorageBuffer" %tail, %zero : i32
          spirv.Branch ^cleared
        ^cleared:
          spirv.mlir.merge
        }
        spirv.Branch ^padded
      ^padded:
        spirv.mlir.merge
      }
      %first = spirv.IEqual %word, %zero : i32
      %offset = spirv.Select %first, %zero, %one : i1, i32
      %previous = spirv.ISub %word, %offset : i32
      %before_ptr = spirv.AccessChain %table[%zero, %previous] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %after_ptr = spirv.AccessChain %table[%zero, %word] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %prior = spirv.Load "StorageBuffer" %before_ptr : i32
      %before = spirv.Select %first, %zero, %prior : i1, i32
      %after = spirv.Load "StorageBuffer" %after_ptr : i32
      %advanced = spirv.UGreaterThan %after, %before : i32
      %fits = spirv.ULessThanEqual %after, %size : i32
      %keep = spirv.LogicalAnd %advanced, %fits : i1
      spirv.mlir.selection {
        spirv.BranchConditional %keep, ^emit, ^next
      ^emit:
        %target = spirv.ISub %after, %one : i32
        %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
        %from = spirv.AccessChain %in[%zero, %word] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %to = spirv.AccessChain %out[%zero, %target] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %value = spirv.Load "StorageBuffer" %from : i32
        spirv.Store "StorageBuffer" %to, %value : i32
        spirv.Branch ^next
      ^next:
        spirv.mlir.merge
      }
      spirv.Branch ^merge
    ^merge:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_compact_words, @global, @groups
  spirv.ExecutionMode @linea_compact_words "LocalSize", 64, 1, 1
}
