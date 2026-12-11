// One invocation owns a complete strided line. Merge passes alternate between
// the owned output and private scratch, choosing the left run on equal keys.
spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {
  spirv.GlobalVariable @input bind(0, 0) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @output bind(0, 1) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @scratch bind(0, 2) : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
  spirv.GlobalVariable @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
  spirv.GlobalVariable @global built_in("GlobalInvocationId") : !spirv.ptr<vector<3xi32>, Input>
  spirv.GlobalVariable @groups built_in("NumWorkgroups") : !spirv.ptr<vector<3xi32>, Input>

  spirv.func @read_run(%offset : i32, %from_scratch : i1) -> i32 "None" {
    %word = spirv.Variable : !spirv.ptr<i32, Function>
    %zero = spirv.Constant 0 : i32
    spirv.mlir.selection {
      spirv.BranchConditional %from_scratch, ^scratch, ^output
    ^scratch:
      %s = spirv.mlir.addressof @scratch : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %sp = spirv.AccessChain %s[%zero, %offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %sv = spirv.Load "StorageBuffer" %sp : i32
      spirv.Store "Function" %word, %sv : i32
      spirv.Branch ^done
    ^output:
      %o = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %op = spirv.AccessChain %o[%zero, %offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %ov = spirv.Load "StorageBuffer" %op : i32
      spirv.Store "Function" %word, %ov : i32
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    %result = spirv.Load "Function" %word : i32
    spirv.ReturnValue %result : i32
  }

  spirv.func @write_run(%offset : i32, %word : i32, %to_scratch : i1) "None" {
    %zero = spirv.Constant 0 : i32
    spirv.mlir.selection {
      spirv.BranchConditional %to_scratch, ^scratch, ^output
    ^scratch:
      %s = spirv.mlir.addressof @scratch : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %sp = spirv.AccessChain %s[%zero, %offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      spirv.Store "StorageBuffer" %sp, %word : i32
      spirv.Branch ^done
    ^output:
      %o = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %op = spirv.AccessChain %o[%zero, %offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      spirv.Store "StorageBuffer" %op, %word : i32
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }

  // This is the unsigned encoding used by Float32.total_less.
  spirv.func @order_key(%bits : i32) -> i32 "None" {
    %sign = spirv.Constant -2147483648 : i32
    %all = spirv.Constant -1 : i32
    %negative = spirv.UGreaterThanEqual %bits, %sign : i32
    %mask = spirv.Select %negative, %all, %sign : i1, i32
    %key = spirv.BitwiseXor %bits, %mask : i32
    spirv.ReturnValue %key : i32
  }

  spirv.func @merge_runs(%base : i32, %stride : i32, %start : i32, %middle : i32, %end : i32, %from_scratch : i1, %descending : i1) "None" {
    %left = spirv.Variable : !spirv.ptr<i32, Function>
    %right = spirv.Variable : !spirv.ptr<i32, Function>
    %target = spirv.Variable : !spirv.ptr<i32, Function>
    %one = spirv.Constant 1 : i32
    %last_left = spirv.ISub %middle, %one : i32
    %last_right = spirv.ISub %end, %one : i32
    %to_scratch = spirv.LogicalNot %from_scratch : i1
    spirv.Store "Function" %left, %start : i32
    spirv.Store "Function" %right, %middle : i32
    spirv.Store "Function" %target, %start : i32
    spirv.mlir.loop {
      spirv.Branch ^header
    ^header:
      %at = spirv.Load "Function" %target : i32
      %more = spirv.ULessThan %at, %end : i32
      spirv.BranchConditional %more, ^merge, ^done
    ^merge:
      %l = spirv.Load "Function" %left : i32
      %r = spirv.Load "Function" %right : i32
      %left_live = spirv.ULessThan %l, %middle : i32
      %right_live = spirv.ULessThan %r, %end : i32
      // Clamp an exhausted cursor to a live element of the pair before loading.
      %safe_left = spirv.Select %left_live, %l, %last_left : i1, i32
      %safe_right = spirv.Select %right_live, %r, %last_right : i1, i32
      %left_delta = spirv.IMul %safe_left, %stride : i32
      %right_delta = spirv.IMul %safe_right, %stride : i32
      %left_offset = spirv.IAdd %base, %left_delta : i32
      %right_offset = spirv.IAdd %base, %right_delta : i32
      %lv = spirv.FunctionCall @read_run(%left_offset, %from_scratch) : (i32, i1) -> i32
      %rv = spirv.FunctionCall @read_run(%right_offset, %from_scratch) : (i32, i1) -> i32
      %lk = spirv.FunctionCall @order_key(%lv) : (i32) -> i32
      %rk = spirv.FunctionCall @order_key(%rv) : (i32) -> i32
      %lt = spirv.ULessThan %rk, %lk : i32
      %gt = spirv.UGreaterThan %rk, %lk : i32
      %before = spirv.Select %descending, %gt, %lt : i1, i1
      %take_live_right = spirv.LogicalAnd %right_live, %before : i1
      %left_done = spirv.LogicalNot %left_live : i1
      %take_right = spirv.LogicalOr %left_done, %take_live_right : i1
      %value = spirv.Select %take_right, %rv, %lv : i1, i32
      %delta = spirv.IMul %at, %stride : i32
      %offset = spirv.IAdd %base, %delta : i32
      spirv.FunctionCall @write_run(%offset, %value, %to_scratch) : (i32, i32, i1) -> ()
      %left_next = spirv.IAdd %l, %one : i32
      %right_next = spirv.IAdd %r, %one : i32
      %new_left = spirv.Select %take_right, %l, %left_next : i1, i32
      %new_right = spirv.Select %take_right, %right_next, %r : i1, i32
      spirv.Store "Function" %left, %new_left : i32
      spirv.Store "Function" %right, %new_right : i32
      spirv.Branch ^continue
    ^continue:
      %next = spirv.IAdd %at, %one : i32
      spirv.Store "Function" %target, %next : i32
      spirv.Branch ^header
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }

  spirv.func @copy_line(%base : i32, %stride : i32, %width : i32, %from_scratch : i1) "None" {
    %cursor = spirv.Variable : !spirv.ptr<i32, Function>
    %word = spirv.Variable : !spirv.ptr<i32, Function>
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %false = spirv.Constant false
    %in = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
    spirv.Store "Function" %cursor, %zero : i32
    spirv.mlir.loop {
      spirv.Branch ^header
    ^header:
      %index = spirv.Load "Function" %cursor : i32
      %more = spirv.ULessThan %index, %width : i32
      spirv.BranchConditional %more, ^body, ^done
    ^body:
      %delta = spirv.IMul %index, %stride : i32
      %offset = spirv.IAdd %base, %delta : i32
      spirv.mlir.selection {
        spirv.BranchConditional %from_scratch, ^scratch, ^input
      ^scratch:
        %cached = spirv.FunctionCall @read_run(%offset, %from_scratch) : (i32, i1) -> i32
        spirv.Store "Function" %word, %cached : i32
        spirv.Branch ^read
      ^input:
        %p = spirv.AccessChain %in[%zero, %offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %value = spirv.Load "StorageBuffer" %p : i32
        spirv.Store "Function" %word, %value : i32
        spirv.Branch ^read
      ^read:
        spirv.mlir.merge
      }
      %bits = spirv.Load "Function" %word : i32
      spirv.FunctionCall @write_run(%offset, %bits, %false) : (i32, i32, i1) -> ()
      spirv.Branch ^continue
    ^continue:
      %next = spirv.IAdd %index, %one : i32
      spirv.Store "Function" %cursor, %next : i32
      spirv.Branch ^header
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }

  spirv.func @merge_pass(%base : i32, %stride : i32, %width : i32, %run : i32, %from_scratch : i1, %descending : i1) "None" {
    %start_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %zero = spirv.Constant 0 : i32
    spirv.Store "Function" %start_slot, %zero : i32
    spirv.mlir.loop {
      spirv.Branch ^header
    ^header:
      %start = spirv.Load "Function" %start_slot : i32
      %more = spirv.ULessThan %start, %width : i32
      spirv.BranchConditional %more, ^body, ^done
    ^body:
      %split = spirv.IAdd %start, %run : i32
      %past = spirv.IAdd %split, %run : i32
      %split_in_range = spirv.ULessThan %split, %width : i32
      %past_in_range = spirv.ULessThan %past, %width : i32
      %middle = spirv.Select %split_in_range, %split, %width : i1, i32
      %end = spirv.Select %past_in_range, %past, %width : i1, i32
      spirv.FunctionCall @merge_runs(%base, %stride, %start, %middle, %end, %from_scratch, %descending) : (i32, i32, i32, i32, i32, i1, i1) -> ()
      spirv.Store "Function" %start_slot, %end : i32
      spirv.Branch ^continue
    ^continue:
      spirv.Branch ^header
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }

  spirv.func @linea_axis_sort() "None" {
    %size_slot = spirv.Variable : !spirv.ptr<i32, Function>
    %scratch_slot = spirv.Variable : !spirv.ptr<i1, Function>
    %zero = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %three = spirv.Constant 3 : i32
    %false = spirv.Constant false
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
    %line = spirv.IAdd %x, %row_start : i32
    %pc = spirv.mlir.addressof @parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
    %lines_ptr = spirv.AccessChain %pc[%zero] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %lines = spirv.Load "PushConstant" %lines_ptr : i32
    %inside = spirv.ULessThan %line, %lines : i32
    spirv.mlir.selection {
      spirv.BranchConditional %inside, ^sort, ^done
    ^sort:
      %width_ptr = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %stride_ptr = spirv.AccessChain %pc[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %descending_ptr = spirv.AccessChain %pc[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %width = spirv.Load "PushConstant" %width_ptr : i32
      %stride = spirv.Load "PushConstant" %stride_ptr : i32
      %mode = spirv.Load "PushConstant" %descending_ptr : i32
      %descending = spirv.INotEqual %mode, %zero : i32
      %group = spirv.UDiv %line, %stride : i32
      %inner = spirv.UMod %line, %stride : i32
      %block = spirv.IMul %width, %stride : i32
      %group_start = spirv.IMul %group, %block : i32
      %base = spirv.IAdd %group_start, %inner : i32
      spirv.FunctionCall @copy_line(%base, %stride, %width, %false) : (i32, i32, i32, i1) -> ()
      spirv.Store "Function" %size_slot, %one : i32
      spirv.Store "Function" %scratch_slot, %false : i1
      spirv.mlir.loop {
        spirv.Branch ^header
      ^header:
        %size = spirv.Load "Function" %size_slot : i32
        %more = spirv.ULessThan %size, %width : i32
        spirv.BranchConditional %more, ^pass, ^complete
      ^pass:
        %from_scratch = spirv.Load "Function" %scratch_slot : i1
        spirv.FunctionCall @merge_pass(%base, %stride, %width, %size, %from_scratch, %descending) : (i32, i32, i32, i32, i1, i1) -> ()
        %next_source = spirv.LogicalNot %from_scratch : i1
        spirv.Store "Function" %scratch_slot, %next_source : i1
        spirv.Branch ^continue
      ^continue:
        %next = spirv.IMul %size, %two : i32
        spirv.Store "Function" %size_slot, %next : i32
        spirv.Branch ^header
      ^complete:
        spirv.mlir.merge
      }
      %left_in_scratch = spirv.Load "Function" %scratch_slot : i1
      spirv.mlir.selection {
        spirv.BranchConditional %left_in_scratch, ^copy, ^copied
      ^copy:
        spirv.FunctionCall @copy_line(%base, %stride, %width, %left_in_scratch) : (i32, i32, i32, i1) -> ()
        spirv.Branch ^copied
      ^copied:
        spirv.mlir.merge
      }
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_axis_sort, @global, @groups
  spirv.ExecutionMode @linea_axis_sort "LocalSize", 64, 1, 1
}
