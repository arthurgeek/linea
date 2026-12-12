// The validated metadata holds (input stride, kept extent, reduced extent)
// for each axis, from innermost to outermost. One of the two extents is one.
  spirv.GlobalVariable @axis_parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
  spirv.func @linea_axis_offset(%index: i32, %rank: i32, %extent_field: i32) -> i32 "None" attributes {sym_visibility = "private"} {
    %axis = spirv.Variable : !spirv.ptr<i32, Function>
    %remaining = spirv.Variable : !spirv.ptr<i32, Function>
    %offset = spirv.Variable : !spirv.ptr<i32, Function>
    %z = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %three = spirv.Constant 3 : i32
    %metadata = spirv.mlir.addressof @right : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
    spirv.Store "Function" %axis, %z : i32
    spirv.Store "Function" %remaining, %index : i32
    spirv.Store "Function" %offset, %z : i32
    spirv.mlir.loop {
      spirv.Branch ^header
    ^header:
      %a = spirv.Load "Function" %axis : i32
      %has_axis = spirv.ULessThan %a, %rank : i32
      spirv.BranchConditional %has_axis, ^body, ^done
    ^body:
      %field = spirv.IMul %a, %three : i32
      %extent_index = spirv.IAdd %field, %extent_field : i32
      %stride_ptr = spirv.AccessChain %metadata[%z, %field] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %extent_ptr = spirv.AccessChain %metadata[%z, %extent_index] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      %stride = spirv.Load "StorageBuffer" %stride_ptr : i32
      %extent = spirv.Load "StorageBuffer" %extent_ptr : i32
      %rest = spirv.Load "Function" %remaining : i32
      %coordinate = spirv.UMod %rest, %extent : i32
      %step = spirv.IMul %coordinate, %stride : i32
      %old = spirv.Load "Function" %offset : i32
      %next = spirv.IAdd %old, %step : i32
      %quotient = spirv.UDiv %rest, %extent : i32
      spirv.Store "Function" %offset, %next : i32
      spirv.Store "Function" %remaining, %quotient : i32
      spirv.Branch ^continue
    ^continue:
      %next_axis = spirv.IAdd %a, %one : i32
      spirv.Store "Function" %axis, %next_axis : i32
      spirv.Branch ^header
    ^done:
      spirv.mlir.merge
    }
    %answer = spirv.Load "Function" %offset : i32
    spirv.ReturnValue %answer : i32
  }

  spirv.func @linea_axis_reduce() "None" {
    %position = spirv.Variable : !spirv.ptr<i32, Function>
    %accumulator = spirv.Variable : !spirv.ptr<i32, Function>
    %z = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %three = spirv.Constant 3 : i32
    %width = spirv.Constant 64 : i32
    %invocation = spirv.mlir.addressof @element_global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %invocation : vector<3xi32>
    %index = spirv.FunctionCall @linea_dispatch_index(%ids, %width) : (vector<3xi32>, i32) -> i32
    %push = spirv.mlir.addressof @axis_parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
    %output_count_ptr = spirv.AccessChain %push[%z] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %output_count = spirv.Load "PushConstant" %output_count_ptr : i32
    %valid = spirv.ULessThan %index, %output_count : i32
    spirv.mlir.selection {
      spirv.BranchConditional %valid, ^output, ^done
    ^output:
      %rank_ptr = spirv.AccessChain %push[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %group_count_ptr = spirv.AccessChain %push[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %initial_ptr = spirv.AccessChain %push[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %rank = spirv.Load "PushConstant" %rank_ptr : i32
      %group_count = spirv.Load "PushConstant" %group_count_ptr : i32
      %initial = spirv.Load "PushConstant" %initial_ptr : i32
      spirv.Store "Function" %accumulator, %initial : i32
      %nonempty = spirv.INotEqual %group_count, %z : i32
      spirv.mlir.selection {
        spirv.BranchConditional %nonempty, ^reduce, ^publish
      ^reduce:
        %base = spirv.FunctionCall @linea_axis_offset(%index, %rank, %one) : (i32, i32, i32) -> i32
        %input = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
        spirv.Store "Function" %position, %z : i32
        spirv.mlir.loop {
          spirv.Branch ^header
        ^header:
          %at = spirv.Load "Function" %position : i32
          %inside = spirv.ULessThan %at, %group_count : i32
          spirv.BranchConditional %inside, ^body, ^complete
        ^body:
          %local = spirv.FunctionCall @linea_axis_offset(%at, %rank, %two) : (i32, i32, i32) -> i32
          %source = spirv.IAdd %base, %local : i32
          %source_ptr = spirv.AccessChain %input[%z, %source] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
          %value = spirv.Load "StorageBuffer" %source_ptr : i32
          %prior = spirv.Load "Function" %accumulator : i32
          %result = func.call @COMBINE(%prior, %value) : (i32, i32) -> i32
          spirv.Store "Function" %accumulator, %result : i32
          spirv.Branch ^continue
        ^continue:
          %next = spirv.IAdd %at, %one : i32
          spirv.Store "Function" %position, %next : i32
          spirv.Branch ^header
        ^complete:
          spirv.mlir.merge
        }
        spirv.Branch ^publish
      ^publish:
        spirv.mlir.merge
      }
      %answer = spirv.Load "Function" %accumulator : i32
      %target = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %target_ptr = spirv.AccessChain %target[%z, %index] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
      spirv.Store "StorageBuffer" %target_ptr, %answer : i32
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_axis_reduce, @element_global, @dispatch_groups
  spirv.ExecutionMode @linea_axis_reduce "LocalSize", 64, 1, 1

// One invocation owns one axis line and publishes its prefixes in order.
  spirv.func @linea_axis_scan() "None" {
    %position = spirv.Variable : !spirv.ptr<i32, Function>
    %accumulator = spirv.Variable : !spirv.ptr<i32, Function>
    %z = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %three = spirv.Constant 3 : i32
    %mode_bit = spirv.Constant 31 : i32
    %width_mask = spirv.Constant 2147483647 : i32
    %workgroup = spirv.Constant 64 : i32
    %invocation = spirv.mlir.addressof @element_global : !spirv.ptr<vector<3xi32>, Input>
    %ids = spirv.Load "Input" %invocation : vector<3xi32>
    %line = spirv.FunctionCall @linea_dispatch_index(%ids, %workgroup) : (vector<3xi32>, i32) -> i32
    %push = spirv.mlir.addressof @axis_parameters : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>
    %lines_ptr = spirv.AccessChain %push[%z] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
    %lines = spirv.Load "PushConstant" %lines_ptr : i32
    %valid = spirv.ULessThan %line, %lines : i32
    spirv.mlir.selection {
      spirv.BranchConditional %valid, ^scan, ^done
    ^scan:
      %width_ptr = spirv.AccessChain %push[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %stride_ptr = spirv.AccessChain %push[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %initial_ptr = spirv.AccessChain %push[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %encoded_width = spirv.Load "PushConstant" %width_ptr : i32
      %width = spirv.BitwiseAnd %encoded_width, %width_mask : i32
      %exclusive = spirv.ShiftRightLogical %encoded_width, %mode_bit : i32, i32
      %stride = spirv.Load "PushConstant" %stride_ptr : i32
      %initial = spirv.Load "PushConstant" %initial_ptr : i32
      %outer = spirv.UDiv %line, %stride : i32
      %inner = spirv.UMod %line, %stride : i32
      %block_size = spirv.IMul %width, %stride : i32
      %block_start = spirv.IMul %outer, %block_size : i32
      %base = spirv.IAdd %block_start, %inner : i32
      %input = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %output = spirv.mlir.addressof @output : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
      %is_exclusive = spirv.INotEqual %exclusive, %z : i32
      spirv.mlir.selection {
        spirv.BranchConditional %is_exclusive, ^seed, ^seed_done
      ^seed:
        %first = spirv.AccessChain %output[%z, %base] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        spirv.Store "StorageBuffer" %first, %initial : i32
        spirv.Branch ^seed_done
      ^seed_done:
        spirv.mlir.merge
      }
      %bound = spirv.ISub %width, %exclusive : i32
      %shift = spirv.IMul %exclusive, %stride : i32
      spirv.Store "Function" %position, %z : i32
      spirv.Store "Function" %accumulator, %initial : i32
      spirv.mlir.loop {
        spirv.Branch ^header
      ^header:
        %at = spirv.Load "Function" %position : i32
        %inside = spirv.ULessThan %at, %bound : i32
        spirv.BranchConditional %inside, ^publish, ^complete
      ^publish:
        %offset = spirv.IMul %at, %stride : i32
        %element = spirv.IAdd %base, %offset : i32
        %source = spirv.AccessChain %input[%z, %element] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %output_offset = spirv.IAdd %element, %shift : i32
        %target = spirv.AccessChain %output[%z, %output_offset] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        %prior = spirv.Load "Function" %accumulator : i32
        %value = spirv.Load "StorageBuffer" %source : i32
        %result = func.call @COMBINE(%prior, %value) : (i32, i32) -> i32
        spirv.Store "Function" %accumulator, %result : i32
        spirv.Store "StorageBuffer" %target, %result : i32
        spirv.Branch ^continue
      ^continue:
        %next = spirv.IAdd %at, %one : i32
        spirv.Store "Function" %position, %next : i32
        spirv.Branch ^header
      ^complete:
        spirv.mlir.merge
      }
      spirv.Branch ^done
    ^done:
      spirv.mlir.merge
    }
    spirv.Return
  }
  spirv.EntryPoint "GLCompute" @linea_axis_scan, @element_global, @dispatch_groups
  spirv.ExecutionMode @linea_axis_scan "LocalSize", 64, 1, 1
