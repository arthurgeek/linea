// Each invocation folds a contiguous tile. Summary passes start with the
// tile's first value. Bind the prefix producer as the first input on the
// final pass so the queue can follow it without an intermediate host wait.
  spirv.GlobalVariable @scan_parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
  spirv.func @linea_scan_words() "None" {
    %cursor = spirv.Variable : !spirv.ptr<i32, Function>
    %acc = spirv.Variable : !spirv.ptr<i32, Function>
    %z = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %three = spirv.Constant 3 : i32
    %four = spirv.Constant 4 : i32
    %lanes = spirv.Constant 64 : i32
    %global = spirv.mlir.addressof @element_global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %global : vector<3xi32>
    %tile = spirv.FunctionCall @linea_dispatch_index(%ids, %lanes) : (vector<3xi32>, i32) -> i32
    %push = spirv.mlir.addressof @scan_parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
    %np = spirv.AccessChain %push[%z] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %wp = spirv.AccessChain %push[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %mp = spirv.AccessChain %push[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %sp = spirv.AccessChain %push[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %count = spirv.Load "PushConstant" %np : i32
    %width = spirv.Load "PushConstant" %wp : i32
    %mode = spirv.Load "PushConstant" %mp : i32
    %seed = spirv.Load "PushConstant" %sp : i32
    %base = spirv.IMul %tile, %width : i32
    %active = spirv.ULessThan %base, %count : i32
    spirv.mlir.selection {
      spirv.BranchConditional %active, ^scan, ^done
    ^scan:
      %src = spirv.mlir.addressof @right : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %dst = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %offsets = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %limit = spirv.IAdd %base, %width : i32
      %fits = spirv.ULessThan %limit, %count : i32
      %end = spirv.Select %fits, %limit, %count : i1, i32
      %summary = spirv.IEqual %mode, %four : i32
      %offset_bit = spirv.BitwiseAnd %mode, %two : i32
      %has_offset = spirv.INotEqual %offset_bit, %z : i32
      %exclusive_bit = spirv.BitwiseAnd %mode, %one : i32
      %exclusive = spirv.INotEqual %exclusive_bit, %z : i32
      spirv.Store "Function" %cursor, %base : i32
      spirv.Store "Function" %acc, %seed : i32
      spirv.mlir.selection {
        spirv.BranchConditional %summary, ^first, ^seeded
      ^first:
        %head = spirv.AccessChain %src[%z, %base] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %value = spirv.Load "StorageBuffer" %head : i32
        %second = spirv.IAdd %base, %one : i32
        spirv.Store "Function" %acc, %value : i32
        spirv.Store "Function" %cursor, %second : i32
        spirv.Branch ^seeded
      ^seeded:
        spirv.mlir.merge
      }
      spirv.mlir.selection {
        spirv.BranchConditional %has_offset, ^prefix, ^ready
      ^prefix:
        %start = spirv.AccessChain %offsets[%z, %tile] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %incoming = spirv.Load "StorageBuffer" %start : i32
        spirv.Store "Function" %acc, %incoming : i32
        spirv.Branch ^ready
      ^ready:
        spirv.mlir.merge
      }
      spirv.mlir.loop {
        spirv.Branch ^header
      ^header:
        %at = spirv.Load "Function" %cursor : i32
        %inside = spirv.ULessThan %at, %end : i32
        spirv.BranchConditional %inside, ^body, ^complete
      ^body:
        %source = spirv.AccessChain %src[%z, %at] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %prior = spirv.Load "Function" %acc : i32
        %item = spirv.Load "StorageBuffer" %source : i32
        %next = func.call @COMBINE(%prior, %item) : (i32, i32) -> i32
        spirv.Store "Function" %acc, %next : i32
        spirv.mlir.selection {
          spirv.BranchConditional %summary, ^published, ^write
        ^write:
          %target = spirv.AccessChain %dst[%z, %at] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
          %result = spirv.Select %exclusive, %prior, %next : i1, i32
          spirv.Store "StorageBuffer" %target, %result : i32
          spirv.Branch ^published
        ^published:
          spirv.mlir.merge
        }
        spirv.Branch ^continue
      ^continue:
        %step = spirv.IAdd %at, %one : i32
        spirv.Store "Function" %cursor, %step : i32
        spirv.Branch ^header
      ^complete:
        spirv.mlir.merge
      }
      spirv.mlir.selection {
        spirv.BranchConditional %summary, ^total, ^finished
      ^total:
        %slot = spirv.AccessChain %dst[%z, %tile] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %last = spirv.Load "Function" %acc : i32
        spirv.Store "StorageBuffer" %slot, %last : i32
        spirv.Branch ^finished
      ^finished:
        spirv.mlir.merge
      }
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_scan_words, @element_global, @dispatch_groups
  spirv.ExecutionMode @linea_scan_words "LocalSize", 64, 1, 1

// Each workgroup owns one 256-word tile. Its 64 lanes fold adjacent
// intervals, then scan the interval totals in shared memory.
  spirv.func @linea_scan_cooperative() "None" {
    %step = spirv.Variable : !spirv.ptr<i32, Function>
    %cursor = spirv.Variable : !spirv.ptr<i32, Function>
    %acc = spirv.Variable : !spirv.ptr<i32, Function>
    %z = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %three = spirv.Constant 3 : i32
    %four = spirv.Constant 4 : i32
    %lanes = spirv.Constant 64 : i32
    %global = spirv.mlir.addressof @element_global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %global : vector<3xi32>
    %index = spirv.FunctionCall @linea_dispatch_index(%ids, %lanes) : (vector<3xi32>, i32) -> i32
    %push = spirv.mlir.addressof @scan_parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
    %np = spirv.AccessChain %push[%z] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %wp = spirv.AccessChain %push[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %mp = spirv.AccessChain %push[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %sp = spirv.AccessChain %push[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %count = spirv.Load "PushConstant" %np : i32
    %width = spirv.Load "PushConstant" %wp : i32
    %mode = spirv.Load "PushConstant" %mp : i32
    %seed = spirv.Load "PushConstant" %sp : i32
    %tile = spirv.UDiv %index, %lanes : i32
    %lane = spirv.UMod %index, %lanes : i32
    %base = spirv.IMul %tile, %width : i32
    %in_grid = spirv.ULessThan %base, %count : i32
    spirv.mlir.selection {
      spirv.BranchConditional %in_grid, ^scan, ^done
    ^scan:
      %first = spirv.IMul %lane, %four : i32
      %start = spirv.IAdd %base, %first : i32
      %limit = spirv.IAdd %start, %four : i32
      %fits = spirv.ULessThan %limit, %count : i32
      %end = spirv.Select %fits, %limit, %count : i1, i32
      %active = spirv.ULessThan %start, %count : i32
      %length = spirv.ISub %count, %base : i32
      %rounded = spirv.IAdd %length, %three : i32
      %live = spirv.UDiv %rounded, %four : i32
      %src = spirv.mlir.addressof @right : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %dst = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %offsets = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %shared = spirv.mlir.addressof @partial : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>
      %mine = spirv.AccessChain %shared[%lane] : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>, i32 -> !spirv.ptr<i32, Workgroup>

      // Fold each contiguous four-word interval without assuming an identity.
      spirv.Store "Function" %acc, %z : i32
      spirv.Store "Function" %cursor, %end : i32
      spirv.mlir.selection {
        spirv.BranchConditional %active, ^first_word, ^ready
      ^first_word:
        %head = spirv.AccessChain %src[%z, %start] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %value = spirv.Load "StorageBuffer" %head : i32
        %second = spirv.IAdd %start, %one : i32
        spirv.Store "Function" %acc, %value : i32
        spirv.Store "Function" %cursor, %second : i32
        spirv.Branch ^ready
      ^ready:
        spirv.mlir.merge
      }
      spirv.mlir.loop {
        spirv.Branch ^header
      ^header:
        %at = spirv.Load "Function" %cursor : i32
        %inside = spirv.ULessThan %at, %end : i32
        spirv.BranchConditional %inside, ^body, ^done
      ^body:
        %source = spirv.AccessChain %src[%z, %at] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %prior = spirv.Load "Function" %acc : i32
        %item = spirv.Load "StorageBuffer" %source : i32
        %next = func.call @COMBINE(%prior, %item) : (i32, i32) -> i32
        spirv.Store "Function" %acc, %next : i32
        spirv.Branch ^continue
      ^continue:
        %after = spirv.IAdd %at, %one : i32
        spirv.Store "Function" %cursor, %after : i32
        spirv.Branch ^header
      ^done:
        spirv.mlir.merge
      }
      %total = spirv.Load "Function" %acc : i32
      spirv.Store "Workgroup" %mine, %total : i32
      spirv.ControlBarrier <Workgroup>, <Workgroup>, <AcquireRelease|WorkgroupMemory>

      // At each height only the rightmost lane in a subtree writes the root.
      // A partial subtree propagates the left child without folding padding.
      %ordinal = spirv.IAdd %lane, %one : i32
      spirv.Store "Function" %step, %one : i32
      spirv.mlir.loop {
        spirv.Branch ^header
      ^header:
        %stride = spirv.Load "Function" %step : i32
        %more = spirv.ULessThan %stride, %lanes : i32
        spirv.BranchConditional %more, ^body, ^done
      ^body:
        %span = spirv.IMul %stride, %two : i32
        %index_in_tree = spirv.UMod %ordinal, %span : i32
        %root = spirv.IEqual %index_in_tree, %z : i32
        spirv.mlir.selection {
          spirv.BranchConditional %root, ^merge_children, ^merged
        ^merge_children:
          %left_index = spirv.ISub %lane, %stride : i32
          %left = spirv.AccessChain %shared[%left_index] : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>, i32 -> !spirv.ptr<i32, Workgroup>
          %lhs = spirv.Load "Workgroup" %left : i32
          %right_start = spirv.ISub %ordinal, %stride : i32
          %has_right = spirv.ULessThan %right_start, %live : i32
          spirv.Store "Function" %acc, %lhs : i32
          spirv.mlir.selection {
            spirv.BranchConditional %has_right, ^combine, ^store
          ^combine:
            %rhs = spirv.Load "Workgroup" %mine : i32
            %merged_value = func.call @COMBINE(%lhs, %rhs) : (i32, i32) -> i32
            spirv.Store "Function" %acc, %merged_value : i32
            spirv.Branch ^store
          ^store:
            spirv.mlir.merge
          }
          %result = spirv.Load "Function" %acc : i32
          spirv.Store "Workgroup" %mine, %result : i32
          spirv.Branch ^merged
        ^merged:
          spirv.mlir.merge
        }
        spirv.ControlBarrier <Workgroup>, <Workgroup>, <AcquireRelease|WorkgroupMemory>
        spirv.Branch ^continue
      ^continue:
        spirv.Store "Function" %step, %span : i32
        spirv.Branch ^header
      ^done:
        spirv.mlir.merge
      }
      %summary_bit = spirv.BitwiseAnd %mode, %four : i32
      %summary = spirv.INotEqual %summary_bit, %z : i32
      %final_lane = spirv.IEqual %ordinal, %lanes : i32
      spirv.mlir.selection {
        spirv.BranchConditional %final_lane, ^finish, ^finished
      ^finish:
        spirv.mlir.selection {
          spirv.BranchConditional %summary, ^write, ^prefix
        ^write:
          %slot = spirv.AccessChain %dst[%z, %tile] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
          %tile_value = spirv.Load "Workgroup" %mine : i32
          spirv.Store "StorageBuffer" %slot, %tile_value : i32
          spirv.Branch ^prefix
        ^prefix:
          spirv.mlir.merge
        }
        %offset_bit = spirv.BitwiseAnd %mode, %two : i32
        %has_offset = spirv.INotEqual %offset_bit, %z : i32
        spirv.Store "Function" %acc, %seed : i32
        spirv.mlir.selection {
          spirv.BranchConditional %has_offset, ^load_offset, ^seeded
        ^load_offset:
          %source = spirv.AccessChain %offsets[%z, %tile] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
          %incoming = spirv.Load "StorageBuffer" %source : i32
          spirv.Store "Function" %acc, %incoming : i32
          spirv.Branch ^seeded
        ^seeded:
          spirv.mlir.merge
        }
        %initial = spirv.Load "Function" %acc : i32
        spirv.Store "Workgroup" %mine, %initial : i32
        spirv.Branch ^finished
      ^finished:
        spirv.mlir.merge
      }
      spirv.ControlBarrier <Workgroup>, <Workgroup>, <AcquireRelease|WorkgroupMemory>
      // Transfer each parent's exclusive prefix to the left child. The
      // right child follows the whole left subtree, in that order.
      spirv.mlir.selection {
        spirv.BranchConditional %summary, ^finished, ^prefixes
      ^prefixes:
        %half = spirv.UDiv %lanes, %two : i32
        spirv.Store "Function" %step, %half : i32
        spirv.mlir.loop {
          spirv.Branch ^header
        ^header:
          %stride = spirv.Load "Function" %step : i32
          %more = spirv.INotEqual %stride, %z : i32
          spirv.BranchConditional %more, ^body, ^done
        ^body:
          %span = spirv.IMul %stride, %two : i32
          %index_in_tree = spirv.UMod %ordinal, %span : i32
          %root = spirv.IEqual %index_in_tree, %z : i32
          spirv.mlir.selection {
            spirv.BranchConditional %root, ^split, ^propagated
          ^split:
            %left_index = spirv.ISub %lane, %stride : i32
            %left = spirv.AccessChain %shared[%left_index] : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>, i32 -> !spirv.ptr<i32, Workgroup>
            %prefix = spirv.Load "Workgroup" %mine : i32
            %lhs = spirv.Load "Workgroup" %left : i32
            spirv.Store "Workgroup" %left, %prefix : i32
            %right_start = spirv.ISub %ordinal, %stride : i32
            %has_right = spirv.ULessThan %right_start, %live : i32
            spirv.mlir.selection {
              spirv.BranchConditional %has_right, ^combine, ^stored
            ^combine:
              %rhs = func.call @COMBINE(%prefix, %lhs) : (i32, i32) -> i32
              spirv.Store "Workgroup" %mine, %rhs : i32
              spirv.Branch ^stored
            ^stored:
              spirv.mlir.merge
            }
            spirv.Branch ^propagated
          ^propagated:
            spirv.mlir.merge
          }
          spirv.ControlBarrier <Workgroup>, <Workgroup>, <AcquireRelease|WorkgroupMemory>
          spirv.Branch ^continue
        ^continue:
          %next_stride = spirv.UDiv %stride, %two : i32
          spirv.Store "Function" %step, %next_stride : i32
          spirv.Branch ^header
        ^done:
          spirv.mlir.merge
        }
        %incoming = spirv.Load "Workgroup" %mine : i32
        spirv.Store "Function" %acc, %incoming : i32
        spirv.Store "Function" %cursor, %start : i32
        %exclusive_bit = spirv.BitwiseAnd %mode, %one : i32
        %exclusive = spirv.INotEqual %exclusive_bit, %z : i32
        spirv.mlir.loop {
          spirv.Branch ^header
        ^header:
          %at = spirv.Load "Function" %cursor : i32
          %inside = spirv.ULessThan %at, %end : i32
          spirv.BranchConditional %inside, ^body, ^complete
        ^body:
          %source = spirv.AccessChain %src[%z, %at] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
          %target = spirv.AccessChain %dst[%z, %at] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
          %prior = spirv.Load "Function" %acc : i32
          %item = spirv.Load "StorageBuffer" %source : i32
          %next = func.call @COMBINE(%prior, %item) : (i32, i32) -> i32
          spirv.Store "Function" %acc, %next : i32
          %result = spirv.Select %exclusive, %prior, %next : i1, i32
          spirv.Store "StorageBuffer" %target, %result : i32
          spirv.Branch ^continue
        ^continue:
          %next_index = spirv.IAdd %at, %one : i32
          spirv.Store "Function" %cursor, %next_index : i32
          spirv.Branch ^header
        ^complete:
          spirv.mlir.merge
        }
        spirv.Branch ^finished
      ^finished:
        spirv.mlir.merge
      }
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_scan_cooperative, @element_global, @dispatch_groups
  spirv.ExecutionMode @linea_scan_cooperative "LocalSize", 64, 1, 1
