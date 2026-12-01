!linea_static0 = !llvm.struct<packed (i64, i64)>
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
  llvm.mlir.global internal constant @linea_file0("tests/text/an_interpolation_stops_at_the_first_failure.lin\00") : !llvm.array<59 x i8>
  llvm.mlir.global internal constant @linea_file1("std/io/core/descriptor.lin\00") : !llvm.array<27 x i8>
  llvm.mlir.global internal constant @linea_file2("std/fmt/render.lin\00") : !llvm.array<19 x i8>
  llvm.mlir.global internal constant @linea_file3("std/fmt/decimal.lin\00") : !llvm.array<20 x i8>
  llvm.mlir.global internal constant @linea_file4("std/text/str.lin\00") : !llvm.array<17 x i8>
  llvm.mlir.global internal constant @linea_file5("std/io/core/byte_writer.lin\00") : !llvm.array<28 x i8>
  llvm.mlir.global internal constant @linea_file6("std/io/core/error.lin\00") : !llvm.array<22 x i8>
  llvm.mlir.global internal constant @linea_file7("std/mem/slice.lin\00") : !llvm.array<18 x i8>
  llvm.mlir.global internal constant @linea_file8("std/option/option.lin\00") : !llvm.array<22 x i8>
  llvm.mlir.global internal constant @linea_file9("std/mem/fd.lin\00") : !llvm.array<15 x i8>
  llvm.mlir.global internal constant @linea_file10("std/mem/address/address.lin\00") : !llvm.array<28 x i8>
  llvm.mlir.global internal constant @linea_str0("") : !llvm.array<0 x i8>
  llvm.mlir.global internal constant @linea_str1("-") : !llvm.array<1 x i8>
  llvm.mlir.global internal constant @linea_str2("00010203040506070809101112131415161718192021222324252627282930313233343536373839404142434445464748495051525354555657585960616263646566676869707172737475767778798081828384858687888990919293949596979899") : !llvm.array<200 x i8>
  llvm.mlir.global internal constant @linea_str3("0") : !llvm.array<1 x i8>
  llvm.mlir.global internal constant @linea_str4("called Option.unwrap on None") : !llvm.array<28 x i8>
  llvm.mlir.global internal constant @linea_static0() {addr_space = 0 : i32, alignment = 8 : i64} : !linea_static0 {
    %s0 = llvm.mlir.undef : !linea_static0
    %a0 = llvm.mlir.addressof @linea_str2 : !llvm.ptr
    %e0 = llvm.ptrtoint %a0 : !llvm.ptr to i64
    %s1 = llvm.insertvalue %e0, %s0[0] : !linea_static0
    %e1 = llvm.mlir.constant(200 : i64) : i64
    %s2 = llvm.insertvalue %e1, %s1[1] : !linea_static0
    llvm.return %s2 : !linea_static0
  }
  func.func private @linea_set_args(i32, !llvm.ptr)
  func.func private @linea_fiber_restrict_current()
  func.func private @linea_trap(i32, !llvm.ptr, i32, i32) attributes {passthrough = ["noreturn"]}
  func.func private @linea_panic(i64, i64, !llvm.ptr, i32, i32) attributes {passthrough = ["noreturn"]}
  func.func private @linea_write_some(i32, i64, i64) -> i64
  func.func private @linea_io_category(i32) -> (i8 {llvm.zeroext})
  func.func private @"lin.;main"() -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i32 {alignment = 4 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 88 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 48 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 48 : i64
    %s6 = llvm.alloca %z6 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z7 = arith.constant 1 : i64
    %s7 = llvm.alloca %z7 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %z8 = arith.constant 1 : i64
    %s8 = llvm.alloca %z8 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z9 = arith.constant 40 : i64
    %s9 = llvm.alloca %z9 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz65 = arith.constant 48 : i64
    %rs65 = llvm.alloca %rz65 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz76 = arith.constant 48 : i64
    %rs76 = llvm.alloca %rz76 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz86 = arith.constant 48 : i64
    %rs86 = llvm.alloca %rz86 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz97 = arith.constant 48 : i64
    %rs97 = llvm.alloca %rz97 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz107 = arith.constant 48 : i64
    %rs107 = llvm.alloca %rz107 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz118 = arith.constant 48 : i64
    %rs118 = llvm.alloca %rz118 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz128 = arith.constant 48 : i64
    %rs128 = llvm.alloca %rz128 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = arith.constant 9 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":14:38)
    %v1 = func.call @"lin.std.io.core;descriptor"(%v0) : (i64) -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":14:27)
    %sw2 = arith.trunci %v1 : i64 to i32 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":14:5)
    llvm.store %sw2, %s0 : i32, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":14:5)
    %v3 = arith.constant 1 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":15:20)
    llvm.store %v3, %s1 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":15:5)
    %v5 = arith.constant 2 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":16:20)
    llvm.store %v5, %s2 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":16:5)
    %v7 = arith.constant 3 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":17:20)
    llvm.store %v7, %s3 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":17:5)
    %v10 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %ba12 = llvm.mlir.addressof @linea_str0 : !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v12 = llvm.ptrtoint %ba12 : !llvm.ptr to i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v13 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    llvm.store %v12, %s4 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v16 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v17 = arith.constant 8 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v18 = llvm.getelementptr %s4[%v17] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    llvm.store %v16, %v18 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v20 = arith.constant 16 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v21 = llvm.getelementptr %s4[%v20] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v22 = llvm.load %s1 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:25)
    llvm.store %v22, %v21 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v24 = arith.constant 24 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v25 = llvm.getelementptr %s4[%v24] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %ba26 = llvm.mlir.addressof @linea_str0 : !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:26)
    %v26 = llvm.ptrtoint %ba26 : !llvm.ptr to i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:26)
    %v27 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:26)
    llvm.store %v26, %v25 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:26)
    %v30 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:26)
    %v31 = arith.constant 8 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:26)
    %v32 = llvm.getelementptr %v25[%v31] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:26)
    llvm.store %v30, %v32 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:26)
    %v34 = arith.constant 40 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v35 = llvm.getelementptr %s4[%v34] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v36 = llvm.load %s2 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:28)
    llvm.store %v36, %v35 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v38 = arith.constant 48 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v39 = llvm.getelementptr %s4[%v38] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %ba40 = llvm.mlir.addressof @linea_str0 : !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:29)
    %v40 = llvm.ptrtoint %ba40 : !llvm.ptr to i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:29)
    %v41 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:29)
    llvm.store %v40, %v39 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:29)
    %v44 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:29)
    %v45 = arith.constant 8 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:29)
    %v46 = llvm.getelementptr %v39[%v45] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:29)
    llvm.store %v44, %v46 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:29)
    %v48 = arith.constant 64 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v49 = llvm.getelementptr %s4[%v48] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v50 = llvm.load %s3 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:31)
    llvm.store %v50, %v49 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v52 = arith.constant 72 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %v53 = llvm.getelementptr %s4[%v52] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:23)
    %ba54 = llvm.mlir.addressof @linea_str0 : !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:32)
    %v54 = llvm.ptrtoint %ba54 : !llvm.ptr to i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:32)
    %v55 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:32)
    llvm.store %v54, %v53 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:32)
    %v58 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:32)
    %v59 = arith.constant 8 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:32)
    %v60 = llvm.getelementptr %v53[%v59] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:32)
    llvm.store %v58, %v60 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:32)
    %v63 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    func.call @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Descriptor]"(%rs65, %s4, %s0) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v66 = llvm.load %rs65 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v67 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v68 = arith.cmpi eq, %v66, %v67 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.cond_br %v68, ^b2, ^b3 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b1:
    %v143 = llvm.load %s5 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %v144 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %v145 = arith.cmpi eq, %v143, %v144 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    cf.cond_br %v145, ^b18, ^b17 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
  ^b2:
    %v73 = arith.constant 16 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v74 = llvm.getelementptr %s4[%v73] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v75 = llvm.load %v74 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    func.call @"lin.Int64;std.fmt;Display.fmt[std.io.core.Descriptor]"(%rs76, %v75, %s0) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v77 = llvm.load %rs76 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v78 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v79 = arith.cmpi eq, %v77, %v78 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.cond_br %v79, ^b4, ^b5 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b3:
    %cl71 = arith.constant 48 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    "llvm.intr.memcpy"(%s5, %rs65, %cl71) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.br ^b1 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b4:
    %v84 = arith.constant 24 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v85 = llvm.getelementptr %s4[%v84] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    func.call @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Descriptor]"(%rs86, %v85, %s0) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v87 = llvm.load %rs86 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v88 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v89 = arith.cmpi eq, %v87, %v88 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.cond_br %v89, ^b6, ^b7 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b5:
    %cl82 = arith.constant 48 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    "llvm.intr.memcpy"(%s5, %rs76, %cl82) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.br ^b1 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b6:
    %v94 = arith.constant 40 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v95 = llvm.getelementptr %s4[%v94] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v96 = llvm.load %v95 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    func.call @"lin.Int64;std.fmt;Display.fmt[std.io.core.Descriptor]"(%rs97, %v96, %s0) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v98 = llvm.load %rs97 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v99 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v100 = arith.cmpi eq, %v98, %v99 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.cond_br %v100, ^b8, ^b9 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b7:
    %cl92 = arith.constant 48 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    "llvm.intr.memcpy"(%s5, %rs86, %cl92) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.br ^b1 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b8:
    %v105 = arith.constant 48 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v106 = llvm.getelementptr %s4[%v105] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    func.call @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Descriptor]"(%rs107, %v106, %s0) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v108 = llvm.load %rs107 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v109 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v110 = arith.cmpi eq, %v108, %v109 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.cond_br %v110, ^b10, ^b11 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b9:
    %cl103 = arith.constant 48 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    "llvm.intr.memcpy"(%s5, %rs97, %cl103) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.br ^b1 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b10:
    %v115 = arith.constant 64 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v116 = llvm.getelementptr %s4[%v115] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v117 = llvm.load %v116 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    func.call @"lin.Int64;std.fmt;Display.fmt[std.io.core.Descriptor]"(%rs118, %v117, %s0) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v119 = llvm.load %rs118 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v120 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v121 = arith.cmpi eq, %v119, %v120 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.cond_br %v121, ^b12, ^b13 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b11:
    %cl113 = arith.constant 48 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    "llvm.intr.memcpy"(%s5, %rs107, %cl113) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.br ^b1 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b12:
    %v126 = arith.constant 72 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v127 = llvm.getelementptr %s4[%v126] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    func.call @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Descriptor]"(%rs128, %v127, %s0) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v129 = llvm.load %rs128 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v130 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %v131 = arith.cmpi eq, %v129, %v130 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.cond_br %v131, ^b14, ^b15 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b13:
    %cl124 = arith.constant 48 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    "llvm.intr.memcpy"(%s5, %rs118, %cl124) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.br ^b1 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b14:
    %v136 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    llvm.store %v136, %s6 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    %cl140 = arith.constant 48 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    "llvm.intr.memcpy"(%s5, %s6, %cl140) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.br ^b1 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b15:
    %cl134 = arith.constant 48 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    "llvm.intr.memcpy"(%s5, %rs128, %cl134) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
    cf.br ^b1 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:11)
  ^b16:
    %lw166 = llvm.load %s7 : !llvm.ptr -> i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %v166 = arith.extui %lw166 : i8 to i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    func.return %v166 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
  ^b17:
    %v154 = llvm.load %s5 : !llvm.ptr -> i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %v155 = arith.constant 1 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %v156 = arith.cmpi eq, %v154, %v155 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    cf.cond_br %v156, ^b20, ^b19 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
  ^b18:
    %v147 = arith.constant 8 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %v148 = llvm.getelementptr %s5[%v147] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %v149 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    llvm.store %v149, %s8 : i64, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %v151 = arith.constant 0 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":19:18)
    %sw152 = arith.trunci %v151 : i64 to i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    llvm.store %sw152, %s7 : i8, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    cf.br ^b16 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
  ^b19:
    %tk1 = arith.constant 3 : i32 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %tf1 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %tl1 = arith.constant 18 : i32 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %tc1 = arith.constant 5 : i32 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    llvm.unreachable loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
  ^b20:
    %v158 = arith.constant 8 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %v159 = llvm.getelementptr %s5[%v158] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %cl161 = arith.constant 40 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    "llvm.intr.memcpy"(%s9, %v159, %cl161) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    %v162 = arith.constant 1 : i64 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":20:19)
    %sw163 = arith.trunci %v162 : i64 to i8 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    llvm.store %sw163, %s7 : i8, !llvm.ptr loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
    cf.br ^b16 loc("tests/text/an_interpolation_stops_at_the_first_failure.lin":18:5)
  }
  func.func private @"lin.std.io.core;descriptor"(%a0: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i32 {alignment = 4 : i64} : (i64) -> !llvm.ptr
    %pw0 = arith.trunci %a0 : i64 to i32
    llvm.store %pw0, %s0 : i32, !llvm.ptr
    cf.br ^b0
  ^b0:
    %lw0 = llvm.load %s0 : !llvm.ptr -> i32 loc("std/io/core/descriptor.lin":19:16)
    %v0 = arith.extsi %lw0 : i32 to i64 loc("std/io/core/descriptor.lin":19:16)
    func.return %v0 : i64 loc("std/io/core/descriptor.lin":19:5)
  }
  func.func private @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Descriptor]"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/fmt/render.lin":100:10)
    %v1 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/fmt/render.lin":100:22)
    func.call @"lin.std.io.core.Descriptor;std.io.core;Writer.write_str"(%sret, %v0, %v1) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/fmt/render.lin":100:9)
    func.return loc("std/fmt/render.lin":100:9)
  }
  func.func private @"lin.Int64;std.fmt;Display.fmt[std.io.core.Descriptor]"(%sret: !llvm.ptr, %a0: i64, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 48 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : i64, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":84:12)
    %v1 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":84:21)
    %p2 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":84:19)
    %v2 = arith.addi %v1, %p2 : i64 loc("std/fmt/decimal.lin":84:19)
    %v3 = arith.cmpi slt, %v0, %v2 : i64 loc("std/fmt/decimal.lin":84:12)
    cf.cond_br %v3, ^b1, ^b2 loc("std/fmt/decimal.lin":84:9)
  ^b1:
    %v6 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":85:33)
    %p7 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":85:27)
    %v7 = arith.addi %v6, %p7 : i64 loc("std/fmt/decimal.lin":85:27)
    %v8 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/fmt/decimal.lin":85:40)
    func.call @"lin.std.fmt;format_signed[std.io.core.Descriptor]"(%sret, %v7, %v8) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("std/fmt/decimal.lin":85:13)
    func.return loc("std/fmt/decimal.lin":84:9)
  ^b2:
    %v13 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":87:36)
    %k1z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":87:29)
    %k1 = arith.cmpi slt, %v13, %k1z : i64 loc("std/fmt/decimal.lin":87:29)
    cf.cond_br %k1, ^t1, ^c1 loc("std/fmt/decimal.lin":87:29)
  ^t1:
    %tk1 = arith.constant 2 : i32 loc("std/fmt/decimal.lin":87:29)
    %tf1 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":87:29)
    %tl1 = arith.constant 87 : i32 loc("std/fmt/decimal.lin":87:29)
    %tc1 = arith.constant 29 : i32 loc("std/fmt/decimal.lin":87:29)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":87:29)
    llvm.unreachable loc("std/fmt/decimal.lin":87:29)
  ^c1:
    %p14 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":87:29)
    %v14 = arith.addi %v13, %p14 : i64 loc("std/fmt/decimal.lin":87:29)
    %v15 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/fmt/decimal.lin":87:43)
    func.call @"lin.std.fmt;format_unsigned[std.io.core.Descriptor]"(%sret, %v14, %v15) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("std/fmt/decimal.lin":87:13)
    func.return loc("std/fmt/decimal.lin":84:9)
  }
  func.func private @"lin.std.io.core.Descriptor;std.io.core;Writer.write_str"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 48 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 48 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    %rz2 = arith.constant 16 : i64
    %rs2 = llvm.alloca %rz2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz3 = arith.constant 72 : i64
    %rs3 = llvm.alloca %rz3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz10 = arith.constant 40 : i64
    %rs10 = llvm.alloca %rz10 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/descriptor.lin":106:34)
    %v1 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/descriptor.lin":106:41)
    func.call @"lin.std.text;Str.as_bytes"(%rs2, %v1) : (!llvm.ptr, !llvm.ptr) -> () loc("std/io/core/descriptor.lin":106:41)
    func.call @"lin.std.io.core;write_all[std.io.core.Descriptor]"(%rs3, %v0, %rs2) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/descriptor.lin":106:24)
    %v4 = llvm.load %rs3 : !llvm.ptr -> i64 loc("std/io/core/descriptor.lin":106:24)
    %v5 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":106:24)
    %v6 = arith.cmpi eq, %v4, %v5 : i64 loc("std/io/core/descriptor.lin":106:24)
    cf.cond_br %v6, ^b1, ^b2 loc("std/io/core/descriptor.lin":106:24)
  ^b1:
    %v18 = arith.constant 8 : i64 loc("std/io/core/descriptor.lin":106:24)
    %v19 = llvm.getelementptr %rs3[%v18] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/descriptor.lin":106:24)
    %v20 = llvm.load %v19 : !llvm.ptr -> i64 loc("std/io/core/descriptor.lin":106:24)
    llvm.store %v20, %s2 : i64, !llvm.ptr loc("std/io/core/descriptor.lin":106:9)
    %v22 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":107:9)
    llvm.store %v22, %s4 : i64, !llvm.ptr loc("std/io/core/descriptor.lin":107:9)
    %v25 = arith.constant 8 : i64 loc("std/io/core/descriptor.lin":107:9)
    %v26 = llvm.getelementptr %s4[%v25] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/descriptor.lin":107:9)
    %v27 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":107:13)
    %rl28 = arith.constant 48 : i64 loc("std/io/core/descriptor.lin":107:9)
    "llvm.intr.memcpy"(%sret, %s4, %rl28) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/descriptor.lin":107:9)
    func.return loc("std/io/core/descriptor.lin":107:9)
  ^b2:
    %v8 = arith.constant 8 : i64 loc("std/io/core/descriptor.lin":106:24)
    %v9 = llvm.getelementptr %rs3[%v8] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/descriptor.lin":106:24)
    func.call @"lin.std.io.core.IoError;std.convert;From[std.io.core.WriteFailure[std.io.core.IoError]].from"(%rs10, %v9) : (!llvm.ptr, !llvm.ptr) -> () loc("std/io/core/descriptor.lin":106:24)
    %v11 = arith.constant 1 : i64 loc("std/io/core/descriptor.lin":106:24)
    llvm.store %v11, %s3 : i64, !llvm.ptr loc("std/io/core/descriptor.lin":106:24)
    %v14 = arith.constant 8 : i64 loc("std/io/core/descriptor.lin":106:24)
    %v15 = llvm.getelementptr %s3[%v14] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/descriptor.lin":106:24)
    %cl16 = arith.constant 40 : i64 loc("std/io/core/descriptor.lin":106:24)
    "llvm.intr.memcpy"(%v15, %rs10, %cl16) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/descriptor.lin":106:24)
    %rl17 = arith.constant 48 : i64 loc("std/io/core/descriptor.lin":106:24)
    "llvm.intr.memcpy"(%sret, %s3, %rl17) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/descriptor.lin":106:24)
    func.return loc("std/io/core/descriptor.lin":106:24)
  }
  func.func private @"lin.std.fmt;format_signed[std.io.core.Descriptor]"(%sret: !llvm.ptr, %a0: i64, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 16 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 48 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 1 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 1 : i64
    %s6 = llvm.alloca %z6 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z7 = arith.constant 1 : i64
    %s7 = llvm.alloca %z7 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z8 = arith.constant 1 : i64
    %s8 = llvm.alloca %z8 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z9 = arith.constant 1 : i64
    %s9 = llvm.alloca %z9 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z10 = arith.constant 48 : i64
    %s10 = llvm.alloca %z10 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z11 = arith.constant 48 : i64
    %s11 = llvm.alloca %z11 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : i64, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    %rz14 = arith.constant 48 : i64
    %rs14 = llvm.alloca %rz14 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz74 = arith.constant 16 : i64
    %rs74 = llvm.alloca %rz74 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz75 = arith.constant 48 : i64
    %rs75 = llvm.alloca %rz75 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":44:8)
    %v1 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":44:16)
    %v2 = arith.cmpi slt, %v0, %v1 : i64 loc("std/fmt/decimal.lin":44:8)
    cf.cond_br %v2, ^b1, ^b2 loc("std/fmt/decimal.lin":44:5)
  ^b1:
    %v4 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/fmt/decimal.lin":45:10)
    %ba6 = llvm.mlir.addressof @linea_str1 : !llvm.ptr loc("std/fmt/decimal.lin":45:22)
    %v6 = llvm.ptrtoint %ba6 : !llvm.ptr to i64 loc("std/fmt/decimal.lin":45:22)
    %v7 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":45:22)
    llvm.store %v6, %s2 : i64, !llvm.ptr loc("std/fmt/decimal.lin":45:22)
    %v10 = arith.constant 1 : i64 loc("std/fmt/decimal.lin":45:22)
    %v11 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":45:22)
    %v12 = llvm.getelementptr %s2[%v11] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":45:22)
    llvm.store %v10, %v12 : i64, !llvm.ptr loc("std/fmt/decimal.lin":45:22)
    func.call @"lin.std.io.core.Descriptor;std.io.core;Writer.write_str"(%rs14, %v4, %s2) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/fmt/decimal.lin":45:9)
    %v15 = llvm.load %rs14 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":45:9)
    %v16 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":45:9)
    %v17 = arith.cmpi eq, %v15, %v16 : i64 loc("std/fmt/decimal.lin":45:9)
    cf.cond_br %v17, ^b4, ^b5 loc("std/fmt/decimal.lin":45:9)
  ^b2:
    cf.br ^b3 loc("std/fmt/decimal.lin":44:5)
  ^b3:
    %v33 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":44:5)
    %v34 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":47:19)
    %v35 = func.call @"lin.std.fmt;scale"(%v34) : (i64) -> i64 loc("std/fmt/decimal.lin":47:13)
    llvm.store %v35, %s4 : i64, !llvm.ptr loc("std/fmt/decimal.lin":47:5)
    %v37 = arith.constant 1 : i1 loc("std/fmt/decimal.lin":48:19)
    %sw38 = arith.extui %v37 : i1 to i8 loc("std/fmt/decimal.lin":48:5)
    llvm.store %sw38, %s5 : i8, !llvm.ptr loc("std/fmt/decimal.lin":48:5)
    cf.br ^b6 loc("std/fmt/decimal.lin":49:5)
  ^b4:
    %v28 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":45:9)
    %v29 = llvm.getelementptr %rs14[%v28] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":45:9)
    %v30 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":45:9)
    cf.br ^b3 loc("std/fmt/decimal.lin":44:5)
  ^b5:
    %v19 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":45:9)
    %v20 = llvm.getelementptr %rs14[%v19] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":45:9)
    %v21 = arith.constant 1 : i64 loc("std/fmt/decimal.lin":45:9)
    llvm.store %v21, %s3 : i64, !llvm.ptr loc("std/fmt/decimal.lin":45:9)
    %v24 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":45:9)
    %v25 = llvm.getelementptr %s3[%v24] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":45:9)
    %cl26 = arith.constant 40 : i64 loc("std/fmt/decimal.lin":45:9)
    "llvm.intr.memcpy"(%v25, %v20, %cl26) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/fmt/decimal.lin":45:9)
    %rl27 = arith.constant 48 : i64 loc("std/fmt/decimal.lin":45:9)
    "llvm.intr.memcpy"(%sret, %s3, %rl27) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/fmt/decimal.lin":45:9)
    func.return loc("std/fmt/decimal.lin":45:9)
  ^b6:
    %v40 = llvm.load %s4 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":49:11)
    %v41 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":49:15)
    %v42 = arith.cmpi sgt, %v40, %v41 : i64 loc("std/fmt/decimal.lin":49:11)
    cf.cond_br %v42, ^b7, ^b8 loc("std/fmt/decimal.lin":49:5)
  ^b7:
    %v44 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":50:21)
    %v45 = llvm.load %s4 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":50:29)
    %k1z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":50:27)
    %k1 = arith.cmpi eq, %v45, %k1z : i64 loc("std/fmt/decimal.lin":50:27)
    cf.cond_br %k1, ^t1, ^c1 loc("std/fmt/decimal.lin":50:27)
  ^t1:
    %tk1 = arith.constant 1 : i32 loc("std/fmt/decimal.lin":50:27)
    %tf1 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":50:27)
    %tl1 = arith.constant 50 : i32 loc("std/fmt/decimal.lin":50:27)
    %tc1 = arith.constant 27 : i32 loc("std/fmt/decimal.lin":50:27)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":50:27)
    llvm.unreachable loc("std/fmt/decimal.lin":50:27)
  ^c1:
    %p46 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":50:27)
    %v46 = arith.addi %v45, %p46 : i64 loc("std/fmt/decimal.lin":50:27)
    %k2ca = arith.constant -9223372036854775808 : i64 loc("std/fmt/decimal.lin":50:27)
    %k2a = arith.cmpi eq, %v44, %k2ca : i64 loc("std/fmt/decimal.lin":50:27)
    %k2cb = arith.constant -1 : i64 loc("std/fmt/decimal.lin":50:27)
    %k2b = arith.cmpi eq, %v46, %k2cb : i64 loc("std/fmt/decimal.lin":50:27)
    %k2 = arith.andi %k2a, %k2b : i1 loc("std/fmt/decimal.lin":50:27)
    cf.cond_br %k2, ^t2, ^c2 loc("std/fmt/decimal.lin":50:27)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("std/fmt/decimal.lin":50:27)
    %tf2 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":50:27)
    %tl2 = arith.constant 50 : i32 loc("std/fmt/decimal.lin":50:27)
    %tc2 = arith.constant 27 : i32 loc("std/fmt/decimal.lin":50:27)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":50:27)
    llvm.unreachable loc("std/fmt/decimal.lin":50:27)
  ^c2:
    %v47 = arith.divsi %v44, %v46 : i64 loc("std/fmt/decimal.lin":50:27)
    %p48 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":50:27)
    %v48 = arith.addi %v47, %p48 : i64 loc("std/fmt/decimal.lin":50:27)
    llvm.store %v48, %s6 : i64, !llvm.ptr loc("std/fmt/decimal.lin":50:9)
    %v50 = llvm.load %s6 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":52:17)
    %v51 = arith.constant 100 : i64 loc("std/fmt/decimal.lin":52:25)
    %k3z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":52:23)
    %k3 = arith.cmpi eq, %v51, %k3z : i64 loc("std/fmt/decimal.lin":52:23)
    cf.cond_br %k3, ^t3, ^c3 loc("std/fmt/decimal.lin":52:23)
  ^t3:
    %tk3 = arith.constant 1 : i32 loc("std/fmt/decimal.lin":52:23)
    %tf3 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":52:23)
    %tl3 = arith.constant 52 : i32 loc("std/fmt/decimal.lin":52:23)
    %tc3 = arith.constant 23 : i32 loc("std/fmt/decimal.lin":52:23)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":52:23)
    llvm.unreachable loc("std/fmt/decimal.lin":52:23)
  ^c3:
    %p52 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":52:23)
    %v52 = arith.addi %v51, %p52 : i64 loc("std/fmt/decimal.lin":52:23)
    %k4ca = arith.constant -9223372036854775808 : i64 loc("std/fmt/decimal.lin":52:23)
    %k4a = arith.cmpi eq, %v50, %k4ca : i64 loc("std/fmt/decimal.lin":52:23)
    %k4cb = arith.constant -1 : i64 loc("std/fmt/decimal.lin":52:23)
    %k4b = arith.cmpi eq, %v52, %k4cb : i64 loc("std/fmt/decimal.lin":52:23)
    %k4 = arith.andi %k4a, %k4b : i1 loc("std/fmt/decimal.lin":52:23)
    cf.cond_br %k4, ^t4, ^c4 loc("std/fmt/decimal.lin":52:23)
  ^t4:
    %tk4 = arith.constant 0 : i32 loc("std/fmt/decimal.lin":52:23)
    %tf4 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":52:23)
    %tl4 = arith.constant 52 : i32 loc("std/fmt/decimal.lin":52:23)
    %tc4 = arith.constant 23 : i32 loc("std/fmt/decimal.lin":52:23)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":52:23)
    llvm.unreachable loc("std/fmt/decimal.lin":52:23)
  ^c4:
    %v53 = arith.remsi %v50, %v52 : i64 loc("std/fmt/decimal.lin":52:23)
    %p54 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":52:23)
    %v54 = arith.addi %v53, %p54 : i64 loc("std/fmt/decimal.lin":52:23)
    llvm.store %v54, %s7 : i64, !llvm.ptr loc("std/fmt/decimal.lin":52:9)
    %v56 = llvm.load %s7 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":55:24)
    %v57 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":55:28)
    %v58 = arith.cmpi slt, %v56, %v57 : i64 loc("std/fmt/decimal.lin":55:24)
    cf.cond_br %v58, ^b9, ^b10 loc("std/fmt/decimal.lin":55:21)
  ^b8:
    %v103 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":49:5)
    %v104 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":64:5)
    llvm.store %v104, %s11 : i64, !llvm.ptr loc("std/fmt/decimal.lin":64:5)
    %v107 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":64:5)
    %v108 = llvm.getelementptr %s11[%v107] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":64:5)
    %v109 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":64:9)
    %rl110 = arith.constant 48 : i64 loc("std/fmt/decimal.lin":64:5)
    "llvm.intr.memcpy"(%sret, %s11, %rl110) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/fmt/decimal.lin":64:5)
    func.return loc("std/fmt/decimal.lin":64:5)
  ^b9:
    %v60 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":56:13)
    %v61 = llvm.load %s7 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":56:17)
    %v62 = arith.subi %v60, %v61 : i64 loc("std/fmt/decimal.lin":56:15)
    %k5a = arith.xori %v60, %v61 : i64 loc("std/fmt/decimal.lin":56:15)
    %k5b = arith.xori %v60, %v62 : i64 loc("std/fmt/decimal.lin":56:15)
    %k5c = arith.andi %k5a, %k5b : i64 loc("std/fmt/decimal.lin":56:15)
    %k5z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":56:15)
    %k5 = arith.cmpi slt, %k5c, %k5z : i64 loc("std/fmt/decimal.lin":56:15)
    cf.cond_br %k5, ^t5, ^c5 loc("std/fmt/decimal.lin":56:15)
  ^t5:
    %tk5 = arith.constant 0 : i32 loc("std/fmt/decimal.lin":56:15)
    %tf5 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":56:15)
    %tl5 = arith.constant 56 : i32 loc("std/fmt/decimal.lin":56:15)
    %tc5 = arith.constant 15 : i32 loc("std/fmt/decimal.lin":56:15)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk5, %tf5, %tl5, %tc5) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":56:15)
    llvm.unreachable loc("std/fmt/decimal.lin":56:15)
  ^c5:
    %p63 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":56:15)
    %v63 = arith.addi %v62, %p63 : i64 loc("std/fmt/decimal.lin":56:15)
    llvm.store %v63, %s9 : i64, !llvm.ptr loc("std/fmt/decimal.lin":55:21)
    cf.br ^b11 loc("std/fmt/decimal.lin":55:21)
  ^b10:
    %v66 = llvm.load %s7 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":58:13)
    llvm.store %v66, %s9 : i64, !llvm.ptr loc("std/fmt/decimal.lin":55:21)
    cf.br ^b11 loc("std/fmt/decimal.lin":55:21)
  ^b11:
    %v69 = llvm.load %s9 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":55:21)
    llvm.store %v69, %s8 : i64, !llvm.ptr loc("std/fmt/decimal.lin":55:9)
    %v71 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/fmt/decimal.lin":60:10)
    %v72 = llvm.load %s8 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":60:29)
    %lw73 = llvm.load %s5 : !llvm.ptr -> i8 loc("std/fmt/decimal.lin":60:36)
    %lz73 = arith.constant 0 : i8 loc("std/fmt/decimal.lin":60:36)
    %v73 = arith.cmpi ne, %lw73, %lz73 : i8 loc("std/fmt/decimal.lin":60:36)
    func.call @"lin.std.fmt;digits"(%rs74, %v72, %v73) : (!llvm.ptr, i64, i1) -> () loc("std/fmt/decimal.lin":60:22)
    func.call @"lin.std.io.core.Descriptor;std.io.core;Writer.write_str"(%rs75, %v71, %rs74) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/fmt/decimal.lin":60:9)
    %v76 = llvm.load %rs75 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":60:9)
    %v77 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":60:9)
    %v78 = arith.cmpi eq, %v76, %v77 : i64 loc("std/fmt/decimal.lin":60:9)
    cf.cond_br %v78, ^b12, ^b13 loc("std/fmt/decimal.lin":60:9)
  ^b12:
    %v89 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":60:9)
    %v90 = llvm.getelementptr %rs75[%v89] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":60:9)
    %v91 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":60:9)
    %v92 = arith.constant 0 : i1 loc("std/fmt/decimal.lin":61:19)
    %sw93 = arith.extui %v92 : i1 to i8 loc("std/fmt/decimal.lin":61:9)
    llvm.store %sw93, %s5 : i8, !llvm.ptr loc("std/fmt/decimal.lin":61:9)
    %v94 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":61:9)
    %v95 = llvm.load %s4 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":62:13)
    %v96 = arith.constant 100 : i64 loc("std/fmt/decimal.lin":62:17)
    %k6z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":62:15)
    %k6 = arith.cmpi eq, %v96, %k6z : i64 loc("std/fmt/decimal.lin":62:15)
    cf.cond_br %k6, ^t6, ^c6 loc("std/fmt/decimal.lin":62:15)
  ^t6:
    %tk6 = arith.constant 1 : i32 loc("std/fmt/decimal.lin":62:15)
    %tf6 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":62:15)
    %tl6 = arith.constant 62 : i32 loc("std/fmt/decimal.lin":62:15)
    %tc6 = arith.constant 15 : i32 loc("std/fmt/decimal.lin":62:15)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk6, %tf6, %tl6, %tc6) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":62:15)
    llvm.unreachable loc("std/fmt/decimal.lin":62:15)
  ^c6:
    %p97 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":62:15)
    %v97 = arith.addi %v96, %p97 : i64 loc("std/fmt/decimal.lin":62:15)
    %k7ca = arith.constant -9223372036854775808 : i64 loc("std/fmt/decimal.lin":62:15)
    %k7a = arith.cmpi eq, %v95, %k7ca : i64 loc("std/fmt/decimal.lin":62:15)
    %k7cb = arith.constant -1 : i64 loc("std/fmt/decimal.lin":62:15)
    %k7b = arith.cmpi eq, %v97, %k7cb : i64 loc("std/fmt/decimal.lin":62:15)
    %k7 = arith.andi %k7a, %k7b : i1 loc("std/fmt/decimal.lin":62:15)
    cf.cond_br %k7, ^t7, ^c7 loc("std/fmt/decimal.lin":62:15)
  ^t7:
    %tk7 = arith.constant 0 : i32 loc("std/fmt/decimal.lin":62:15)
    %tf7 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":62:15)
    %tl7 = arith.constant 62 : i32 loc("std/fmt/decimal.lin":62:15)
    %tc7 = arith.constant 15 : i32 loc("std/fmt/decimal.lin":62:15)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk7, %tf7, %tl7, %tc7) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":62:15)
    llvm.unreachable loc("std/fmt/decimal.lin":62:15)
  ^c7:
    %v98 = arith.divsi %v95, %v97 : i64 loc("std/fmt/decimal.lin":62:15)
    %p99 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":62:15)
    %v99 = arith.addi %v98, %p99 : i64 loc("std/fmt/decimal.lin":62:15)
    llvm.store %v99, %s4 : i64, !llvm.ptr loc("std/fmt/decimal.lin":62:9)
    %v101 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":62:9)
    cf.br ^b6 loc("std/fmt/decimal.lin":49:5)
  ^b13:
    %v80 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":60:9)
    %v81 = llvm.getelementptr %rs75[%v80] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":60:9)
    %v82 = arith.constant 1 : i64 loc("std/fmt/decimal.lin":60:9)
    llvm.store %v82, %s10 : i64, !llvm.ptr loc("std/fmt/decimal.lin":60:9)
    %v85 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":60:9)
    %v86 = llvm.getelementptr %s10[%v85] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":60:9)
    %cl87 = arith.constant 40 : i64 loc("std/fmt/decimal.lin":60:9)
    "llvm.intr.memcpy"(%v86, %v81, %cl87) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/fmt/decimal.lin":60:9)
    %rl88 = arith.constant 48 : i64 loc("std/fmt/decimal.lin":60:9)
    "llvm.intr.memcpy"(%sret, %s10, %rl88) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/fmt/decimal.lin":60:9)
    func.return loc("std/fmt/decimal.lin":60:9)
  }
  func.func private @"lin.std.fmt;format_unsigned[std.io.core.Descriptor]"(%sret: !llvm.ptr, %a0: i64, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 1 : i64
    %s5 = llvm.alloca %z5 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 48 : i64
    %s6 = llvm.alloca %z6 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z7 = arith.constant 48 : i64
    %s7 = llvm.alloca %z7 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : i64, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    %rz26 = arith.constant 16 : i64
    %rs26 = llvm.alloca %rz26 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz27 = arith.constant 48 : i64
    %rs27 = llvm.alloca %rz27 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":69:28)
    %v1 = func.call @"lin.std.fmt;scale_unsigned"(%v0) : (i64) -> i64 loc("std/fmt/decimal.lin":69:13)
    llvm.store %v1, %s2 : i64, !llvm.ptr loc("std/fmt/decimal.lin":69:5)
    %v3 = arith.constant 1 : i1 loc("std/fmt/decimal.lin":70:19)
    %sw4 = arith.extui %v3 : i1 to i8 loc("std/fmt/decimal.lin":70:5)
    llvm.store %sw4, %s3 : i8, !llvm.ptr loc("std/fmt/decimal.lin":70:5)
    cf.br ^b1 loc("std/fmt/decimal.lin":71:5)
  ^b1:
    %v6 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":71:11)
    %v7 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":71:15)
    %v8 = arith.cmpi ugt, %v6, %v7 : i64 loc("std/fmt/decimal.lin":71:11)
    cf.cond_br %v8, ^b2, ^b3 loc("std/fmt/decimal.lin":71:5)
  ^b2:
    %v10 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":72:21)
    %v11 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":72:29)
    %k1z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":72:27)
    %k1 = arith.cmpi eq, %v11, %k1z : i64 loc("std/fmt/decimal.lin":72:27)
    cf.cond_br %k1, ^t1, ^c1 loc("std/fmt/decimal.lin":72:27)
  ^t1:
    %tk1 = arith.constant 1 : i32 loc("std/fmt/decimal.lin":72:27)
    %tf1 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":72:27)
    %tl1 = arith.constant 72 : i32 loc("std/fmt/decimal.lin":72:27)
    %tc1 = arith.constant 27 : i32 loc("std/fmt/decimal.lin":72:27)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":72:27)
    llvm.unreachable loc("std/fmt/decimal.lin":72:27)
  ^c1:
    %p12 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":72:27)
    %v12 = arith.addi %v11, %p12 : i64 loc("std/fmt/decimal.lin":72:27)
    %v13 = arith.divui %v10, %v12 : i64 loc("std/fmt/decimal.lin":72:27)
    %p14 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":72:27)
    %v14 = arith.addi %v13, %p14 : i64 loc("std/fmt/decimal.lin":72:27)
    llvm.store %v14, %s4 : i64, !llvm.ptr loc("std/fmt/decimal.lin":72:9)
    %v16 = llvm.load %s4 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":74:17)
    %v17 = arith.constant 100 : i64 loc("std/fmt/decimal.lin":74:25)
    %k2z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":74:23)
    %k2 = arith.cmpi eq, %v17, %k2z : i64 loc("std/fmt/decimal.lin":74:23)
    cf.cond_br %k2, ^t2, ^c2 loc("std/fmt/decimal.lin":74:23)
  ^t2:
    %tk2 = arith.constant 1 : i32 loc("std/fmt/decimal.lin":74:23)
    %tf2 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":74:23)
    %tl2 = arith.constant 74 : i32 loc("std/fmt/decimal.lin":74:23)
    %tc2 = arith.constant 23 : i32 loc("std/fmt/decimal.lin":74:23)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":74:23)
    llvm.unreachable loc("std/fmt/decimal.lin":74:23)
  ^c2:
    %p18 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":74:23)
    %v18 = arith.addi %v17, %p18 : i64 loc("std/fmt/decimal.lin":74:23)
    %v19 = arith.remui %v16, %v18 : i64 loc("std/fmt/decimal.lin":74:23)
    %p20 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":74:23)
    %v20 = arith.addi %v19, %p20 : i64 loc("std/fmt/decimal.lin":74:23)
    llvm.store %v20, %s5 : i64, !llvm.ptr loc("std/fmt/decimal.lin":74:9)
    %v22 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/fmt/decimal.lin":75:10)
    %v23 = llvm.load %s5 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":75:35)
    %k3z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":75:29)
    %k3 = arith.cmpi slt, %v23, %k3z : i64 loc("std/fmt/decimal.lin":75:29)
    cf.cond_br %k3, ^t3, ^c3 loc("std/fmt/decimal.lin":75:29)
  ^t3:
    %tk3 = arith.constant 2 : i32 loc("std/fmt/decimal.lin":75:29)
    %tf3 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":75:29)
    %tl3 = arith.constant 75 : i32 loc("std/fmt/decimal.lin":75:29)
    %tc3 = arith.constant 29 : i32 loc("std/fmt/decimal.lin":75:29)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":75:29)
    llvm.unreachable loc("std/fmt/decimal.lin":75:29)
  ^c3:
    %p24 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":75:29)
    %v24 = arith.addi %v23, %p24 : i64 loc("std/fmt/decimal.lin":75:29)
    %lw25 = llvm.load %s3 : !llvm.ptr -> i8 loc("std/fmt/decimal.lin":75:39)
    %lz25 = arith.constant 0 : i8 loc("std/fmt/decimal.lin":75:39)
    %v25 = arith.cmpi ne, %lw25, %lz25 : i8 loc("std/fmt/decimal.lin":75:39)
    func.call @"lin.std.fmt;digits"(%rs26, %v24, %v25) : (!llvm.ptr, i64, i1) -> () loc("std/fmt/decimal.lin":75:22)
    func.call @"lin.std.io.core.Descriptor;std.io.core;Writer.write_str"(%rs27, %v22, %rs26) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/fmt/decimal.lin":75:9)
    %v28 = llvm.load %rs27 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":75:9)
    %v29 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":75:9)
    %v30 = arith.cmpi eq, %v28, %v29 : i64 loc("std/fmt/decimal.lin":75:9)
    cf.cond_br %v30, ^b4, ^b5 loc("std/fmt/decimal.lin":75:9)
  ^b3:
    %v55 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":71:5)
    %v56 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":79:5)
    llvm.store %v56, %s7 : i64, !llvm.ptr loc("std/fmt/decimal.lin":79:5)
    %v59 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":79:5)
    %v60 = llvm.getelementptr %s7[%v59] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":79:5)
    %v61 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":79:9)
    %rl62 = arith.constant 48 : i64 loc("std/fmt/decimal.lin":79:5)
    "llvm.intr.memcpy"(%sret, %s7, %rl62) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/fmt/decimal.lin":79:5)
    func.return loc("std/fmt/decimal.lin":79:5)
  ^b4:
    %v41 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":75:9)
    %v42 = llvm.getelementptr %rs27[%v41] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":75:9)
    %v43 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":75:9)
    %v44 = arith.constant 0 : i1 loc("std/fmt/decimal.lin":76:19)
    %sw45 = arith.extui %v44 : i1 to i8 loc("std/fmt/decimal.lin":76:9)
    llvm.store %sw45, %s3 : i8, !llvm.ptr loc("std/fmt/decimal.lin":76:9)
    %v46 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":76:9)
    %v47 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":77:13)
    %v48 = arith.constant 100 : i64 loc("std/fmt/decimal.lin":77:17)
    %k4z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":77:15)
    %k4 = arith.cmpi eq, %v48, %k4z : i64 loc("std/fmt/decimal.lin":77:15)
    cf.cond_br %k4, ^t4, ^c4 loc("std/fmt/decimal.lin":77:15)
  ^t4:
    %tk4 = arith.constant 1 : i32 loc("std/fmt/decimal.lin":77:15)
    %tf4 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":77:15)
    %tl4 = arith.constant 77 : i32 loc("std/fmt/decimal.lin":77:15)
    %tc4 = arith.constant 15 : i32 loc("std/fmt/decimal.lin":77:15)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":77:15)
    llvm.unreachable loc("std/fmt/decimal.lin":77:15)
  ^c4:
    %p49 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":77:15)
    %v49 = arith.addi %v48, %p49 : i64 loc("std/fmt/decimal.lin":77:15)
    %v50 = arith.divui %v47, %v49 : i64 loc("std/fmt/decimal.lin":77:15)
    %p51 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":77:15)
    %v51 = arith.addi %v50, %p51 : i64 loc("std/fmt/decimal.lin":77:15)
    llvm.store %v51, %s2 : i64, !llvm.ptr loc("std/fmt/decimal.lin":77:9)
    %v53 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":77:9)
    cf.br ^b1 loc("std/fmt/decimal.lin":71:5)
  ^b5:
    %v32 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":75:9)
    %v33 = llvm.getelementptr %rs27[%v32] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":75:9)
    %v34 = arith.constant 1 : i64 loc("std/fmt/decimal.lin":75:9)
    llvm.store %v34, %s6 : i64, !llvm.ptr loc("std/fmt/decimal.lin":75:9)
    %v37 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":75:9)
    %v38 = llvm.getelementptr %s6[%v37] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":75:9)
    %cl39 = arith.constant 40 : i64 loc("std/fmt/decimal.lin":75:9)
    "llvm.intr.memcpy"(%v38, %v33, %cl39) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/fmt/decimal.lin":75:9)
    %rl40 = arith.constant 48 : i64 loc("std/fmt/decimal.lin":75:9)
    "llvm.intr.memcpy"(%sret, %s6, %rl40) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/fmt/decimal.lin":75:9)
    func.return loc("std/fmt/decimal.lin":75:9)
  }
  func.func private @"lin.std.text;Str.as_bytes"(%sret: !llvm.ptr, %a0: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 16 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/text/str.lin":115:14)
    %v1 = arith.constant 0 : i64 loc("std/text/str.lin":115:14)
    %cl4 = arith.constant 16 : i64 loc("std/text/str.lin":115:9)
    "llvm.intr.memcpy"(%s1, %v0, %cl4) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/text/str.lin":115:9)
    %rl6 = arith.constant 16 : i64 loc("std/text/str.lin":115:9)
    "llvm.intr.memcpy"(%sret, %s1, %rl6) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/text/str.lin":115:9)
    func.return loc("std/text/str.lin":115:9)
  }
  func.func private @"lin.std.io.core;write_all[std.io.core.Descriptor]"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 16 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 24 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 1 : i64
    %s6 = llvm.alloca %z6 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z7 = arith.constant 72 : i64
    %s7 = llvm.alloca %z7 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z8 = arith.constant 72 : i64
    %s8 = llvm.alloca %z8 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z9 = arith.constant 1 : i64
    %s9 = llvm.alloca %z9 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z10 = arith.constant 48 : i64
    %s10 = llvm.alloca %z10 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z11 = arith.constant 1 : i64
    %s11 = llvm.alloca %z11 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z12 = arith.constant 72 : i64
    %s12 = llvm.alloca %z12 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z13 = arith.constant 72 : i64
    %s13 = llvm.alloca %z13 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z14 = arith.constant 72 : i64
    %s14 = llvm.alloca %z14 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    %rz18 = arith.constant 24 : i64
    %rs18 = llvm.alloca %rz18 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz36 = arith.constant 16 : i64
    %rs36 = llvm.alloca %rz36 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz40 = arith.constant 72 : i64
    %rs40 = llvm.alloca %rz40 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":84:27)
    llvm.store %v0, %s2 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":84:5)
    cf.br ^b1 loc("std/io/core/byte_writer.lin":85:5)
  ^b1:
    %v3 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":85:11)
    %v4 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/byte_writer.lin":85:21)
    %v5 = func.call @"lin.std.mem;Slice[UInt8].length"(%v4) : (!llvm.ptr) -> i64 loc("std/io/core/byte_writer.lin":85:21)
    %v6 = arith.cmpi ult, %v3, %v5 : i64 loc("std/io/core/byte_writer.lin":85:11)
    cf.cond_br %v6, ^b2, ^b3 loc("std/io/core/byte_writer.lin":85:5)
  ^b2:
    %v8 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/byte_writer.lin":86:25)
    %v9 = func.call @"lin.std.mem;Slice[UInt8].length"(%v8) : (!llvm.ptr) -> i64 loc("std/io/core/byte_writer.lin":86:25)
    %v10 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":86:42)
    %v11 = arith.subi %v9, %v10 : i64 loc("std/io/core/byte_writer.lin":86:40)
    %k1 = arith.cmpi ult, %v9, %v10 : i64 loc("std/io/core/byte_writer.lin":86:40)
    cf.cond_br %k1, ^t1, ^c1 loc("std/io/core/byte_writer.lin":86:40)
  ^t1:
    %tk1 = arith.constant 0 : i32 loc("std/io/core/byte_writer.lin":86:40)
    %tf1 = llvm.mlir.addressof @linea_file5 : !llvm.ptr loc("std/io/core/byte_writer.lin":86:40)
    %tl1 = arith.constant 86 : i32 loc("std/io/core/byte_writer.lin":86:40)
    %tc1 = arith.constant 40 : i32 loc("std/io/core/byte_writer.lin":86:40)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/byte_writer.lin":86:40)
    llvm.unreachable loc("std/io/core/byte_writer.lin":86:40)
  ^c1:
    %p12 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":86:40)
    %v12 = arith.addi %v11, %p12 : i64 loc("std/io/core/byte_writer.lin":86:40)
    llvm.store %v12, %s3 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":86:9)
    %v15 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/byte_writer.lin":87:20)
    %v16 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":87:41)
    %v17 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":87:57)
    func.call @"lin.std.mem;Slice[UInt8].subspan"(%rs18, %v15, %v16, %v17) : (!llvm.ptr, !llvm.ptr, i64, i64) -> () loc("std/io/core/byte_writer.lin":87:20)
    %sf20 = llvm.mlir.addressof @linea_file5 : !llvm.ptr loc("std/io/core/byte_writer.lin":87:68)
    %v20 = llvm.ptrtoint %sf20 : !llvm.ptr to i64 loc("std/io/core/byte_writer.lin":87:68)
    %v21 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":87:68)
    llvm.store %v20, %s5 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":87:68)
    %sf24 = arith.constant 27 : i32 loc("std/io/core/byte_writer.lin":87:68)
    %v24 = arith.extui %sf24 : i32 to i64 loc("std/io/core/byte_writer.lin":87:68)
    %v25 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":87:68)
    %v26 = llvm.getelementptr %s5[%v25] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":87:68)
    llvm.store %v24, %v26 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":87:68)
    %sl28 = arith.constant 87 : i32 loc("std/io/core/byte_writer.lin":87:68)
    %v28 = arith.extui %sl28 : i32 to i64 loc("std/io/core/byte_writer.lin":87:68)
    %v29 = arith.constant 16 : i64 loc("std/io/core/byte_writer.lin":87:68)
    %v30 = llvm.getelementptr %s5[%v29] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":87:68)
    %iw31 = arith.trunci %v28 : i64 to i32 loc("std/io/core/byte_writer.lin":87:68)
    llvm.store %iw31, %v30 : i32, !llvm.ptr loc("std/io/core/byte_writer.lin":87:68)
    %sc32 = arith.constant 68 : i32 loc("std/io/core/byte_writer.lin":87:68)
    %v32 = arith.extui %sc32 : i32 to i64 loc("std/io/core/byte_writer.lin":87:68)
    %v33 = arith.constant 20 : i64 loc("std/io/core/byte_writer.lin":87:68)
    %v34 = llvm.getelementptr %s5[%v33] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":87:68)
    %iw35 = arith.trunci %v32 : i64 to i32 loc("std/io/core/byte_writer.lin":87:68)
    llvm.store %iw35, %v34 : i32, !llvm.ptr loc("std/io/core/byte_writer.lin":87:68)
    func.call @"lin.std.option;Option[std.mem.Slice[UInt8]].unwrap"(%rs36, %rs18, %s5) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/byte_writer.lin":87:20)
    %cl37 = arith.constant 16 : i64 loc("std/io/core/byte_writer.lin":87:9)
    "llvm.intr.memcpy"(%s4, %rs36, %cl37) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/byte_writer.lin":87:9)
    %v38 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/byte_writer.lin":88:16)
    func.call @"lin.std.io.core.Descriptor;std.io.core;ByteWriter.write_some"(%rs40, %v38, %s4) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/byte_writer.lin":88:15)
    %v41 = llvm.load %rs40 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":88:9)
    %v42 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":88:9)
    %v43 = arith.cmpi eq, %v41, %v42 : i64 loc("std/io/core/byte_writer.lin":88:9)
    cf.cond_br %v43, ^b6, ^b5 loc("std/io/core/byte_writer.lin":88:9)
  ^b3:
    %v180 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":85:5)
    %v181 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":106:5)
    llvm.store %v181, %s14 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":106:5)
    %v184 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":106:5)
    %v185 = llvm.getelementptr %s14[%v184] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":106:5)
    %v186 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":106:9)
    llvm.store %v186, %v185 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":106:5)
    %rl188 = arith.constant 72 : i64 loc("std/io/core/byte_writer.lin":106:5)
    "llvm.intr.memcpy"(%sret, %s14, %rl188) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/byte_writer.lin":106:5)
    func.return loc("std/io/core/byte_writer.lin":106:5)
  ^b4:
    %v178 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":88:9)
    cf.br ^b1 loc("std/io/core/byte_writer.lin":85:5)
  ^b5:
    %v108 = llvm.load %rs40 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":88:9)
    %v109 = arith.constant 1 : i64 loc("std/io/core/byte_writer.lin":88:9)
    %v110 = arith.cmpi eq, %v108, %v109 : i64 loc("std/io/core/byte_writer.lin":88:9)
    cf.cond_br %v110, ^b16, ^b15 loc("std/io/core/byte_writer.lin":88:9)
  ^b6:
    %v45 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":88:9)
    %v46 = llvm.getelementptr %rs40[%v45] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":88:9)
    %v47 = llvm.load %v46 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":88:9)
    llvm.store %v47, %s6 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":88:9)
    %v49 = llvm.load %s6 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":90:20)
    %v50 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":90:29)
    %v51 = arith.cmpi eq, %v49, %v50 : i64 loc("std/io/core/byte_writer.lin":90:20)
    cf.cond_br %v51, ^b7, ^b8 loc("std/io/core/byte_writer.lin":90:17)
  ^b7:
    %v53 = arith.constant 1 : i64 loc("std/io/core/byte_writer.lin":91:28)
    llvm.store %v53, %s7 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":91:28)
    %v56 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":91:28)
    %v57 = llvm.getelementptr %s7[%v56] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":91:28)
    %v58 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":91:33)
    %v60 = arith.constant 1 : i64 loc("std/io/core/byte_writer.lin":91:43)
    llvm.store %v60, %v57 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":91:33)
    %v62 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":91:33)
    %v63 = llvm.getelementptr %v57[%v62] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":91:33)
    %v64 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":91:65)
    llvm.store %v64, %v63 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":91:65)
    %v66 = arith.constant 56 : i64 loc("std/io/core/byte_writer.lin":91:33)
    %v67 = llvm.getelementptr %v57[%v66] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":91:33)
    %v68 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":91:82)
    llvm.store %v68, %v67 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":91:33)
    %rl70 = arith.constant 72 : i64 loc("std/io/core/byte_writer.lin":91:21)
    "llvm.intr.memcpy"(%sret, %s7, %rl70) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/byte_writer.lin":91:21)
    func.return loc("std/io/core/byte_writer.lin":91:21)
  ^b8:
    cf.br ^b9 loc("std/io/core/byte_writer.lin":90:17)
  ^b9:
    %v74 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":90:17)
    %v75 = llvm.load %s6 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":93:20)
    %v76 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":93:28)
    %v77 = arith.cmpi ugt, %v75, %v76 : i64 loc("std/io/core/byte_writer.lin":93:20)
    cf.cond_br %v77, ^b11, ^b12 loc("std/io/core/byte_writer.lin":93:17)
  ^b11:
    %v79 = arith.constant 1 : i64 loc("std/io/core/byte_writer.lin":94:28)
    llvm.store %v79, %s8 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":94:28)
    %v82 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":94:28)
    %v83 = llvm.getelementptr %s8[%v82] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":94:28)
    %v84 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":94:33)
    %v86 = arith.constant 2 : i64 loc("std/io/core/byte_writer.lin":94:43)
    llvm.store %v86, %v83 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":94:33)
    %v88 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":94:33)
    %v89 = llvm.getelementptr %v83[%v88] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":94:33)
    %v90 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":94:70)
    llvm.store %v90, %v89 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":94:70)
    %v92 = arith.constant 56 : i64 loc("std/io/core/byte_writer.lin":94:33)
    %v93 = llvm.getelementptr %v83[%v92] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":94:33)
    %v94 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":94:87)
    llvm.store %v94, %v93 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":94:33)
    %rl96 = arith.constant 72 : i64 loc("std/io/core/byte_writer.lin":94:21)
    "llvm.intr.memcpy"(%sret, %s8, %rl96) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/byte_writer.lin":94:21)
    func.return loc("std/io/core/byte_writer.lin":94:21)
  ^b12:
    cf.br ^b13 loc("std/io/core/byte_writer.lin":93:17)
  ^b13:
    %v100 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":93:17)
    %v101 = llvm.load %s6 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":96:28)
    %v102 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":96:17)
    %v103 = arith.addi %v102, %v101 : i64 loc("std/io/core/byte_writer.lin":96:25)
    %k2 = arith.cmpi ult, %v103, %v102 : i64 loc("std/io/core/byte_writer.lin":96:25)
    cf.cond_br %k2, ^t2, ^c2 loc("std/io/core/byte_writer.lin":96:25)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("std/io/core/byte_writer.lin":96:25)
    %tf2 = llvm.mlir.addressof @linea_file5 : !llvm.ptr loc("std/io/core/byte_writer.lin":96:25)
    %tl2 = arith.constant 96 : i32 loc("std/io/core/byte_writer.lin":96:25)
    %tc2 = arith.constant 25 : i32 loc("std/io/core/byte_writer.lin":96:25)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/byte_writer.lin":96:25)
    llvm.unreachable loc("std/io/core/byte_writer.lin":96:25)
  ^c2:
    %p104 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":96:25)
    %v104 = arith.addi %v103, %p104 : i64 loc("std/io/core/byte_writer.lin":96:25)
    llvm.store %v104, %s2 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":96:17)
    %v106 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":96:17)
    cf.br ^b4 loc("std/io/core/byte_writer.lin":88:9)
  ^b15:
    %tk3 = arith.constant 3 : i32 loc("std/io/core/byte_writer.lin":88:9)
    %tf3 = llvm.mlir.addressof @linea_file5 : !llvm.ptr loc("std/io/core/byte_writer.lin":88:9)
    %tl3 = arith.constant 88 : i32 loc("std/io/core/byte_writer.lin":88:9)
    %tc3 = arith.constant 9 : i32 loc("std/io/core/byte_writer.lin":88:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/byte_writer.lin":88:9)
    llvm.unreachable loc("std/io/core/byte_writer.lin":88:9)
  ^b16:
    %v112 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":88:9)
    %v113 = llvm.getelementptr %rs40[%v112] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":88:9)
    %v114 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":88:9)
    %v115 = llvm.getelementptr %rs40[%v114] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":88:9)
    %v116 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":88:9)
    %v118 = llvm.load %v115 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":88:9)
    llvm.store %v118, %s9 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":88:9)
    %v120 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":88:9)
    %v121 = llvm.getelementptr %v115[%v120] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":88:9)
    %cl123 = arith.constant 48 : i64 loc("std/io/core/byte_writer.lin":88:9)
    "llvm.intr.memcpy"(%s10, %v121, %cl123) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/byte_writer.lin":88:9)
    %v124 = arith.constant 56 : i64 loc("std/io/core/byte_writer.lin":88:9)
    %v125 = llvm.getelementptr %v115[%v124] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":88:9)
    %v126 = llvm.load %v125 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":88:9)
    llvm.store %v126, %s11 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":88:9)
    %v128 = llvm.load %s11 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":99:20)
    %v129 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":99:28)
    %v130 = arith.cmpi ugt, %v128, %v129 : i64 loc("std/io/core/byte_writer.lin":99:20)
    cf.cond_br %v130, ^b17, ^b18 loc("std/io/core/byte_writer.lin":99:17)
  ^b17:
    %v132 = arith.constant 1 : i64 loc("std/io/core/byte_writer.lin":100:28)
    llvm.store %v132, %s12 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":100:28)
    %v135 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":100:28)
    %v136 = llvm.getelementptr %s12[%v135] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":100:28)
    %v137 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":100:33)
    %v139 = arith.constant 2 : i64 loc("std/io/core/byte_writer.lin":100:43)
    llvm.store %v139, %v136 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":100:33)
    %v141 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":100:33)
    %v142 = llvm.getelementptr %v136[%v141] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":100:33)
    %cl144 = arith.constant 48 : i64 loc("std/io/core/byte_writer.lin":100:33)
    "llvm.intr.memcpy"(%v142, %s10, %cl144) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/byte_writer.lin":100:33)
    %v145 = arith.constant 56 : i64 loc("std/io/core/byte_writer.lin":100:33)
    %v146 = llvm.getelementptr %v136[%v145] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":100:33)
    %v147 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":100:88)
    llvm.store %v147, %v146 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":100:33)
    %rl149 = arith.constant 72 : i64 loc("std/io/core/byte_writer.lin":100:21)
    "llvm.intr.memcpy"(%sret, %s12, %rl149) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/byte_writer.lin":100:21)
    func.return loc("std/io/core/byte_writer.lin":100:21)
  ^b18:
    cf.br ^b19 loc("std/io/core/byte_writer.lin":99:17)
  ^b19:
    %v153 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":99:17)
    %v154 = arith.constant 1 : i64 loc("std/io/core/byte_writer.lin":102:24)
    llvm.store %v154, %s13 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":102:24)
    %v157 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":102:24)
    %v158 = llvm.getelementptr %s13[%v157] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":102:24)
    %v159 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":102:29)
    %v161 = llvm.load %s9 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":102:39)
    llvm.store %v161, %v158 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":102:29)
    %v163 = arith.constant 8 : i64 loc("std/io/core/byte_writer.lin":102:29)
    %v164 = llvm.getelementptr %v158[%v163] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":102:29)
    %cl166 = arith.constant 48 : i64 loc("std/io/core/byte_writer.lin":102:29)
    "llvm.intr.memcpy"(%v164, %s10, %cl166) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/byte_writer.lin":102:29)
    %v167 = arith.constant 56 : i64 loc("std/io/core/byte_writer.lin":102:29)
    %v168 = llvm.getelementptr %v158[%v167] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/byte_writer.lin":102:29)
    %v169 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":102:72)
    %v170 = llvm.load %s11 : !llvm.ptr -> i64 loc("std/io/core/byte_writer.lin":102:82)
    %v171 = arith.addi %v169, %v170 : i64 loc("std/io/core/byte_writer.lin":102:80)
    %k4 = arith.cmpi ult, %v171, %v169 : i64 loc("std/io/core/byte_writer.lin":102:80)
    cf.cond_br %k4, ^t4, ^c4 loc("std/io/core/byte_writer.lin":102:80)
  ^t4:
    %tk4 = arith.constant 0 : i32 loc("std/io/core/byte_writer.lin":102:80)
    %tf4 = llvm.mlir.addressof @linea_file5 : !llvm.ptr loc("std/io/core/byte_writer.lin":102:80)
    %tl4 = arith.constant 102 : i32 loc("std/io/core/byte_writer.lin":102:80)
    %tc4 = arith.constant 80 : i32 loc("std/io/core/byte_writer.lin":102:80)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/byte_writer.lin":102:80)
    llvm.unreachable loc("std/io/core/byte_writer.lin":102:80)
  ^c4:
    %p172 = arith.constant 0 : i64 loc("std/io/core/byte_writer.lin":102:80)
    %v172 = arith.addi %v171, %p172 : i64 loc("std/io/core/byte_writer.lin":102:80)
    llvm.store %v172, %v168 : i64, !llvm.ptr loc("std/io/core/byte_writer.lin":102:29)
    %rl174 = arith.constant 72 : i64 loc("std/io/core/byte_writer.lin":102:17)
    "llvm.intr.memcpy"(%sret, %s13, %rl174) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/byte_writer.lin":102:17)
    func.return loc("std/io/core/byte_writer.lin":102:17)
  }
  func.func private @"lin.std.io.core.IoError;std.convert;From[std.io.core.WriteFailure[std.io.core.IoError]].from"(%sret: !llvm.ptr, %a0: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 64 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 48 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 40 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 40 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 40 : i64
    %s6 = llvm.alloca %z6 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 64 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    cf.br ^b0
  ^b0:
    %v1 = arith.constant 0 : i64 loc("std/io/core/error.lin":112:25)
    %v3 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/io/core/error.lin":112:25)
    llvm.store %v3, %s1 : i64, !llvm.ptr loc("std/io/core/error.lin":112:25)
    %v5 = arith.constant 8 : i64 loc("std/io/core/error.lin":112:25)
    %v6 = llvm.getelementptr %s0[%v5] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":112:25)
    %cl8 = arith.constant 48 : i64 loc("std/io/core/error.lin":112:25)
    "llvm.intr.memcpy"(%s2, %v6, %cl8) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":112:25)
    %v9 = arith.constant 56 : i64 loc("std/io/core/error.lin":112:25)
    %v10 = llvm.getelementptr %s0[%v9] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":112:25)
    %v11 = llvm.load %v10 : !llvm.ptr -> i64 loc("std/io/core/error.lin":112:25)
    llvm.store %v11, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":112:25)
    %v15 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/io/core/error.lin":113:30)
    %v16 = arith.constant 1 : i64 loc("std/io/core/error.lin":113:30)
    %v17 = arith.cmpi eq, %v15, %v16 : i64 loc("std/io/core/error.lin":113:30)
    cf.cond_br %v17, ^b3, ^b2 loc("std/io/core/error.lin":113:30)
  ^b1:
    %cl51 = arith.constant 40 : i64 loc("std/io/core/error.lin":113:9)
    "llvm.intr.memcpy"(%s4, %s5, %cl51) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":113:9)
    %v52 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/io/core/error.lin":117:26)
    %v54 = arith.constant 32 : i64 loc("std/io/core/error.lin":117:9)
    %v55 = llvm.getelementptr %s4[%v54] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":117:9)
    llvm.store %v52, %v55 : i64, !llvm.ptr loc("std/io/core/error.lin":117:9)
    %v57 = arith.constant 0 : i64 loc("std/io/core/error.lin":117:9)
    %v58 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/io/core/error.lin":118:15)
    %v59 = arith.constant 0 : i64 loc("std/io/core/error.lin":118:9)
    %v60 = arith.cmpi eq, %v58, %v59 : i64 loc("std/io/core/error.lin":118:9)
    cf.cond_br %v60, ^b8, ^b7 loc("std/io/core/error.lin":118:9)
  ^b2:
    %v27 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/io/core/error.lin":113:30)
    %v28 = arith.constant 0 : i64 loc("std/io/core/error.lin":113:30)
    %v29 = arith.cmpi eq, %v27, %v28 : i64 loc("std/io/core/error.lin":113:30)
    cf.cond_br %v29, ^b5, ^b4 loc("std/io/core/error.lin":113:30)
  ^b3:
    %v19 = arith.constant 8 : i64 loc("std/io/core/error.lin":113:30)
    %v20 = llvm.getelementptr %s2[%v19] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":113:30)
    %cl22 = arith.constant 40 : i64 loc("std/io/core/error.lin":113:30)
    "llvm.intr.memcpy"(%s6, %v20, %cl22) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":113:30)
    %cl25 = arith.constant 40 : i64 loc("std/io/core/error.lin":113:30)
    "llvm.intr.memcpy"(%s5, %s6, %cl25) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":113:30)
    cf.br ^b1 loc("std/io/core/error.lin":113:30)
  ^b4:
    %tk1 = arith.constant 3 : i32 loc("std/io/core/error.lin":113:30)
    %tf1 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/io/core/error.lin":113:30)
    %tl1 = arith.constant 113 : i32 loc("std/io/core/error.lin":113:30)
    %tc1 = arith.constant 30 : i32 loc("std/io/core/error.lin":113:30)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/error.lin":113:30)
    llvm.unreachable loc("std/io/core/error.lin":113:30)
  ^b5:
    %v32 = arith.constant 0 : i64 loc("std/io/core/error.lin":115:21)
    %v34 = arith.constant 1 : i64 loc("std/io/core/error.lin":115:36)
    llvm.store %v34, %s5 : i64, !llvm.ptr loc("std/io/core/error.lin":115:21)
    %v36 = arith.constant 8 : i64 loc("std/io/core/error.lin":115:21)
    %v37 = llvm.getelementptr %s5[%v36] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":115:21)
    %v38 = arith.constant 0 : i64 loc("std/io/core/error.lin":115:55)
    llvm.store %v38, %v37 : i64, !llvm.ptr loc("std/io/core/error.lin":115:21)
    %v40 = arith.constant 16 : i64 loc("std/io/core/error.lin":115:21)
    %v41 = llvm.getelementptr %s5[%v40] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":115:21)
    %v42 = arith.constant 0 : i64 loc("std/io/core/error.lin":115:70)
    llvm.store %v42, %v41 : i64, !llvm.ptr loc("std/io/core/error.lin":115:70)
    %v44 = arith.constant 32 : i64 loc("std/io/core/error.lin":115:21)
    %v45 = llvm.getelementptr %s5[%v44] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":115:21)
    %v46 = arith.constant 0 : i64 loc("std/io/core/error.lin":115:88)
    llvm.store %v46, %v45 : i64, !llvm.ptr loc("std/io/core/error.lin":115:21)
    cf.br ^b1 loc("std/io/core/error.lin":113:30)
  ^b6:
    %v85 = arith.constant 0 : i64 loc("std/io/core/error.lin":118:9)
    %rl87 = arith.constant 40 : i64 loc("std/io/core/error.lin":123:9)
    "llvm.intr.memcpy"(%sret, %s4, %rl87) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":123:9)
    func.return loc("std/io/core/error.lin":123:9)
  ^b7:
    %v64 = arith.constant 1 : i64 loc("std/io/core/error.lin":118:9)
    %v65 = arith.cmpi eq, %v58, %v64 : i64 loc("std/io/core/error.lin":118:9)
    cf.cond_br %v65, ^b10, ^b9 loc("std/io/core/error.lin":118:9)
  ^b8:
    %v62 = arith.constant 0 : i64 loc("std/io/core/error.lin":119:27)
    cf.br ^b6 loc("std/io/core/error.lin":118:9)
  ^b9:
    %v74 = arith.constant 2 : i64 loc("std/io/core/error.lin":118:9)
    %v75 = arith.cmpi eq, %v58, %v74 : i64 loc("std/io/core/error.lin":118:9)
    cf.cond_br %v75, ^b12, ^b11 loc("std/io/core/error.lin":118:9)
  ^b10:
    %v67 = arith.constant 15 : i64 loc("std/io/core/error.lin":120:44)
    %v69 = arith.constant 8 : i64 loc("std/io/core/error.lin":120:27)
    %v70 = llvm.getelementptr %s4[%v69] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":120:27)
    llvm.store %v67, %v70 : i64, !llvm.ptr loc("std/io/core/error.lin":120:27)
    %v72 = arith.constant 0 : i64 loc("std/io/core/error.lin":120:27)
    cf.br ^b6 loc("std/io/core/error.lin":118:9)
  ^b11:
    %tk2 = arith.constant 3 : i32 loc("std/io/core/error.lin":118:9)
    %tf2 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/io/core/error.lin":118:9)
    %tl2 = arith.constant 118 : i32 loc("std/io/core/error.lin":118:9)
    %tc2 = arith.constant 9 : i32 loc("std/io/core/error.lin":118:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/error.lin":118:9)
    llvm.unreachable loc("std/io/core/error.lin":118:9)
  ^b12:
    %v77 = arith.constant 16 : i64 loc("std/io/core/error.lin":121:49)
    %v79 = arith.constant 8 : i64 loc("std/io/core/error.lin":121:32)
    %v80 = llvm.getelementptr %s4[%v79] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":121:32)
    llvm.store %v77, %v80 : i64, !llvm.ptr loc("std/io/core/error.lin":121:32)
    %v82 = arith.constant 0 : i64 loc("std/io/core/error.lin":121:32)
    cf.br ^b6 loc("std/io/core/error.lin":118:9)
  }
  func.func private @"lin.std.fmt;scale"(%a0: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : i64, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = arith.constant 1 : i64 loc("std/fmt/decimal.lin":24:13)
    llvm.store %v0, %s1 : i64, !llvm.ptr loc("std/fmt/decimal.lin":24:5)
    cf.br ^b1 loc("std/fmt/decimal.lin":25:5)
  ^b1:
    %v3 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":25:12)
    %v4 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":25:16)
    %k1z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":25:14)
    %k1 = arith.cmpi eq, %v4, %k1z : i64 loc("std/fmt/decimal.lin":25:14)
    cf.cond_br %k1, ^t1, ^c1 loc("std/fmt/decimal.lin":25:14)
  ^t1:
    %tk1 = arith.constant 1 : i32 loc("std/fmt/decimal.lin":25:14)
    %tf1 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":25:14)
    %tl1 = arith.constant 25 : i32 loc("std/fmt/decimal.lin":25:14)
    %tc1 = arith.constant 14 : i32 loc("std/fmt/decimal.lin":25:14)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":25:14)
    llvm.unreachable loc("std/fmt/decimal.lin":25:14)
  ^c1:
    %p5 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":25:14)
    %v5 = arith.addi %v4, %p5 : i64 loc("std/fmt/decimal.lin":25:14)
    %k2ca = arith.constant -9223372036854775808 : i64 loc("std/fmt/decimal.lin":25:14)
    %k2a = arith.cmpi eq, %v3, %k2ca : i64 loc("std/fmt/decimal.lin":25:14)
    %k2cb = arith.constant -1 : i64 loc("std/fmt/decimal.lin":25:14)
    %k2b = arith.cmpi eq, %v5, %k2cb : i64 loc("std/fmt/decimal.lin":25:14)
    %k2 = arith.andi %k2a, %k2b : i1 loc("std/fmt/decimal.lin":25:14)
    cf.cond_br %k2, ^t2, ^c2 loc("std/fmt/decimal.lin":25:14)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("std/fmt/decimal.lin":25:14)
    %tf2 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":25:14)
    %tl2 = arith.constant 25 : i32 loc("std/fmt/decimal.lin":25:14)
    %tc2 = arith.constant 14 : i32 loc("std/fmt/decimal.lin":25:14)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":25:14)
    llvm.unreachable loc("std/fmt/decimal.lin":25:14)
  ^c2:
    %v6 = arith.divsi %v3, %v5 : i64 loc("std/fmt/decimal.lin":25:14)
    %p7 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":25:14)
    %v7 = arith.addi %v6, %p7 : i64 loc("std/fmt/decimal.lin":25:14)
    %v8 = arith.constant 100 : i64 loc("std/fmt/decimal.lin":25:21)
    %k3z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":25:19)
    %k3 = arith.cmpi eq, %v8, %k3z : i64 loc("std/fmt/decimal.lin":25:19)
    cf.cond_br %k3, ^t3, ^c3 loc("std/fmt/decimal.lin":25:19)
  ^t3:
    %tk3 = arith.constant 1 : i32 loc("std/fmt/decimal.lin":25:19)
    %tf3 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":25:19)
    %tl3 = arith.constant 25 : i32 loc("std/fmt/decimal.lin":25:19)
    %tc3 = arith.constant 19 : i32 loc("std/fmt/decimal.lin":25:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":25:19)
    llvm.unreachable loc("std/fmt/decimal.lin":25:19)
  ^c3:
    %p9 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":25:19)
    %v9 = arith.addi %v8, %p9 : i64 loc("std/fmt/decimal.lin":25:19)
    %k4ca = arith.constant -9223372036854775808 : i64 loc("std/fmt/decimal.lin":25:19)
    %k4a = arith.cmpi eq, %v7, %k4ca : i64 loc("std/fmt/decimal.lin":25:19)
    %k4cb = arith.constant -1 : i64 loc("std/fmt/decimal.lin":25:19)
    %k4b = arith.cmpi eq, %v9, %k4cb : i64 loc("std/fmt/decimal.lin":25:19)
    %k4 = arith.andi %k4a, %k4b : i1 loc("std/fmt/decimal.lin":25:19)
    cf.cond_br %k4, ^t4, ^c4 loc("std/fmt/decimal.lin":25:19)
  ^t4:
    %tk4 = arith.constant 0 : i32 loc("std/fmt/decimal.lin":25:19)
    %tf4 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":25:19)
    %tl4 = arith.constant 25 : i32 loc("std/fmt/decimal.lin":25:19)
    %tc4 = arith.constant 19 : i32 loc("std/fmt/decimal.lin":25:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":25:19)
    llvm.unreachable loc("std/fmt/decimal.lin":25:19)
  ^c4:
    %v10 = arith.divsi %v7, %v9 : i64 loc("std/fmt/decimal.lin":25:19)
    %p11 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":25:19)
    %v11 = arith.addi %v10, %p11 : i64 loc("std/fmt/decimal.lin":25:19)
    %v12 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":25:28)
    %v13 = arith.cmpi ne, %v11, %v12 : i64 loc("std/fmt/decimal.lin":25:11)
    cf.cond_br %v13, ^b2, ^b3 loc("std/fmt/decimal.lin":25:5)
  ^b2:
    %v15 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":26:13)
    %v16 = arith.constant 100 : i64 loc("std/fmt/decimal.lin":26:17)
    %m17 = "llvm.intr.smul.with.overflow"(%v15, %v16) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/fmt/decimal.lin":26:15)
    %v17 = llvm.extractvalue %m17[0] : !llvm.struct<(i64, i1)> loc("std/fmt/decimal.lin":26:15)
    %k5 = llvm.extractvalue %m17[1] : !llvm.struct<(i64, i1)> loc("std/fmt/decimal.lin":26:15)
    cf.cond_br %k5, ^t5, ^c5 loc("std/fmt/decimal.lin":26:15)
  ^t5:
    %tk5 = arith.constant 0 : i32 loc("std/fmt/decimal.lin":26:15)
    %tf5 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":26:15)
    %tl5 = arith.constant 26 : i32 loc("std/fmt/decimal.lin":26:15)
    %tc5 = arith.constant 15 : i32 loc("std/fmt/decimal.lin":26:15)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk5, %tf5, %tl5, %tc5) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":26:15)
    llvm.unreachable loc("std/fmt/decimal.lin":26:15)
  ^c5:
    %p18 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":26:15)
    %v18 = arith.addi %v17, %p18 : i64 loc("std/fmt/decimal.lin":26:15)
    llvm.store %v18, %s1 : i64, !llvm.ptr loc("std/fmt/decimal.lin":26:9)
    %v20 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":26:9)
    cf.br ^b1 loc("std/fmt/decimal.lin":25:5)
  ^b3:
    %v22 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":25:5)
    %v23 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":28:5)
    func.return %v23 : i64 loc("std/fmt/decimal.lin":28:5)
  }
  func.func private @"lin.std.fmt;digits"(%sret: !llvm.ptr, %a0: i64, %a1: i1) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 1 : i64
    %s5 = llvm.alloca %z5 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 16 : i64
    %s6 = llvm.alloca %z6 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : i64, !llvm.ptr
    %pw1 = arith.extui %a1 : i1 to i8
    llvm.store %pw1, %s1 : i8, !llvm.ptr
    %rz35 = arith.constant 24 : i64
    %rs35 = llvm.alloca %rz35 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":11:24)
    %k1z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":11:17)
    %k1 = arith.cmpi slt, %v0, %k1z : i64 loc("std/fmt/decimal.lin":11:17)
    cf.cond_br %k1, ^t1, ^c1 loc("std/fmt/decimal.lin":11:17)
  ^t1:
    %tk1 = arith.constant 2 : i32 loc("std/fmt/decimal.lin":11:17)
    %tf1 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":11:17)
    %tl1 = arith.constant 11 : i32 loc("std/fmt/decimal.lin":11:17)
    %tc1 = arith.constant 17 : i32 loc("std/fmt/decimal.lin":11:17)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":11:17)
    llvm.unreachable loc("std/fmt/decimal.lin":11:17)
  ^c1:
    %p1 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":11:17)
    %v1 = arith.addi %v0, %p1 : i64 loc("std/fmt/decimal.lin":11:17)
    %v2 = arith.constant 2 : i64 loc("std/fmt/decimal.lin":11:29)
    %m3 = "llvm.intr.umul.with.overflow"(%v1, %v2) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/fmt/decimal.lin":11:27)
    %v3 = llvm.extractvalue %m3[0] : !llvm.struct<(i64, i1)> loc("std/fmt/decimal.lin":11:27)
    %k2 = llvm.extractvalue %m3[1] : !llvm.struct<(i64, i1)> loc("std/fmt/decimal.lin":11:27)
    cf.cond_br %k2, ^t2, ^c2 loc("std/fmt/decimal.lin":11:27)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("std/fmt/decimal.lin":11:27)
    %tf2 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":11:27)
    %tl2 = arith.constant 11 : i32 loc("std/fmt/decimal.lin":11:27)
    %tc2 = arith.constant 27 : i32 loc("std/fmt/decimal.lin":11:27)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":11:27)
    llvm.unreachable loc("std/fmt/decimal.lin":11:27)
  ^c2:
    %p4 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":11:27)
    %v4 = arith.addi %v3, %p4 : i64 loc("std/fmt/decimal.lin":11:27)
    llvm.store %v4, %s2 : i64, !llvm.ptr loc("std/fmt/decimal.lin":11:5)
    %lw6 = llvm.load %s1 : !llvm.ptr -> i8 loc("std/fmt/decimal.lin":12:20)
    %lz6 = arith.constant 0 : i8 loc("std/fmt/decimal.lin":12:20)
    %v6 = arith.cmpi ne, %lw6, %lz6 : i8 loc("std/fmt/decimal.lin":12:20)
    cf.cond_br %v6, ^b1, ^b2 loc("std/fmt/decimal.lin":12:20)
  ^b1:
    %v8 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":12:31)
    %v9 = arith.constant 10 : i64 loc("std/fmt/decimal.lin":12:35)
    %v10 = arith.cmpi slt, %v8, %v9 : i64 loc("std/fmt/decimal.lin":12:31)
    %sw11 = arith.extui %v10 : i1 to i8 loc("std/fmt/decimal.lin":12:20)
    llvm.store %sw11, %s4 : i8, !llvm.ptr loc("std/fmt/decimal.lin":12:20)
    cf.br ^b3 loc("std/fmt/decimal.lin":12:20)
  ^b2:
    %v13 = arith.constant 0 : i1 loc("std/fmt/decimal.lin":12:20)
    %sw14 = arith.extui %v13 : i1 to i8 loc("std/fmt/decimal.lin":12:20)
    llvm.store %sw14, %s4 : i8, !llvm.ptr loc("std/fmt/decimal.lin":12:20)
    cf.br ^b3 loc("std/fmt/decimal.lin":12:20)
  ^b3:
    %lw16 = llvm.load %s4 : !llvm.ptr -> i8 loc("std/fmt/decimal.lin":12:20)
    %lz16 = arith.constant 0 : i8 loc("std/fmt/decimal.lin":12:20)
    %v16 = arith.cmpi ne, %lw16, %lz16 : i8 loc("std/fmt/decimal.lin":12:20)
    cf.cond_br %v16, ^b4, ^b5 loc("std/fmt/decimal.lin":12:17)
  ^b4:
    %v18 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":13:9)
    %v19 = arith.constant 1 : i64 loc("std/fmt/decimal.lin":13:17)
    %v20 = arith.addi %v18, %v19 : i64 loc("std/fmt/decimal.lin":13:15)
    %k3 = arith.cmpi ult, %v20, %v18 : i64 loc("std/fmt/decimal.lin":13:15)
    cf.cond_br %k3, ^t3, ^c3 loc("std/fmt/decimal.lin":13:15)
  ^t3:
    %tk3 = arith.constant 0 : i32 loc("std/fmt/decimal.lin":13:15)
    %tf3 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":13:15)
    %tl3 = arith.constant 13 : i32 loc("std/fmt/decimal.lin":13:15)
    %tc3 = arith.constant 15 : i32 loc("std/fmt/decimal.lin":13:15)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":13:15)
    llvm.unreachable loc("std/fmt/decimal.lin":13:15)
  ^c3:
    %p21 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":13:15)
    %v21 = arith.addi %v20, %p21 : i64 loc("std/fmt/decimal.lin":13:15)
    llvm.store %v21, %s5 : i64, !llvm.ptr loc("std/fmt/decimal.lin":12:17)
    cf.br ^b6 loc("std/fmt/decimal.lin":12:17)
  ^b5:
    %v24 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":15:9)
    llvm.store %v24, %s5 : i64, !llvm.ptr loc("std/fmt/decimal.lin":12:17)
    cf.br ^b6 loc("std/fmt/decimal.lin":12:17)
  ^b6:
    %v27 = llvm.load %s5 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":12:17)
    llvm.store %v27, %s3 : i64, !llvm.ptr loc("std/fmt/decimal.lin":12:5)
    %v29 = llvm.mlir.addressof @linea_static0 : !llvm.ptr loc("std/fmt/decimal.lin":17:5)
    %v30 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":17:25)
    %v31 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":17:32)
    %v32 = arith.constant 2 : i64 loc("std/fmt/decimal.lin":17:40)
    %v33 = arith.addi %v31, %v32 : i64 loc("std/fmt/decimal.lin":17:38)
    %k4 = arith.cmpi ult, %v33, %v31 : i64 loc("std/fmt/decimal.lin":17:38)
    cf.cond_br %k4, ^t4, ^c4 loc("std/fmt/decimal.lin":17:38)
  ^t4:
    %tk4 = arith.constant 0 : i32 loc("std/fmt/decimal.lin":17:38)
    %tf4 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":17:38)
    %tl4 = arith.constant 17 : i32 loc("std/fmt/decimal.lin":17:38)
    %tc4 = arith.constant 38 : i32 loc("std/fmt/decimal.lin":17:38)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":17:38)
    llvm.unreachable loc("std/fmt/decimal.lin":17:38)
  ^c4:
    %p34 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":17:38)
    %v34 = arith.addi %v33, %p34 : i64 loc("std/fmt/decimal.lin":17:38)
    func.call @"lin.std.text;Str.slice"(%rs35, %v29, %v30, %v34) : (!llvm.ptr, !llvm.ptr, i64, i64) -> () loc("std/fmt/decimal.lin":17:5)
    %ba37 = llvm.mlir.addressof @linea_str3 : !llvm.ptr loc("std/fmt/decimal.lin":17:53)
    %v37 = llvm.ptrtoint %ba37 : !llvm.ptr to i64 loc("std/fmt/decimal.lin":17:53)
    %v38 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":17:53)
    llvm.store %v37, %s6 : i64, !llvm.ptr loc("std/fmt/decimal.lin":17:53)
    %v41 = arith.constant 1 : i64 loc("std/fmt/decimal.lin":17:53)
    %v42 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":17:53)
    %v43 = llvm.getelementptr %s6[%v42] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":17:53)
    llvm.store %v41, %v43 : i64, !llvm.ptr loc("std/fmt/decimal.lin":17:53)
    func.call @"lin.std.option;Option[std.text.Str].unwrap_or"(%sret, %rs35, %s6) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/fmt/decimal.lin":17:5)
    func.return loc("std/fmt/decimal.lin":17:5)
  }
  func.func private @"lin.std.fmt;scale_unsigned"(%a0: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : i64, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = arith.constant 1 : i64 loc("std/fmt/decimal.lin":34:21)
    llvm.store %v0, %s1 : i64, !llvm.ptr loc("std/fmt/decimal.lin":34:5)
    cf.br ^b1 loc("std/fmt/decimal.lin":35:5)
  ^b1:
    %v3 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":35:12)
    %v4 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":35:16)
    %k1z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":35:14)
    %k1 = arith.cmpi eq, %v4, %k1z : i64 loc("std/fmt/decimal.lin":35:14)
    cf.cond_br %k1, ^t1, ^c1 loc("std/fmt/decimal.lin":35:14)
  ^t1:
    %tk1 = arith.constant 1 : i32 loc("std/fmt/decimal.lin":35:14)
    %tf1 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":35:14)
    %tl1 = arith.constant 35 : i32 loc("std/fmt/decimal.lin":35:14)
    %tc1 = arith.constant 14 : i32 loc("std/fmt/decimal.lin":35:14)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":35:14)
    llvm.unreachable loc("std/fmt/decimal.lin":35:14)
  ^c1:
    %p5 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":35:14)
    %v5 = arith.addi %v4, %p5 : i64 loc("std/fmt/decimal.lin":35:14)
    %v6 = arith.divui %v3, %v5 : i64 loc("std/fmt/decimal.lin":35:14)
    %p7 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":35:14)
    %v7 = arith.addi %v6, %p7 : i64 loc("std/fmt/decimal.lin":35:14)
    %v8 = arith.constant 100 : i64 loc("std/fmt/decimal.lin":35:21)
    %k2z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":35:19)
    %k2 = arith.cmpi eq, %v8, %k2z : i64 loc("std/fmt/decimal.lin":35:19)
    cf.cond_br %k2, ^t2, ^c2 loc("std/fmt/decimal.lin":35:19)
  ^t2:
    %tk2 = arith.constant 1 : i32 loc("std/fmt/decimal.lin":35:19)
    %tf2 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":35:19)
    %tl2 = arith.constant 35 : i32 loc("std/fmt/decimal.lin":35:19)
    %tc2 = arith.constant 19 : i32 loc("std/fmt/decimal.lin":35:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":35:19)
    llvm.unreachable loc("std/fmt/decimal.lin":35:19)
  ^c2:
    %p9 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":35:19)
    %v9 = arith.addi %v8, %p9 : i64 loc("std/fmt/decimal.lin":35:19)
    %v10 = arith.divui %v7, %v9 : i64 loc("std/fmt/decimal.lin":35:19)
    %p11 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":35:19)
    %v11 = arith.addi %v10, %p11 : i64 loc("std/fmt/decimal.lin":35:19)
    %v12 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":35:28)
    %v13 = arith.cmpi ne, %v11, %v12 : i64 loc("std/fmt/decimal.lin":35:11)
    cf.cond_br %v13, ^b2, ^b3 loc("std/fmt/decimal.lin":35:5)
  ^b2:
    %v15 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":36:13)
    %v16 = arith.constant 100 : i64 loc("std/fmt/decimal.lin":36:17)
    %m17 = "llvm.intr.umul.with.overflow"(%v15, %v16) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/fmt/decimal.lin":36:15)
    %v17 = llvm.extractvalue %m17[0] : !llvm.struct<(i64, i1)> loc("std/fmt/decimal.lin":36:15)
    %k3 = llvm.extractvalue %m17[1] : !llvm.struct<(i64, i1)> loc("std/fmt/decimal.lin":36:15)
    cf.cond_br %k3, ^t3, ^c3 loc("std/fmt/decimal.lin":36:15)
  ^t3:
    %tk3 = arith.constant 0 : i32 loc("std/fmt/decimal.lin":36:15)
    %tf3 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/fmt/decimal.lin":36:15)
    %tl3 = arith.constant 36 : i32 loc("std/fmt/decimal.lin":36:15)
    %tc3 = arith.constant 15 : i32 loc("std/fmt/decimal.lin":36:15)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":36:15)
    llvm.unreachable loc("std/fmt/decimal.lin":36:15)
  ^c3:
    %p18 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":36:15)
    %v18 = arith.addi %v17, %p18 : i64 loc("std/fmt/decimal.lin":36:15)
    llvm.store %v18, %s1 : i64, !llvm.ptr loc("std/fmt/decimal.lin":36:9)
    %v20 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":36:9)
    cf.br ^b1 loc("std/fmt/decimal.lin":35:5)
  ^b3:
    %v22 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":35:5)
    %v23 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":38:5)
    func.return %v23 : i64 loc("std/fmt/decimal.lin":38:5)
  }
  func.func private @"lin.std.mem;Slice[UInt8].length"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slice.lin":89:9)
    %v1 = arith.constant 8 : i64 loc("std/mem/slice.lin":89:9)
    %v2 = llvm.getelementptr %v0[%v1] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":89:9)
    %v3 = llvm.load %v2 : !llvm.ptr -> i64 loc("std/mem/slice.lin":89:9)
    func.return %v3 : i64 loc("std/mem/slice.lin":89:9)
  }
  func.func private @"lin.std.mem;Slice[UInt8].subspan"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: i64, %a2: i64) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 24 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 24 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 16 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : i64, !llvm.ptr
    llvm.store %a2, %s2 : i64, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/slice.lin":152:12)
    %v1 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slice.lin":152:20)
    %v2 = arith.constant 8 : i64 loc("std/mem/slice.lin":152:20)
    %v3 = llvm.getelementptr %v1[%v2] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":152:20)
    %v4 = llvm.load %v3 : !llvm.ptr -> i64 loc("std/mem/slice.lin":152:20)
    %v5 = arith.cmpi ugt, %v0, %v4 : i64 loc("std/mem/slice.lin":152:12)
    cf.cond_br %v5, ^b1, ^b2 loc("std/mem/slice.lin":152:9)
  ^b1:
    %v8 = arith.constant 0 : i64 loc("std/mem/slice.lin":153:13)
    llvm.store %v8, %s3 : i64, !llvm.ptr loc("std/mem/slice.lin":153:13)
    cf.br ^b3 loc("std/mem/slice.lin":152:9)
  ^b2:
    %v12 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/mem/slice.lin":154:19)
    %v13 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slice.lin":154:27)
    %v14 = arith.constant 8 : i64 loc("std/mem/slice.lin":154:27)
    %v15 = llvm.getelementptr %v13[%v14] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":154:27)
    %v16 = llvm.load %v15 : !llvm.ptr -> i64 loc("std/mem/slice.lin":154:27)
    %v17 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/slice.lin":154:38)
    %v18 = arith.subi %v16, %v17 : i64 loc("std/mem/slice.lin":154:36)
    %k1 = arith.cmpi ult, %v16, %v17 : i64 loc("std/mem/slice.lin":154:36)
    cf.cond_br %k1, ^t1, ^c1 loc("std/mem/slice.lin":154:36)
  ^t1:
    %tk1 = arith.constant 0 : i32 loc("std/mem/slice.lin":154:36)
    %tf1 = llvm.mlir.addressof @linea_file7 : !llvm.ptr loc("std/mem/slice.lin":154:36)
    %tl1 = arith.constant 154 : i32 loc("std/mem/slice.lin":154:36)
    %tc1 = arith.constant 36 : i32 loc("std/mem/slice.lin":154:36)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slice.lin":154:36)
    llvm.unreachable loc("std/mem/slice.lin":154:36)
  ^c1:
    %p19 = arith.constant 0 : i64 loc("std/mem/slice.lin":154:36)
    %v19 = arith.addi %v18, %p19 : i64 loc("std/mem/slice.lin":154:36)
    %v20 = arith.cmpi ugt, %v12, %v19 : i64 loc("std/mem/slice.lin":154:19)
    cf.cond_br %v20, ^b4, ^b5 loc("std/mem/slice.lin":154:16)
  ^b3:
    %rl63 = arith.constant 24 : i64 loc("std/mem/slice.lin":152:9)
    "llvm.intr.memcpy"(%sret, %s3, %rl63) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/slice.lin":152:9)
    func.return loc("std/mem/slice.lin":152:9)
  ^b4:
    %v23 = arith.constant 0 : i64 loc("std/mem/slice.lin":155:13)
    llvm.store %v23, %s4 : i64, !llvm.ptr loc("std/mem/slice.lin":155:13)
    cf.br ^b6 loc("std/mem/slice.lin":154:16)
  ^b5:
    %v27 = arith.constant 1 : i64 loc("std/mem/slice.lin":157:13)
    llvm.store %v27, %s4 : i64, !llvm.ptr loc("std/mem/slice.lin":157:13)
    %v29 = arith.constant 8 : i64 loc("std/mem/slice.lin":157:13)
    %v30 = llvm.getelementptr %s4[%v29] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":157:13)
    %v31 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slice.lin":157:33)
    %v32 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/slice.lin":157:39)
    %v33 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/mem/slice.lin":157:46)
    %v34 = arith.constant 1 : i64 loc("std/mem/slice.lin":157:19)
    %v35 = arith.constant 0 : i64 loc("std/mem/slice.lin":157:19)
    %v37 = llvm.load %v31 : !llvm.ptr -> i64 loc("std/mem/slice.lin":157:19)
    %v38 = arith.constant 8 : i64 loc("std/mem/slice.lin":157:19)
    %v39 = llvm.getelementptr %v31[%v38] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":157:19)
    %v40 = llvm.load %v39 : !llvm.ptr -> i64 loc("std/mem/slice.lin":157:19)
    %v41 = arith.cmpi ule, %v32, %v40 : i64 loc("std/mem/slice.lin":157:19)
    %k2z = arith.constant true loc("std/mem/slice.lin":157:19)
    %k2 = arith.xori %v41, %k2z : i1 loc("std/mem/slice.lin":157:19)
    cf.cond_br %k2, ^t2, ^c2 loc("std/mem/slice.lin":157:19)
  ^t2:
    %tk2 = arith.constant 6 : i32 loc("std/mem/slice.lin":157:19)
    %tf2 = llvm.mlir.addressof @linea_file7 : !llvm.ptr loc("std/mem/slice.lin":157:19)
    %tl2 = arith.constant 157 : i32 loc("std/mem/slice.lin":157:19)
    %tc2 = arith.constant 19 : i32 loc("std/mem/slice.lin":157:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slice.lin":157:19)
    llvm.unreachable loc("std/mem/slice.lin":157:19)
  ^c2:
    %v42 = arith.ori %v41, %v41 : i1 loc("std/mem/slice.lin":157:19)
    %v43 = arith.subi %v40, %v32 : i64 loc("std/mem/slice.lin":157:19)
    %v44 = arith.cmpi ule, %v33, %v43 : i64 loc("std/mem/slice.lin":157:19)
    %k3z = arith.constant true loc("std/mem/slice.lin":157:19)
    %k3 = arith.xori %v44, %k3z : i1 loc("std/mem/slice.lin":157:19)
    cf.cond_br %k3, ^t3, ^c3 loc("std/mem/slice.lin":157:19)
  ^t3:
    %tk3 = arith.constant 6 : i32 loc("std/mem/slice.lin":157:19)
    %tf3 = llvm.mlir.addressof @linea_file7 : !llvm.ptr loc("std/mem/slice.lin":157:19)
    %tl3 = arith.constant 157 : i32 loc("std/mem/slice.lin":157:19)
    %tc3 = arith.constant 19 : i32 loc("std/mem/slice.lin":157:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slice.lin":157:19)
    llvm.unreachable loc("std/mem/slice.lin":157:19)
  ^c3:
    %v45 = arith.ori %v44, %v44 : i1 loc("std/mem/slice.lin":157:19)
    %m46 = "llvm.intr.umul.with.overflow"(%v32, %v34) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/mem/slice.lin":157:19)
    %v46 = llvm.extractvalue %m46[0] : !llvm.struct<(i64, i1)> loc("std/mem/slice.lin":157:19)
    %k4 = llvm.extractvalue %m46[1] : !llvm.struct<(i64, i1)> loc("std/mem/slice.lin":157:19)
    cf.cond_br %k4, ^t4, ^c4 loc("std/mem/slice.lin":157:19)
  ^t4:
    %tk4 = arith.constant 0 : i32 loc("std/mem/slice.lin":157:19)
    %tf4 = llvm.mlir.addressof @linea_file7 : !llvm.ptr loc("std/mem/slice.lin":157:19)
    %tl4 = arith.constant 157 : i32 loc("std/mem/slice.lin":157:19)
    %tc4 = arith.constant 19 : i32 loc("std/mem/slice.lin":157:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slice.lin":157:19)
    llvm.unreachable loc("std/mem/slice.lin":157:19)
  ^c4:
    %p47 = arith.constant 0 : i64 loc("std/mem/slice.lin":157:19)
    %v47 = arith.addi %v46, %p47 : i64 loc("std/mem/slice.lin":157:19)
    %v48 = arith.addi %v37, %v46 : i64 loc("std/mem/slice.lin":157:19)
    %k5 = arith.cmpi ult, %v48, %v37 : i64 loc("std/mem/slice.lin":157:19)
    cf.cond_br %k5, ^t5, ^c5 loc("std/mem/slice.lin":157:19)
  ^t5:
    %tk5 = arith.constant 0 : i32 loc("std/mem/slice.lin":157:19)
    %tf5 = llvm.mlir.addressof @linea_file7 : !llvm.ptr loc("std/mem/slice.lin":157:19)
    %tl5 = arith.constant 157 : i32 loc("std/mem/slice.lin":157:19)
    %tc5 = arith.constant 19 : i32 loc("std/mem/slice.lin":157:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk5, %tf5, %tl5, %tc5) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slice.lin":157:19)
    llvm.unreachable loc("std/mem/slice.lin":157:19)
  ^c5:
    %p49 = arith.constant 0 : i64 loc("std/mem/slice.lin":157:19)
    %v49 = arith.addi %v48, %p49 : i64 loc("std/mem/slice.lin":157:19)
    %v51 = arith.constant 0 : i64 loc("std/mem/slice.lin":157:19)
    llvm.store %v48, %s5 : i64, !llvm.ptr loc("std/mem/slice.lin":157:19)
    %v54 = arith.constant 8 : i64 loc("std/mem/slice.lin":157:19)
    %v55 = llvm.getelementptr %s5[%v54] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":157:19)
    llvm.store %v33, %v55 : i64, !llvm.ptr loc("std/mem/slice.lin":157:19)
    %cl57 = arith.constant 16 : i64 loc("std/mem/slice.lin":157:13)
    "llvm.intr.memcpy"(%v30, %s5, %cl57) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/slice.lin":157:13)
    cf.br ^b6 loc("std/mem/slice.lin":154:16)
  ^b6:
    %cl60 = arith.constant 24 : i64 loc("std/mem/slice.lin":152:9)
    "llvm.intr.memcpy"(%s3, %s4, %cl60) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/slice.lin":152:9)
    cf.br ^b3 loc("std/mem/slice.lin":152:9)
  }
  func.func private @"lin.std.option;Option[std.mem.Slice[UInt8]].unwrap"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 24 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 16 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 16 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 16 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 24 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v1 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/option/option.lin":275:9)
    %v2 = arith.constant 1 : i64 loc("std/option/option.lin":275:9)
    %v3 = arith.cmpi eq, %v1, %v2 : i64 loc("std/option/option.lin":275:9)
    cf.cond_br %v3, ^b3, ^b2 loc("std/option/option.lin":275:9)
  ^b1:
    %rl32 = arith.constant 16 : i64 loc("std/option/option.lin":275:9)
    "llvm.intr.memcpy"(%sret, %s2, %rl32) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/option/option.lin":275:9)
    func.return loc("std/option/option.lin":275:9)
  ^b2:
    %v13 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/option/option.lin":275:9)
    %v14 = arith.constant 0 : i64 loc("std/option/option.lin":275:9)
    %v15 = arith.cmpi eq, %v13, %v14 : i64 loc("std/option/option.lin":275:9)
    cf.cond_br %v15, ^b5, ^b4 loc("std/option/option.lin":275:9)
  ^b3:
    %v5 = arith.constant 8 : i64 loc("std/option/option.lin":275:9)
    %v6 = llvm.getelementptr %s0[%v5] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/option/option.lin":275:9)
    %cl8 = arith.constant 16 : i64 loc("std/option/option.lin":275:9)
    "llvm.intr.memcpy"(%s3, %v6, %cl8) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/option/option.lin":275:9)
    %cl11 = arith.constant 16 : i64 loc("std/option/option.lin":275:9)
    "llvm.intr.memcpy"(%s2, %s3, %cl11) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/option/option.lin":275:9)
    cf.br ^b1 loc("std/option/option.lin":275:9)
  ^b4:
    %tk1 = arith.constant 3 : i32 loc("std/option/option.lin":275:9)
    %tf1 = llvm.mlir.addressof @linea_file8 : !llvm.ptr loc("std/option/option.lin":275:9)
    %tl1 = arith.constant 275 : i32 loc("std/option/option.lin":275:9)
    %tc1 = arith.constant 9 : i32 loc("std/option/option.lin":275:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/option/option.lin":275:9)
    llvm.unreachable loc("std/option/option.lin":275:9)
  ^b5:
    %ba18 = llvm.mlir.addressof @linea_str4 : !llvm.ptr loc("std/option/option.lin":277:27)
    %v18 = llvm.ptrtoint %ba18 : !llvm.ptr to i64 loc("std/option/option.lin":277:27)
    %v19 = arith.constant 0 : i64 loc("std/option/option.lin":277:27)
    llvm.store %v18, %s4 : i64, !llvm.ptr loc("std/option/option.lin":277:27)
    %v22 = arith.constant 28 : i64 loc("std/option/option.lin":277:27)
    %v23 = arith.constant 8 : i64 loc("std/option/option.lin":277:27)
    %v24 = llvm.getelementptr %s4[%v23] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/option/option.lin":277:27)
    llvm.store %v22, %v24 : i64, !llvm.ptr loc("std/option/option.lin":277:27)
    %v26 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/option/option.lin":277:59)
    %poa2 = arith.constant 0 : i64 loc("std/option/option.lin":277:21)
    %ppa2 = llvm.getelementptr %s4[%poa2] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/option/option.lin":277:21)
    %pva2 = llvm.load %ppa2 : !llvm.ptr -> i64 loc("std/option/option.lin":277:21)
    %pol2 = arith.constant 8 : i64 loc("std/option/option.lin":277:21)
    %ppl2 = llvm.getelementptr %s4[%pol2] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/option/option.lin":277:21)
    %pvl2 = llvm.load %ppl2 : !llvm.ptr -> i64 loc("std/option/option.lin":277:21)
    %pof2 = arith.constant 0 : i64 loc("std/option/option.lin":277:21)
    %ppf2 = llvm.getelementptr %v26[%pof2] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/option/option.lin":277:21)
    %pvf2 = llvm.load %ppf2 : !llvm.ptr -> i64 loc("std/option/option.lin":277:21)
    %pf2 = llvm.inttoptr %pvf2 : i64 to !llvm.ptr loc("std/option/option.lin":277:21)
    %potl2 = arith.constant 16 : i64 loc("std/option/option.lin":277:21)
    %pptl2 = llvm.getelementptr %v26[%potl2] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/option/option.lin":277:21)
    %tl2 = llvm.load %pptl2 : !llvm.ptr -> i32 loc("std/option/option.lin":277:21)
    %potc2 = arith.constant 20 : i64 loc("std/option/option.lin":277:21)
    %pptc2 = llvm.getelementptr %v26[%potc2] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/option/option.lin":277:21)
    %tc2 = llvm.load %pptc2 : !llvm.ptr -> i32 loc("std/option/option.lin":277:21)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_panic(%pva2, %pvl2, %pf2, %tl2, %tc2) : (i64, i64, !llvm.ptr, i32, i32) -> () loc("std/option/option.lin":277:21)
    llvm.unreachable loc("std/option/option.lin":277:21)
  }
  func.func private @"lin.std.io.core.Descriptor;std.io.core;ByteWriter.write_some"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 72 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 40 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 72 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 72 : i64
    %s6 = llvm.alloca %z6 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    %rz36 = arith.constant 40 : i64
    %rs36 = llvm.alloca %rz36 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/descriptor.lin":84:12)
    %v1 = func.call @"lin.std.mem;Slice[UInt8].length"(%v0) : (!llvm.ptr) -> i64 loc("std/io/core/descriptor.lin":84:12)
    %v2 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":84:30)
    %v3 = arith.cmpi eq, %v1, %v2 : i64 loc("std/io/core/descriptor.lin":84:12)
    cf.cond_br %v3, ^b1, ^b2 loc("std/io/core/descriptor.lin":84:9)
  ^b1:
    %v5 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":85:20)
    llvm.store %v5, %s2 : i64, !llvm.ptr loc("std/io/core/descriptor.lin":85:20)
    %v8 = arith.constant 8 : i64 loc("std/io/core/descriptor.lin":85:20)
    %v9 = llvm.getelementptr %s2[%v8] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/descriptor.lin":85:20)
    %v10 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":85:24)
    llvm.store %v10, %v9 : i64, !llvm.ptr loc("std/io/core/descriptor.lin":85:20)
    %rl12 = arith.constant 72 : i64 loc("std/io/core/descriptor.lin":85:13)
    "llvm.intr.memcpy"(%sret, %s2, %rl12) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/descriptor.lin":85:13)
    func.return loc("std/io/core/descriptor.lin":85:13)
  ^b2:
    cf.br ^b3 loc("std/io/core/descriptor.lin":84:9)
  ^b3:
    %v16 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":84:9)
    %v17 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/descriptor.lin":87:9)
    %v18 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":87:9)
    %v20 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/descriptor.lin":88:41)
    %iw21 = llvm.load %v17 : !llvm.ptr -> i32 loc("std/io/core/descriptor.lin":88:48)
    %v21 = arith.extsi %iw21 : i32 to i64 loc("std/io/core/descriptor.lin":88:48)
    %v22 = func.call @"lin.std.mem;write_slice_fd"(%v20, %v21) : (!llvm.ptr, i64) -> i64 loc("std/io/core/descriptor.lin":88:22)
    llvm.store %v22, %s3 : i64, !llvm.ptr loc("std/io/core/descriptor.lin":88:9)
    %v24 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/io/core/descriptor.lin":89:12)
    %v25 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":89:21)
    %v26 = arith.cmpi slt, %v24, %v25 : i64 loc("std/io/core/descriptor.lin":89:12)
    cf.cond_br %v26, ^b5, ^b6 loc("std/io/core/descriptor.lin":89:9)
  ^b5:
    %v29 = arith.constant 1 : i64 loc("std/io/core/descriptor.lin":90:41)
    %v30 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":90:55)
    %v31 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/io/core/descriptor.lin":90:59)
    %v32 = arith.subi %v30, %v31 : i64 loc("std/io/core/descriptor.lin":90:57)
    %k1a = arith.xori %v30, %v31 : i64 loc("std/io/core/descriptor.lin":90:57)
    %k1b = arith.xori %v30, %v32 : i64 loc("std/io/core/descriptor.lin":90:57)
    %k1c = arith.andi %k1a, %k1b : i64 loc("std/io/core/descriptor.lin":90:57)
    %k1z = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":90:57)
    %k1 = arith.cmpi slt, %k1c, %k1z : i64 loc("std/io/core/descriptor.lin":90:57)
    cf.cond_br %k1, ^t1, ^c1 loc("std/io/core/descriptor.lin":90:57)
  ^t1:
    %tk1 = arith.constant 0 : i32 loc("std/io/core/descriptor.lin":90:57)
    %tf1 = llvm.mlir.addressof @linea_file1 : !llvm.ptr loc("std/io/core/descriptor.lin":90:57)
    %tl1 = arith.constant 90 : i32 loc("std/io/core/descriptor.lin":90:57)
    %tc1 = arith.constant 57 : i32 loc("std/io/core/descriptor.lin":90:57)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/descriptor.lin":90:57)
    llvm.unreachable loc("std/io/core/descriptor.lin":90:57)
  ^c1:
    %p33 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":90:57)
    %v33 = arith.addi %v32, %p33 : i64 loc("std/io/core/descriptor.lin":90:57)
    %k2m = arith.constant 2147483647 : i64 loc("std/io/core/descriptor.lin":90:49)
    %k2 = arith.cmpi sgt, %v33, %k2m : i64 loc("std/io/core/descriptor.lin":90:49)
    cf.cond_br %k2, ^t2, ^c2 loc("std/io/core/descriptor.lin":90:49)
  ^t2:
    %tk2 = arith.constant 2 : i32 loc("std/io/core/descriptor.lin":90:49)
    %tf2 = llvm.mlir.addressof @linea_file1 : !llvm.ptr loc("std/io/core/descriptor.lin":90:49)
    %tl2 = arith.constant 90 : i32 loc("std/io/core/descriptor.lin":90:49)
    %tc2 = arith.constant 49 : i32 loc("std/io/core/descriptor.lin":90:49)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/descriptor.lin":90:49)
    llvm.unreachable loc("std/io/core/descriptor.lin":90:49)
  ^c2:
    %k3m = arith.constant -2147483648 : i64 loc("std/io/core/descriptor.lin":90:49)
    %k3 = arith.cmpi slt, %v33, %k3m : i64 loc("std/io/core/descriptor.lin":90:49)
    cf.cond_br %k3, ^t3, ^c3 loc("std/io/core/descriptor.lin":90:49)
  ^t3:
    %tk3 = arith.constant 2 : i32 loc("std/io/core/descriptor.lin":90:49)
    %tf3 = llvm.mlir.addressof @linea_file1 : !llvm.ptr loc("std/io/core/descriptor.lin":90:49)
    %tl3 = arith.constant 90 : i32 loc("std/io/core/descriptor.lin":90:49)
    %tc3 = arith.constant 49 : i32 loc("std/io/core/descriptor.lin":90:49)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/descriptor.lin":90:49)
    llvm.unreachable loc("std/io/core/descriptor.lin":90:49)
  ^c3:
    %p34 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":90:49)
    %v34 = arith.addi %v33, %p34 : i64 loc("std/io/core/descriptor.lin":90:49)
    %v35 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":90:25)
    func.call @"lin.std.io.core;IoError.from_os"(%rs36, %v29, %v34, %v35) : (!llvm.ptr, i64, i64, i64) -> () loc("std/io/core/descriptor.lin":90:25)
    %cl37 = arith.constant 40 : i64 loc("std/io/core/descriptor.lin":90:13)
    "llvm.intr.memcpy"(%s4, %rs36, %cl37) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/descriptor.lin":90:13)
    %v38 = arith.constant 1 : i64 loc("std/io/core/descriptor.lin":91:20)
    llvm.store %v38, %s5 : i64, !llvm.ptr loc("std/io/core/descriptor.lin":91:20)
    %v41 = arith.constant 8 : i64 loc("std/io/core/descriptor.lin":91:20)
    %v42 = llvm.getelementptr %s5[%v41] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/descriptor.lin":91:20)
    %v43 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":91:25)
    %v45 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":91:35)
    llvm.store %v45, %v42 : i64, !llvm.ptr loc("std/io/core/descriptor.lin":91:25)
    %v47 = arith.constant 8 : i64 loc("std/io/core/descriptor.lin":91:25)
    %v48 = llvm.getelementptr %v42[%v47] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/descriptor.lin":91:25)
    %v49 = arith.constant 1 : i64 loc("std/io/core/descriptor.lin":91:57)
    llvm.store %v49, %v48 : i64, !llvm.ptr loc("std/io/core/descriptor.lin":91:57)
    %v51 = arith.constant 8 : i64 loc("std/io/core/descriptor.lin":91:57)
    %v52 = llvm.getelementptr %v48[%v51] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/descriptor.lin":91:57)
    %cl54 = arith.constant 40 : i64 loc("std/io/core/descriptor.lin":91:57)
    "llvm.intr.memcpy"(%v52, %s4, %cl54) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/descriptor.lin":91:57)
    %v55 = arith.constant 56 : i64 loc("std/io/core/descriptor.lin":91:25)
    %v56 = llvm.getelementptr %v42[%v55] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/descriptor.lin":91:25)
    %v57 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":91:81)
    llvm.store %v57, %v56 : i64, !llvm.ptr loc("std/io/core/descriptor.lin":91:25)
    %rl59 = arith.constant 72 : i64 loc("std/io/core/descriptor.lin":91:13)
    "llvm.intr.memcpy"(%sret, %s5, %rl59) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/descriptor.lin":91:13)
    func.return loc("std/io/core/descriptor.lin":91:13)
  ^b6:
    %v62 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":93:20)
    llvm.store %v62, %s6 : i64, !llvm.ptr loc("std/io/core/descriptor.lin":93:20)
    %v65 = arith.constant 8 : i64 loc("std/io/core/descriptor.lin":93:20)
    %v66 = llvm.getelementptr %s6[%v65] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/descriptor.lin":93:20)
    %v67 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/io/core/descriptor.lin":93:31)
    %k4z = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":93:24)
    %k4 = arith.cmpi slt, %v67, %k4z : i64 loc("std/io/core/descriptor.lin":93:24)
    cf.cond_br %k4, ^t4, ^c4 loc("std/io/core/descriptor.lin":93:24)
  ^t4:
    %tk4 = arith.constant 2 : i32 loc("std/io/core/descriptor.lin":93:24)
    %tf4 = llvm.mlir.addressof @linea_file1 : !llvm.ptr loc("std/io/core/descriptor.lin":93:24)
    %tl4 = arith.constant 93 : i32 loc("std/io/core/descriptor.lin":93:24)
    %tc4 = arith.constant 24 : i32 loc("std/io/core/descriptor.lin":93:24)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/descriptor.lin":93:24)
    llvm.unreachable loc("std/io/core/descriptor.lin":93:24)
  ^c4:
    %p68 = arith.constant 0 : i64 loc("std/io/core/descriptor.lin":93:24)
    %v68 = arith.addi %v67, %p68 : i64 loc("std/io/core/descriptor.lin":93:24)
    llvm.store %v68, %v66 : i64, !llvm.ptr loc("std/io/core/descriptor.lin":93:20)
    %rl70 = arith.constant 72 : i64 loc("std/io/core/descriptor.lin":93:13)
    "llvm.intr.memcpy"(%sret, %s6, %rl70) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/descriptor.lin":93:13)
    func.return loc("std/io/core/descriptor.lin":93:13)
  }
  func.func private @"lin.std.text;Str.slice"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: i64, %a2: i64) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 24 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 1 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 24 : i64
    %s6 = llvm.alloca %z6 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z7 = arith.constant 24 : i64
    %s7 = llvm.alloca %z7 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : i64, !llvm.ptr
    llvm.store %a2, %s2 : i64, !llvm.ptr
    %rz57 = arith.constant 24 : i64
    %rs57 = llvm.alloca %rz57 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz75 = arith.constant 16 : i64
    %rs75 = llvm.alloca %rz75 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/text/str.lin":175:12)
    %v1 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/text/str.lin":175:19)
    %v2 = arith.cmpi ugt, %v0, %v1 : i64 loc("std/text/str.lin":175:12)
    cf.cond_br %v2, ^b1, ^b2 loc("std/text/str.lin":175:12)
  ^b1:
    %v4 = arith.constant 1 : i1 loc("std/text/str.lin":175:12)
    %sw5 = arith.extui %v4 : i1 to i8 loc("std/text/str.lin":175:12)
    llvm.store %sw5, %s3 : i8, !llvm.ptr loc("std/text/str.lin":175:12)
    cf.br ^b3 loc("std/text/str.lin":175:12)
  ^b2:
    %v7 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/text/str.lin":175:25)
    %v8 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/text/str.lin":175:30)
    %v9 = func.call @"lin.std.text;Str.length"(%v8) : (!llvm.ptr) -> i64 loc("std/text/str.lin":175:30)
    %v10 = arith.cmpi ugt, %v7, %v9 : i64 loc("std/text/str.lin":175:25)
    %sw11 = arith.extui %v10 : i1 to i8 loc("std/text/str.lin":175:12)
    llvm.store %sw11, %s3 : i8, !llvm.ptr loc("std/text/str.lin":175:12)
    cf.br ^b3 loc("std/text/str.lin":175:12)
  ^b3:
    %lw13 = llvm.load %s3 : !llvm.ptr -> i8 loc("std/text/str.lin":175:12)
    %lz13 = arith.constant 0 : i8 loc("std/text/str.lin":175:12)
    %v13 = arith.cmpi ne, %lw13, %lz13 : i8 loc("std/text/str.lin":175:12)
    cf.cond_br %v13, ^b4, ^b5 loc("std/text/str.lin":175:9)
  ^b4:
    %v16 = arith.constant 0 : i64 loc("std/text/str.lin":176:13)
    llvm.store %v16, %s4 : i64, !llvm.ptr loc("std/text/str.lin":176:13)
    cf.br ^b6 loc("std/text/str.lin":175:9)
  ^b5:
    %v20 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/text/str.lin":177:39)
    %v21 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/text/str.lin":177:45)
    %v22 = func.call @"lin.std.text;starts_a_character"(%v20, %v21) : (!llvm.ptr, i64) -> i1 loc("std/text/str.lin":177:20)
    %v23 = arith.constant 0 : i1 loc("std/text/str.lin":177:19)
    %v24 = arith.cmpi eq, %v22, %v23 : i1 loc("std/text/str.lin":177:19)
    cf.cond_br %v24, ^b7, ^b8 loc("std/text/str.lin":177:19)
  ^b6:
    %rl82 = arith.constant 24 : i64 loc("std/text/str.lin":175:9)
    "llvm.intr.memcpy"(%sret, %s4, %rl82) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/text/str.lin":175:9)
    func.return loc("std/text/str.lin":175:9)
  ^b7:
    %v26 = arith.constant 1 : i1 loc("std/text/str.lin":177:19)
    %sw27 = arith.extui %v26 : i1 to i8 loc("std/text/str.lin":177:19)
    llvm.store %sw27, %s5 : i8, !llvm.ptr loc("std/text/str.lin":177:19)
    cf.br ^b9 loc("std/text/str.lin":177:19)
  ^b8:
    %v29 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/text/str.lin":177:74)
    %v30 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/text/str.lin":177:80)
    %v31 = func.call @"lin.std.text;starts_a_character"(%v29, %v30) : (!llvm.ptr, i64) -> i1 loc("std/text/str.lin":177:55)
    %v32 = arith.constant 0 : i1 loc("std/text/str.lin":177:54)
    %v33 = arith.cmpi eq, %v31, %v32 : i1 loc("std/text/str.lin":177:54)
    %sw34 = arith.extui %v33 : i1 to i8 loc("std/text/str.lin":177:19)
    llvm.store %sw34, %s5 : i8, !llvm.ptr loc("std/text/str.lin":177:19)
    cf.br ^b9 loc("std/text/str.lin":177:19)
  ^b9:
    %lw36 = llvm.load %s5 : !llvm.ptr -> i8 loc("std/text/str.lin":177:19)
    %lz36 = arith.constant 0 : i8 loc("std/text/str.lin":177:19)
    %v36 = arith.cmpi ne, %lw36, %lz36 : i8 loc("std/text/str.lin":177:19)
    cf.cond_br %v36, ^b10, ^b11 loc("std/text/str.lin":177:16)
  ^b10:
    %v39 = arith.constant 0 : i64 loc("std/text/str.lin":178:13)
    llvm.store %v39, %s6 : i64, !llvm.ptr loc("std/text/str.lin":178:13)
    cf.br ^b12 loc("std/text/str.lin":177:16)
  ^b11:
    %v43 = arith.constant 1 : i64 loc("std/text/str.lin":180:13)
    llvm.store %v43, %s6 : i64, !llvm.ptr loc("std/text/str.lin":180:13)
    %v45 = arith.constant 8 : i64 loc("std/text/str.lin":180:13)
    %v46 = llvm.getelementptr %s6[%v45] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/text/str.lin":180:13)
    %v47 = arith.constant 0 : i64 loc("std/text/str.lin":180:19)
    %v49 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/text/str.lin":180:30)
    %v50 = arith.constant 0 : i64 loc("std/text/str.lin":180:30)
    %v52 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/text/str.lin":180:56)
    %v53 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/text/str.lin":180:69)
    %v54 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/text/str.lin":180:74)
    %v55 = arith.subi %v53, %v54 : i64 loc("std/text/str.lin":180:72)
    %k1 = arith.cmpi ult, %v53, %v54 : i64 loc("std/text/str.lin":180:72)
    cf.cond_br %k1, ^t1, ^c1 loc("std/text/str.lin":180:72)
  ^t1:
    %tk1 = arith.constant 0 : i32 loc("std/text/str.lin":180:72)
    %tf1 = llvm.mlir.addressof @linea_file4 : !llvm.ptr loc("std/text/str.lin":180:72)
    %tl1 = arith.constant 180 : i32 loc("std/text/str.lin":180:72)
    %tc1 = arith.constant 72 : i32 loc("std/text/str.lin":180:72)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/text/str.lin":180:72)
    llvm.unreachable loc("std/text/str.lin":180:72)
  ^c1:
    %p56 = arith.constant 0 : i64 loc("std/text/str.lin":180:72)
    %v56 = arith.addi %v55, %p56 : i64 loc("std/text/str.lin":180:72)
    func.call @"lin.std.mem;Slice[UInt8].subspan"(%rs57, %v49, %v52, %v56) : (!llvm.ptr, !llvm.ptr, i64, i64) -> () loc("std/text/str.lin":180:30)
    %sf59 = llvm.mlir.addressof @linea_file4 : !llvm.ptr loc("std/text/str.lin":180:80)
    %v59 = llvm.ptrtoint %sf59 : !llvm.ptr to i64 loc("std/text/str.lin":180:80)
    %v60 = arith.constant 0 : i64 loc("std/text/str.lin":180:80)
    llvm.store %v59, %s7 : i64, !llvm.ptr loc("std/text/str.lin":180:80)
    %sf63 = arith.constant 16 : i32 loc("std/text/str.lin":180:80)
    %v63 = arith.extui %sf63 : i32 to i64 loc("std/text/str.lin":180:80)
    %v64 = arith.constant 8 : i64 loc("std/text/str.lin":180:80)
    %v65 = llvm.getelementptr %s7[%v64] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/text/str.lin":180:80)
    llvm.store %v63, %v65 : i64, !llvm.ptr loc("std/text/str.lin":180:80)
    %sl67 = arith.constant 180 : i32 loc("std/text/str.lin":180:80)
    %v67 = arith.extui %sl67 : i32 to i64 loc("std/text/str.lin":180:80)
    %v68 = arith.constant 16 : i64 loc("std/text/str.lin":180:80)
    %v69 = llvm.getelementptr %s7[%v68] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/text/str.lin":180:80)
    %iw70 = arith.trunci %v67 : i64 to i32 loc("std/text/str.lin":180:80)
    llvm.store %iw70, %v69 : i32, !llvm.ptr loc("std/text/str.lin":180:80)
    %sc71 = arith.constant 80 : i32 loc("std/text/str.lin":180:80)
    %v71 = arith.extui %sc71 : i32 to i64 loc("std/text/str.lin":180:80)
    %v72 = arith.constant 20 : i64 loc("std/text/str.lin":180:80)
    %v73 = llvm.getelementptr %s7[%v72] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/text/str.lin":180:80)
    %iw74 = arith.trunci %v71 : i64 to i32 loc("std/text/str.lin":180:80)
    llvm.store %iw74, %v73 : i32, !llvm.ptr loc("std/text/str.lin":180:80)
    func.call @"lin.std.option;Option[std.mem.Slice[UInt8]].unwrap"(%rs75, %rs57, %s7) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/text/str.lin":180:30)
    %cl76 = arith.constant 16 : i64 loc("std/text/str.lin":180:19)
    "llvm.intr.memcpy"(%v46, %rs75, %cl76) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/text/str.lin":180:19)
    cf.br ^b12 loc("std/text/str.lin":177:16)
  ^b12:
    %cl79 = arith.constant 24 : i64 loc("std/text/str.lin":175:9)
    "llvm.intr.memcpy"(%s4, %s6, %cl79) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/text/str.lin":175:9)
    cf.br ^b6 loc("std/text/str.lin":175:9)
  }
  func.func private @"lin.std.option;Option[std.text.Str].unwrap_or"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 24 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 16 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 16 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 16 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 24 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    %pl1 = arith.constant 16 : i64
    "llvm.intr.memcpy"(%s1, %a1, %pl1) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    cf.br ^b0
  ^b0:
    %v1 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/option/option.lin":319:9)
    %v2 = arith.constant 1 : i64 loc("std/option/option.lin":319:9)
    %v3 = arith.cmpi eq, %v1, %v2 : i64 loc("std/option/option.lin":319:9)
    cf.cond_br %v3, ^b3, ^b2 loc("std/option/option.lin":319:9)
  ^b1:
    %rl23 = arith.constant 16 : i64 loc("std/option/option.lin":319:9)
    "llvm.intr.memcpy"(%sret, %s2, %rl23) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/option/option.lin":319:9)
    func.return loc("std/option/option.lin":319:9)
  ^b2:
    %v13 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/option/option.lin":319:9)
    %v14 = arith.constant 0 : i64 loc("std/option/option.lin":319:9)
    %v15 = arith.cmpi eq, %v13, %v14 : i64 loc("std/option/option.lin":319:9)
    cf.cond_br %v15, ^b5, ^b4 loc("std/option/option.lin":319:9)
  ^b3:
    %v5 = arith.constant 8 : i64 loc("std/option/option.lin":319:9)
    %v6 = llvm.getelementptr %s0[%v5] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/option/option.lin":319:9)
    %cl8 = arith.constant 16 : i64 loc("std/option/option.lin":319:9)
    "llvm.intr.memcpy"(%s3, %v6, %cl8) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/option/option.lin":319:9)
    %cl11 = arith.constant 16 : i64 loc("std/option/option.lin":319:9)
    "llvm.intr.memcpy"(%s2, %s3, %cl11) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/option/option.lin":319:9)
    cf.br ^b1 loc("std/option/option.lin":319:9)
  ^b4:
    %tk1 = arith.constant 3 : i32 loc("std/option/option.lin":319:9)
    %tf1 = llvm.mlir.addressof @linea_file8 : !llvm.ptr loc("std/option/option.lin":319:9)
    %tl1 = arith.constant 319 : i32 loc("std/option/option.lin":319:9)
    %tc1 = arith.constant 9 : i32 loc("std/option/option.lin":319:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/option/option.lin":319:9)
    llvm.unreachable loc("std/option/option.lin":319:9)
  ^b5:
    %cl19 = arith.constant 16 : i64 loc("std/option/option.lin":319:9)
    "llvm.intr.memcpy"(%s2, %s1, %cl19) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/option/option.lin":319:9)
    cf.br ^b1 loc("std/option/option.lin":319:9)
  }
  func.func private @"lin.std.mem;write_slice_fd"(%a0: !llvm.ptr, %a1: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i32 {alignment = 4 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    %pw1 = arith.trunci %a1 : i64 to i32
    llvm.store %pw1, %s1 : i32, !llvm.ptr
    cf.br ^b0
  ^b0:
    %lw0 = llvm.load %s1 : !llvm.ptr -> i32 loc("std/mem/fd.lin":76:22)
    %v0 = arith.extsi %lw0 : i32 to i64 loc("std/mem/fd.lin":76:22)
    %v1 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/fd.lin":76:52)
    %v2 = arith.constant 0 : i64 loc("std/mem/fd.lin":76:38)
    %v4 = llvm.load %v1 : !llvm.ptr -> i64 loc("std/mem/fd.lin":76:38)
    %v5 = func.call @"lin.std.mem.address;raw[UInt8]"(%v4) : (i64) -> i64 loc("std/mem/fd.lin":76:26)
    %v6 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/fd.lin":76:61)
    %v7 = func.call @"lin.std.mem;Slice[UInt8].length"(%v6) : (!llvm.ptr) -> i64 loc("std/mem/fd.lin":76:61)
    %va8_0 = arith.trunci %v0 : i64 to i32 loc("std/mem/fd.lin":76:5)
    %v8 = func.call @linea_write_some(%va8_0, %v5, %v7) : (i32, i64, i64) -> i64 loc("std/mem/fd.lin":76:5)
    func.return %v8 : i64 loc("std/mem/fd.lin":76:5)
  }
  func.func private @"lin.std.io.core;IoError.from_os"(%sret: !llvm.ptr, %a0: i64, %a1: i64, %a2: i64) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i32 {alignment = 4 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 40 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : i64, !llvm.ptr
    %pw1 = arith.trunci %a1 : i64 to i32
    llvm.store %pw1, %s1 : i32, !llvm.ptr
    llvm.store %a2, %s2 : i64, !llvm.ptr
    cf.br ^b0
  ^b0:
    %lw0 = llvm.load %s1 : !llvm.ptr -> i32 loc("std/io/core/error.lin":73:60)
    %v0 = arith.extsi %lw0 : i32 to i64 loc("std/io/core/error.lin":73:60)
    %va1_0 = arith.trunci %v0 : i64 to i32 loc("std/io/core/error.lin":73:42)
    %vr1 = func.call @linea_io_category(%va1_0) : (i32) -> i8 loc("std/io/core/error.lin":73:42)
    %v1 = arith.extui %vr1 : i8 to i64 loc("std/io/core/error.lin":73:42)
    %v2 = arith.constant 1 : i64 loc("std/io/core/error.lin":74:13)
    %v3 = arith.cmpi eq, %v1, %v2 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v3, ^b3, ^b2 loc("std/io/core/error.lin":73:36)
  ^b1:
    %v120 = llvm.load %s4 : !llvm.ptr -> i64 loc("std/io/core/error.lin":73:36)
    llvm.store %v120, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":73:9)
    %v123 = arith.constant 0 : i64 loc("std/io/core/error.lin":95:9)
    %v125 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/io/core/error.lin":95:24)
    llvm.store %v125, %s5 : i64, !llvm.ptr loc("std/io/core/error.lin":95:9)
    %v127 = arith.constant 8 : i64 loc("std/io/core/error.lin":95:9)
    %v128 = llvm.getelementptr %s5[%v127] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":95:9)
    %v129 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/io/core/error.lin":95:46)
    llvm.store %v129, %v128 : i64, !llvm.ptr loc("std/io/core/error.lin":95:9)
    %v131 = arith.constant 16 : i64 loc("std/io/core/error.lin":95:9)
    %v132 = llvm.getelementptr %s5[%v131] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":95:9)
    %v133 = arith.constant 1 : i64 loc("std/io/core/error.lin":95:63)
    llvm.store %v133, %v132 : i64, !llvm.ptr loc("std/io/core/error.lin":95:63)
    %v135 = arith.constant 8 : i64 loc("std/io/core/error.lin":95:63)
    %v136 = llvm.getelementptr %v132[%v135] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":95:63)
    %lw137 = llvm.load %s1 : !llvm.ptr -> i32 loc("std/io/core/error.lin":95:69)
    %v137 = arith.extsi %lw137 : i32 to i64 loc("std/io/core/error.lin":95:69)
    %iw138 = arith.trunci %v137 : i64 to i32 loc("std/io/core/error.lin":95:63)
    llvm.store %iw138, %v136 : i32, !llvm.ptr loc("std/io/core/error.lin":95:63)
    %v139 = arith.constant 32 : i64 loc("std/io/core/error.lin":95:9)
    %v140 = llvm.getelementptr %s5[%v139] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":95:9)
    %v141 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/io/core/error.lin":95:87)
    llvm.store %v141, %v140 : i64, !llvm.ptr loc("std/io/core/error.lin":95:9)
    %rl143 = arith.constant 40 : i64 loc("std/io/core/error.lin":95:9)
    "llvm.intr.memcpy"(%sret, %s5, %rl143) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":95:9)
    func.return loc("std/io/core/error.lin":95:9)
  ^b2:
    %v8 = arith.constant 2 : i64 loc("std/io/core/error.lin":75:13)
    %v9 = arith.cmpi eq, %v1, %v8 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v9, ^b5, ^b4 loc("std/io/core/error.lin":73:36)
  ^b3:
    %v5 = arith.constant 1 : i64 loc("std/io/core/error.lin":74:18)
    llvm.store %v5, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b4:
    %v14 = arith.constant 3 : i64 loc("std/io/core/error.lin":76:13)
    %v15 = arith.cmpi eq, %v1, %v14 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v15, ^b7, ^b6 loc("std/io/core/error.lin":73:36)
  ^b5:
    %v11 = arith.constant 2 : i64 loc("std/io/core/error.lin":75:18)
    llvm.store %v11, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b6:
    %v20 = arith.constant 4 : i64 loc("std/io/core/error.lin":77:13)
    %v21 = arith.cmpi eq, %v1, %v20 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v21, ^b9, ^b8 loc("std/io/core/error.lin":73:36)
  ^b7:
    %v17 = arith.constant 3 : i64 loc("std/io/core/error.lin":76:18)
    llvm.store %v17, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b8:
    %v26 = arith.constant 5 : i64 loc("std/io/core/error.lin":78:13)
    %v27 = arith.cmpi eq, %v1, %v26 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v27, ^b11, ^b10 loc("std/io/core/error.lin":73:36)
  ^b9:
    %v23 = arith.constant 4 : i64 loc("std/io/core/error.lin":77:18)
    llvm.store %v23, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b10:
    %v32 = arith.constant 6 : i64 loc("std/io/core/error.lin":79:13)
    %v33 = arith.cmpi eq, %v1, %v32 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v33, ^b13, ^b12 loc("std/io/core/error.lin":73:36)
  ^b11:
    %v29 = arith.constant 5 : i64 loc("std/io/core/error.lin":78:18)
    llvm.store %v29, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b12:
    %v38 = arith.constant 7 : i64 loc("std/io/core/error.lin":80:13)
    %v39 = arith.cmpi eq, %v1, %v38 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v39, ^b15, ^b14 loc("std/io/core/error.lin":73:36)
  ^b13:
    %v35 = arith.constant 6 : i64 loc("std/io/core/error.lin":79:18)
    llvm.store %v35, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b14:
    %v44 = arith.constant 8 : i64 loc("std/io/core/error.lin":81:13)
    %v45 = arith.cmpi eq, %v1, %v44 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v45, ^b17, ^b16 loc("std/io/core/error.lin":73:36)
  ^b15:
    %v41 = arith.constant 7 : i64 loc("std/io/core/error.lin":80:18)
    llvm.store %v41, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b16:
    %v50 = arith.constant 9 : i64 loc("std/io/core/error.lin":82:13)
    %v51 = arith.cmpi eq, %v1, %v50 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v51, ^b19, ^b18 loc("std/io/core/error.lin":73:36)
  ^b17:
    %v47 = arith.constant 8 : i64 loc("std/io/core/error.lin":81:18)
    llvm.store %v47, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b18:
    %v56 = arith.constant 10 : i64 loc("std/io/core/error.lin":83:13)
    %v57 = arith.cmpi eq, %v1, %v56 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v57, ^b21, ^b20 loc("std/io/core/error.lin":73:36)
  ^b19:
    %v53 = arith.constant 9 : i64 loc("std/io/core/error.lin":82:18)
    llvm.store %v53, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b20:
    %v62 = arith.constant 11 : i64 loc("std/io/core/error.lin":84:13)
    %v63 = arith.cmpi eq, %v1, %v62 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v63, ^b23, ^b22 loc("std/io/core/error.lin":73:36)
  ^b21:
    %v59 = arith.constant 10 : i64 loc("std/io/core/error.lin":83:19)
    llvm.store %v59, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b22:
    %v68 = arith.constant 12 : i64 loc("std/io/core/error.lin":85:13)
    %v69 = arith.cmpi eq, %v1, %v68 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v69, ^b25, ^b24 loc("std/io/core/error.lin":73:36)
  ^b23:
    %v65 = arith.constant 11 : i64 loc("std/io/core/error.lin":84:19)
    llvm.store %v65, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b24:
    %v74 = arith.constant 13 : i64 loc("std/io/core/error.lin":86:13)
    %v75 = arith.cmpi eq, %v1, %v74 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v75, ^b27, ^b26 loc("std/io/core/error.lin":73:36)
  ^b25:
    %v71 = arith.constant 12 : i64 loc("std/io/core/error.lin":85:19)
    llvm.store %v71, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b26:
    %v80 = arith.constant 14 : i64 loc("std/io/core/error.lin":87:13)
    %v81 = arith.cmpi eq, %v1, %v80 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v81, ^b29, ^b28 loc("std/io/core/error.lin":73:36)
  ^b27:
    %v77 = arith.constant 13 : i64 loc("std/io/core/error.lin":86:19)
    llvm.store %v77, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b28:
    %v86 = arith.constant 15 : i64 loc("std/io/core/error.lin":88:13)
    %v87 = arith.cmpi eq, %v1, %v86 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v87, ^b31, ^b30 loc("std/io/core/error.lin":73:36)
  ^b29:
    %v83 = arith.constant 14 : i64 loc("std/io/core/error.lin":87:19)
    llvm.store %v83, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b30:
    %v92 = arith.constant 16 : i64 loc("std/io/core/error.lin":89:13)
    %v93 = arith.cmpi eq, %v1, %v92 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v93, ^b33, ^b32 loc("std/io/core/error.lin":73:36)
  ^b31:
    %v89 = arith.constant 17 : i64 loc("std/io/core/error.lin":88:19)
    llvm.store %v89, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b32:
    %v98 = arith.constant 17 : i64 loc("std/io/core/error.lin":90:13)
    %v99 = arith.cmpi eq, %v1, %v98 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v99, ^b35, ^b34 loc("std/io/core/error.lin":73:36)
  ^b33:
    %v95 = arith.constant 18 : i64 loc("std/io/core/error.lin":89:19)
    llvm.store %v95, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b34:
    %v104 = arith.constant 18 : i64 loc("std/io/core/error.lin":91:13)
    %v105 = arith.cmpi eq, %v1, %v104 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v105, ^b37, ^b36 loc("std/io/core/error.lin":73:36)
  ^b35:
    %v101 = arith.constant 19 : i64 loc("std/io/core/error.lin":90:19)
    llvm.store %v101, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b36:
    %v110 = arith.constant 19 : i64 loc("std/io/core/error.lin":92:13)
    %v111 = arith.cmpi eq, %v1, %v110 : i64 loc("std/io/core/error.lin":73:36)
    cf.cond_br %v111, ^b39, ^b38 loc("std/io/core/error.lin":73:36)
  ^b37:
    %v107 = arith.constant 20 : i64 loc("std/io/core/error.lin":91:19)
    llvm.store %v107, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b38:
    %v116 = arith.constant 0 : i64 loc("std/io/core/error.lin":93:18)
    llvm.store %v116, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  ^b39:
    %v113 = arith.constant 21 : i64 loc("std/io/core/error.lin":92:19)
    llvm.store %v113, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":73:36)
    cf.br ^b1 loc("std/io/core/error.lin":73:36)
  }
  func.func private @"lin.std.text;Str.length"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/text/str.lin":127:9)
    %v1 = arith.constant 0 : i64 loc("std/text/str.lin":127:9)
    %v3 = func.call @"lin.std.mem;Slice[UInt8].length"(%v0) : (!llvm.ptr) -> i64 loc("std/text/str.lin":127:9)
    func.return %v3 : i64 loc("std/text/str.lin":127:9)
  }
  func.func private @"lin.std.text;starts_a_character"(%a0: !llvm.ptr, %a1: i64) -> i1 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 1 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : i64, !llvm.ptr
    %rz13 = arith.constant 16 : i64
    %rs13 = llvm.alloca %rz13 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/text/str.lin":243:8)
    %v1 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/text/str.lin":243:14)
    %v2 = func.call @"lin.std.text;Str.length"(%v1) : (!llvm.ptr) -> i64 loc("std/text/str.lin":243:14)
    %v3 = arith.cmpi uge, %v0, %v2 : i64 loc("std/text/str.lin":243:8)
    cf.cond_br %v3, ^b1, ^b2 loc("std/text/str.lin":243:5)
  ^b1:
    %v5 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/text/str.lin":244:9)
    %v6 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/text/str.lin":244:15)
    %v7 = func.call @"lin.std.text;Str.length"(%v6) : (!llvm.ptr) -> i64 loc("std/text/str.lin":244:15)
    %v8 = arith.cmpi eq, %v5, %v7 : i64 loc("std/text/str.lin":244:9)
    %sw9 = arith.extui %v8 : i1 to i8 loc("std/text/str.lin":243:5)
    llvm.store %sw9, %s2 : i8, !llvm.ptr loc("std/text/str.lin":243:5)
    cf.br ^b3 loc("std/text/str.lin":243:5)
  ^b2:
    %v11 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/text/str.lin":246:15)
    %v12 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/text/str.lin":246:22)
    func.call @"lin.std.text;Str.byte"(%rs13, %v11, %v12) : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/text/str.lin":246:15)
    %v14 = llvm.load %rs13 : !llvm.ptr -> i64 loc("std/text/str.lin":246:9)
    %v15 = arith.constant 1 : i64 loc("std/text/str.lin":246:9)
    %v16 = arith.cmpi eq, %v14, %v15 : i64 loc("std/text/str.lin":246:9)
    cf.cond_br %v16, ^b6, ^b5 loc("std/text/str.lin":246:9)
  ^b3:
    %lw48 = llvm.load %s2 : !llvm.ptr -> i8 loc("std/text/str.lin":243:5)
    %lz48 = arith.constant 0 : i8 loc("std/text/str.lin":243:5)
    %v48 = arith.cmpi ne, %lw48, %lz48 : i8 loc("std/text/str.lin":243:5)
    func.return %v48 : i1 loc("std/text/str.lin":243:5)
  ^b4:
    %lw45 = llvm.load %s3 : !llvm.ptr -> i8 loc("std/text/str.lin":246:9)
    %lz45 = arith.constant 0 : i8 loc("std/text/str.lin":246:9)
    %v45 = arith.cmpi ne, %lw45, %lz45 : i8 loc("std/text/str.lin":246:9)
    %sw46 = arith.extui %v45 : i1 to i8 loc("std/text/str.lin":243:5)
    llvm.store %sw46, %s2 : i8, !llvm.ptr loc("std/text/str.lin":243:5)
    cf.br ^b3 loc("std/text/str.lin":243:5)
  ^b5:
    %v37 = llvm.load %rs13 : !llvm.ptr -> i64 loc("std/text/str.lin":246:9)
    %v38 = arith.constant 0 : i64 loc("std/text/str.lin":246:9)
    %v39 = arith.cmpi eq, %v37, %v38 : i64 loc("std/text/str.lin":246:9)
    cf.cond_br %v39, ^b11, ^b10 loc("std/text/str.lin":246:9)
  ^b6:
    %v18 = arith.constant 8 : i64 loc("std/text/str.lin":246:9)
    %v19 = llvm.getelementptr %rs13[%v18] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/text/str.lin":246:9)
    %iw20 = llvm.load %v19 : !llvm.ptr -> i8 loc("std/text/str.lin":246:9)
    %v20 = arith.extui %iw20 : i8 to i64 loc("std/text/str.lin":246:9)
    %sw21 = arith.trunci %v20 : i64 to i8 loc("std/text/str.lin":246:9)
    llvm.store %sw21, %s4 : i8, !llvm.ptr loc("std/text/str.lin":246:9)
    %lw22 = llvm.load %s4 : !llvm.ptr -> i8 loc("std/text/str.lin":247:24)
    %v22 = arith.extui %lw22 : i8 to i64 loc("std/text/str.lin":247:24)
    %v23 = arith.constant 128 : i64 loc("std/text/str.lin":247:28)
    %v24 = arith.cmpi ult, %v22, %v23 : i64 loc("std/text/str.lin":247:24)
    cf.cond_br %v24, ^b7, ^b8 loc("std/text/str.lin":247:24)
  ^b7:
    %v26 = arith.constant 1 : i1 loc("std/text/str.lin":247:24)
    %sw27 = arith.extui %v26 : i1 to i8 loc("std/text/str.lin":247:24)
    llvm.store %sw27, %s5 : i8, !llvm.ptr loc("std/text/str.lin":247:24)
    cf.br ^b9 loc("std/text/str.lin":247:24)
  ^b8:
    %lw29 = llvm.load %s4 : !llvm.ptr -> i8 loc("std/text/str.lin":247:35)
    %v29 = arith.extui %lw29 : i8 to i64 loc("std/text/str.lin":247:35)
    %v30 = arith.constant 191 : i64 loc("std/text/str.lin":247:39)
    %v31 = arith.cmpi ugt, %v29, %v30 : i64 loc("std/text/str.lin":247:35)
    %sw32 = arith.extui %v31 : i1 to i8 loc("std/text/str.lin":247:24)
    llvm.store %sw32, %s5 : i8, !llvm.ptr loc("std/text/str.lin":247:24)
    cf.br ^b9 loc("std/text/str.lin":247:24)
  ^b9:
    %lw34 = llvm.load %s5 : !llvm.ptr -> i8 loc("std/text/str.lin":247:24)
    %lz34 = arith.constant 0 : i8 loc("std/text/str.lin":247:24)
    %v34 = arith.cmpi ne, %lw34, %lz34 : i8 loc("std/text/str.lin":247:24)
    %sw35 = arith.extui %v34 : i1 to i8 loc("std/text/str.lin":246:9)
    llvm.store %sw35, %s3 : i8, !llvm.ptr loc("std/text/str.lin":246:9)
    cf.br ^b4 loc("std/text/str.lin":246:9)
  ^b10:
    %tk1 = arith.constant 3 : i32 loc("std/text/str.lin":246:9)
    %tf1 = llvm.mlir.addressof @linea_file4 : !llvm.ptr loc("std/text/str.lin":246:9)
    %tl1 = arith.constant 246 : i32 loc("std/text/str.lin":246:9)
    %tc1 = arith.constant 9 : i32 loc("std/text/str.lin":246:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/text/str.lin":246:9)
    llvm.unreachable loc("std/text/str.lin":246:9)
  ^b11:
    %v41 = arith.constant 0 : i1 loc("std/text/str.lin":249:21)
    %sw42 = arith.extui %v41 : i1 to i8 loc("std/text/str.lin":246:9)
    llvm.store %sw42, %s3 : i8, !llvm.ptr loc("std/text/str.lin":246:9)
    cf.br ^b4 loc("std/text/str.lin":246:9)
  }
  func.func private @"lin.std.mem.address;raw[UInt8]"(%a0: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : i64, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/mem/address/address.lin":29:32)
    llvm.store %v0, %s1 : i64, !llvm.ptr loc("std/mem/address/address.lin":29:5)
    %v2 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/address/address.lin":30:5)
    func.return %v2 : i64 loc("std/mem/address/address.lin":30:5)
  }
  func.func private @"lin.std.text;Str.byte"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: i64) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 16 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : i64, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/text/str.lin":138:12)
    %v1 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/text/str.lin":138:17)
    %v2 = func.call @"lin.std.text;Str.length"(%v1) : (!llvm.ptr) -> i64 loc("std/text/str.lin":138:17)
    %v3 = arith.cmpi uge, %v0, %v2 : i64 loc("std/text/str.lin":138:12)
    cf.cond_br %v3, ^b1, ^b2 loc("std/text/str.lin":138:9)
  ^b1:
    %v6 = arith.constant 0 : i64 loc("std/text/str.lin":139:13)
    llvm.store %v6, %s2 : i64, !llvm.ptr loc("std/text/str.lin":139:13)
    cf.br ^b3 loc("std/text/str.lin":138:9)
  ^b2:
    %v10 = arith.constant 1 : i64 loc("std/text/str.lin":141:13)
    llvm.store %v10, %s2 : i64, !llvm.ptr loc("std/text/str.lin":141:13)
    %v12 = arith.constant 8 : i64 loc("std/text/str.lin":141:13)
    %v13 = llvm.getelementptr %s2[%v12] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/text/str.lin":141:13)
    %v14 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/text/str.lin":141:19)
    %v15 = arith.constant 0 : i64 loc("std/text/str.lin":141:19)
    %v17 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/text/str.lin":141:19)
    %v18 = arith.constant 1 : i64 loc("std/text/str.lin":141:19)
    %v19 = arith.constant 0 : i64 loc("std/text/str.lin":141:19)
    %v21 = llvm.load %v14 : !llvm.ptr -> i64 loc("std/text/str.lin":141:19)
    %v22 = arith.constant 8 : i64 loc("std/text/str.lin":141:19)
    %v23 = llvm.getelementptr %v14[%v22] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/text/str.lin":141:19)
    %v24 = llvm.load %v23 : !llvm.ptr -> i64 loc("std/text/str.lin":141:19)
    %v25 = arith.cmpi ult, %v17, %v24 : i64 loc("std/text/str.lin":141:19)
    %k1z = arith.constant true loc("std/text/str.lin":141:19)
    %k1 = arith.xori %v25, %k1z : i1 loc("std/text/str.lin":141:19)
    cf.cond_br %k1, ^t1, ^c1 loc("std/text/str.lin":141:19)
  ^t1:
    %tk1 = arith.constant 6 : i32 loc("std/text/str.lin":141:19)
    %tf1 = llvm.mlir.addressof @linea_file4 : !llvm.ptr loc("std/text/str.lin":141:19)
    %tl1 = arith.constant 141 : i32 loc("std/text/str.lin":141:19)
    %tc1 = arith.constant 19 : i32 loc("std/text/str.lin":141:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/text/str.lin":141:19)
    llvm.unreachable loc("std/text/str.lin":141:19)
  ^c1:
    %v26 = arith.ori %v25, %v25 : i1 loc("std/text/str.lin":141:19)
    %m27 = "llvm.intr.umul.with.overflow"(%v24, %v18) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/text/str.lin":141:19)
    %v27 = llvm.extractvalue %m27[0] : !llvm.struct<(i64, i1)> loc("std/text/str.lin":141:19)
    %k2 = llvm.extractvalue %m27[1] : !llvm.struct<(i64, i1)> loc("std/text/str.lin":141:19)
    cf.cond_br %k2, ^t2, ^c2 loc("std/text/str.lin":141:19)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("std/text/str.lin":141:19)
    %tf2 = llvm.mlir.addressof @linea_file4 : !llvm.ptr loc("std/text/str.lin":141:19)
    %tl2 = arith.constant 141 : i32 loc("std/text/str.lin":141:19)
    %tc2 = arith.constant 19 : i32 loc("std/text/str.lin":141:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/text/str.lin":141:19)
    llvm.unreachable loc("std/text/str.lin":141:19)
  ^c2:
    %p28 = arith.constant 0 : i64 loc("std/text/str.lin":141:19)
    %v28 = arith.addi %v27, %p28 : i64 loc("std/text/str.lin":141:19)
    %m29 = "llvm.intr.umul.with.overflow"(%v17, %v18) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/text/str.lin":141:19)
    %v29 = llvm.extractvalue %m29[0] : !llvm.struct<(i64, i1)> loc("std/text/str.lin":141:19)
    %k3 = llvm.extractvalue %m29[1] : !llvm.struct<(i64, i1)> loc("std/text/str.lin":141:19)
    cf.cond_br %k3, ^t3, ^c3 loc("std/text/str.lin":141:19)
  ^t3:
    %tk3 = arith.constant 0 : i32 loc("std/text/str.lin":141:19)
    %tf3 = llvm.mlir.addressof @linea_file4 : !llvm.ptr loc("std/text/str.lin":141:19)
    %tl3 = arith.constant 141 : i32 loc("std/text/str.lin":141:19)
    %tc3 = arith.constant 19 : i32 loc("std/text/str.lin":141:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/text/str.lin":141:19)
    llvm.unreachable loc("std/text/str.lin":141:19)
  ^c3:
    %p30 = arith.constant 0 : i64 loc("std/text/str.lin":141:19)
    %v30 = arith.addi %v29, %p30 : i64 loc("std/text/str.lin":141:19)
    %v31 = arith.constant 1 : i64 loc("std/text/str.lin":141:19)
    %v32 = arith.addi %v29, %v31 : i64 loc("std/text/str.lin":141:19)
    %k4 = arith.cmpi ult, %v32, %v29 : i64 loc("std/text/str.lin":141:19)
    cf.cond_br %k4, ^t4, ^c4 loc("std/text/str.lin":141:19)
  ^t4:
    %tk4 = arith.constant 0 : i32 loc("std/text/str.lin":141:19)
    %tf4 = llvm.mlir.addressof @linea_file4 : !llvm.ptr loc("std/text/str.lin":141:19)
    %tl4 = arith.constant 141 : i32 loc("std/text/str.lin":141:19)
    %tc4 = arith.constant 19 : i32 loc("std/text/str.lin":141:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/text/str.lin":141:19)
    llvm.unreachable loc("std/text/str.lin":141:19)
  ^c4:
    %p33 = arith.constant 0 : i64 loc("std/text/str.lin":141:19)
    %v33 = arith.addi %v32, %p33 : i64 loc("std/text/str.lin":141:19)
    %v34 = arith.cmpi ule, %v32, %v27 : i64 loc("std/text/str.lin":141:19)
    %k5z = arith.constant true loc("std/text/str.lin":141:19)
    %k5 = arith.xori %v34, %k5z : i1 loc("std/text/str.lin":141:19)
    cf.cond_br %k5, ^t5, ^c5 loc("std/text/str.lin":141:19)
  ^t5:
    %tk5 = arith.constant 6 : i32 loc("std/text/str.lin":141:19)
    %tf5 = llvm.mlir.addressof @linea_file4 : !llvm.ptr loc("std/text/str.lin":141:19)
    %tl5 = arith.constant 141 : i32 loc("std/text/str.lin":141:19)
    %tc5 = arith.constant 19 : i32 loc("std/text/str.lin":141:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk5, %tf5, %tl5, %tc5) : (i32, !llvm.ptr, i32, i32) -> () loc("std/text/str.lin":141:19)
    llvm.unreachable loc("std/text/str.lin":141:19)
  ^c5:
    %v35 = arith.ori %v34, %v34 : i1 loc("std/text/str.lin":141:19)
    %v36 = arith.addi %v21, %v29 : i64 loc("std/text/str.lin":141:19)
    %ib37 = llvm.inttoptr %v21 : i64 to !llvm.ptr loc("std/text/str.lin":141:19)
    %v37 = llvm.getelementptr %ib37[%v29] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/text/str.lin":141:19)
    %iw38 = llvm.load %v37 : !llvm.ptr -> i8 loc("std/text/str.lin":141:19)
    %v38 = arith.extui %iw38 : i8 to i64 loc("std/text/str.lin":141:19)
    %iw39 = arith.trunci %v38 : i64 to i8 loc("std/text/str.lin":141:13)
    llvm.store %iw39, %v13 : i8, !llvm.ptr loc("std/text/str.lin":141:13)
    cf.br ^b3 loc("std/text/str.lin":138:9)
  ^b3:
    %rl42 = arith.constant 16 : i64 loc("std/text/str.lin":138:9)
    "llvm.intr.memcpy"(%sret, %s2, %rl42) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/text/str.lin":138:9)
    func.return loc("std/text/str.lin":138:9)
  }
  func.func @main(%argc: i32, %argv: !llvm.ptr) -> i32 {
    func.call @linea_set_args(%argc, %argv) : (i32, !llvm.ptr) -> ()
    %status = func.call @"lin.;main"() : () -> i64
    %status32 = arith.trunci %status : i64 to i32
    func.return %status32 : i32
  }
}
