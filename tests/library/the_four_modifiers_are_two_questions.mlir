module {
  llvm.mlir.global external @linea_runtime_abi_1() {addr_space = 0 : i32} : i64
  llvm.mlir.global internal @linea_abi() {addr_space = 0 : i32} : !llvm.ptr {
    %a = llvm.mlir.addressof @linea_runtime_abi_1 : !llvm.ptr
    llvm.return %a : !llvm.ptr
  }
  llvm.mlir.global appending @llvm.used() {addr_space = 0 : i32, section = "llvm.metadata"} : !llvm.array<1 x ptr> {
    %a = llvm.mlir.addressof @linea_abi : !llvm.ptr
    %u = llvm.mlir.undef : !llvm.array<1 x ptr>
    %v = llvm.insertvalue %a, %u[0] : !llvm.array<1 x ptr>
    llvm.return %v : !llvm.array<1 x ptr>
  }
  llvm.mlir.global internal constant @linea_file0("tests/library/the_four_modifiers_are_two_questions/main.lin\00") : !llvm.array<60 x i8>
  func.func private @linea_set_args(i32, !llvm.ptr)
  func.func private @linea_foreign_enter()
  func.func private @linea_foreign_leave()
  func.func private @linea_fiber_restrict_current()
  func.func private @linea_trap(i32, !llvm.ptr, i32, i32) attributes {passthrough = ["noreturn"]}
  func.func private @linea_panic(i64, i64, !llvm.ptr, i32, i32) attributes {passthrough = ["noreturn"]}
  func.func private @"lin.;published"(%a0: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i32 {alignment = 4 : i64} : (i64) -> !llvm.ptr
    %pw0 = arith.trunci %a0 : i64 to i32
    llvm.store %pw0, %s0 : i32, !llvm.ptr
    cf.br ^b0
  ^b0:
    %lw0 = llvm.load %s0 : !llvm.ptr -> i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:13)
    %v0 = arith.extsi %lw0 : i32 to i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:13)
    %v1 = func.call @"lin.;visible"(%v0) : (i64) -> i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:5)
    %v2 = arith.constant 1 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:20)
    %v3 = arith.addi %v1, %v2 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    %k1m = arith.constant 2147483647 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    %k1 = arith.cmpi sgt, %v3, %k1m : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    cf.cond_br %k1, ^t1, ^c1 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
  ^t1:
    %tk1 = arith.constant 0 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    %tf1 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    %tl1 = arith.constant 10 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    %tc1 = arith.constant 18 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    llvm.unreachable loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
  ^c1:
    %k2m = arith.constant -2147483648 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    %k2 = arith.cmpi slt, %v3, %k2m : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    cf.cond_br %k2, ^t2, ^c2 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    %tf2 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    %tl2 = arith.constant 10 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    %tc2 = arith.constant 18 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    llvm.unreachable loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
  ^c2:
    %p4 = arith.constant 0 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    %v4 = arith.addi %v3, %p4 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:18)
    func.return %v4 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":10:5)
  }
  func.func private @"lin.;both"(%a0: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i32 {alignment = 4 : i64} : (i64) -> !llvm.ptr
    %pw0 = arith.trunci %a0 : i64 to i32
    llvm.store %pw0, %s0 : i32, !llvm.ptr
    cf.br ^b0
  ^b0:
    %lw0 = llvm.load %s0 : !llvm.ptr -> i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:5)
    %v0 = arith.extsi %lw0 : i32 to i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:5)
    %v1 = arith.constant 1 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:11)
    %v2 = arith.addi %v0, %v1 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    %k1m = arith.constant 2147483647 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    %k1 = arith.cmpi sgt, %v2, %k1m : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    cf.cond_br %k1, ^t1, ^c1 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
  ^t1:
    %tk1 = arith.constant 0 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    %tf1 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    %tl1 = arith.constant 14 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    %tc1 = arith.constant 9 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    llvm.unreachable loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
  ^c1:
    %k2m = arith.constant -2147483648 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    %k2 = arith.cmpi slt, %v2, %k2m : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    cf.cond_br %k2, ^t2, ^c2 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    %tf2 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    %tl2 = arith.constant 14 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    %tc2 = arith.constant 9 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    llvm.unreachable loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
  ^c2:
    %p3 = arith.constant 0 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    %v3 = arith.addi %v2, %p3 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:9)
    func.return %v3 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":14:5)
  }
  func.func private @"lin.;visible"(%a0: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i32 {alignment = 4 : i64} : (i64) -> !llvm.ptr
    %pw0 = arith.trunci %a0 : i64 to i32
    llvm.store %pw0, %s0 : i32, !llvm.ptr
    cf.br ^b0
  ^b0:
    %lw0 = llvm.load %s0 : !llvm.ptr -> i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:12)
    %v0 = arith.extsi %lw0 : i32 to i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:12)
    %v1 = func.call @"lin.;hidden"(%v0) : (i64) -> i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:5)
    %v2 = arith.constant 1 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:19)
    %v3 = arith.addi %v1, %v2 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    %k1m = arith.constant 2147483647 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    %k1 = arith.cmpi sgt, %v3, %k1m : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    cf.cond_br %k1, ^t1, ^c1 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
  ^t1:
    %tk1 = arith.constant 0 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    %tf1 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    %tl1 = arith.constant 6 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    %tc1 = arith.constant 17 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    llvm.unreachable loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
  ^c1:
    %k2m = arith.constant -2147483648 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    %k2 = arith.cmpi slt, %v3, %k2m : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    cf.cond_br %k2, ^t2, ^c2 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    %tf2 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    %tl2 = arith.constant 6 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    %tc2 = arith.constant 17 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    llvm.unreachable loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
  ^c2:
    %p4 = arith.constant 0 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    %v4 = arith.addi %v3, %p4 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:17)
    func.return %v4 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":6:5)
  }
  func.func private @"lin.;hidden"(%a0: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i32 {alignment = 4 : i64} : (i64) -> !llvm.ptr
    %pw0 = arith.trunci %a0 : i64 to i32
    llvm.store %pw0, %s0 : i32, !llvm.ptr
    cf.br ^b0
  ^b0:
    %lw0 = llvm.load %s0 : !llvm.ptr -> i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:5)
    %v0 = arith.extsi %lw0 : i32 to i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:5)
    %v1 = arith.constant 1 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:11)
    %v2 = arith.addi %v0, %v1 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    %k1m = arith.constant 2147483647 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    %k1 = arith.cmpi sgt, %v2, %k1m : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    cf.cond_br %k1, ^t1, ^c1 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
  ^t1:
    %tk1 = arith.constant 0 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    %tf1 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    %tl1 = arith.constant 2 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    %tc1 = arith.constant 9 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    llvm.unreachable loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
  ^c1:
    %k2m = arith.constant -2147483648 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    %k2 = arith.cmpi slt, %v2, %k2m : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    cf.cond_br %k2, ^t2, ^c2 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    %tf2 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    %tl2 = arith.constant 2 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    %tc2 = arith.constant 9 : i32 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    llvm.unreachable loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
  ^c2:
    %p3 = arith.constant 0 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    %v3 = arith.addi %v2, %p3 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:9)
    func.return %v3 : i64 loc("tests/library/the_four_modifiers_are_two_questions/main.lin":2:5)
  }
  func.func @published(%p0: i32) -> i32 {
    func.call @linea_foreign_enter() : () -> ()
    %w0 = arith.extsi %p0 : i32 to i64
    %answer = func.call @"lin.;published"(%w0) : (i64) -> i64
    func.call @linea_foreign_leave() : () -> ()
    %narrow = arith.trunci %answer : i64 to i32
    func.return %narrow : i32
  }
  func.func @both(%p0: i32) -> i32 {
    func.call @linea_foreign_enter() : () -> ()
    %w0 = arith.extsi %p0 : i32 to i64
    %answer = func.call @"lin.;both"(%w0) : (i64) -> i64
    func.call @linea_foreign_leave() : () -> ()
    %narrow = arith.trunci %answer : i64 to i32
    func.return %narrow : i32
  }
}
