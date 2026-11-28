// Synthetic matcher input only. Actual feature acceptance uses emitted source MLIR.
module {
  func.func private @"lin.;main"(%out: !llvm.ptr, %left: !llvm.ptr, %right: !llvm.ptr) {
    func.call @"lin.array_kernel;multiply"(%out, %left, %right) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> ()
    func.call @"lin.array_kernel;multiply$21simd[10]"(%out, %left, %right) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> ()
    func.return
  }
  func.func private @"lin.array_kernel;multiply"(%out: !llvm.ptr, %left: !llvm.ptr, %right: !llvm.ptr) {
    %a = llvm.load %left : !llvm.ptr -> f32
    %b = llvm.load %right : !llvm.ptr -> f32
    %scalar_product = arith.mulf %a, %b : f32
    llvm.store %scalar_product, %out : f32, !llvm.ptr
    func.return
  }
  func.func private @"lin.array_kernel;multiply$21simd[10]"(%out: !llvm.ptr, %left: !llvm.ptr, %right: !llvm.ptr) {
    %a = llvm.load %left : !llvm.ptr -> vector<4xf32>
    %b = llvm.load %right : !llvm.ptr -> vector<4xf32>
    %vector_product = arith.mulf %a, %b : vector<4xf32>
    llvm.store %vector_product, %out : vector<4xf32>, !llvm.ptr
    func.return
  }
  func.func private @"lin.unrelated;vector"(%left: vector<4xf32>, %right: vector<4xf32>) -> vector<4xf32> {
    %unrelated_product = arith.mulf %left, %right : vector<4xf32>
    func.return %unrelated_product : vector<4xf32>
  }
}
