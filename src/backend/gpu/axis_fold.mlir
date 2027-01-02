  spirv.func @$entry$() "None" {
    %position = spirv.Variable : !spirv.ptr<i32, Function>
    %accumulator = spirv.Variable : !spirv.ptr<i32, Function>
    %correction = spirv.Variable : !spirv.ptr<i32, Function>
    %z = spirv.Constant 0 : i32
    %one = spirv.Constant 1 : i32
    %two = spirv.Constant 2 : i32
    %three = spirv.Constant 3 : i32
    %sign = spirv.Constant -2147483648 : i32
    %count_mask = spirv.Constant 1073741823 : i32
    %magnitude_mask = spirv.Constant 2147483647 : i32
    %infinity = spirv.Constant 2139095040 : i32
    %skip_negative_zero_flag = spirv.Constant 1073741824 : i32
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
      %geometry_ptr = spirv.AccessChain %push[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %group_count_ptr = spirv.AccessChain %push[%two] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %initial_ptr = spirv.AccessChain %push[%three] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
      %geometry = spirv.Load "PushConstant" %geometry_ptr : i32
      %group_flags = spirv.Load "PushConstant" %group_count_ptr : i32
      %group_count = spirv.BitwiseAnd %group_flags, %count_mask : i32
      %initial = spirv.Load "PushConstant" %initial_ptr : i32
      %compensated = spirv.BitwiseAnd %group_flags, %sign : i32
      %use_correction = spirv.INotEqual %compensated, %z : i32
      %filter = spirv.BitwiseAnd %group_flags, %skip_negative_zero_flag : i32
      %skip_excluded = spirv.INotEqual %filter, %z : i32
      spirv.Store "Function" %accumulator, %initial : i32
      spirv.Store "Function" %correction, %z : i32
      %nonempty = spirv.INotEqual %group_count, %z : i32
      spirv.mlir.selection {
        spirv.BranchConditional %nonempty, ^reduce, ^publish
      ^reduce:
$base$        %input = spirv.mlir.addressof @input : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>
        spirv.Store "Function" %position, %z : i32
        spirv.mlir.loop {
          spirv.Branch ^header
        ^header:
          %at = spirv.Load "Function" %position : i32
          %inside = spirv.ULessThan %at, %group_count : i32
          spirv.BranchConditional %inside, ^body, ^complete
        ^body:
$local$          %source = spirv.IAdd %base, %local : i32
          %source_ptr = spirv.AccessChain %input[%z, %source] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
          %value = spirv.Load "StorageBuffer" %source_ptr : i32
          %prior = spirv.Load "Function" %accumulator : i32
          spirv.mlir.selection {
            spirv.BranchConditional %use_correction, ^compensate, ^ordered
          ^compensate:
            // An explicit filter excludes negative zero from both accumulators.
            // Positive zero still participates in the recurrence.
            %negative_zero = spirv.IEqual %value, %sign : i32
            %skip = spirv.LogicalAnd %skip_excluded, %negative_zero : i1
            spirv.mlir.selection {
              spirv.BranchConditional %skip, ^excluded, ^accumulate
            ^excluded:
              spirv.Branch ^term_done
            ^accumulate:
              // Compensated folds require strict Float32 addition.
              // Negate the right operand for each compensated subtraction.
              %lost = spirv.Load "Function" %correction : i32
              %negative_lost = spirv.BitwiseXor %lost, %sign : i32
              %weight = func.call $combine$(%value, %negative_lost) : (i32, i32) -> i32
              %next = func.call $combine$(%prior, %weight) : (i32, i32) -> i32
              %negative_prior = spirv.BitwiseXor %prior, %sign : i32
              %increment = func.call $combine$(%next, %negative_prior) : (i32, i32) -> i32
              %negative_weight = spirv.BitwiseXor %weight, %sign : i32
              %next_lost = func.call $combine$(%increment, %negative_weight) : (i32, i32) -> i32
              // A nonfinite intermediate invalidates the correction. Resume
              // from ordinary addition of the original, unadjusted term.
              %next_magnitude = spirv.BitwiseAnd %next, %magnitude_mask : i32
              %lost_magnitude = spirv.BitwiseAnd %next_lost, %magnitude_mask : i32
              %next_finite = spirv.ULessThan %next_magnitude, %infinity : i32
              %lost_finite = spirv.ULessThan %lost_magnitude, %infinity : i32
              %finite = spirv.LogicalAnd %next_finite, %lost_finite : i1
              spirv.mlir.selection {
                spirv.BranchConditional %finite, ^keep_correction, ^reset_correction
              ^keep_correction:
                spirv.Store "Function" %correction, %next_lost : i32
                spirv.Store "Function" %accumulator, %next : i32
                spirv.Branch ^updated
              ^reset_correction:
                %ordinary = func.call $combine$(%prior, %value) : (i32, i32) -> i32
                spirv.Store "Function" %correction, %z : i32
                spirv.Store "Function" %accumulator, %ordinary : i32
                spirv.Branch ^updated
              ^updated:
                spirv.mlir.merge
              }
              spirv.Branch ^term_done
            ^term_done:
              spirv.mlir.merge
            }
            spirv.Branch ^combined
          ^ordered:
            %result = func.call $combine$(%prior, %value) : (i32, i32) -> i32
            spirv.Store "Function" %accumulator, %result : i32
            spirv.Branch ^combined
          ^combined:
            spirv.mlir.merge
          }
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
  spirv.EntryPoint "GLCompute" @$entry$, @element_global, @dispatch_groups
  spirv.ExecutionMode @$entry$ "LocalSize", 64, 1, 1
