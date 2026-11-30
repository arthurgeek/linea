// Synthetic matcher input only. Actual feature acceptance uses emitted source MLIR.
module {
  func.func private @"lin.;main"(%out: !llvm.ptr, %left: !llvm.ptr, %right: !llvm.ptr) {
    func.call @"lin.array_kernel;multiply"(%out, %left, %right) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> ()
    func.call @"lin.array_kernel;multiply$2421simd[10]"(%out, %left, %right) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> ()
    func.return
  }
  func.func private @"lin.array_kernel;multiply"(%out: !llvm.ptr, %left: !llvm.ptr, %right: !llvm.ptr) {
    %a = llvm.load %left : !llvm.ptr -> f32
    %b = llvm.load %right : !llvm.ptr -> f32
    %scalar_product = arith.mulf %a, %b : f32
    llvm.store %scalar_product, %out : f32, !llvm.ptr
    func.return
  }
  func.func private @"lin.array_kernel;multiply$2421simd[10]"(%out: !llvm.ptr, %left: !llvm.ptr, %right: !llvm.ptr) {
    %bytes = arith.constant 16 : i64
    %temporary = llvm.alloca %bytes x i8 {alignment = 4 : i64} : (i64) -> !llvm.ptr
    %zero = arith.constant 0 : index
    %limit = arith.constant 1 : index
    %step = arith.constant 1 : index
    %stride = arith.constant 16 : i64
    scf.for %index = %zero to %limit step %step {
      %i = arith.index_cast %index : index to i64
      %offset = arith.muli %i, %stride : i64
      %left_lane = llvm.getelementptr %left[%offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8
      %right_lane = llvm.getelementptr %right[%offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8
      %out_lane = llvm.getelementptr %temporary[%offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8
      %a = llvm.load %left_lane {alignment = 4 : i64} : !llvm.ptr -> vector<4xf32>
      %b = llvm.load %right_lane {alignment = 4 : i64} : !llvm.ptr -> vector<4xf32>
      %vector_product = arith.mulf %a, %b : vector<4xf32>
      %nan = arith.cmpf uno, %vector_product, %vector_product : vector<4xf32>
      %quiet = arith.constant dense<0x7FC00000> : vector<4xf32>
      %canonical = arith.select %nan, %quiet, %vector_product : vector<4xi1>, vector<4xf32>
      llvm.store %canonical, %out_lane {alignment = 4 : i64} : vector<4xf32>, !llvm.ptr
      scf.yield
    }
    "llvm.intr.memcpy"(%out, %temporary, %bytes) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    func.return
  }
  func.func private @"lin.unrelated;vector"(%left: vector<4xf32>, %right: vector<4xf32>) -> vector<4xf32> {
    %unrelated_product = arith.mulf %left, %right : vector<4xf32>
    func.return %unrelated_product : vector<4xf32>
  }
}
