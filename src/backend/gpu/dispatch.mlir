// Preserve the same linear index for one-row and two-dimensional dispatches.
  spirv.GlobalVariable @dispatch_groups built_in("NumWorkgroups") : !spirv.ptr<vector<3xi32>, Input>
  spirv.func @linea_dispatch_index(%ids: vector<3xi32>) -> i32 "None" attributes {sym_visibility = "private"} {
    %group_ptr = spirv.mlir.addressof @dispatch_groups : !spirv.ptr<vector<3xi32>, Input>
    %groups = spirv.Load "Input" %group_ptr : vector<3xi32>
    %columns = spirv.CompositeExtract %groups[0 : i32] : vector<3xi32>
    %x = spirv.CompositeExtract %ids[0 : i32] : vector<3xi32>
    %y = spirv.CompositeExtract %ids[1 : i32] : vector<3xi32>
    %width = spirv.Constant 64 : i32
    %row_width = spirv.IMul %columns, %width : i32
    %row_base = spirv.IMul %y, %row_width : i32
    %index = spirv.IAdd %row_base, %x : i32
    spirv.ReturnValue %index : i32
  }
