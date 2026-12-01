!linea_static0 = !llvm.struct<packed (i64, i64)>
module {
  func.func private @llvm.is.constant.i1(i1) -> i1
  func.func private @llvm.assume(i1)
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
  llvm.mlir.global internal constant @linea_file0("tests/text/a_slice_refuses_to_split_a_character.lin\00") : !llvm.array<52 x i8>
  llvm.mlir.global internal constant @linea_file1("std/text/str.lin\00") : !llvm.array<17 x i8>
  llvm.mlir.global internal constant @linea_file2("std/io/core/output.lin\00") : !llvm.array<23 x i8>
  llvm.mlir.global internal constant @linea_file3("std/mem/slice.lin\00") : !llvm.array<18 x i8>
  llvm.mlir.global internal constant @linea_file4("std/option/option.lin\00") : !llvm.array<22 x i8>
  llvm.mlir.global internal constant @linea_file5("std/io/core/descriptor.lin\00") : !llvm.array<27 x i8>
  llvm.mlir.global internal constant @linea_file6("std/mem/vec.lin\00") : !llvm.array<16 x i8>
  llvm.mlir.global internal constant @linea_file7("std/fmt/render.lin\00") : !llvm.array<19 x i8>
  llvm.mlir.global internal constant @linea_file8("std/mem/allocator.lin\00") : !llvm.array<22 x i8>
  llvm.mlir.global internal constant @linea_file9("std/io/core/byte_writer.lin\00") : !llvm.array<28 x i8>
  llvm.mlir.global internal constant @linea_file10("std/convert/into.lin\00") : !llvm.array<21 x i8>
  llvm.mlir.global internal constant @linea_file11("std/mem/slots.lin\00") : !llvm.array<18 x i8>
  llvm.mlir.global internal constant @linea_file12("std/io/core/error.lin\00") : !llvm.array<22 x i8>
  llvm.mlir.global internal constant @linea_file13("std/mem/address/address.lin\00") : !llvm.array<28 x i8>
  llvm.mlir.global internal constant @linea_file14("std/release/release.lin\00") : !llvm.array<24 x i8>
  llvm.mlir.global internal constant @linea_file15("std/fmt/decimal.lin\00") : !llvm.array<20 x i8>
  llvm.mlir.global internal constant @linea_file16("std/mem/fd.lin\00") : !llvm.array<15 x i8>
  llvm.mlir.global internal constant @linea_file17("std/mem/buffer.lin\00") : !llvm.array<19 x i8>
  llvm.mlir.global internal constant @linea_file18("std/iter/iter.lin\00") : !llvm.array<18 x i8>
  llvm.mlir.global internal constant @linea_file19("std/range/range.lin\00") : !llvm.array<20 x i8>
  llvm.mlir.global internal constant @linea_str0("Ol\C3\A1!") : !llvm.array<5 x i8>
  llvm.mlir.global internal constant @linea_str1("error: ") : !llvm.array<7 x i8>
  llvm.mlir.global internal constant @linea_str2("called Option.unwrap on None") : !llvm.array<28 x i8>
  llvm.mlir.global internal constant @linea_str3("\0A") : !llvm.array<1 x i8>
  llvm.mlir.global internal constant @linea_str4("") : !llvm.array<0 x i8>
  llvm.mlir.global internal constant @linea_str5(" failed (") : !llvm.array<9 x i8>
  llvm.mlir.global internal constant @linea_str6(") after ") : !llvm.array<8 x i8>
  llvm.mlir.global internal constant @linea_str7(" bytes") : !llvm.array<6 x i8>
  llvm.mlir.global internal constant @linea_str8("; errno ") : !llvm.array<8 x i8>
  llvm.mlir.global internal constant @linea_str9("Read") : !llvm.array<4 x i8>
  llvm.mlir.global internal constant @linea_str10("Write") : !llvm.array<5 x i8>
  llvm.mlir.global internal constant @linea_str11("Flush") : !llvm.array<5 x i8>
  llvm.mlir.global internal constant @linea_str12("Close") : !llvm.array<5 x i8>
  llvm.mlir.global internal constant @linea_str13("Open") : !llvm.array<4 x i8>
  llvm.mlir.global internal constant @linea_str14("Create") : !llvm.array<6 x i8>
  llvm.mlir.global internal constant @linea_str15("Metadata") : !llvm.array<8 x i8>
  llvm.mlir.global internal constant @linea_str16("Permissions") : !llvm.array<11 x i8>
  llvm.mlir.global internal constant @linea_str17("Publish") : !llvm.array<7 x i8>
  llvm.mlir.global internal constant @linea_str18("Remove") : !llvm.array<6 x i8>
  llvm.mlir.global internal constant @linea_str19("Random") : !llvm.array<6 x i8>
  llvm.mlir.global internal constant @linea_str20("Listen") : !llvm.array<6 x i8>
  llvm.mlir.global internal constant @linea_str21("Accept") : !llvm.array<6 x i8>
  llvm.mlir.global internal constant @linea_str22("Connect") : !llvm.array<7 x i8>
  llvm.mlir.global internal constant @linea_str23("Resolve") : !llvm.array<7 x i8>
  llvm.mlir.global internal constant @linea_str24("Configure") : !llvm.array<9 x i8>
  llvm.mlir.global internal constant @linea_str25("Spawn") : !llvm.array<5 x i8>
  llvm.mlir.global internal constant @linea_str26("Wait") : !llvm.array<4 x i8>
  llvm.mlir.global internal constant @linea_str27("Kill") : !llvm.array<4 x i8>
  llvm.mlir.global internal constant @linea_str28("Other") : !llvm.array<5 x i8>
  llvm.mlir.global internal constant @linea_str29("NotFound") : !llvm.array<8 x i8>
  llvm.mlir.global internal constant @linea_str30("PermissionDenied") : !llvm.array<16 x i8>
  llvm.mlir.global internal constant @linea_str31("AlreadyExists") : !llvm.array<13 x i8>
  llvm.mlir.global internal constant @linea_str32("WouldBlock") : !llvm.array<10 x i8>
  llvm.mlir.global internal constant @linea_str33("BrokenPipe") : !llvm.array<10 x i8>
  llvm.mlir.global internal constant @linea_str34("Interrupted") : !llvm.array<11 x i8>
  llvm.mlir.global internal constant @linea_str35("InvalidInput") : !llvm.array<12 x i8>
  llvm.mlir.global internal constant @linea_str36("NotDirectory") : !llvm.array<12 x i8>
  llvm.mlir.global internal constant @linea_str37("IsDirectory") : !llvm.array<11 x i8>
  llvm.mlir.global internal constant @linea_str38("Unsupported") : !llvm.array<11 x i8>
  llvm.mlir.global internal constant @linea_str39("NoSpace") : !llvm.array<7 x i8>
  llvm.mlir.global internal constant @linea_str40("ResourceExhausted") : !llvm.array<17 x i8>
  llvm.mlir.global internal constant @linea_str41("Symlink") : !llvm.array<7 x i8>
  llvm.mlir.global internal constant @linea_str42("InvalidDescriptor") : !llvm.array<17 x i8>
  llvm.mlir.global internal constant @linea_str43("NoProgress") : !llvm.array<10 x i8>
  llvm.mlir.global internal constant @linea_str44("InvalidProgress") : !llvm.array<15 x i8>
  llvm.mlir.global internal constant @linea_str45("TimedOut") : !llvm.array<8 x i8>
  llvm.mlir.global internal constant @linea_str46("ConnectionReset") : !llvm.array<15 x i8>
  llvm.mlir.global internal constant @linea_str47("ConnectionRefused") : !llvm.array<17 x i8>
  llvm.mlir.global internal constant @linea_str48("AddressInUse") : !llvm.array<12 x i8>
  llvm.mlir.global internal constant @linea_str49("NameTooLong") : !llvm.array<11 x i8>
  llvm.mlir.global internal constant @linea_str50("-") : !llvm.array<1 x i8>
  llvm.mlir.global internal constant @linea_str51("00010203040506070809101112131415161718192021222324252627282930313233343536373839404142434445464748495051525354555657585960616263646566676869707172737475767778798081828384858687888990919293949596979899") : !llvm.array<200 x i8>
  llvm.mlir.global internal constant @linea_str52("0") : !llvm.array<1 x i8>
  llvm.mlir.global internal constant @linea_static0() {addr_space = 0 : i32, alignment = 8 : i64} : !linea_static0 {
    %s0 = llvm.mlir.undef : !linea_static0
    %a0 = llvm.mlir.addressof @linea_str51 : !llvm.ptr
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
  func.func private @linea_alloc(i64, i64) -> i64
  func.func private @linea_free(i64, i64, i64)
  func.func private @"lin.;main"() -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 16 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 16 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 1 : i64
    %s5 = llvm.alloca %z5 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 16 : i64
    %s6 = llvm.alloca %z6 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z7 = arith.constant 1 : i64
    %s7 = llvm.alloca %z7 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z8 = arith.constant 1 : i64
    %s8 = llvm.alloca %z8 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z9 = arith.constant 16 : i64
    %s9 = llvm.alloca %z9 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z10 = arith.constant 1 : i64
    %s10 = llvm.alloca %z10 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z11 = arith.constant 1 : i64
    %s11 = llvm.alloca %z11 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z12 = arith.constant 16 : i64
    %s12 = llvm.alloca %z12 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z13 = arith.constant 1 : i64
    %s13 = llvm.alloca %z13 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z14 = arith.constant 1 : i64
    %s14 = llvm.alloca %z14 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z15 = arith.constant 16 : i64
    %s15 = llvm.alloca %z15 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z16 = arith.constant 48 : i64
    %s16 = llvm.alloca %z16 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz12 = arith.constant 24 : i64
    %rs12 = llvm.alloca %rz12 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz38 = arith.constant 24 : i64
    %rs38 = llvm.alloca %rz38 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz64 = arith.constant 24 : i64
    %rs64 = llvm.alloca %rz64 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz90 = arith.constant 24 : i64
    %rs90 = llvm.alloca %rz90 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz115 = arith.constant 24 : i64
    %rs115 = llvm.alloca %rz115 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %ba1 = llvm.mlir.addressof @linea_str0 : !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":15:13)
    %v1 = llvm.ptrtoint %ba1 : !llvm.ptr to i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":15:13)
    %v2 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":15:13)
    llvm.store %v1, %s0 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":15:13)
    %v5 = arith.constant 5 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":15:13)
    %v6 = arith.constant 8 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":15:13)
    %v7 = llvm.getelementptr %s0[%v6] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/a_slice_refuses_to_split_a_character.lin":15:13)
    llvm.store %v5, %v7 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":15:13)
    %v10 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:43)
    %v11 = arith.constant 2 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:46)
    func.call @"lin.std.text;Str.slice"(%rs12, %s0, %v10, %v11) : (!llvm.ptr, !llvm.ptr, i64, i64) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:30)
    %v13 = llvm.load %rs12 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    %v14 = arith.constant 1 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    %v15 = arith.cmpi eq, %v13, %v14 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    cf.cond_br %v15, ^b3, ^b2 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
  ^b1:
    %v33 = llvm.load %s2 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    llvm.store %v33, %s1 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:5)
    %v36 = arith.constant 2 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:44)
    %v37 = arith.constant 3 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:47)
    func.call @"lin.std.text;Str.slice"(%rs38, %s0, %v36, %v37) : (!llvm.ptr, !llvm.ptr, i64, i64) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:31)
    %v39 = llvm.load %rs38 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    %v40 = arith.constant 1 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    %v41 = arith.cmpi eq, %v39, %v40 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    cf.cond_br %v41, ^b8, ^b7 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
  ^b2:
    %v25 = llvm.load %rs12 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    %v26 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    %v27 = arith.cmpi eq, %v25, %v26 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    cf.cond_br %v27, ^b5, ^b4 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
  ^b3:
    %v17 = arith.constant 8 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    %v18 = llvm.getelementptr %rs12[%v17] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    %cl20 = arith.constant 16 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    "llvm.intr.memcpy"(%s3, %v18, %cl20) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    %v22 = func.call @"lin.std.text;Str.length"(%s3) : (!llvm.ptr) -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":19:20)
    llvm.store %v22, %s2 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    cf.br ^b1 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
  ^b4:
    %tk1 = arith.constant 3 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    %tf1 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    %tl1 = arith.constant 18 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    %tc1 = arith.constant 24 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    llvm.unreachable loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
  ^b5:
    %v29 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":20:17)
    llvm.store %v29, %s2 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
    cf.br ^b1 loc("tests/text/a_slice_refuses_to_split_a_character.lin":18:24)
  ^b6:
    %v58 = llvm.load %s5 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    llvm.store %v58, %s4 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:5)
    %v61 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:44)
    %v63 = func.call @"lin.std.text;Str.length"(%s0) : (!llvm.ptr) -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:47)
    func.call @"lin.std.text;Str.slice"(%rs64, %s0, %v61, %v63) : (!llvm.ptr, !llvm.ptr, i64, i64) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:31)
    %v65 = llvm.load %rs64 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    %v66 = arith.constant 1 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    %v67 = arith.cmpi eq, %v65, %v66 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    cf.cond_br %v67, ^b13, ^b12 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
  ^b7:
    %v50 = llvm.load %rs38 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    %v51 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    %v52 = arith.cmpi eq, %v50, %v51 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    cf.cond_br %v52, ^b10, ^b9 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
  ^b8:
    %v43 = arith.constant 8 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    %v44 = llvm.getelementptr %rs38[%v43] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    %cl46 = arith.constant 16 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    "llvm.intr.memcpy"(%s6, %v44, %cl46) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    %v47 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":25:20)
    llvm.store %v47, %s5 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    cf.br ^b6 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
  ^b9:
    %tk2 = arith.constant 3 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    %tf2 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    %tl2 = arith.constant 24 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    %tc2 = arith.constant 25 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    llvm.unreachable loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
  ^b10:
    %v54 = arith.constant 1 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":26:17)
    llvm.store %v54, %s5 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
    cf.br ^b6 loc("tests/text/a_slice_refuses_to_split_a_character.lin":24:25)
  ^b11:
    %v85 = llvm.load %s8 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    llvm.store %v85, %s7 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:5)
    %v88 = arith.constant 3 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:48)
    %v89 = arith.constant 2 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:51)
    func.call @"lin.std.text;Str.slice"(%rs90, %s0, %v88, %v89) : (!llvm.ptr, !llvm.ptr, i64, i64) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:35)
    %v91 = llvm.load %rs90 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    %v92 = arith.constant 1 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    %v93 = arith.cmpi eq, %v91, %v92 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    cf.cond_br %v93, ^b18, ^b17 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
  ^b12:
    %v77 = llvm.load %rs64 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    %v78 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    %v79 = arith.cmpi eq, %v77, %v78 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    cf.cond_br %v79, ^b15, ^b14 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
  ^b13:
    %v69 = arith.constant 8 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    %v70 = llvm.getelementptr %rs64[%v69] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    %cl72 = arith.constant 16 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    "llvm.intr.memcpy"(%s9, %v70, %cl72) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    %v74 = func.call @"lin.std.text;Str.length"(%s9) : (!llvm.ptr) -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":32:20)
    llvm.store %v74, %s8 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    cf.br ^b11 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
  ^b14:
    %tk3 = arith.constant 3 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    %tf3 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    %tl3 = arith.constant 31 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    %tc3 = arith.constant 25 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    llvm.unreachable loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
  ^b15:
    %v81 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":33:17)
    llvm.store %v81, %s8 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
    cf.br ^b11 loc("tests/text/a_slice_refuses_to_split_a_character.lin":31:25)
  ^b16:
    %v110 = llvm.load %s11 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    llvm.store %v110, %s10 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:5)
    %v113 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:43)
    %v114 = arith.constant 99 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:46)
    func.call @"lin.std.text;Str.slice"(%rs115, %s0, %v113, %v114) : (!llvm.ptr, !llvm.ptr, i64, i64) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:30)
    %v116 = llvm.load %rs115 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    %v117 = arith.constant 1 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    %v118 = arith.cmpi eq, %v116, %v117 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    cf.cond_br %v118, ^b23, ^b22 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
  ^b17:
    %v102 = llvm.load %rs90 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    %v103 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    %v104 = arith.cmpi eq, %v102, %v103 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    cf.cond_br %v104, ^b20, ^b19 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
  ^b18:
    %v95 = arith.constant 8 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    %v96 = llvm.getelementptr %rs90[%v95] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    %cl98 = arith.constant 16 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    "llvm.intr.memcpy"(%s12, %v96, %cl98) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    %v99 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":39:20)
    llvm.store %v99, %s11 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    cf.br ^b16 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
  ^b19:
    %tk4 = arith.constant 3 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    %tf4 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    %tl4 = arith.constant 38 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    %tc4 = arith.constant 29 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    llvm.unreachable loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
  ^b20:
    %v106 = arith.constant 1 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":40:17)
    llvm.store %v106, %s11 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
    cf.br ^b16 loc("tests/text/a_slice_refuses_to_split_a_character.lin":38:29)
  ^b21:
    %v135 = llvm.load %s14 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    llvm.store %v135, %s13 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:5)
    %v137 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:12)
    llvm.store %v137, %s16 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:12)
    %v140 = arith.constant 8 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:12)
    %v141 = llvm.getelementptr %s16[%v140] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:12)
    %v142 = llvm.load %s1 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:22)
    %v143 = llvm.load %s4 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:29)
    %v144 = arith.addi %v142, %v143 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:27)
    %k5 = arith.cmpi ult, %v144, %v142 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:27)
    cf.cond_br %k5, ^t5, ^c5 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:27)
  ^t5:
    %tk5 = arith.constant 0 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:27)
    %tf5 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:27)
    %tl5 = arith.constant 48 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:27)
    %tc5 = arith.constant 27 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:27)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk5, %tf5, %tl5, %tc5) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:27)
    llvm.unreachable loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:27)
  ^c5:
    %p145 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:27)
    %v145 = arith.addi %v144, %p145 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:27)
    %v146 = llvm.load %s7 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:37)
    %v147 = arith.addi %v145, %v146 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:35)
    %k6 = arith.cmpi ult, %v147, %v145 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:35)
    cf.cond_br %k6, ^t6, ^c6 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:35)
  ^t6:
    %tk6 = arith.constant 0 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:35)
    %tf6 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:35)
    %tl6 = arith.constant 48 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:35)
    %tc6 = arith.constant 35 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:35)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk6, %tf6, %tl6, %tc6) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:35)
    llvm.unreachable loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:35)
  ^c6:
    %p148 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:35)
    %v148 = arith.addi %v147, %p148 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:35)
    %v149 = llvm.load %s10 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:45)
    %v150 = arith.addi %v148, %v149 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:43)
    %k7 = arith.cmpi ult, %v150, %v148 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:43)
    cf.cond_br %k7, ^t7, ^c7 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:43)
  ^t7:
    %tk7 = arith.constant 0 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:43)
    %tf7 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:43)
    %tl7 = arith.constant 48 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:43)
    %tc7 = arith.constant 43 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:43)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk7, %tf7, %tl7, %tc7) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:43)
    llvm.unreachable loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:43)
  ^c7:
    %p151 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:43)
    %v151 = arith.addi %v150, %p151 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:43)
    %v152 = llvm.load %s13 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:57)
    %v153 = arith.addi %v151, %v152 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:55)
    %k8 = arith.cmpi ult, %v153, %v151 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:55)
    cf.cond_br %k8, ^t8, ^c8 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:55)
  ^t8:
    %tk8 = arith.constant 0 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:55)
    %tf8 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:55)
    %tl8 = arith.constant 48 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:55)
    %tc8 = arith.constant 55 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:55)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk8, %tf8, %tl8, %tc8) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:55)
    llvm.unreachable loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:55)
  ^c8:
    %p154 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:55)
    %v154 = arith.addi %v153, %p154 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:55)
    %k9m = arith.constant 255 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:16)
    %k9 = arith.cmpi ugt, %v154, %k9m : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:16)
    cf.cond_br %k9, ^t9, ^c9 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:16)
  ^t9:
    %tk9 = arith.constant 2 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:16)
    %tf9 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:16)
    %tl9 = arith.constant 48 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:16)
    %tc9 = arith.constant 16 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:16)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk9, %tf9, %tl9, %tc9) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:16)
    llvm.unreachable loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:16)
  ^c9:
    %p155 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:16)
    %v155 = arith.addi %v154, %p155 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:16)
    %iw156 = arith.trunci %v155 : i64 to i8 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:12)
    llvm.store %iw156, %v141 : i8, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:12)
    %v157 = llvm.load %s16 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
    %v158 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
    %v159 = arith.cmpi eq, %v157, %v158 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
    cf.cond_br %v159, ^b26, ^b27 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
  ^b22:
    %v127 = llvm.load %rs115 : !llvm.ptr -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    %v128 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    %v129 = arith.cmpi eq, %v127, %v128 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    cf.cond_br %v129, ^b25, ^b24 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
  ^b23:
    %v120 = arith.constant 8 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    %v121 = llvm.getelementptr %rs115[%v120] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    %cl123 = arith.constant 16 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    "llvm.intr.memcpy"(%s15, %v121, %cl123) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    %v124 = arith.constant 0 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":43:20)
    llvm.store %v124, %s14 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    cf.br ^b21 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
  ^b24:
    %tk10 = arith.constant 3 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    %tf10 = llvm.mlir.addressof @linea_file0 : !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    %tl10 = arith.constant 42 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    %tc10 = arith.constant 24 : i32 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk10, %tf10, %tl10, %tc10) : (i32, !llvm.ptr, i32, i32) -> () loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    llvm.unreachable loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
  ^b25:
    %v131 = arith.constant 1 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":44:17)
    llvm.store %v131, %s14 : i64, !llvm.ptr loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
    cf.br ^b21 loc("tests/text/a_slice_refuses_to_split_a_character.lin":42:24)
  ^b26:
    %v161 = arith.constant 8 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
    %v162 = llvm.getelementptr %s16[%v161] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
    %iw163 = llvm.load %v162 : !llvm.ptr -> i8 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
    %v163 = arith.extui %iw163 : i8 to i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
    func.return %v163 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
  ^b27:
    %v165 = arith.constant 8 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
    %v166 = llvm.getelementptr %s16[%v165] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
    %v167 = func.call @"lin.std.io.core;report[std.io.core.IoError]"(%v166) : (!llvm.ptr) -> i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
    func.return %v167 : i64 loc("tests/text/a_slice_refuses_to_split_a_character.lin":48:5)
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
    %tf1 = llvm.mlir.addressof @linea_file1 : !llvm.ptr loc("std/text/str.lin":180:72)
    %tl1 = arith.constant 180 : i32 loc("std/text/str.lin":180:72)
    %tc1 = arith.constant 72 : i32 loc("std/text/str.lin":180:72)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/text/str.lin":180:72)
    llvm.unreachable loc("std/text/str.lin":180:72)
  ^c1:
    %p56 = arith.constant 0 : i64 loc("std/text/str.lin":180:72)
    %v56 = arith.addi %v55, %p56 : i64 loc("std/text/str.lin":180:72)
    func.call @"lin.std.mem;Slice[UInt8].subspan"(%rs57, %v49, %v52, %v56) : (!llvm.ptr, !llvm.ptr, i64, i64) -> () loc("std/text/str.lin":180:30)
    %sf59 = llvm.mlir.addressof @linea_file1 : !llvm.ptr loc("std/text/str.lin":180:80)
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
  func.func private @"lin.std.io.core;report[std.io.core.IoError]"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 16 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %ba1 = llvm.mlir.addressof @linea_str1 : !llvm.ptr loc("std/io/core/output.lin":204:12)
    %v1 = llvm.ptrtoint %ba1 : !llvm.ptr to i64 loc("std/io/core/output.lin":204:12)
    %v2 = arith.constant 0 : i64 loc("std/io/core/output.lin":204:12)
    llvm.store %v1, %s1 : i64, !llvm.ptr loc("std/io/core/output.lin":204:12)
    %v5 = arith.constant 7 : i64 loc("std/io/core/output.lin":204:12)
    %v6 = arith.constant 8 : i64 loc("std/io/core/output.lin":204:12)
    %v7 = llvm.getelementptr %s1[%v6] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":204:12)
    llvm.store %v5, %v7 : i64, !llvm.ptr loc("std/io/core/output.lin":204:12)
    %v9 = func.call @"lin.std.io.core;eprint[std.text.Str]"(%s1) : (!llvm.ptr) -> i64 loc("std/io/core/output.lin":204:5)
    %v10 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":205:14)
    %v11 = func.call @"lin.std.io.core;eprintln[std.io.core.IoError]"(%v10) : (!llvm.ptr) -> i64 loc("std/io/core/output.lin":205:5)
    %v12 = arith.constant 1 : i64 loc("std/io/core/output.lin":206:5)
    func.return %v12 : i64 loc("std/io/core/output.lin":206:5)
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
    %tf1 = llvm.mlir.addressof @linea_file1 : !llvm.ptr loc("std/text/str.lin":246:9)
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
    %tf1 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/mem/slice.lin":154:36)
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
    %tf2 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/mem/slice.lin":157:19)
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
    %tf3 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/mem/slice.lin":157:19)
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
    %tf4 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/mem/slice.lin":157:19)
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
    %tf5 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/mem/slice.lin":157:19)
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
    %tf1 = llvm.mlir.addressof @linea_file4 : !llvm.ptr loc("std/option/option.lin":275:9)
    %tl1 = arith.constant 275 : i32 loc("std/option/option.lin":275:9)
    %tc1 = arith.constant 9 : i32 loc("std/option/option.lin":275:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/option/option.lin":275:9)
    llvm.unreachable loc("std/option/option.lin":275:9)
  ^b5:
    %ba18 = llvm.mlir.addressof @linea_str2 : !llvm.ptr loc("std/option/option.lin":277:27)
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
  func.func private @"lin.std.io.core;eprint[std.text.Str]"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 80 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 40 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    %rz2 = arith.constant 80 : i64
    %rs2 = llvm.alloca %rz2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz8 = arith.constant 48 : i64
    %rs8 = llvm.alloca %rz8 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v1 = func.call @"lin.std.io.core;stderr"() : () -> i64 loc("std/io/core/output.lin":139:27)
    func.call @"lin.std.io.core;Gathered.into"(%rs2, %v1) : (!llvm.ptr, i64) -> () loc("std/io/core/output.lin":139:13)
    %cl3 = arith.constant 80 : i64 loc("std/io/core/output.lin":139:5)
    "llvm.intr.memcpy"(%s1, %rs2, %cl3) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":139:5)
    %v4 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":140:15)
    %v6 = func.call @"lin.std.io.core;eprint_to[std.text.Str,std.io.core.Gathered]"(%v4, %s1) : (!llvm.ptr, !llvm.ptr) -> i64 loc("std/io/core/output.lin":140:5)
    func.call @"lin.std.io.core;Gathered.finish"(%rs8, %s1) : (!llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":141:13)
    %v9 = llvm.load %rs8 : !llvm.ptr -> i64 loc("std/io/core/output.lin":141:13)
    %v10 = arith.constant 0 : i64 loc("std/io/core/output.lin":141:13)
    %v11 = arith.cmpi eq, %v9, %v10 : i64 loc("std/io/core/output.lin":141:13)
    cf.cond_br %v11, ^b1, ^b2 loc("std/io/core/output.lin":141:13)
  ^b1:
    %v21 = arith.constant 8 : i64 loc("std/io/core/output.lin":141:13)
    %v22 = llvm.getelementptr %rs8[%v21] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":141:13)
    %v23 = arith.constant 0 : i64 loc("std/io/core/output.lin":141:13)
    cf.br ^b3 loc("std/io/core/output.lin":141:13)
  ^b2:
    %v13 = arith.constant 8 : i64 loc("std/io/core/output.lin":141:13)
    %v14 = llvm.getelementptr %rs8[%v13] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":141:13)
    %cl16 = arith.constant 40 : i64 loc("std/io/core/output.lin":141:13)
    "llvm.intr.memcpy"(%s3, %v14, %cl16) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":141:13)
    %v17 = arith.constant 0 : i64 loc("std/io/core/output.lin":142:9)
    func.return %v17 : i64 loc("std/io/core/output.lin":142:9)
  ^b3:
    %v25 = arith.constant 0 : i64 loc("std/io/core/output.lin":141:13)
    llvm.store %v25, %s2 : i64, !llvm.ptr loc("std/io/core/output.lin":141:5)
    %v27 = arith.constant 0 : i64 loc("std/io/core/output.lin":138:33)
    func.return %v27 : i64 loc("std/io/core/output.lin":138:33)
  }
  func.func private @"lin.std.io.core;eprintln[std.io.core.IoError]"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 80 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 40 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    %rz2 = arith.constant 80 : i64
    %rs2 = llvm.alloca %rz2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz8 = arith.constant 48 : i64
    %rs8 = llvm.alloca %rz8 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v1 = func.call @"lin.std.io.core;stderr"() : () -> i64 loc("std/io/core/output.lin":171:27)
    func.call @"lin.std.io.core;Gathered.into"(%rs2, %v1) : (!llvm.ptr, i64) -> () loc("std/io/core/output.lin":171:13)
    %cl3 = arith.constant 80 : i64 loc("std/io/core/output.lin":171:5)
    "llvm.intr.memcpy"(%s1, %rs2, %cl3) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":171:5)
    %v4 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":172:17)
    %v6 = func.call @"lin.std.io.core;eprintln_to[std.io.core.IoError,std.io.core.Gathered]"(%v4, %s1) : (!llvm.ptr, !llvm.ptr) -> i64 loc("std/io/core/output.lin":172:5)
    func.call @"lin.std.io.core;Gathered.finish"(%rs8, %s1) : (!llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":173:13)
    %v9 = llvm.load %rs8 : !llvm.ptr -> i64 loc("std/io/core/output.lin":173:13)
    %v10 = arith.constant 0 : i64 loc("std/io/core/output.lin":173:13)
    %v11 = arith.cmpi eq, %v9, %v10 : i64 loc("std/io/core/output.lin":173:13)
    cf.cond_br %v11, ^b1, ^b2 loc("std/io/core/output.lin":173:13)
  ^b1:
    %v21 = arith.constant 8 : i64 loc("std/io/core/output.lin":173:13)
    %v22 = llvm.getelementptr %rs8[%v21] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":173:13)
    %v23 = arith.constant 0 : i64 loc("std/io/core/output.lin":173:13)
    cf.br ^b3 loc("std/io/core/output.lin":173:13)
  ^b2:
    %v13 = arith.constant 8 : i64 loc("std/io/core/output.lin":173:13)
    %v14 = llvm.getelementptr %rs8[%v13] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":173:13)
    %cl16 = arith.constant 40 : i64 loc("std/io/core/output.lin":173:13)
    "llvm.intr.memcpy"(%s3, %v14, %cl16) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":173:13)
    %v17 = arith.constant 0 : i64 loc("std/io/core/output.lin":174:9)
    func.return %v17 : i64 loc("std/io/core/output.lin":174:9)
  ^b3:
    %v25 = arith.constant 0 : i64 loc("std/io/core/output.lin":173:13)
    llvm.store %v25, %s2 : i64, !llvm.ptr loc("std/io/core/output.lin":173:5)
    %v27 = arith.constant 0 : i64 loc("std/io/core/output.lin":170:35)
    func.return %v27 : i64 loc("std/io/core/output.lin":170:35)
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
    %tf1 = llvm.mlir.addressof @linea_file1 : !llvm.ptr loc("std/text/str.lin":141:19)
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
    %tf2 = llvm.mlir.addressof @linea_file1 : !llvm.ptr loc("std/text/str.lin":141:19)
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
    %tf3 = llvm.mlir.addressof @linea_file1 : !llvm.ptr loc("std/text/str.lin":141:19)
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
    %tf4 = llvm.mlir.addressof @linea_file1 : !llvm.ptr loc("std/text/str.lin":141:19)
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
    %tf5 = llvm.mlir.addressof @linea_file1 : !llvm.ptr loc("std/text/str.lin":141:19)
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
  func.func private @"lin.std.io.core;stderr"() -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    cf.br ^b0
  ^b0:
    %v0 = arith.constant 2 : i64 loc("std/io/core/descriptor.lin":53:16)
    %v1 = func.call @"lin.std.io.core;descriptor"(%v0) : (i64) -> i64 loc("std/io/core/descriptor.lin":53:5)
    func.return %v1 : i64 loc("std/io/core/descriptor.lin":53:5)
  }
  func.func private @"lin.std.io.core;Gathered.into"(%sret: !llvm.ptr, %a0: i64) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i32 {alignment = 4 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 80 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pw0 = arith.trunci %a0 : i64 to i32
    llvm.store %pw0, %s0 : i32, !llvm.ptr
    %rz3 = arith.constant 72 : i64
    %rs3 = llvm.alloca %rz3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v1 = arith.constant 0 : i64 loc("std/io/core/output.lin":19:9)
    func.call @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].new"(%rs3) : (!llvm.ptr) -> () loc("std/io/core/output.lin":19:20)
    %cl4 = arith.constant 72 : i64 loc("std/io/core/output.lin":19:9)
    "llvm.intr.memcpy"(%s1, %rs3, %cl4) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":19:9)
    %v5 = arith.constant 72 : i64 loc("std/io/core/output.lin":19:9)
    %v6 = llvm.getelementptr %s1[%v5] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":19:9)
    %lw7 = llvm.load %s0 : !llvm.ptr -> i32 loc("std/io/core/output.lin":19:35)
    %v7 = arith.extsi %lw7 : i32 to i64 loc("std/io/core/output.lin":19:35)
    %iw8 = arith.trunci %v7 : i64 to i32 loc("std/io/core/output.lin":19:9)
    llvm.store %iw8, %v6 : i32, !llvm.ptr loc("std/io/core/output.lin":19:9)
    %rl9 = arith.constant 80 : i64 loc("std/io/core/output.lin":19:9)
    "llvm.intr.memcpy"(%sret, %s1, %rl9) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":19:9)
    func.return loc("std/io/core/output.lin":19:9)
  }
  func.func private @"lin.std.io.core;eprint_to[std.text.Str,std.io.core.Gathered]"(%a0: !llvm.ptr, %a1: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    %rz2 = arith.constant 48 : i64
    %rs2 = llvm.alloca %rz2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":131:11)
    %v1 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":131:17)
    func.call @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Gathered]"(%rs2, %v0, %v1) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":131:11)
    %v3 = arith.constant 0 : i64 loc("std/io/core/output.lin":132:14)
    cf.br ^b1 loc("std/io/core/output.lin":131:5)
  ^b1:
    %v6 = arith.constant 0 : i64 loc("std/io/core/output.lin":131:5)
    func.return %v6 : i64 loc("std/io/core/output.lin":131:5)
  }
  func.func private @"lin.std.io.core;Gathered.finish"(%sret: !llvm.ptr, %a0: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 80 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 80 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 48 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 72 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i32 {alignment = 4 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 80 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    %rz5 = arith.constant 48 : i64
    %rs5 = llvm.alloca %rz5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %cl2 = arith.constant 80 : i64 loc("std/io/core/output.lin":34:9)
    "llvm.intr.memcpy"(%s1, %s0, %cl2) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":34:9)
    func.call @"lin.std.io.core;Gathered.flush"(%rs5, %s1) : (!llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":35:23)
    %cl6 = arith.constant 48 : i64 loc("std/io/core/output.lin":35:9)
    "llvm.intr.memcpy"(%s2, %rs5, %cl6) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":35:9)
    %v8 = arith.constant 0 : i64 loc("std/io/core/output.lin":36:9)
    %cl11 = arith.constant 72 : i64 loc("std/io/core/output.lin":36:9)
    "llvm.intr.memcpy"(%s3, %s1, %cl11) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":36:9)
    %v12 = arith.constant 72 : i64 loc("std/io/core/output.lin":36:9)
    %v13 = llvm.getelementptr %s1[%v12] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":36:9)
    %iw14 = llvm.load %v13 : !llvm.ptr -> i32 loc("std/io/core/output.lin":36:9)
    %v14 = arith.extsi %iw14 : i32 to i64 loc("std/io/core/output.lin":36:9)
    %sw15 = arith.trunci %v14 : i64 to i32 loc("std/io/core/output.lin":36:9)
    llvm.store %sw15, %s4 : i32, !llvm.ptr loc("std/io/core/output.lin":36:9)
    %v17 = func.call @"lin.std.mem.Vec[UInt8,std.mem.SystemAllocator];std.release;Release.release"(%s3) : (!llvm.ptr) -> i64 loc("std/io/core/output.lin":37:9)
    %rl19 = arith.constant 48 : i64 loc("std/io/core/output.lin":38:9)
    "llvm.intr.memcpy"(%sret, %s2, %rl19) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":38:9)
    func.return loc("std/io/core/output.lin":38:9)
  }
  func.func private @"lin.std.io.core;eprintln_to[std.io.core.IoError,std.io.core.Gathered]"(%a0: !llvm.ptr, %a1: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    %rz2 = arith.constant 48 : i64
    %rs2 = llvm.alloca %rz2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":164:16)
    %v1 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":164:19)
    func.call @"lin.std.io.core;line[std.io.core.IoError,std.io.core.Gathered]"(%rs2, %v0, %v1) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":164:11)
    %v3 = arith.constant 0 : i64 loc("std/io/core/output.lin":165:14)
    cf.br ^b1 loc("std/io/core/output.lin":164:5)
  ^b1:
    %v6 = arith.constant 0 : i64 loc("std/io/core/output.lin":164:5)
    func.return %v6 : i64 loc("std/io/core/output.lin":164:5)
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
  func.func private @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].new"(%sret: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    cf.br ^b0
  ^b0:
    %v0 = func.call @"lin.std.mem;system"() : () -> i64 loc("std/mem/vec.lin":292:20)
    func.call @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].new_in"(%sret, %v0) : (!llvm.ptr, i64) -> () loc("std/mem/vec.lin":292:9)
    func.return loc("std/mem/vec.lin":292:9)
  }
  func.func private @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Gathered]"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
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
    func.call @"lin.std.io.core.Gathered;std.io.core;Writer.write_str"(%sret, %v0, %v1) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/fmt/render.lin":100:9)
    func.return loc("std/fmt/render.lin":100:9)
  }
  func.func private @"lin.std.io.core;Gathered.flush"(%sret: !llvm.ptr, %a0: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 72 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 64 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 48 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 48 : i64
    %s6 = llvm.alloca %z6 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    %rz7 = arith.constant 16 : i64
    %rs7 = llvm.alloca %rz7 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz8 = arith.constant 72 : i64
    %rs8 = llvm.alloca %rz8 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz29 = arith.constant 40 : i64
    %rs29 = llvm.alloca %rz29 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v1 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":24:34)
    %v2 = arith.constant 72 : i64 loc("std/io/core/output.lin":24:33)
    %v3 = llvm.getelementptr %v1[%v2] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":24:33)
    %v4 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":24:47)
    %v5 = arith.constant 0 : i64 loc("std/io/core/output.lin":24:47)
    func.call @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].as_slice"(%rs7, %v4) : (!llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":24:47)
    func.call @"lin.std.io.core;write_all[std.io.core.Descriptor]"(%rs8, %v3, %rs7) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":24:23)
    %cl9 = arith.constant 72 : i64 loc("std/io/core/output.lin":24:9)
    "llvm.intr.memcpy"(%s1, %rs8, %cl9) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":24:9)
    %v10 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":25:10)
    %v11 = arith.constant 0 : i64 loc("std/io/core/output.lin":25:10)
    %v13 = func.call @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].clear"(%v10) : (!llvm.ptr) -> i64 loc("std/io/core/output.lin":25:9)
    %v15 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/io/core/output.lin":26:17)
    %v16 = arith.constant 0 : i64 loc("std/io/core/output.lin":26:17)
    %v17 = arith.cmpi eq, %v15, %v16 : i64 loc("std/io/core/output.lin":26:17)
    cf.cond_br %v17, ^b1, ^b2 loc("std/io/core/output.lin":26:17)
  ^b1:
    %v34 = arith.constant 8 : i64 loc("std/io/core/output.lin":26:17)
    %v35 = llvm.getelementptr %s1[%v34] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":26:17)
    %v36 = llvm.load %v35 : !llvm.ptr -> i64 loc("std/io/core/output.lin":26:17)
    llvm.store %v36, %s3 : i64, !llvm.ptr loc("std/io/core/output.lin":26:17)
    cf.br ^b3 loc("std/io/core/output.lin":26:17)
  ^b2:
    %v19 = arith.constant 8 : i64 loc("std/io/core/output.lin":26:17)
    %v20 = llvm.getelementptr %s1[%v19] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":26:17)
    %cl22 = arith.constant 64 : i64 loc("std/io/core/output.lin":26:17)
    "llvm.intr.memcpy"(%s4, %v20, %cl22) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":26:17)
    %v23 = arith.constant 1 : i64 loc("std/io/core/output.lin":27:20)
    llvm.store %v23, %s5 : i64, !llvm.ptr loc("std/io/core/output.lin":27:20)
    %v26 = arith.constant 8 : i64 loc("std/io/core/output.lin":27:20)
    %v27 = llvm.getelementptr %s5[%v26] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":27:20)
    func.call @"lin.std.io.core.WriteFailure[std.io.core.IoError];std.convert;Into[std.io.core.IoError].into"(%rs29, %s4) : (!llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":27:25)
    %cl30 = arith.constant 40 : i64 loc("std/io/core/output.lin":27:20)
    "llvm.intr.memcpy"(%v27, %rs29, %cl30) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":27:20)
    %rl31 = arith.constant 48 : i64 loc("std/io/core/output.lin":27:13)
    "llvm.intr.memcpy"(%sret, %s5, %rl31) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":27:13)
    func.return loc("std/io/core/output.lin":27:13)
  ^b3:
    %v39 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/io/core/output.lin":26:17)
    llvm.store %v39, %s2 : i64, !llvm.ptr loc("std/io/core/output.lin":26:9)
    %v41 = arith.constant 0 : i64 loc("std/io/core/output.lin":29:9)
    llvm.store %v41, %s6 : i64, !llvm.ptr loc("std/io/core/output.lin":29:9)
    %v44 = arith.constant 8 : i64 loc("std/io/core/output.lin":29:9)
    %v45 = llvm.getelementptr %s6[%v44] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":29:9)
    %v46 = arith.constant 0 : i64 loc("std/io/core/output.lin":29:13)
    %rl47 = arith.constant 48 : i64 loc("std/io/core/output.lin":29:9)
    "llvm.intr.memcpy"(%sret, %s6, %rl47) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":29:9)
    func.return loc("std/io/core/output.lin":29:9)
  }
  func.func private @"lin.std.mem.Vec[UInt8,std.mem.SystemAllocator];std.release;Release.release"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 72 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 64 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 64 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 72 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    cf.br ^b0
  ^b0:
    %v1 = arith.constant 0 : i64 loc("std/mem/vec.lin":1317:9)
    %cl4 = arith.constant 64 : i64 loc("std/mem/vec.lin":1317:9)
    "llvm.intr.memcpy"(%s1, %s0, %cl4) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":1317:9)
    %v5 = arith.constant 64 : i64 loc("std/mem/vec.lin":1317:9)
    %v6 = llvm.getelementptr %s0[%v5] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1317:9)
    %v7 = llvm.load %v6 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1317:9)
    llvm.store %v7, %s2 : i64, !llvm.ptr loc("std/mem/vec.lin":1317:9)
    %cl11 = arith.constant 64 : i64 loc("std/mem/vec.lin":1318:9)
    "llvm.intr.memcpy"(%s3, %s1, %cl11) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":1318:9)
    %v13 = arith.constant 0 : i64 loc("std/mem/vec.lin":1319:32)
    %v14 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1319:35)
    %v15 = func.call @"lin.std.mem;release_from[UInt8,std.mem.SystemAllocator]"(%s3, %v13, %v14) : (!llvm.ptr, i64, i64) -> i64 loc("std/mem/vec.lin":1319:9)
    %v17 = func.call @"lin.std.mem;Storage[UInt8,std.mem.SystemAllocator].dispose"(%s3) : (!llvm.ptr) -> i64 loc("std/mem/vec.lin":1320:9)
    func.return %v17 : i64 loc("std/mem/vec.lin":1320:9)
  }
  func.func private @"lin.std.io.core;line[std.io.core.IoError,std.io.core.Gathered]"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 48 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 16 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    %rz2 = arith.constant 48 : i64
    %rs2 = llvm.alloca %rz2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":85:5)
    %v1 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":85:11)
    func.call @"lin.std.io.core.IoError;std.fmt;Display.fmt[std.io.core.Gathered]"(%rs2, %v0, %v1) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":85:5)
    %v3 = llvm.load %rs2 : !llvm.ptr -> i64 loc("std/io/core/output.lin":85:5)
    %v4 = arith.constant 0 : i64 loc("std/io/core/output.lin":85:5)
    %v5 = arith.cmpi eq, %v3, %v4 : i64 loc("std/io/core/output.lin":85:5)
    cf.cond_br %v5, ^b1, ^b2 loc("std/io/core/output.lin":85:5)
  ^b1:
    %v16 = arith.constant 8 : i64 loc("std/io/core/output.lin":85:5)
    %v17 = llvm.getelementptr %rs2[%v16] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":85:5)
    %v18 = arith.constant 0 : i64 loc("std/io/core/output.lin":85:5)
    %v19 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":86:6)
    %ba21 = llvm.mlir.addressof @linea_str3 : !llvm.ptr loc("std/io/core/output.lin":86:18)
    %v21 = llvm.ptrtoint %ba21 : !llvm.ptr to i64 loc("std/io/core/output.lin":86:18)
    %v22 = arith.constant 0 : i64 loc("std/io/core/output.lin":86:18)
    llvm.store %v21, %s3 : i64, !llvm.ptr loc("std/io/core/output.lin":86:18)
    %v25 = arith.constant 1 : i64 loc("std/io/core/output.lin":86:18)
    %v26 = arith.constant 8 : i64 loc("std/io/core/output.lin":86:18)
    %v27 = llvm.getelementptr %s3[%v26] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":86:18)
    llvm.store %v25, %v27 : i64, !llvm.ptr loc("std/io/core/output.lin":86:18)
    func.call @"lin.std.io.core.Gathered;std.io.core;Writer.write_str"(%sret, %v19, %s3) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":86:5)
    func.return loc("std/io/core/output.lin":86:5)
  ^b2:
    %v7 = arith.constant 8 : i64 loc("std/io/core/output.lin":85:5)
    %v8 = llvm.getelementptr %rs2[%v7] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":85:5)
    %v9 = arith.constant 1 : i64 loc("std/io/core/output.lin":85:5)
    llvm.store %v9, %s2 : i64, !llvm.ptr loc("std/io/core/output.lin":85:5)
    %v12 = arith.constant 8 : i64 loc("std/io/core/output.lin":85:5)
    %v13 = llvm.getelementptr %s2[%v12] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":85:5)
    %cl14 = arith.constant 40 : i64 loc("std/io/core/output.lin":85:5)
    "llvm.intr.memcpy"(%v13, %v8, %cl14) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":85:5)
    %rl15 = arith.constant 48 : i64 loc("std/io/core/output.lin":85:5)
    "llvm.intr.memcpy"(%sret, %s2, %rl15) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":85:5)
    func.return loc("std/io/core/output.lin":85:5)
  }
  func.func private @"lin.std.mem;system"() -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    cf.br ^b0
  ^b0:
    %v0 = arith.constant 0 : i64 loc("std/mem/allocator.lin":37:5)
    func.return %v0 : i64 loc("std/mem/allocator.lin":37:5)
  }
  func.func private @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].new_in"(%sret: !llvm.ptr, %a0: i64) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 72 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : i64, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v1 = arith.constant 0 : i64 loc("std/mem/vec.lin":415:9)
    %v3 = arith.constant 0 : i64 loc("std/mem/vec.lin":415:22)
    %v5 = arith.constant 0 : i64 loc("std/mem/vec.lin":415:34)
    llvm.store %v5, %s1 : i64, !llvm.ptr loc("std/mem/vec.lin":415:34)
    %v7 = arith.constant 40 : i64 loc("std/mem/vec.lin":415:22)
    %v8 = llvm.getelementptr %s1[%v7] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":415:22)
    %v9 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/mem/vec.lin":415:58)
    llvm.store %v9, %v8 : i64, !llvm.ptr loc("std/mem/vec.lin":415:22)
    %v11 = arith.constant 48 : i64 loc("std/mem/vec.lin":415:22)
    %v12 = llvm.getelementptr %s1[%v11] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":415:22)
    %v13 = func.call @"lin.std.mem.address;nowhere[UInt8]"() : () -> i64 loc("std/mem/vec.lin":415:75)
    llvm.store %v13, %v12 : i64, !llvm.ptr loc("std/mem/vec.lin":415:22)
    %v15 = arith.constant 56 : i64 loc("std/mem/vec.lin":415:22)
    %v16 = llvm.getelementptr %s1[%v15] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":415:22)
    %v17 = arith.constant 0 : i64 loc("std/mem/vec.lin":415:100)
    llvm.store %v17, %v16 : i64, !llvm.ptr loc("std/mem/vec.lin":415:22)
    %v19 = arith.constant 64 : i64 loc("std/mem/vec.lin":415:9)
    %v20 = llvm.getelementptr %s1[%v19] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":415:9)
    %v21 = arith.constant 0 : i64 loc("std/mem/vec.lin":415:111)
    llvm.store %v21, %v20 : i64, !llvm.ptr loc("std/mem/vec.lin":415:9)
    %rl23 = arith.constant 72 : i64 loc("std/mem/vec.lin":415:9)
    "llvm.intr.memcpy"(%sret, %s1, %rl23) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":415:9)
    func.return loc("std/mem/vec.lin":415:9)
  }
  func.func private @"lin.std.io.core.Gathered;std.io.core;Writer.write_str"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 48 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 48 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    %rz4 = arith.constant 16 : i64
    %rs4 = llvm.alloca %rz4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz5 = arith.constant 16 : i64
    %rs5 = llvm.alloca %rz5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz31 = arith.constant 48 : i64
    %rs31 = llvm.alloca %rz31 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":46:16)
    %v1 = arith.constant 0 : i64 loc("std/io/core/output.lin":46:16)
    %v3 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":46:40)
    func.call @"lin.std.text;Str.as_bytes"(%rs4, %v3) : (!llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":46:40)
    func.call @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].append_slice"(%rs5, %v0, %rs4) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":46:15)
    %v6 = llvm.load %rs5 : !llvm.ptr -> i64 loc("std/io/core/output.lin":46:9)
    %v7 = arith.constant 0 : i64 loc("std/io/core/output.lin":46:9)
    %v8 = arith.cmpi eq, %v6, %v7 : i64 loc("std/io/core/output.lin":46:9)
    cf.cond_br %v8, ^b3, ^b2 loc("std/io/core/output.lin":46:9)
  ^b1:
    %rl57 = arith.constant 48 : i64 loc("std/io/core/output.lin":46:9)
    "llvm.intr.memcpy"(%sret, %s2, %rl57) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":46:9)
    func.return loc("std/io/core/output.lin":46:9)
  ^b2:
    %v21 = llvm.load %rs5 : !llvm.ptr -> i64 loc("std/io/core/output.lin":46:9)
    %v22 = arith.constant 1 : i64 loc("std/io/core/output.lin":46:9)
    %v23 = arith.cmpi eq, %v21, %v22 : i64 loc("std/io/core/output.lin":46:9)
    cf.cond_br %v23, ^b5, ^b4 loc("std/io/core/output.lin":46:9)
  ^b3:
    %v10 = arith.constant 8 : i64 loc("std/io/core/output.lin":46:9)
    %v11 = llvm.getelementptr %rs5[%v10] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":46:9)
    %v12 = arith.constant 0 : i64 loc("std/io/core/output.lin":46:9)
    llvm.store %v12, %s3 : i64, !llvm.ptr loc("std/io/core/output.lin":46:9)
    %v15 = arith.constant 0 : i64 loc("std/io/core/output.lin":47:22)
    llvm.store %v15, %s2 : i64, !llvm.ptr loc("std/io/core/output.lin":47:22)
    %v17 = arith.constant 8 : i64 loc("std/io/core/output.lin":47:22)
    %v18 = llvm.getelementptr %s2[%v17] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":47:22)
    %v19 = arith.constant 0 : i64 loc("std/io/core/output.lin":47:26)
    cf.br ^b1 loc("std/io/core/output.lin":46:9)
  ^b4:
    %tk1 = arith.constant 3 : i32 loc("std/io/core/output.lin":46:9)
    %tf1 = llvm.mlir.addressof @linea_file2 : !llvm.ptr loc("std/io/core/output.lin":46:9)
    %tl1 = arith.constant 46 : i32 loc("std/io/core/output.lin":46:9)
    %tc1 = arith.constant 9 : i32 loc("std/io/core/output.lin":46:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/output.lin":46:9)
    llvm.unreachable loc("std/io/core/output.lin":46:9)
  ^b5:
    %v25 = arith.constant 8 : i64 loc("std/io/core/output.lin":46:9)
    %v26 = llvm.getelementptr %rs5[%v25] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":46:9)
    %v27 = llvm.load %v26 : !llvm.ptr -> i64 loc("std/io/core/output.lin":46:9)
    llvm.store %v27, %s4 : i64, !llvm.ptr loc("std/io/core/output.lin":46:9)
    %v30 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":49:18)
    func.call @"lin.std.io.core;Gathered.flush"(%rs31, %v30) : (!llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":49:17)
    %v32 = llvm.load %rs31 : !llvm.ptr -> i64 loc("std/io/core/output.lin":49:17)
    %v33 = arith.constant 0 : i64 loc("std/io/core/output.lin":49:17)
    %v34 = arith.cmpi eq, %v32, %v33 : i64 loc("std/io/core/output.lin":49:17)
    cf.cond_br %v34, ^b6, ^b7 loc("std/io/core/output.lin":49:17)
  ^b6:
    %v45 = arith.constant 8 : i64 loc("std/io/core/output.lin":49:17)
    %v46 = llvm.getelementptr %rs31[%v45] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":49:17)
    %v47 = arith.constant 0 : i64 loc("std/io/core/output.lin":49:17)
    %v48 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":50:18)
    %v49 = arith.constant 72 : i64 loc("std/io/core/output.lin":50:18)
    %v50 = llvm.getelementptr %v48[%v49] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":50:18)
    %v51 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/output.lin":50:40)
    func.call @"lin.std.io.core.Descriptor;std.io.core;Writer.write_str"(%sret, %v50, %v51) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/output.lin":50:17)
    func.return loc("std/io/core/output.lin":46:9)
  ^b7:
    %v36 = arith.constant 8 : i64 loc("std/io/core/output.lin":49:17)
    %v37 = llvm.getelementptr %rs31[%v36] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":49:17)
    %v38 = arith.constant 1 : i64 loc("std/io/core/output.lin":49:17)
    llvm.store %v38, %s5 : i64, !llvm.ptr loc("std/io/core/output.lin":49:17)
    %v41 = arith.constant 8 : i64 loc("std/io/core/output.lin":49:17)
    %v42 = llvm.getelementptr %s5[%v41] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/output.lin":49:17)
    %cl43 = arith.constant 40 : i64 loc("std/io/core/output.lin":49:17)
    "llvm.intr.memcpy"(%v42, %v37, %cl43) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":49:17)
    %rl44 = arith.constant 48 : i64 loc("std/io/core/output.lin":49:17)
    "llvm.intr.memcpy"(%sret, %s5, %rl44) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/output.lin":49:17)
    func.return loc("std/io/core/output.lin":49:17)
  }
  func.func private @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].as_slice"(%sret: !llvm.ptr, %a0: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 16 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":634:19)
    %v1 = arith.constant 0 : i64 loc("std/mem/vec.lin":634:19)
    %v3 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":634:33)
    %v4 = arith.constant 64 : i64 loc("std/mem/vec.lin":634:33)
    %v5 = llvm.getelementptr %v3[%v4] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":634:33)
    %v6 = llvm.load %v5 : !llvm.ptr -> i64 loc("std/mem/vec.lin":634:33)
    %v7 = arith.constant 0 : i64 loc("std/mem/vec.lin":634:43)
    %v8 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":634:46)
    %v9 = arith.constant 64 : i64 loc("std/mem/vec.lin":634:46)
    %v10 = llvm.getelementptr %v8[%v9] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":634:46)
    %v11 = llvm.load %v10 : !llvm.ptr -> i64 loc("std/mem/vec.lin":634:46)
    %v12 = arith.constant 1 : i64 loc("std/mem/vec.lin":634:9)
    %v13 = arith.constant 48 : i64 loc("std/mem/vec.lin":634:9)
    %v14 = llvm.getelementptr %v0[%v13] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":634:9)
    %v15 = llvm.load %v14 : !llvm.ptr -> i64 loc("std/mem/vec.lin":634:9)
    %v16 = arith.constant 56 : i64 loc("std/mem/vec.lin":634:9)
    %v17 = llvm.getelementptr %v0[%v16] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":634:9)
    %v18 = llvm.load %v17 : !llvm.ptr -> i64 loc("std/mem/vec.lin":634:9)
    %v19 = arith.cmpi ule, %v7, %v6 : i64 loc("std/mem/vec.lin":634:9)
    %k1z = arith.constant true loc("std/mem/vec.lin":634:9)
    %k1 = arith.xori %v19, %k1z : i1 loc("std/mem/vec.lin":634:9)
    cf.cond_br %k1, ^t1, ^c1 loc("std/mem/vec.lin":634:9)
  ^t1:
    %tk1 = arith.constant 6 : i32 loc("std/mem/vec.lin":634:9)
    %tf1 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":634:9)
    %tl1 = arith.constant 634 : i32 loc("std/mem/vec.lin":634:9)
    %tc1 = arith.constant 9 : i32 loc("std/mem/vec.lin":634:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":634:9)
    llvm.unreachable loc("std/mem/vec.lin":634:9)
  ^c1:
    %v20 = arith.ori %v19, %v19 : i1 loc("std/mem/vec.lin":634:9)
    %v21 = arith.subi %v6, %v7 : i64 loc("std/mem/vec.lin":634:9)
    %v22 = arith.cmpi ule, %v11, %v21 : i64 loc("std/mem/vec.lin":634:9)
    %k2z = arith.constant true loc("std/mem/vec.lin":634:9)
    %k2 = arith.xori %v22, %k2z : i1 loc("std/mem/vec.lin":634:9)
    cf.cond_br %k2, ^t2, ^c2 loc("std/mem/vec.lin":634:9)
  ^t2:
    %tk2 = arith.constant 6 : i32 loc("std/mem/vec.lin":634:9)
    %tf2 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":634:9)
    %tl2 = arith.constant 634 : i32 loc("std/mem/vec.lin":634:9)
    %tc2 = arith.constant 9 : i32 loc("std/mem/vec.lin":634:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":634:9)
    llvm.unreachable loc("std/mem/vec.lin":634:9)
  ^c2:
    %v23 = arith.ori %v22, %v22 : i1 loc("std/mem/vec.lin":634:9)
    %m24 = "llvm.intr.umul.with.overflow"(%v7, %v12) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":634:9)
    %v24 = llvm.extractvalue %m24[0] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":634:9)
    %k3 = llvm.extractvalue %m24[1] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":634:9)
    cf.cond_br %k3, ^t3, ^c3 loc("std/mem/vec.lin":634:9)
  ^t3:
    %tk3 = arith.constant 0 : i32 loc("std/mem/vec.lin":634:9)
    %tf3 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":634:9)
    %tl3 = arith.constant 634 : i32 loc("std/mem/vec.lin":634:9)
    %tc3 = arith.constant 9 : i32 loc("std/mem/vec.lin":634:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":634:9)
    llvm.unreachable loc("std/mem/vec.lin":634:9)
  ^c3:
    %p25 = arith.constant 0 : i64 loc("std/mem/vec.lin":634:9)
    %v25 = arith.addi %v24, %p25 : i64 loc("std/mem/vec.lin":634:9)
    %m26 = "llvm.intr.umul.with.overflow"(%v6, %v12) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":634:9)
    %v26 = llvm.extractvalue %m26[0] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":634:9)
    %k4 = llvm.extractvalue %m26[1] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":634:9)
    cf.cond_br %k4, ^t4, ^c4 loc("std/mem/vec.lin":634:9)
  ^t4:
    %tk4 = arith.constant 0 : i32 loc("std/mem/vec.lin":634:9)
    %tf4 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":634:9)
    %tl4 = arith.constant 634 : i32 loc("std/mem/vec.lin":634:9)
    %tc4 = arith.constant 9 : i32 loc("std/mem/vec.lin":634:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":634:9)
    llvm.unreachable loc("std/mem/vec.lin":634:9)
  ^c4:
    %p27 = arith.constant 0 : i64 loc("std/mem/vec.lin":634:9)
    %v27 = arith.addi %v26, %p27 : i64 loc("std/mem/vec.lin":634:9)
    %v28 = arith.cmpi ule, %v26, %v18 : i64 loc("std/mem/vec.lin":634:9)
    %k5z = arith.constant true loc("std/mem/vec.lin":634:9)
    %k5 = arith.xori %v28, %k5z : i1 loc("std/mem/vec.lin":634:9)
    cf.cond_br %k5, ^t5, ^c5 loc("std/mem/vec.lin":634:9)
  ^t5:
    %tk5 = arith.constant 6 : i32 loc("std/mem/vec.lin":634:9)
    %tf5 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":634:9)
    %tl5 = arith.constant 634 : i32 loc("std/mem/vec.lin":634:9)
    %tc5 = arith.constant 9 : i32 loc("std/mem/vec.lin":634:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk5, %tf5, %tl5, %tc5) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":634:9)
    llvm.unreachable loc("std/mem/vec.lin":634:9)
  ^c5:
    %v29 = arith.ori %v28, %v28 : i1 loc("std/mem/vec.lin":634:9)
    %v30 = arith.addi %v15, %v24 : i64 loc("std/mem/vec.lin":634:9)
    %k6 = arith.cmpi ult, %v30, %v15 : i64 loc("std/mem/vec.lin":634:9)
    cf.cond_br %k6, ^t6, ^c6 loc("std/mem/vec.lin":634:9)
  ^t6:
    %tk6 = arith.constant 0 : i32 loc("std/mem/vec.lin":634:9)
    %tf6 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":634:9)
    %tl6 = arith.constant 634 : i32 loc("std/mem/vec.lin":634:9)
    %tc6 = arith.constant 9 : i32 loc("std/mem/vec.lin":634:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk6, %tf6, %tl6, %tc6) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":634:9)
    llvm.unreachable loc("std/mem/vec.lin":634:9)
  ^c6:
    %p31 = arith.constant 0 : i64 loc("std/mem/vec.lin":634:9)
    %v31 = arith.addi %v30, %p31 : i64 loc("std/mem/vec.lin":634:9)
    %v33 = arith.constant 0 : i64 loc("std/mem/vec.lin":634:9)
    llvm.store %v30, %s1 : i64, !llvm.ptr loc("std/mem/vec.lin":634:9)
    %v36 = arith.constant 8 : i64 loc("std/mem/vec.lin":634:9)
    %v37 = llvm.getelementptr %s1[%v36] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":634:9)
    llvm.store %v11, %v37 : i64, !llvm.ptr loc("std/mem/vec.lin":634:9)
    %rl39 = arith.constant 16 : i64 loc("std/mem/vec.lin":634:9)
    "llvm.intr.memcpy"(%sret, %s1, %rl39) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":634:9)
    func.return loc("std/mem/vec.lin":634:9)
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
    %tf1 = llvm.mlir.addressof @linea_file9 : !llvm.ptr loc("std/io/core/byte_writer.lin":86:40)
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
    %sf20 = llvm.mlir.addressof @linea_file9 : !llvm.ptr loc("std/io/core/byte_writer.lin":87:68)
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
    %tf2 = llvm.mlir.addressof @linea_file9 : !llvm.ptr loc("std/io/core/byte_writer.lin":96:25)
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
    %tf3 = llvm.mlir.addressof @linea_file9 : !llvm.ptr loc("std/io/core/byte_writer.lin":88:9)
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
    %tf4 = llvm.mlir.addressof @linea_file9 : !llvm.ptr loc("std/io/core/byte_writer.lin":102:80)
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
  func.func private @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].clear"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1295:10)
    %v1 = arith.constant 0 : i64 loc("std/mem/vec.lin":1295:24)
    %v2 = func.call @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].truncate"(%v0, %v1) : (!llvm.ptr, i64) -> i64 loc("std/mem/vec.lin":1295:9)
    func.return %v2 : i64 loc("std/mem/vec.lin":1295:9)
  }
  func.func private @"lin.std.io.core.WriteFailure[std.io.core.IoError];std.convert;Into[std.io.core.IoError].into"(%sret: !llvm.ptr, %a0: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 64 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 64 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    cf.br ^b0
  ^b0:
    func.call @"lin.std.io.core.IoError;std.convert;From[std.io.core.WriteFailure[std.io.core.IoError]].from"(%sret, %s0) : (!llvm.ptr, !llvm.ptr) -> () loc("std/convert/into.lin":29:9)
    func.return loc("std/convert/into.lin":29:9)
  }
  func.func private @"lin.std.mem;release_from[UInt8,std.mem.SystemAllocator]"(%a0: !llvm.ptr, %a1: i64, %a2: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 1 : i64
    %s5 = llvm.alloca %z5 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 1 : i64
    %s6 = llvm.alloca %z6 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : i64, !llvm.ptr
    llvm.store %a2, %s2 : i64, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = arith.constant 0 : i64 loc("std/mem/vec.lin":1408:30)
    llvm.store %v0, %s3 : i64, !llvm.ptr loc("std/mem/vec.lin":1408:5)
    %v2 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1409:30)
    %v3 = arith.constant 1 : i64 loc("std/mem/vec.lin":1409:18)
    llvm.store %v3, %s4 : i64, !llvm.ptr loc("std/mem/vec.lin":1409:5)
    %v5 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1410:21)
    llvm.store %v5, %s5 : i64, !llvm.ptr loc("std/mem/vec.lin":1410:5)
    cf.br ^b1 loc("std/mem/vec.lin":1411:5)
  ^b1:
    %v8 = llvm.load %s5 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1411:11)
    %v9 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1411:23)
    %v10 = arith.cmpi ugt, %v8, %v9 : i64 loc("std/mem/vec.lin":1411:11)
    cf.cond_br %v10, ^b2, ^b3 loc("std/mem/vec.lin":1411:5)
  ^b2:
    %v12 = llvm.load %s5 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1412:21)
    %v13 = arith.constant 1 : i64 loc("std/mem/vec.lin":1412:33)
    %v14 = arith.subi %v12, %v13 : i64 loc("std/mem/vec.lin":1412:31)
    %k1 = arith.cmpi ult, %v12, %v13 : i64 loc("std/mem/vec.lin":1412:31)
    cf.cond_br %k1, ^t1, ^c1 loc("std/mem/vec.lin":1412:31)
  ^t1:
    %tk1 = arith.constant 0 : i32 loc("std/mem/vec.lin":1412:31)
    %tf1 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":1412:31)
    %tl1 = arith.constant 1412 : i32 loc("std/mem/vec.lin":1412:31)
    %tc1 = arith.constant 31 : i32 loc("std/mem/vec.lin":1412:31)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":1412:31)
    llvm.unreachable loc("std/mem/vec.lin":1412:31)
  ^c1:
    %p15 = arith.constant 0 : i64 loc("std/mem/vec.lin":1412:31)
    %v15 = arith.addi %v14, %p15 : i64 loc("std/mem/vec.lin":1412:31)
    llvm.store %v15, %s5 : i64, !llvm.ptr loc("std/mem/vec.lin":1412:9)
    %v17 = arith.constant 0 : i64 loc("std/mem/vec.lin":1412:9)
    %v18 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1413:36)
    %v19 = llvm.load %s5 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1413:46)
    %v20 = llvm.load %s4 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1413:58)
    %m21 = "llvm.intr.umul.with.overflow"(%v19, %v20) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":1413:56)
    %v21 = llvm.extractvalue %m21[0] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":1413:56)
    %k2 = llvm.extractvalue %m21[1] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":1413:56)
    cf.cond_br %k2, ^t2, ^c2 loc("std/mem/vec.lin":1413:56)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("std/mem/vec.lin":1413:56)
    %tf2 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":1413:56)
    %tl2 = arith.constant 1413 : i32 loc("std/mem/vec.lin":1413:56)
    %tc2 = arith.constant 56 : i32 loc("std/mem/vec.lin":1413:56)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":1413:56)
    llvm.unreachable loc("std/mem/vec.lin":1413:56)
  ^c2:
    %p22 = arith.constant 0 : i64 loc("std/mem/vec.lin":1413:56)
    %v22 = arith.addi %v21, %p22 : i64 loc("std/mem/vec.lin":1413:56)
    %v23 = arith.constant 48 : i64 loc("std/mem/vec.lin":1413:26)
    %v24 = llvm.getelementptr %v18[%v23] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1413:26)
    %v25 = llvm.load %v24 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1413:26)
    %v26 = arith.constant 56 : i64 loc("std/mem/vec.lin":1413:26)
    %v27 = llvm.getelementptr %v18[%v26] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1413:26)
    %v28 = llvm.load %v27 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1413:26)
    %v29 = arith.constant 1 : i64 loc("std/mem/vec.lin":1413:26)
    %v30 = arith.addi %v22, %v29 : i64 loc("std/mem/vec.lin":1413:26)
    %k3 = arith.cmpi ult, %v30, %v22 : i64 loc("std/mem/vec.lin":1413:26)
    cf.cond_br %k3, ^t3, ^c3 loc("std/mem/vec.lin":1413:26)
  ^t3:
    %tk3 = arith.constant 0 : i32 loc("std/mem/vec.lin":1413:26)
    %tf3 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":1413:26)
    %tl3 = arith.constant 1413 : i32 loc("std/mem/vec.lin":1413:26)
    %tc3 = arith.constant 26 : i32 loc("std/mem/vec.lin":1413:26)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":1413:26)
    llvm.unreachable loc("std/mem/vec.lin":1413:26)
  ^c3:
    %p31 = arith.constant 0 : i64 loc("std/mem/vec.lin":1413:26)
    %v31 = arith.addi %v30, %p31 : i64 loc("std/mem/vec.lin":1413:26)
    %v32 = arith.cmpi ule, %v30, %v28 : i64 loc("std/mem/vec.lin":1413:26)
    %k4z = arith.constant true loc("std/mem/vec.lin":1413:26)
    %k4 = arith.xori %v32, %k4z : i1 loc("std/mem/vec.lin":1413:26)
    cf.cond_br %k4, ^t4, ^c4 loc("std/mem/vec.lin":1413:26)
  ^t4:
    %tk4 = arith.constant 6 : i32 loc("std/mem/vec.lin":1413:26)
    %tf4 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":1413:26)
    %tl4 = arith.constant 1413 : i32 loc("std/mem/vec.lin":1413:26)
    %tc4 = arith.constant 26 : i32 loc("std/mem/vec.lin":1413:26)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":1413:26)
    llvm.unreachable loc("std/mem/vec.lin":1413:26)
  ^c4:
    %v33 = arith.ori %v32, %v32 : i1 loc("std/mem/vec.lin":1413:26)
    %v34 = arith.addi %v25, %v22 : i64 loc("std/mem/vec.lin":1413:26)
    %ib35 = llvm.inttoptr %v25 : i64 to !llvm.ptr loc("std/mem/vec.lin":1413:26)
    %v35 = llvm.getelementptr %ib35[%v22] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1413:26)
    %iw36 = llvm.load %v35 : !llvm.ptr -> i8 loc("std/mem/vec.lin":1413:26)
    %v36 = arith.extui %iw36 : i8 to i64 loc("std/mem/vec.lin":1413:26)
    %sw37 = arith.trunci %v36 : i64 to i8 loc("std/mem/vec.lin":1413:9)
    llvm.store %sw37, %s6 : i8, !llvm.ptr loc("std/mem/vec.lin":1413:9)
    %lw38 = llvm.load %s6 : !llvm.ptr -> i8 loc("std/mem/vec.lin":1414:9)
    %v38 = arith.extui %lw38 : i8 to i64 loc("std/mem/vec.lin":1414:9)
    %v39 = func.call @"lin.UInt8;std.release;Release.release"(%v38) : (i64) -> i64 loc("std/mem/vec.lin":1414:9)
    cf.br ^b1 loc("std/mem/vec.lin":1411:5)
  ^b3:
    %v41 = arith.constant 0 : i64 loc("std/mem/vec.lin":1411:5)
    func.return %v41 : i64 loc("std/mem/vec.lin":1411:5)
  }
  func.func private @"lin.std.mem;Storage[UInt8,std.mem.SystemAllocator].dispose"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 64 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 40 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 64 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    cf.br ^b0
  ^b0:
    %v1 = arith.constant 0 : i64 loc("std/mem/slots.lin":90:9)
    %cl4 = arith.constant 40 : i64 loc("std/mem/slots.lin":90:9)
    "llvm.intr.memcpy"(%s1, %s0, %cl4) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/slots.lin":90:9)
    %v5 = arith.constant 40 : i64 loc("std/mem/slots.lin":90:9)
    %v6 = llvm.getelementptr %s0[%v5] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slots.lin":90:9)
    %v7 = llvm.load %v6 : !llvm.ptr -> i64 loc("std/mem/slots.lin":90:9)
    llvm.store %v7, %s2 : i64, !llvm.ptr loc("std/mem/slots.lin":90:9)
    %v9 = arith.constant 48 : i64 loc("std/mem/slots.lin":90:9)
    %v10 = llvm.getelementptr %s0[%v9] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slots.lin":90:9)
    %v11 = llvm.load %v10 : !llvm.ptr -> i64 loc("std/mem/slots.lin":90:9)
    llvm.store %v11, %s3 : i64, !llvm.ptr loc("std/mem/slots.lin":90:9)
    %v13 = arith.constant 56 : i64 loc("std/mem/slots.lin":90:9)
    %v14 = llvm.getelementptr %s0[%v13] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slots.lin":90:9)
    %v15 = llvm.load %v14 : !llvm.ptr -> i64 loc("std/mem/slots.lin":90:9)
    llvm.store %v15, %s4 : i64, !llvm.ptr loc("std/mem/slots.lin":90:9)
    %v18 = func.call @"lin.std.option.Option[std.mem.Buffer[std.mem.SystemAllocator]];std.release;Release.release"(%s1) : (!llvm.ptr) -> i64 loc("std/mem/slots.lin":91:9)
    func.return %v18 : i64 loc("std/mem/slots.lin":91:9)
  }
  func.func private @"lin.std.io.core.IoError;std.fmt;Display.fmt[std.io.core.Gathered]"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 88 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 48 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 48 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 48 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 48 : i64
    %s6 = llvm.alloca %z6 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z7 = arith.constant 40 : i64
    %s7 = llvm.alloca %z7 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z8 = arith.constant 48 : i64
    %s8 = llvm.alloca %z8 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z9 = arith.constant 48 : i64
    %s9 = llvm.alloca %z9 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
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
    %rz197 = arith.constant 48 : i64
    %rs197 = llvm.alloca %rz197 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz208 = arith.constant 48 : i64
    %rs208 = llvm.alloca %rz208 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz218 = arith.constant 48 : i64
    %rs218 = llvm.alloca %rz218 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v1 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    %ba3 = llvm.mlir.addressof @linea_str4 : !llvm.ptr loc("std/io/core/error.lin":161:9)
    %v3 = llvm.ptrtoint %ba3 : !llvm.ptr to i64 loc("std/io/core/error.lin":161:9)
    %v4 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    llvm.store %v3, %s2 : i64, !llvm.ptr loc("std/io/core/error.lin":161:9)
    %v7 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    %v8 = arith.constant 8 : i64 loc("std/io/core/error.lin":161:9)
    %v9 = llvm.getelementptr %s2[%v8] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    llvm.store %v7, %v9 : i64, !llvm.ptr loc("std/io/core/error.lin":161:9)
    %v11 = arith.constant 16 : i64 loc("std/io/core/error.lin":161:9)
    %v12 = llvm.getelementptr %s2[%v11] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    %v13 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/error.lin":161:11)
    %v14 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:11)
    %v16 = llvm.load %v13 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:11)
    llvm.store %v16, %v12 : i64, !llvm.ptr loc("std/io/core/error.lin":161:9)
    %v18 = arith.constant 24 : i64 loc("std/io/core/error.lin":161:9)
    %v19 = llvm.getelementptr %s2[%v18] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    %ba20 = llvm.mlir.addressof @linea_str5 : !llvm.ptr loc("std/io/core/error.lin":161:25)
    %v20 = llvm.ptrtoint %ba20 : !llvm.ptr to i64 loc("std/io/core/error.lin":161:25)
    %v21 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:25)
    llvm.store %v20, %v19 : i64, !llvm.ptr loc("std/io/core/error.lin":161:25)
    %v24 = arith.constant 9 : i64 loc("std/io/core/error.lin":161:25)
    %v25 = arith.constant 8 : i64 loc("std/io/core/error.lin":161:25)
    %v26 = llvm.getelementptr %v19[%v25] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:25)
    llvm.store %v24, %v26 : i64, !llvm.ptr loc("std/io/core/error.lin":161:25)
    %v28 = arith.constant 40 : i64 loc("std/io/core/error.lin":161:9)
    %v29 = llvm.getelementptr %s2[%v28] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    %v30 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/error.lin":161:36)
    %v31 = arith.constant 8 : i64 loc("std/io/core/error.lin":161:36)
    %v32 = llvm.getelementptr %v30[%v31] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:36)
    %v33 = llvm.load %v32 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:36)
    llvm.store %v33, %v29 : i64, !llvm.ptr loc("std/io/core/error.lin":161:9)
    %v35 = arith.constant 48 : i64 loc("std/io/core/error.lin":161:9)
    %v36 = llvm.getelementptr %s2[%v35] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    %ba37 = llvm.mlir.addressof @linea_str6 : !llvm.ptr loc("std/io/core/error.lin":161:49)
    %v37 = llvm.ptrtoint %ba37 : !llvm.ptr to i64 loc("std/io/core/error.lin":161:49)
    %v38 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:49)
    llvm.store %v37, %v36 : i64, !llvm.ptr loc("std/io/core/error.lin":161:49)
    %v41 = arith.constant 8 : i64 loc("std/io/core/error.lin":161:49)
    %v42 = arith.constant 8 : i64 loc("std/io/core/error.lin":161:49)
    %v43 = llvm.getelementptr %v36[%v42] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:49)
    llvm.store %v41, %v43 : i64, !llvm.ptr loc("std/io/core/error.lin":161:49)
    %v45 = arith.constant 64 : i64 loc("std/io/core/error.lin":161:9)
    %v46 = llvm.getelementptr %s2[%v45] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    %v47 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/error.lin":161:59)
    %v48 = arith.constant 32 : i64 loc("std/io/core/error.lin":161:59)
    %v49 = llvm.getelementptr %v47[%v48] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:59)
    %v50 = llvm.load %v49 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:59)
    llvm.store %v50, %v46 : i64, !llvm.ptr loc("std/io/core/error.lin":161:9)
    %v52 = arith.constant 72 : i64 loc("std/io/core/error.lin":161:9)
    %v53 = llvm.getelementptr %s2[%v52] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    %ba54 = llvm.mlir.addressof @linea_str7 : !llvm.ptr loc("std/io/core/error.lin":161:72)
    %v54 = llvm.ptrtoint %ba54 : !llvm.ptr to i64 loc("std/io/core/error.lin":161:72)
    %v55 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:72)
    llvm.store %v54, %v53 : i64, !llvm.ptr loc("std/io/core/error.lin":161:72)
    %v58 = arith.constant 6 : i64 loc("std/io/core/error.lin":161:72)
    %v59 = arith.constant 8 : i64 loc("std/io/core/error.lin":161:72)
    %v60 = llvm.getelementptr %v53[%v59] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:72)
    llvm.store %v58, %v60 : i64, !llvm.ptr loc("std/io/core/error.lin":161:72)
    %v62 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/error.lin":161:85)
    %v63 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    func.call @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Gathered]"(%rs65, %s2, %v62) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/error.lin":161:9)
    %v66 = llvm.load %rs65 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:9)
    %v67 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    %v68 = arith.cmpi eq, %v66, %v67 : i64 loc("std/io/core/error.lin":161:9)
    cf.cond_br %v68, ^b2, ^b3 loc("std/io/core/error.lin":161:9)
  ^b1:
    %v143 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:9)
    %v144 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    %v145 = arith.cmpi eq, %v143, %v144 : i64 loc("std/io/core/error.lin":161:9)
    cf.cond_br %v145, ^b16, ^b17 loc("std/io/core/error.lin":161:9)
  ^b2:
    %v73 = arith.constant 16 : i64 loc("std/io/core/error.lin":161:9)
    %v74 = llvm.getelementptr %s2[%v73] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    %v75 = llvm.load %v74 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:9)
    func.call @"lin.std.io.core.IoOperation;std.fmt;Display.fmt[std.io.core.Gathered]"(%rs76, %v75, %v62) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("std/io/core/error.lin":161:9)
    %v77 = llvm.load %rs76 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:9)
    %v78 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    %v79 = arith.cmpi eq, %v77, %v78 : i64 loc("std/io/core/error.lin":161:9)
    cf.cond_br %v79, ^b4, ^b5 loc("std/io/core/error.lin":161:9)
  ^b3:
    %cl71 = arith.constant 48 : i64 loc("std/io/core/error.lin":161:9)
    "llvm.intr.memcpy"(%s3, %rs65, %cl71) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":161:9)
    cf.br ^b1 loc("std/io/core/error.lin":161:9)
  ^b4:
    %v84 = arith.constant 24 : i64 loc("std/io/core/error.lin":161:9)
    %v85 = llvm.getelementptr %s2[%v84] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    func.call @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Gathered]"(%rs86, %v85, %v62) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/error.lin":161:9)
    %v87 = llvm.load %rs86 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:9)
    %v88 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    %v89 = arith.cmpi eq, %v87, %v88 : i64 loc("std/io/core/error.lin":161:9)
    cf.cond_br %v89, ^b6, ^b7 loc("std/io/core/error.lin":161:9)
  ^b5:
    %cl82 = arith.constant 48 : i64 loc("std/io/core/error.lin":161:9)
    "llvm.intr.memcpy"(%s3, %rs76, %cl82) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":161:9)
    cf.br ^b1 loc("std/io/core/error.lin":161:9)
  ^b6:
    %v94 = arith.constant 40 : i64 loc("std/io/core/error.lin":161:9)
    %v95 = llvm.getelementptr %s2[%v94] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    %v96 = llvm.load %v95 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:9)
    func.call @"lin.std.io.core.IoCategory;std.fmt;Display.fmt[std.io.core.Gathered]"(%rs97, %v96, %v62) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("std/io/core/error.lin":161:9)
    %v98 = llvm.load %rs97 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:9)
    %v99 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    %v100 = arith.cmpi eq, %v98, %v99 : i64 loc("std/io/core/error.lin":161:9)
    cf.cond_br %v100, ^b8, ^b9 loc("std/io/core/error.lin":161:9)
  ^b7:
    %cl92 = arith.constant 48 : i64 loc("std/io/core/error.lin":161:9)
    "llvm.intr.memcpy"(%s3, %rs86, %cl92) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":161:9)
    cf.br ^b1 loc("std/io/core/error.lin":161:9)
  ^b8:
    %v105 = arith.constant 48 : i64 loc("std/io/core/error.lin":161:9)
    %v106 = llvm.getelementptr %s2[%v105] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    func.call @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Gathered]"(%rs107, %v106, %v62) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/error.lin":161:9)
    %v108 = llvm.load %rs107 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:9)
    %v109 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    %v110 = arith.cmpi eq, %v108, %v109 : i64 loc("std/io/core/error.lin":161:9)
    cf.cond_br %v110, ^b10, ^b11 loc("std/io/core/error.lin":161:9)
  ^b9:
    %cl103 = arith.constant 48 : i64 loc("std/io/core/error.lin":161:9)
    "llvm.intr.memcpy"(%s3, %rs97, %cl103) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":161:9)
    cf.br ^b1 loc("std/io/core/error.lin":161:9)
  ^b10:
    %v115 = arith.constant 64 : i64 loc("std/io/core/error.lin":161:9)
    %v116 = llvm.getelementptr %s2[%v115] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    %v117 = llvm.load %v116 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:9)
    func.call @"lin.UInt64;std.fmt;Display.fmt[std.io.core.Gathered]"(%rs118, %v117, %v62) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("std/io/core/error.lin":161:9)
    %v119 = llvm.load %rs118 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:9)
    %v120 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    %v121 = arith.cmpi eq, %v119, %v120 : i64 loc("std/io/core/error.lin":161:9)
    cf.cond_br %v121, ^b12, ^b13 loc("std/io/core/error.lin":161:9)
  ^b11:
    %cl113 = arith.constant 48 : i64 loc("std/io/core/error.lin":161:9)
    "llvm.intr.memcpy"(%s3, %rs107, %cl113) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":161:9)
    cf.br ^b1 loc("std/io/core/error.lin":161:9)
  ^b12:
    %v126 = arith.constant 72 : i64 loc("std/io/core/error.lin":161:9)
    %v127 = llvm.getelementptr %s2[%v126] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    func.call @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Gathered]"(%rs128, %v127, %v62) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/error.lin":161:9)
    %v129 = llvm.load %rs128 : !llvm.ptr -> i64 loc("std/io/core/error.lin":161:9)
    %v130 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    %v131 = arith.cmpi eq, %v129, %v130 : i64 loc("std/io/core/error.lin":161:9)
    cf.cond_br %v131, ^b14, ^b15 loc("std/io/core/error.lin":161:9)
  ^b13:
    %cl124 = arith.constant 48 : i64 loc("std/io/core/error.lin":161:9)
    "llvm.intr.memcpy"(%s3, %rs118, %cl124) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":161:9)
    cf.br ^b1 loc("std/io/core/error.lin":161:9)
  ^b14:
    %v136 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    llvm.store %v136, %s4 : i64, !llvm.ptr loc("std/io/core/error.lin":161:9)
    %cl140 = arith.constant 48 : i64 loc("std/io/core/error.lin":161:9)
    "llvm.intr.memcpy"(%s3, %s4, %cl140) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":161:9)
    cf.br ^b1 loc("std/io/core/error.lin":161:9)
  ^b15:
    %cl134 = arith.constant 48 : i64 loc("std/io/core/error.lin":161:9)
    "llvm.intr.memcpy"(%s3, %rs128, %cl134) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":161:9)
    cf.br ^b1 loc("std/io/core/error.lin":161:9)
  ^b16:
    %v156 = arith.constant 8 : i64 loc("std/io/core/error.lin":161:9)
    %v157 = llvm.getelementptr %s3[%v156] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    %v158 = arith.constant 0 : i64 loc("std/io/core/error.lin":161:9)
    %v159 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/io/core/error.lin":162:20)
    %v160 = arith.constant 16 : i64 loc("std/io/core/error.lin":162:20)
    %v161 = llvm.getelementptr %v159[%v160] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":162:20)
    %v162 = llvm.load %v161 : !llvm.ptr -> i64 loc("std/io/core/error.lin":162:9)
    %v163 = arith.constant 1 : i64 loc("std/io/core/error.lin":162:9)
    %v164 = arith.cmpi eq, %v162, %v163 : i64 loc("std/io/core/error.lin":162:9)
    cf.cond_br %v164, ^b20, ^b19 loc("std/io/core/error.lin":162:9)
  ^b17:
    %v147 = arith.constant 8 : i64 loc("std/io/core/error.lin":161:9)
    %v148 = llvm.getelementptr %s3[%v147] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    %v149 = arith.constant 1 : i64 loc("std/io/core/error.lin":161:9)
    llvm.store %v149, %s5 : i64, !llvm.ptr loc("std/io/core/error.lin":161:9)
    %v152 = arith.constant 8 : i64 loc("std/io/core/error.lin":161:9)
    %v153 = llvm.getelementptr %s5[%v152] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":161:9)
    %cl154 = arith.constant 40 : i64 loc("std/io/core/error.lin":161:9)
    "llvm.intr.memcpy"(%v153, %v148, %cl154) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":161:9)
    %rl155 = arith.constant 48 : i64 loc("std/io/core/error.lin":161:9)
    "llvm.intr.memcpy"(%sret, %s5, %rl155) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":161:9)
    func.return loc("std/io/core/error.lin":161:9)
  ^b18:
    %rl248 = arith.constant 48 : i64 loc("std/io/core/error.lin":162:9)
    "llvm.intr.memcpy"(%sret, %s6, %rl248) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":162:9)
    func.return loc("std/io/core/error.lin":162:9)
  ^b19:
    %v235 = llvm.load %v161 : !llvm.ptr -> i64 loc("std/io/core/error.lin":162:9)
    %v236 = arith.constant 0 : i64 loc("std/io/core/error.lin":162:9)
    %v237 = arith.cmpi eq, %v235, %v236 : i64 loc("std/io/core/error.lin":162:9)
    cf.cond_br %v237, ^b29, ^b28 loc("std/io/core/error.lin":162:9)
  ^b20:
    %v166 = arith.constant 8 : i64 loc("std/io/core/error.lin":162:9)
    %v167 = llvm.getelementptr %v161[%v166] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":162:9)
    %v170 = arith.constant 0 : i64 loc("std/io/core/error.lin":163:27)
    %ba172 = llvm.mlir.addressof @linea_str8 : !llvm.ptr loc("std/io/core/error.lin":163:27)
    %v172 = llvm.ptrtoint %ba172 : !llvm.ptr to i64 loc("std/io/core/error.lin":163:27)
    %v173 = arith.constant 0 : i64 loc("std/io/core/error.lin":163:27)
    llvm.store %v172, %s7 : i64, !llvm.ptr loc("std/io/core/error.lin":163:27)
    %v176 = arith.constant 8 : i64 loc("std/io/core/error.lin":163:27)
    %v177 = arith.constant 8 : i64 loc("std/io/core/error.lin":163:27)
    %v178 = llvm.getelementptr %s7[%v177] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":163:27)
    llvm.store %v176, %v178 : i64, !llvm.ptr loc("std/io/core/error.lin":163:27)
    %v180 = arith.constant 16 : i64 loc("std/io/core/error.lin":163:27)
    %v181 = llvm.getelementptr %s7[%v180] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":163:27)
    %iw182 = llvm.load %v167 : !llvm.ptr -> i32 loc("std/io/core/error.lin":163:37)
    %v182 = arith.extsi %iw182 : i32 to i64 loc("std/io/core/error.lin":163:37)
    %iw183 = arith.trunci %v182 : i64 to i32 loc("std/io/core/error.lin":163:27)
    llvm.store %iw183, %v181 : i32, !llvm.ptr loc("std/io/core/error.lin":163:27)
    %v184 = arith.constant 24 : i64 loc("std/io/core/error.lin":163:27)
    %v185 = llvm.getelementptr %s7[%v184] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":163:27)
    %ba186 = llvm.mlir.addressof @linea_str4 : !llvm.ptr loc("std/io/core/error.lin":163:41)
    %v186 = llvm.ptrtoint %ba186 : !llvm.ptr to i64 loc("std/io/core/error.lin":163:41)
    %v187 = arith.constant 0 : i64 loc("std/io/core/error.lin":163:41)
    llvm.store %v186, %v185 : i64, !llvm.ptr loc("std/io/core/error.lin":163:41)
    %v190 = arith.constant 0 : i64 loc("std/io/core/error.lin":163:41)
    %v191 = arith.constant 8 : i64 loc("std/io/core/error.lin":163:41)
    %v192 = llvm.getelementptr %v185[%v191] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":163:41)
    llvm.store %v190, %v192 : i64, !llvm.ptr loc("std/io/core/error.lin":163:41)
    %v194 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/error.lin":163:48)
    %v195 = arith.constant 0 : i64 loc("std/io/core/error.lin":163:27)
    func.call @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Gathered]"(%rs197, %s7, %v194) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/error.lin":163:27)
    %v198 = llvm.load %rs197 : !llvm.ptr -> i64 loc("std/io/core/error.lin":163:27)
    %v199 = arith.constant 0 : i64 loc("std/io/core/error.lin":163:27)
    %v200 = arith.cmpi eq, %v198, %v199 : i64 loc("std/io/core/error.lin":163:27)
    cf.cond_br %v200, ^b22, ^b23 loc("std/io/core/error.lin":163:27)
  ^b21:
    %cl233 = arith.constant 48 : i64 loc("std/io/core/error.lin":162:9)
    "llvm.intr.memcpy"(%s6, %s8, %cl233) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":162:9)
    cf.br ^b18 loc("std/io/core/error.lin":162:9)
  ^b22:
    %v205 = arith.constant 16 : i64 loc("std/io/core/error.lin":163:27)
    %v206 = llvm.getelementptr %s7[%v205] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":163:27)
    %iw207 = llvm.load %v206 : !llvm.ptr -> i32 loc("std/io/core/error.lin":163:27)
    %v207 = arith.extsi %iw207 : i32 to i64 loc("std/io/core/error.lin":163:27)
    func.call @"lin.Int32;std.fmt;Display.fmt[std.io.core.Gathered]"(%rs208, %v207, %v194) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("std/io/core/error.lin":163:27)
    %v209 = llvm.load %rs208 : !llvm.ptr -> i64 loc("std/io/core/error.lin":163:27)
    %v210 = arith.constant 0 : i64 loc("std/io/core/error.lin":163:27)
    %v211 = arith.cmpi eq, %v209, %v210 : i64 loc("std/io/core/error.lin":163:27)
    cf.cond_br %v211, ^b24, ^b25 loc("std/io/core/error.lin":163:27)
  ^b23:
    %cl203 = arith.constant 48 : i64 loc("std/io/core/error.lin":163:27)
    "llvm.intr.memcpy"(%s8, %rs197, %cl203) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":163:27)
    cf.br ^b21 loc("std/io/core/error.lin":163:27)
  ^b24:
    %v216 = arith.constant 24 : i64 loc("std/io/core/error.lin":163:27)
    %v217 = llvm.getelementptr %s7[%v216] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":163:27)
    func.call @"lin.std.text.Str;std.fmt;Display.fmt[std.io.core.Gathered]"(%rs218, %v217, %v194) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/error.lin":163:27)
    %v219 = llvm.load %rs218 : !llvm.ptr -> i64 loc("std/io/core/error.lin":163:27)
    %v220 = arith.constant 0 : i64 loc("std/io/core/error.lin":163:27)
    %v221 = arith.cmpi eq, %v219, %v220 : i64 loc("std/io/core/error.lin":163:27)
    cf.cond_br %v221, ^b26, ^b27 loc("std/io/core/error.lin":163:27)
  ^b25:
    %cl214 = arith.constant 48 : i64 loc("std/io/core/error.lin":163:27)
    "llvm.intr.memcpy"(%s8, %rs208, %cl214) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":163:27)
    cf.br ^b21 loc("std/io/core/error.lin":163:27)
  ^b26:
    %v226 = arith.constant 0 : i64 loc("std/io/core/error.lin":163:27)
    llvm.store %v226, %s9 : i64, !llvm.ptr loc("std/io/core/error.lin":163:27)
    %cl230 = arith.constant 48 : i64 loc("std/io/core/error.lin":163:27)
    "llvm.intr.memcpy"(%s8, %s9, %cl230) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":163:27)
    cf.br ^b21 loc("std/io/core/error.lin":163:27)
  ^b27:
    %cl224 = arith.constant 48 : i64 loc("std/io/core/error.lin":163:27)
    "llvm.intr.memcpy"(%s8, %rs218, %cl224) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":163:27)
    cf.br ^b21 loc("std/io/core/error.lin":163:27)
  ^b28:
    %tk1 = arith.constant 3 : i32 loc("std/io/core/error.lin":162:9)
    %tf1 = llvm.mlir.addressof @linea_file12 : !llvm.ptr loc("std/io/core/error.lin":162:9)
    %tl1 = arith.constant 162 : i32 loc("std/io/core/error.lin":162:9)
    %tc1 = arith.constant 9 : i32 loc("std/io/core/error.lin":162:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/error.lin":162:9)
    llvm.unreachable loc("std/io/core/error.lin":162:9)
  ^b29:
    %v240 = arith.constant 0 : i64 loc("std/io/core/error.lin":164:21)
    llvm.store %v240, %s6 : i64, !llvm.ptr loc("std/io/core/error.lin":164:21)
    %v242 = arith.constant 8 : i64 loc("std/io/core/error.lin":164:21)
    %v243 = llvm.getelementptr %s6[%v242] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":164:21)
    %v244 = arith.constant 0 : i64 loc("std/io/core/error.lin":164:25)
    cf.br ^b18 loc("std/io/core/error.lin":162:9)
  }
  func.func private @"lin.std.mem.address;nowhere[UInt8]"() -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    cf.br ^b0
  ^b0:
    %v0 = arith.constant 0 : i64 loc("std/mem/address/address.lin":14:13)
    func.return %v0 : i64 loc("std/mem/address/address.lin":14:5)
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
  func.func private @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].append_slice"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 16 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 16 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 24 : i64
    %s6 = llvm.alloca %z6 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z7 = arith.constant 1 : i64
    %s7 = llvm.alloca %z7 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z8 = arith.constant 16 : i64
    %s8 = llvm.alloca %z8 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    %rz3 = arith.constant 16 : i64
    %rs3 = llvm.alloca %rz3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz30 = arith.constant 24 : i64
    %rs30 = llvm.alloca %rz30 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz35 = arith.constant 16 : i64
    %rs35 = llvm.alloca %rz35 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1118:10)
    %v1 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1118:23)
    %v2 = func.call @"lin.std.mem;Slice[UInt8].length"(%v1) : (!llvm.ptr) -> i64 loc("std/mem/vec.lin":1118:23)
    func.call @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].reserve"(%rs3, %v0, %v2) : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":1118:9)
    %v4 = llvm.load %rs3 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1118:9)
    %v5 = arith.constant 0 : i64 loc("std/mem/vec.lin":1118:9)
    %v6 = arith.cmpi eq, %v4, %v5 : i64 loc("std/mem/vec.lin":1118:9)
    cf.cond_br %v6, ^b1, ^b2 loc("std/mem/vec.lin":1118:9)
  ^b1:
    %v18 = arith.constant 8 : i64 loc("std/mem/vec.lin":1118:9)
    %v19 = llvm.getelementptr %rs3[%v18] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1118:9)
    %v20 = arith.constant 0 : i64 loc("std/mem/vec.lin":1118:9)
    %v21 = arith.constant 0 : i64 loc("std/mem/vec.lin":1119:34)
    llvm.store %v21, %s3 : i64, !llvm.ptr loc("std/mem/vec.lin":1119:9)
    %v23 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1120:34)
    %v24 = arith.constant 1 : i64 loc("std/mem/vec.lin":1120:22)
    llvm.store %v24, %s4 : i64, !llvm.ptr loc("std/mem/vec.lin":1120:9)
    %v26 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1121:26)
    %cl28 = arith.constant 16 : i64 loc("std/mem/vec.lin":1121:21)
    "llvm.intr.memcpy"(%s5, %v26, %cl28) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":1121:21)
    func.call @"lin.std.mem.Slice[UInt8];std.iter;Sequence.iterate"(%rs30, %s5) : (!llvm.ptr, !llvm.ptr) -> () loc("std/mem/vec.lin":1121:9)
    %cl32 = arith.constant 24 : i64 loc("std/mem/vec.lin":1121:9)
    "llvm.intr.memcpy"(%s6, %rs30, %cl32) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":1121:9)
    cf.br ^b3 loc("std/mem/vec.lin":1121:9)
  ^b2:
    %v8 = arith.constant 8 : i64 loc("std/mem/vec.lin":1118:9)
    %v9 = llvm.getelementptr %rs3[%v8] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1118:9)
    %v10 = llvm.load %v9 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1118:9)
    %v11 = arith.constant 1 : i64 loc("std/mem/vec.lin":1118:9)
    llvm.store %v11, %s2 : i64, !llvm.ptr loc("std/mem/vec.lin":1118:9)
    %v14 = arith.constant 8 : i64 loc("std/mem/vec.lin":1118:9)
    %v15 = llvm.getelementptr %s2[%v14] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1118:9)
    llvm.store %v10, %v15 : i64, !llvm.ptr loc("std/mem/vec.lin":1118:9)
    %rl17 = arith.constant 16 : i64 loc("std/mem/vec.lin":1118:9)
    "llvm.intr.memcpy"(%sret, %s2, %rl17) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":1118:9)
    func.return loc("std/mem/vec.lin":1118:9)
  ^b3:
    func.call @"lin.std.mem.SliceIter[UInt8];std.iter;Iterator.next"(%rs35, %s6) : (!llvm.ptr, !llvm.ptr) -> () loc("std/mem/vec.lin":1121:9)
    %v36 = llvm.load %rs35 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1121:9)
    %v37 = arith.constant 1 : i64 loc("std/mem/vec.lin":1121:9)
    %v38 = arith.cmpi eq, %v36, %v37 : i64 loc("std/mem/vec.lin":1121:9)
    cf.cond_br %v38, ^b5, ^b6 loc("std/mem/vec.lin":1121:9)
  ^b4:
    %v83 = arith.constant 0 : i64 loc("std/mem/vec.lin":1121:9)
    %v84 = arith.constant 0 : i64 loc("std/mem/vec.lin":1125:9)
    llvm.store %v84, %s8 : i64, !llvm.ptr loc("std/mem/vec.lin":1125:9)
    %v87 = arith.constant 8 : i64 loc("std/mem/vec.lin":1125:9)
    %v88 = llvm.getelementptr %s8[%v87] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1125:9)
    %v89 = arith.constant 0 : i64 loc("std/mem/vec.lin":1125:13)
    %rl90 = arith.constant 16 : i64 loc("std/mem/vec.lin":1125:9)
    "llvm.intr.memcpy"(%sret, %s8, %rl90) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":1125:9)
    func.return loc("std/mem/vec.lin":1125:9)
  ^b5:
    %v41 = arith.constant 8 : i64 loc("std/mem/vec.lin":1121:9)
    %v42 = llvm.getelementptr %rs35[%v41] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1121:9)
    %v43 = llvm.load %v42 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1121:9)
    llvm.store %v43, %s7 : !llvm.ptr, !llvm.ptr loc("std/mem/vec.lin":1121:9)
    %v45 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1122:23)
    %v46 = arith.constant 0 : i64 loc("std/mem/vec.lin":1122:22)
    %v48 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1122:37)
    %v49 = arith.constant 64 : i64 loc("std/mem/vec.lin":1122:37)
    %v50 = llvm.getelementptr %v48[%v49] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1122:37)
    %v51 = llvm.load %v50 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1122:37)
    %v52 = llvm.load %s4 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1122:48)
    %m53 = "llvm.intr.umul.with.overflow"(%v51, %v52) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":1122:46)
    %v53 = llvm.extractvalue %m53[0] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":1122:46)
    %k1 = llvm.extractvalue %m53[1] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":1122:46)
    cf.cond_br %k1, ^t1, ^c1 loc("std/mem/vec.lin":1122:46)
  ^t1:
    %tk1 = arith.constant 0 : i32 loc("std/mem/vec.lin":1122:46)
    %tf1 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":1122:46)
    %tl1 = arith.constant 1122 : i32 loc("std/mem/vec.lin":1122:46)
    %tc1 = arith.constant 46 : i32 loc("std/mem/vec.lin":1122:46)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":1122:46)
    llvm.unreachable loc("std/mem/vec.lin":1122:46)
  ^c1:
    %p54 = arith.constant 0 : i64 loc("std/mem/vec.lin":1122:46)
    %v54 = arith.addi %v53, %p54 : i64 loc("std/mem/vec.lin":1122:46)
    %v55 = llvm.load %s7 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1122:62)
    %iw57 = llvm.load %v55 : !llvm.ptr -> i8 loc("std/mem/vec.lin":1122:61)
    %v57 = arith.extui %iw57 : i8 to i64 loc("std/mem/vec.lin":1122:61)
    %v58 = arith.constant 48 : i64 loc("std/mem/vec.lin":1122:13)
    %v59 = llvm.getelementptr %v45[%v58] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1122:13)
    %v60 = llvm.load %v59 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1122:13)
    %v61 = arith.constant 56 : i64 loc("std/mem/vec.lin":1122:13)
    %v62 = llvm.getelementptr %v45[%v61] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1122:13)
    %v63 = llvm.load %v62 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1122:13)
    %v64 = arith.constant 1 : i64 loc("std/mem/vec.lin":1122:13)
    %v65 = arith.addi %v54, %v64 : i64 loc("std/mem/vec.lin":1122:13)
    %k2 = arith.cmpi ult, %v65, %v54 : i64 loc("std/mem/vec.lin":1122:13)
    cf.cond_br %k2, ^t2, ^c2 loc("std/mem/vec.lin":1122:13)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("std/mem/vec.lin":1122:13)
    %tf2 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":1122:13)
    %tl2 = arith.constant 1122 : i32 loc("std/mem/vec.lin":1122:13)
    %tc2 = arith.constant 13 : i32 loc("std/mem/vec.lin":1122:13)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":1122:13)
    llvm.unreachable loc("std/mem/vec.lin":1122:13)
  ^c2:
    %p66 = arith.constant 0 : i64 loc("std/mem/vec.lin":1122:13)
    %v66 = arith.addi %v65, %p66 : i64 loc("std/mem/vec.lin":1122:13)
    %v67 = arith.cmpi ule, %v65, %v63 : i64 loc("std/mem/vec.lin":1122:13)
    %k3z = arith.constant true loc("std/mem/vec.lin":1122:13)
    %k3 = arith.xori %v67, %k3z : i1 loc("std/mem/vec.lin":1122:13)
    cf.cond_br %k3, ^t3, ^c3 loc("std/mem/vec.lin":1122:13)
  ^t3:
    %tk3 = arith.constant 6 : i32 loc("std/mem/vec.lin":1122:13)
    %tf3 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":1122:13)
    %tl3 = arith.constant 1122 : i32 loc("std/mem/vec.lin":1122:13)
    %tc3 = arith.constant 13 : i32 loc("std/mem/vec.lin":1122:13)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":1122:13)
    llvm.unreachable loc("std/mem/vec.lin":1122:13)
  ^c3:
    %v68 = arith.ori %v67, %v67 : i1 loc("std/mem/vec.lin":1122:13)
    %v69 = arith.addi %v60, %v54 : i64 loc("std/mem/vec.lin":1122:13)
    %ib70 = llvm.inttoptr %v60 : i64 to !llvm.ptr loc("std/mem/vec.lin":1122:13)
    %v70 = llvm.getelementptr %ib70[%v54] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1122:13)
    %iw71 = arith.trunci %v57 : i64 to i8 loc("std/mem/vec.lin":1122:13)
    llvm.store %iw71, %v70 : i8, !llvm.ptr loc("std/mem/vec.lin":1122:13)
    %v72 = arith.constant 0 : i64 loc("std/mem/vec.lin":1122:13)
    %v73 = arith.constant 1 : i64 loc("std/mem/vec.lin":1123:25)
    %v74 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1123:13)
    %v75 = arith.constant 64 : i64 loc("std/mem/vec.lin":1123:13)
    %v76 = llvm.getelementptr %v74[%v75] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1123:13)
    %v77 = llvm.load %v76 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1123:13)
    %v78 = arith.addi %v77, %v73 : i64 loc("std/mem/vec.lin":1123:22)
    %k4 = arith.cmpi ult, %v78, %v77 : i64 loc("std/mem/vec.lin":1123:22)
    cf.cond_br %k4, ^t4, ^c4 loc("std/mem/vec.lin":1123:22)
  ^t4:
    %tk4 = arith.constant 0 : i32 loc("std/mem/vec.lin":1123:22)
    %tf4 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":1123:22)
    %tl4 = arith.constant 1123 : i32 loc("std/mem/vec.lin":1123:22)
    %tc4 = arith.constant 22 : i32 loc("std/mem/vec.lin":1123:22)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":1123:22)
    llvm.unreachable loc("std/mem/vec.lin":1123:22)
  ^c4:
    %p79 = arith.constant 0 : i64 loc("std/mem/vec.lin":1123:22)
    %v79 = arith.addi %v78, %p79 : i64 loc("std/mem/vec.lin":1123:22)
    llvm.store %v79, %v76 : i64, !llvm.ptr loc("std/mem/vec.lin":1123:13)
    %v81 = arith.constant 0 : i64 loc("std/mem/vec.lin":1123:13)
    cf.br ^b3 loc("std/mem/vec.lin":1121:9)
  ^b6:
    cf.br ^b4 loc("std/mem/vec.lin":1121:9)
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
    %tf1 = llvm.mlir.addressof @linea_file5 : !llvm.ptr loc("std/io/core/descriptor.lin":90:57)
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
    %tf2 = llvm.mlir.addressof @linea_file5 : !llvm.ptr loc("std/io/core/descriptor.lin":90:49)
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
    %tf3 = llvm.mlir.addressof @linea_file5 : !llvm.ptr loc("std/io/core/descriptor.lin":90:49)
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
    %tf4 = llvm.mlir.addressof @linea_file5 : !llvm.ptr loc("std/io/core/descriptor.lin":93:24)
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
  func.func private @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].truncate"(%a0: !llvm.ptr, %a1: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : i64, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1267:12)
    %v1 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1267:22)
    %v2 = arith.constant 64 : i64 loc("std/mem/vec.lin":1267:22)
    %v3 = llvm.getelementptr %v1[%v2] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1267:22)
    %v4 = llvm.load %v3 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1267:22)
    %v5 = arith.cmpi uge, %v0, %v4 : i64 loc("std/mem/vec.lin":1267:12)
    cf.cond_br %v5, ^b1, ^b2 loc("std/mem/vec.lin":1267:9)
  ^b1:
    %v7 = arith.constant 0 : i64 loc("std/mem/vec.lin":1268:13)
    func.return %v7 : i64 loc("std/mem/vec.lin":1268:13)
  ^b2:
    cf.br ^b3 loc("std/mem/vec.lin":1267:9)
  ^b3:
    %v12 = arith.constant 0 : i64 loc("std/mem/vec.lin":1267:9)
    %v13 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1270:23)
    %v14 = arith.constant 0 : i64 loc("std/mem/vec.lin":1270:22)
    %v16 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1270:37)
    %v17 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1270:45)
    %v18 = arith.constant 64 : i64 loc("std/mem/vec.lin":1270:45)
    %v19 = llvm.getelementptr %v17[%v18] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1270:45)
    %v20 = llvm.load %v19 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1270:45)
    %v21 = func.call @"lin.std.mem;release_from[UInt8,std.mem.SystemAllocator]"(%v13, %v16, %v20) : (!llvm.ptr, i64, i64) -> i64 loc("std/mem/vec.lin":1270:9)
    %v22 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/vec.lin":1271:20)
    %v23 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":1271:9)
    %v24 = arith.constant 64 : i64 loc("std/mem/vec.lin":1271:9)
    %v25 = llvm.getelementptr %v23[%v24] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":1271:9)
    llvm.store %v22, %v25 : i64, !llvm.ptr loc("std/mem/vec.lin":1271:9)
    %v27 = arith.constant 0 : i64 loc("std/mem/vec.lin":1271:9)
    func.return %v27 : i64 loc("std/mem/vec.lin":1271:9)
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
    %tf1 = llvm.mlir.addressof @linea_file12 : !llvm.ptr loc("std/io/core/error.lin":113:30)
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
    %tf2 = llvm.mlir.addressof @linea_file12 : !llvm.ptr loc("std/io/core/error.lin":118:9)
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
  func.func private @"lin.UInt8;std.release;Release.release"(%a0: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %pw0 = arith.trunci %a0 : i64 to i8
    llvm.store %pw0, %s0 : i8, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = arith.constant 0 : i64 loc("std/release/release.lin":52:34)
    func.return %v0 : i64 loc("std/release/release.lin":52:34)
  }
  func.func private @"lin.std.option.Option[std.mem.Buffer[std.mem.SystemAllocator]];std.release;Release.release"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 40 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 32 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 40 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    cf.br ^b0
  ^b0:
    %v1 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/option/option.lin":7:60)
    %v2 = arith.constant 0 : i64 loc("std/option/option.lin":7:60)
    %v3 = arith.cmpi eq, %v1, %v2 : i64 loc("std/option/option.lin":7:60)
    cf.cond_br %v3, ^b3, ^b2 loc("std/option/option.lin":7:60)
  ^b1:
    %v19 = arith.constant 0 : i64 loc("std/option/option.lin":7:60)
    func.return %v19 : i64 loc("std/option/option.lin":7:60)
  ^b2:
    %v7 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/option/option.lin":7:60)
    %v8 = arith.constant 1 : i64 loc("std/option/option.lin":7:60)
    %v9 = arith.cmpi eq, %v7, %v8 : i64 loc("std/option/option.lin":7:60)
    cf.cond_br %v9, ^b5, ^b4 loc("std/option/option.lin":7:60)
  ^b3:
    %v5 = arith.constant 0 : i64 loc("std/option/option.lin":7:60)
    cf.br ^b1 loc("std/option/option.lin":7:60)
  ^b4:
    %tk1 = arith.constant 3 : i32 loc("std/option/option.lin":7:60)
    %tf1 = llvm.mlir.addressof @linea_file4 : !llvm.ptr loc("std/option/option.lin":7:60)
    %tl1 = arith.constant 7 : i32 loc("std/option/option.lin":7:60)
    %tc1 = arith.constant 60 : i32 loc("std/option/option.lin":7:60)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/option/option.lin":7:60)
    llvm.unreachable loc("std/option/option.lin":7:60)
  ^b5:
    %v11 = arith.constant 8 : i64 loc("std/option/option.lin":7:60)
    %v12 = llvm.getelementptr %s0[%v11] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/option/option.lin":7:60)
    %cl14 = arith.constant 32 : i64 loc("std/option/option.lin":7:60)
    "llvm.intr.memcpy"(%s1, %v12, %cl14) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/option/option.lin":7:60)
    %v16 = func.call @"lin.std.mem.Buffer[std.mem.SystemAllocator];std.release;Release.release"(%s1) : (!llvm.ptr) -> i64 loc("std/option/option.lin":7:60)
    cf.br ^b1 loc("std/option/option.lin":7:60)
  }
  func.func private @"lin.std.io.core.IoOperation;std.fmt;Display.fmt[std.io.core.Gathered]"(%sret: !llvm.ptr, %a0: i64, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 16 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 16 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : i64, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v1 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/io/core/error.lin":4:43)
    %v2 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %v3 = arith.cmpi eq, %v1, %v2 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v3, ^b3, ^b2 loc("std/io/core/error.lin":4:43)
  ^b1:
    %cl270 = arith.constant 16 : i64 loc("std/io/core/error.lin":4:43)
    "llvm.intr.memcpy"(%s2, %s3, %cl270) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":4:43)
    %v271 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/error.lin":4:43)
    func.call @"lin.std.io.core.Gathered;std.io.core;Writer.write_str"(%sret, %v271, %s2) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/error.lin":4:43)
    func.return loc("std/io/core/error.lin":4:43)
  ^b2:
    %v16 = arith.constant 1 : i64 loc("std/io/core/error.lin":4:43)
    %v17 = arith.cmpi eq, %v1, %v16 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v17, ^b5, ^b4 loc("std/io/core/error.lin":4:43)
  ^b3:
    %v6 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba7 = llvm.mlir.addressof @linea_str9 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v7 = llvm.ptrtoint %ba7 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v8 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v7, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v11 = arith.constant 4 : i64 loc("std/io/core/error.lin":4:43)
    %v12 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v13 = llvm.getelementptr %s3[%v12] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v11, %v13 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b4:
    %v30 = arith.constant 2 : i64 loc("std/io/core/error.lin":4:43)
    %v31 = arith.cmpi eq, %v1, %v30 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v31, ^b7, ^b6 loc("std/io/core/error.lin":4:43)
  ^b5:
    %v20 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba21 = llvm.mlir.addressof @linea_str10 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v21 = llvm.ptrtoint %ba21 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v22 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v21, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v25 = arith.constant 5 : i64 loc("std/io/core/error.lin":4:43)
    %v26 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v27 = llvm.getelementptr %s3[%v26] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v25, %v27 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b6:
    %v44 = arith.constant 3 : i64 loc("std/io/core/error.lin":4:43)
    %v45 = arith.cmpi eq, %v1, %v44 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v45, ^b9, ^b8 loc("std/io/core/error.lin":4:43)
  ^b7:
    %v34 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba35 = llvm.mlir.addressof @linea_str11 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v35 = llvm.ptrtoint %ba35 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v36 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v35, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v39 = arith.constant 5 : i64 loc("std/io/core/error.lin":4:43)
    %v40 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v41 = llvm.getelementptr %s3[%v40] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v39, %v41 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b8:
    %v58 = arith.constant 4 : i64 loc("std/io/core/error.lin":4:43)
    %v59 = arith.cmpi eq, %v1, %v58 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v59, ^b11, ^b10 loc("std/io/core/error.lin":4:43)
  ^b9:
    %v48 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba49 = llvm.mlir.addressof @linea_str12 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v49 = llvm.ptrtoint %ba49 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v50 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v49, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v53 = arith.constant 5 : i64 loc("std/io/core/error.lin":4:43)
    %v54 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v55 = llvm.getelementptr %s3[%v54] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v53, %v55 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b10:
    %v72 = arith.constant 5 : i64 loc("std/io/core/error.lin":4:43)
    %v73 = arith.cmpi eq, %v1, %v72 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v73, ^b13, ^b12 loc("std/io/core/error.lin":4:43)
  ^b11:
    %v62 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba63 = llvm.mlir.addressof @linea_str13 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v63 = llvm.ptrtoint %ba63 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v64 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v63, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v67 = arith.constant 4 : i64 loc("std/io/core/error.lin":4:43)
    %v68 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v69 = llvm.getelementptr %s3[%v68] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v67, %v69 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b12:
    %v86 = arith.constant 6 : i64 loc("std/io/core/error.lin":4:43)
    %v87 = arith.cmpi eq, %v1, %v86 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v87, ^b15, ^b14 loc("std/io/core/error.lin":4:43)
  ^b13:
    %v76 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba77 = llvm.mlir.addressof @linea_str14 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v77 = llvm.ptrtoint %ba77 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v78 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v77, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v81 = arith.constant 6 : i64 loc("std/io/core/error.lin":4:43)
    %v82 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v83 = llvm.getelementptr %s3[%v82] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v81, %v83 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b14:
    %v100 = arith.constant 7 : i64 loc("std/io/core/error.lin":4:43)
    %v101 = arith.cmpi eq, %v1, %v100 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v101, ^b17, ^b16 loc("std/io/core/error.lin":4:43)
  ^b15:
    %v90 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba91 = llvm.mlir.addressof @linea_str15 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v91 = llvm.ptrtoint %ba91 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v92 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v91, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v95 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v96 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v97 = llvm.getelementptr %s3[%v96] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v95, %v97 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b16:
    %v114 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v115 = arith.cmpi eq, %v1, %v114 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v115, ^b19, ^b18 loc("std/io/core/error.lin":4:43)
  ^b17:
    %v104 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba105 = llvm.mlir.addressof @linea_str16 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v105 = llvm.ptrtoint %ba105 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v106 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v105, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v109 = arith.constant 11 : i64 loc("std/io/core/error.lin":4:43)
    %v110 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v111 = llvm.getelementptr %s3[%v110] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v109, %v111 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b18:
    %v128 = arith.constant 9 : i64 loc("std/io/core/error.lin":4:43)
    %v129 = arith.cmpi eq, %v1, %v128 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v129, ^b21, ^b20 loc("std/io/core/error.lin":4:43)
  ^b19:
    %v118 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba119 = llvm.mlir.addressof @linea_str17 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v119 = llvm.ptrtoint %ba119 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v120 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v119, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v123 = arith.constant 7 : i64 loc("std/io/core/error.lin":4:43)
    %v124 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v125 = llvm.getelementptr %s3[%v124] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v123, %v125 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b20:
    %v142 = arith.constant 10 : i64 loc("std/io/core/error.lin":4:43)
    %v143 = arith.cmpi eq, %v1, %v142 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v143, ^b23, ^b22 loc("std/io/core/error.lin":4:43)
  ^b21:
    %v132 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba133 = llvm.mlir.addressof @linea_str18 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v133 = llvm.ptrtoint %ba133 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v134 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v133, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v137 = arith.constant 6 : i64 loc("std/io/core/error.lin":4:43)
    %v138 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v139 = llvm.getelementptr %s3[%v138] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v137, %v139 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b22:
    %v156 = arith.constant 11 : i64 loc("std/io/core/error.lin":4:43)
    %v157 = arith.cmpi eq, %v1, %v156 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v157, ^b25, ^b24 loc("std/io/core/error.lin":4:43)
  ^b23:
    %v146 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba147 = llvm.mlir.addressof @linea_str19 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v147 = llvm.ptrtoint %ba147 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v148 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v147, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v151 = arith.constant 6 : i64 loc("std/io/core/error.lin":4:43)
    %v152 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v153 = llvm.getelementptr %s3[%v152] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v151, %v153 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b24:
    %v170 = arith.constant 12 : i64 loc("std/io/core/error.lin":4:43)
    %v171 = arith.cmpi eq, %v1, %v170 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v171, ^b27, ^b26 loc("std/io/core/error.lin":4:43)
  ^b25:
    %v160 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba161 = llvm.mlir.addressof @linea_str20 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v161 = llvm.ptrtoint %ba161 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v162 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v161, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v165 = arith.constant 6 : i64 loc("std/io/core/error.lin":4:43)
    %v166 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v167 = llvm.getelementptr %s3[%v166] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v165, %v167 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b26:
    %v184 = arith.constant 13 : i64 loc("std/io/core/error.lin":4:43)
    %v185 = arith.cmpi eq, %v1, %v184 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v185, ^b29, ^b28 loc("std/io/core/error.lin":4:43)
  ^b27:
    %v174 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba175 = llvm.mlir.addressof @linea_str21 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v175 = llvm.ptrtoint %ba175 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v176 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v175, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v179 = arith.constant 6 : i64 loc("std/io/core/error.lin":4:43)
    %v180 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v181 = llvm.getelementptr %s3[%v180] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v179, %v181 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b28:
    %v198 = arith.constant 14 : i64 loc("std/io/core/error.lin":4:43)
    %v199 = arith.cmpi eq, %v1, %v198 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v199, ^b31, ^b30 loc("std/io/core/error.lin":4:43)
  ^b29:
    %v188 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba189 = llvm.mlir.addressof @linea_str22 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v189 = llvm.ptrtoint %ba189 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v190 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v189, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v193 = arith.constant 7 : i64 loc("std/io/core/error.lin":4:43)
    %v194 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v195 = llvm.getelementptr %s3[%v194] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v193, %v195 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b30:
    %v212 = arith.constant 15 : i64 loc("std/io/core/error.lin":4:43)
    %v213 = arith.cmpi eq, %v1, %v212 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v213, ^b33, ^b32 loc("std/io/core/error.lin":4:43)
  ^b31:
    %v202 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba203 = llvm.mlir.addressof @linea_str23 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v203 = llvm.ptrtoint %ba203 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v204 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v203, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v207 = arith.constant 7 : i64 loc("std/io/core/error.lin":4:43)
    %v208 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v209 = llvm.getelementptr %s3[%v208] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v207, %v209 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b32:
    %v226 = arith.constant 16 : i64 loc("std/io/core/error.lin":4:43)
    %v227 = arith.cmpi eq, %v1, %v226 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v227, ^b35, ^b34 loc("std/io/core/error.lin":4:43)
  ^b33:
    %v216 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba217 = llvm.mlir.addressof @linea_str24 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v217 = llvm.ptrtoint %ba217 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v218 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v217, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v221 = arith.constant 9 : i64 loc("std/io/core/error.lin":4:43)
    %v222 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v223 = llvm.getelementptr %s3[%v222] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v221, %v223 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b34:
    %v240 = arith.constant 17 : i64 loc("std/io/core/error.lin":4:43)
    %v241 = arith.cmpi eq, %v1, %v240 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v241, ^b37, ^b36 loc("std/io/core/error.lin":4:43)
  ^b35:
    %v230 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba231 = llvm.mlir.addressof @linea_str25 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v231 = llvm.ptrtoint %ba231 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v232 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v231, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v235 = arith.constant 5 : i64 loc("std/io/core/error.lin":4:43)
    %v236 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v237 = llvm.getelementptr %s3[%v236] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v235, %v237 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b36:
    %v254 = arith.constant 18 : i64 loc("std/io/core/error.lin":4:43)
    %v255 = arith.cmpi eq, %v1, %v254 : i64 loc("std/io/core/error.lin":4:43)
    cf.cond_br %v255, ^b39, ^b38 loc("std/io/core/error.lin":4:43)
  ^b37:
    %v244 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba245 = llvm.mlir.addressof @linea_str26 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v245 = llvm.ptrtoint %ba245 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v246 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v245, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v249 = arith.constant 4 : i64 loc("std/io/core/error.lin":4:43)
    %v250 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v251 = llvm.getelementptr %s3[%v250] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v249, %v251 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  ^b38:
    %tk1 = arith.constant 3 : i32 loc("std/io/core/error.lin":4:43)
    %tf1 = llvm.mlir.addressof @linea_file12 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %tl1 = arith.constant 4 : i32 loc("std/io/core/error.lin":4:43)
    %tc1 = arith.constant 43 : i32 loc("std/io/core/error.lin":4:43)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/error.lin":4:43)
    llvm.unreachable loc("std/io/core/error.lin":4:43)
  ^b39:
    %v258 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    %ba259 = llvm.mlir.addressof @linea_str27 : !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v259 = llvm.ptrtoint %ba259 : !llvm.ptr to i64 loc("std/io/core/error.lin":4:43)
    %v260 = arith.constant 0 : i64 loc("std/io/core/error.lin":4:43)
    llvm.store %v259, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    %v263 = arith.constant 4 : i64 loc("std/io/core/error.lin":4:43)
    %v264 = arith.constant 8 : i64 loc("std/io/core/error.lin":4:43)
    %v265 = llvm.getelementptr %s3[%v264] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":4:43)
    llvm.store %v263, %v265 : i64, !llvm.ptr loc("std/io/core/error.lin":4:43)
    cf.br ^b1 loc("std/io/core/error.lin":4:43)
  }
  func.func private @"lin.std.io.core.IoCategory;std.fmt;Display.fmt[std.io.core.Gathered]"(%sret: !llvm.ptr, %a0: i64, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 16 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 16 : i64
    %s3 = llvm.alloca %z3 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : i64, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v1 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/io/core/error.lin":29:43)
    %v2 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %v3 = arith.cmpi eq, %v1, %v2 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v3, ^b3, ^b2 loc("std/io/core/error.lin":29:43)
  ^b1:
    %cl312 = arith.constant 16 : i64 loc("std/io/core/error.lin":29:43)
    "llvm.intr.memcpy"(%s2, %s3, %cl312) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/io/core/error.lin":29:43)
    %v313 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/io/core/error.lin":29:43)
    func.call @"lin.std.io.core.Gathered;std.io.core;Writer.write_str"(%sret, %v313, %s2) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/io/core/error.lin":29:43)
    func.return loc("std/io/core/error.lin":29:43)
  ^b2:
    %v16 = arith.constant 1 : i64 loc("std/io/core/error.lin":29:43)
    %v17 = arith.cmpi eq, %v1, %v16 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v17, ^b5, ^b4 loc("std/io/core/error.lin":29:43)
  ^b3:
    %v6 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba7 = llvm.mlir.addressof @linea_str28 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v7 = llvm.ptrtoint %ba7 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v8 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v7, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v11 = arith.constant 5 : i64 loc("std/io/core/error.lin":29:43)
    %v12 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v13 = llvm.getelementptr %s3[%v12] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v11, %v13 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b4:
    %v30 = arith.constant 2 : i64 loc("std/io/core/error.lin":29:43)
    %v31 = arith.cmpi eq, %v1, %v30 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v31, ^b7, ^b6 loc("std/io/core/error.lin":29:43)
  ^b5:
    %v20 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba21 = llvm.mlir.addressof @linea_str29 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v21 = llvm.ptrtoint %ba21 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v22 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v21, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v25 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v26 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v27 = llvm.getelementptr %s3[%v26] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v25, %v27 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b6:
    %v44 = arith.constant 3 : i64 loc("std/io/core/error.lin":29:43)
    %v45 = arith.cmpi eq, %v1, %v44 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v45, ^b9, ^b8 loc("std/io/core/error.lin":29:43)
  ^b7:
    %v34 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba35 = llvm.mlir.addressof @linea_str30 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v35 = llvm.ptrtoint %ba35 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v36 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v35, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v39 = arith.constant 16 : i64 loc("std/io/core/error.lin":29:43)
    %v40 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v41 = llvm.getelementptr %s3[%v40] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v39, %v41 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b8:
    %v58 = arith.constant 4 : i64 loc("std/io/core/error.lin":29:43)
    %v59 = arith.cmpi eq, %v1, %v58 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v59, ^b11, ^b10 loc("std/io/core/error.lin":29:43)
  ^b9:
    %v48 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba49 = llvm.mlir.addressof @linea_str31 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v49 = llvm.ptrtoint %ba49 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v50 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v49, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v53 = arith.constant 13 : i64 loc("std/io/core/error.lin":29:43)
    %v54 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v55 = llvm.getelementptr %s3[%v54] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v53, %v55 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b10:
    %v72 = arith.constant 5 : i64 loc("std/io/core/error.lin":29:43)
    %v73 = arith.cmpi eq, %v1, %v72 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v73, ^b13, ^b12 loc("std/io/core/error.lin":29:43)
  ^b11:
    %v62 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba63 = llvm.mlir.addressof @linea_str32 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v63 = llvm.ptrtoint %ba63 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v64 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v63, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v67 = arith.constant 10 : i64 loc("std/io/core/error.lin":29:43)
    %v68 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v69 = llvm.getelementptr %s3[%v68] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v67, %v69 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b12:
    %v86 = arith.constant 6 : i64 loc("std/io/core/error.lin":29:43)
    %v87 = arith.cmpi eq, %v1, %v86 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v87, ^b15, ^b14 loc("std/io/core/error.lin":29:43)
  ^b13:
    %v76 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba77 = llvm.mlir.addressof @linea_str33 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v77 = llvm.ptrtoint %ba77 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v78 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v77, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v81 = arith.constant 10 : i64 loc("std/io/core/error.lin":29:43)
    %v82 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v83 = llvm.getelementptr %s3[%v82] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v81, %v83 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b14:
    %v100 = arith.constant 7 : i64 loc("std/io/core/error.lin":29:43)
    %v101 = arith.cmpi eq, %v1, %v100 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v101, ^b17, ^b16 loc("std/io/core/error.lin":29:43)
  ^b15:
    %v90 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba91 = llvm.mlir.addressof @linea_str34 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v91 = llvm.ptrtoint %ba91 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v92 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v91, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v95 = arith.constant 11 : i64 loc("std/io/core/error.lin":29:43)
    %v96 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v97 = llvm.getelementptr %s3[%v96] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v95, %v97 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b16:
    %v114 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v115 = arith.cmpi eq, %v1, %v114 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v115, ^b19, ^b18 loc("std/io/core/error.lin":29:43)
  ^b17:
    %v104 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba105 = llvm.mlir.addressof @linea_str35 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v105 = llvm.ptrtoint %ba105 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v106 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v105, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v109 = arith.constant 12 : i64 loc("std/io/core/error.lin":29:43)
    %v110 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v111 = llvm.getelementptr %s3[%v110] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v109, %v111 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b18:
    %v128 = arith.constant 9 : i64 loc("std/io/core/error.lin":29:43)
    %v129 = arith.cmpi eq, %v1, %v128 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v129, ^b21, ^b20 loc("std/io/core/error.lin":29:43)
  ^b19:
    %v118 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba119 = llvm.mlir.addressof @linea_str36 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v119 = llvm.ptrtoint %ba119 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v120 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v119, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v123 = arith.constant 12 : i64 loc("std/io/core/error.lin":29:43)
    %v124 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v125 = llvm.getelementptr %s3[%v124] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v123, %v125 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b20:
    %v142 = arith.constant 10 : i64 loc("std/io/core/error.lin":29:43)
    %v143 = arith.cmpi eq, %v1, %v142 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v143, ^b23, ^b22 loc("std/io/core/error.lin":29:43)
  ^b21:
    %v132 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba133 = llvm.mlir.addressof @linea_str37 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v133 = llvm.ptrtoint %ba133 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v134 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v133, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v137 = arith.constant 11 : i64 loc("std/io/core/error.lin":29:43)
    %v138 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v139 = llvm.getelementptr %s3[%v138] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v137, %v139 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b22:
    %v156 = arith.constant 11 : i64 loc("std/io/core/error.lin":29:43)
    %v157 = arith.cmpi eq, %v1, %v156 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v157, ^b25, ^b24 loc("std/io/core/error.lin":29:43)
  ^b23:
    %v146 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba147 = llvm.mlir.addressof @linea_str38 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v147 = llvm.ptrtoint %ba147 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v148 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v147, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v151 = arith.constant 11 : i64 loc("std/io/core/error.lin":29:43)
    %v152 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v153 = llvm.getelementptr %s3[%v152] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v151, %v153 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b24:
    %v170 = arith.constant 12 : i64 loc("std/io/core/error.lin":29:43)
    %v171 = arith.cmpi eq, %v1, %v170 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v171, ^b27, ^b26 loc("std/io/core/error.lin":29:43)
  ^b25:
    %v160 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba161 = llvm.mlir.addressof @linea_str39 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v161 = llvm.ptrtoint %ba161 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v162 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v161, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v165 = arith.constant 7 : i64 loc("std/io/core/error.lin":29:43)
    %v166 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v167 = llvm.getelementptr %s3[%v166] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v165, %v167 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b26:
    %v184 = arith.constant 13 : i64 loc("std/io/core/error.lin":29:43)
    %v185 = arith.cmpi eq, %v1, %v184 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v185, ^b29, ^b28 loc("std/io/core/error.lin":29:43)
  ^b27:
    %v174 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba175 = llvm.mlir.addressof @linea_str40 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v175 = llvm.ptrtoint %ba175 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v176 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v175, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v179 = arith.constant 17 : i64 loc("std/io/core/error.lin":29:43)
    %v180 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v181 = llvm.getelementptr %s3[%v180] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v179, %v181 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b28:
    %v198 = arith.constant 14 : i64 loc("std/io/core/error.lin":29:43)
    %v199 = arith.cmpi eq, %v1, %v198 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v199, ^b31, ^b30 loc("std/io/core/error.lin":29:43)
  ^b29:
    %v188 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba189 = llvm.mlir.addressof @linea_str41 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v189 = llvm.ptrtoint %ba189 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v190 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v189, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v193 = arith.constant 7 : i64 loc("std/io/core/error.lin":29:43)
    %v194 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v195 = llvm.getelementptr %s3[%v194] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v193, %v195 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b30:
    %v212 = arith.constant 15 : i64 loc("std/io/core/error.lin":29:43)
    %v213 = arith.cmpi eq, %v1, %v212 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v213, ^b33, ^b32 loc("std/io/core/error.lin":29:43)
  ^b31:
    %v202 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba203 = llvm.mlir.addressof @linea_str42 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v203 = llvm.ptrtoint %ba203 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v204 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v203, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v207 = arith.constant 17 : i64 loc("std/io/core/error.lin":29:43)
    %v208 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v209 = llvm.getelementptr %s3[%v208] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v207, %v209 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b32:
    %v226 = arith.constant 16 : i64 loc("std/io/core/error.lin":29:43)
    %v227 = arith.cmpi eq, %v1, %v226 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v227, ^b35, ^b34 loc("std/io/core/error.lin":29:43)
  ^b33:
    %v216 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba217 = llvm.mlir.addressof @linea_str43 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v217 = llvm.ptrtoint %ba217 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v218 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v217, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v221 = arith.constant 10 : i64 loc("std/io/core/error.lin":29:43)
    %v222 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v223 = llvm.getelementptr %s3[%v222] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v221, %v223 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b34:
    %v240 = arith.constant 17 : i64 loc("std/io/core/error.lin":29:43)
    %v241 = arith.cmpi eq, %v1, %v240 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v241, ^b37, ^b36 loc("std/io/core/error.lin":29:43)
  ^b35:
    %v230 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba231 = llvm.mlir.addressof @linea_str44 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v231 = llvm.ptrtoint %ba231 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v232 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v231, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v235 = arith.constant 15 : i64 loc("std/io/core/error.lin":29:43)
    %v236 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v237 = llvm.getelementptr %s3[%v236] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v235, %v237 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b36:
    %v254 = arith.constant 18 : i64 loc("std/io/core/error.lin":29:43)
    %v255 = arith.cmpi eq, %v1, %v254 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v255, ^b39, ^b38 loc("std/io/core/error.lin":29:43)
  ^b37:
    %v244 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba245 = llvm.mlir.addressof @linea_str45 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v245 = llvm.ptrtoint %ba245 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v246 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v245, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v249 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v250 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v251 = llvm.getelementptr %s3[%v250] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v249, %v251 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b38:
    %v268 = arith.constant 19 : i64 loc("std/io/core/error.lin":29:43)
    %v269 = arith.cmpi eq, %v1, %v268 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v269, ^b41, ^b40 loc("std/io/core/error.lin":29:43)
  ^b39:
    %v258 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba259 = llvm.mlir.addressof @linea_str46 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v259 = llvm.ptrtoint %ba259 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v260 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v259, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v263 = arith.constant 15 : i64 loc("std/io/core/error.lin":29:43)
    %v264 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v265 = llvm.getelementptr %s3[%v264] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v263, %v265 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b40:
    %v282 = arith.constant 20 : i64 loc("std/io/core/error.lin":29:43)
    %v283 = arith.cmpi eq, %v1, %v282 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v283, ^b43, ^b42 loc("std/io/core/error.lin":29:43)
  ^b41:
    %v272 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba273 = llvm.mlir.addressof @linea_str47 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v273 = llvm.ptrtoint %ba273 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v274 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v273, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v277 = arith.constant 17 : i64 loc("std/io/core/error.lin":29:43)
    %v278 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v279 = llvm.getelementptr %s3[%v278] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v277, %v279 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b42:
    %v296 = arith.constant 21 : i64 loc("std/io/core/error.lin":29:43)
    %v297 = arith.cmpi eq, %v1, %v296 : i64 loc("std/io/core/error.lin":29:43)
    cf.cond_br %v297, ^b45, ^b44 loc("std/io/core/error.lin":29:43)
  ^b43:
    %v286 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba287 = llvm.mlir.addressof @linea_str48 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v287 = llvm.ptrtoint %ba287 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v288 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v287, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v291 = arith.constant 12 : i64 loc("std/io/core/error.lin":29:43)
    %v292 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v293 = llvm.getelementptr %s3[%v292] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v291, %v293 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  ^b44:
    %tk1 = arith.constant 3 : i32 loc("std/io/core/error.lin":29:43)
    %tf1 = llvm.mlir.addressof @linea_file12 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %tl1 = arith.constant 29 : i32 loc("std/io/core/error.lin":29:43)
    %tc1 = arith.constant 43 : i32 loc("std/io/core/error.lin":29:43)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/io/core/error.lin":29:43)
    llvm.unreachable loc("std/io/core/error.lin":29:43)
  ^b45:
    %v300 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    %ba301 = llvm.mlir.addressof @linea_str49 : !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v301 = llvm.ptrtoint %ba301 : !llvm.ptr to i64 loc("std/io/core/error.lin":29:43)
    %v302 = arith.constant 0 : i64 loc("std/io/core/error.lin":29:43)
    llvm.store %v301, %s3 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    %v305 = arith.constant 11 : i64 loc("std/io/core/error.lin":29:43)
    %v306 = arith.constant 8 : i64 loc("std/io/core/error.lin":29:43)
    %v307 = llvm.getelementptr %s3[%v306] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/io/core/error.lin":29:43)
    llvm.store %v305, %v307 : i64, !llvm.ptr loc("std/io/core/error.lin":29:43)
    cf.br ^b1 loc("std/io/core/error.lin":29:43)
  }
  func.func private @"lin.UInt64;std.fmt;Display.fmt[std.io.core.Gathered]"(%sret: !llvm.ptr, %a0: i64, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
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
    %k1z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":84:19)
    %k1 = arith.cmpi slt, %v1, %k1z : i64 loc("std/fmt/decimal.lin":84:19)
    cf.cond_br %k1, ^t1, ^c1 loc("std/fmt/decimal.lin":84:19)
  ^t1:
    %tk1 = arith.constant 2 : i32 loc("std/fmt/decimal.lin":84:19)
    %tf1 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":84:19)
    %tl1 = arith.constant 84 : i32 loc("std/fmt/decimal.lin":84:19)
    %tc1 = arith.constant 19 : i32 loc("std/fmt/decimal.lin":84:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":84:19)
    llvm.unreachable loc("std/fmt/decimal.lin":84:19)
  ^c1:
    %p2 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":84:19)
    %v2 = arith.addi %v1, %p2 : i64 loc("std/fmt/decimal.lin":84:19)
    %v3 = arith.cmpi ult, %v0, %v2 : i64 loc("std/fmt/decimal.lin":84:12)
    cf.cond_br %v3, ^b1, ^b2 loc("std/fmt/decimal.lin":84:9)
  ^b1:
    %v6 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":85:33)
    %k2z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":85:27)
    %k2 = arith.cmpi slt, %v6, %k2z : i64 loc("std/fmt/decimal.lin":85:27)
    cf.cond_br %k2, ^t2, ^c2 loc("std/fmt/decimal.lin":85:27)
  ^t2:
    %tk2 = arith.constant 2 : i32 loc("std/fmt/decimal.lin":85:27)
    %tf2 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":85:27)
    %tl2 = arith.constant 85 : i32 loc("std/fmt/decimal.lin":85:27)
    %tc2 = arith.constant 27 : i32 loc("std/fmt/decimal.lin":85:27)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":85:27)
    llvm.unreachable loc("std/fmt/decimal.lin":85:27)
  ^c2:
    %p7 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":85:27)
    %v7 = arith.addi %v6, %p7 : i64 loc("std/fmt/decimal.lin":85:27)
    %v8 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/fmt/decimal.lin":85:40)
    func.call @"lin.std.fmt;format_signed[std.io.core.Gathered]"(%sret, %v7, %v8) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("std/fmt/decimal.lin":85:13)
    func.return loc("std/fmt/decimal.lin":84:9)
  ^b2:
    %v13 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/fmt/decimal.lin":87:36)
    %p14 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":87:29)
    %v14 = arith.addi %v13, %p14 : i64 loc("std/fmt/decimal.lin":87:29)
    %v15 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/fmt/decimal.lin":87:43)
    func.call @"lin.std.fmt;format_unsigned[std.io.core.Gathered]"(%sret, %v14, %v15) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("std/fmt/decimal.lin":87:13)
    func.return loc("std/fmt/decimal.lin":84:9)
  }
  func.func private @"lin.Int32;std.fmt;Display.fmt[std.io.core.Gathered]"(%sret: !llvm.ptr, %a0: i64, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i32 {alignment = 4 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 48 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pw0 = arith.trunci %a0 : i64 to i32
    llvm.store %pw0, %s0 : i32, !llvm.ptr
    llvm.store %a1, %s1 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %lw0 = llvm.load %s0 : !llvm.ptr -> i32 loc("std/fmt/decimal.lin":84:12)
    %v0 = arith.extsi %lw0 : i32 to i64 loc("std/fmt/decimal.lin":84:12)
    %v1 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":84:21)
    %k1m = arith.constant 2147483647 : i64 loc("std/fmt/decimal.lin":84:19)
    %k1 = arith.cmpi sgt, %v1, %k1m : i64 loc("std/fmt/decimal.lin":84:19)
    cf.cond_br %k1, ^t1, ^c1 loc("std/fmt/decimal.lin":84:19)
  ^t1:
    %tk1 = arith.constant 2 : i32 loc("std/fmt/decimal.lin":84:19)
    %tf1 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":84:19)
    %tl1 = arith.constant 84 : i32 loc("std/fmt/decimal.lin":84:19)
    %tc1 = arith.constant 19 : i32 loc("std/fmt/decimal.lin":84:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":84:19)
    llvm.unreachable loc("std/fmt/decimal.lin":84:19)
  ^c1:
    %k2m = arith.constant -2147483648 : i64 loc("std/fmt/decimal.lin":84:19)
    %k2 = arith.cmpi slt, %v1, %k2m : i64 loc("std/fmt/decimal.lin":84:19)
    cf.cond_br %k2, ^t2, ^c2 loc("std/fmt/decimal.lin":84:19)
  ^t2:
    %tk2 = arith.constant 2 : i32 loc("std/fmt/decimal.lin":84:19)
    %tf2 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":84:19)
    %tl2 = arith.constant 84 : i32 loc("std/fmt/decimal.lin":84:19)
    %tc2 = arith.constant 19 : i32 loc("std/fmt/decimal.lin":84:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":84:19)
    llvm.unreachable loc("std/fmt/decimal.lin":84:19)
  ^c2:
    %p2 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":84:19)
    %v2 = arith.addi %v1, %p2 : i64 loc("std/fmt/decimal.lin":84:19)
    %v3 = arith.cmpi slt, %v0, %v2 : i64 loc("std/fmt/decimal.lin":84:12)
    cf.cond_br %v3, ^b1, ^b2 loc("std/fmt/decimal.lin":84:9)
  ^b1:
    %lw6 = llvm.load %s0 : !llvm.ptr -> i32 loc("std/fmt/decimal.lin":85:33)
    %v6 = arith.extsi %lw6 : i32 to i64 loc("std/fmt/decimal.lin":85:33)
    %p7 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":85:27)
    %v7 = arith.addi %v6, %p7 : i64 loc("std/fmt/decimal.lin":85:27)
    %v8 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/fmt/decimal.lin":85:40)
    func.call @"lin.std.fmt;format_signed[std.io.core.Gathered]"(%sret, %v7, %v8) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("std/fmt/decimal.lin":85:13)
    func.return loc("std/fmt/decimal.lin":84:9)
  ^b2:
    %lw13 = llvm.load %s0 : !llvm.ptr -> i32 loc("std/fmt/decimal.lin":87:36)
    %v13 = arith.extsi %lw13 : i32 to i64 loc("std/fmt/decimal.lin":87:36)
    %k3z = arith.constant 0 : i64 loc("std/fmt/decimal.lin":87:29)
    %k3 = arith.cmpi slt, %v13, %k3z : i64 loc("std/fmt/decimal.lin":87:29)
    cf.cond_br %k3, ^t3, ^c3 loc("std/fmt/decimal.lin":87:29)
  ^t3:
    %tk3 = arith.constant 2 : i32 loc("std/fmt/decimal.lin":87:29)
    %tf3 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":87:29)
    %tl3 = arith.constant 87 : i32 loc("std/fmt/decimal.lin":87:29)
    %tc3 = arith.constant 29 : i32 loc("std/fmt/decimal.lin":87:29)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":87:29)
    llvm.unreachable loc("std/fmt/decimal.lin":87:29)
  ^c3:
    %p14 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":87:29)
    %v14 = arith.addi %v13, %p14 : i64 loc("std/fmt/decimal.lin":87:29)
    %v15 = llvm.load %s1 : !llvm.ptr -> !llvm.ptr loc("std/fmt/decimal.lin":87:43)
    func.call @"lin.std.fmt;format_unsigned[std.io.core.Gathered]"(%sret, %v14, %v15) : (!llvm.ptr, i64, !llvm.ptr) -> () loc("std/fmt/decimal.lin":87:13)
    func.return loc("std/fmt/decimal.lin":84:9)
  }
  func.func private @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].reserve"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: i64) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 16 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 1 : i64
    %s6 = llvm.alloca %z6 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z7 = arith.constant 1 : i64
    %s7 = llvm.alloca %z7 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z8 = arith.constant 16 : i64
    %s8 = llvm.alloca %z8 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z9 = arith.constant 1 : i64
    %s9 = llvm.alloca %z9 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z10 = arith.constant 1 : i64
    %s10 = llvm.alloca %z10 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z11 = arith.constant 1 : i64
    %s11 = llvm.alloca %z11 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z12 = arith.constant 1 : i64
    %s12 = llvm.alloca %z12 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z13 = arith.constant 1 : i64
    %s13 = llvm.alloca %z13 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z14 = arith.constant 1 : i64
    %s14 = llvm.alloca %z14 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z15 = arith.constant 32 : i64
    %s15 = llvm.alloca %z15 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z16 = arith.constant 16 : i64
    %s16 = llvm.alloca %z16 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z17 = arith.constant 64 : i64
    %s17 = llvm.alloca %z17 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z18 = arith.constant 1 : i64
    %s18 = llvm.alloca %z18 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z19 = arith.constant 64 : i64
    %s19 = llvm.alloca %z19 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z20 = arith.constant 64 : i64
    %s20 = llvm.alloca %z20 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z21 = arith.constant 24 : i64
    %s21 = llvm.alloca %z21 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z22 = arith.constant 24 : i64
    %s22 = llvm.alloca %z22 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z23 = arith.constant 1 : i64
    %s23 = llvm.alloca %z23 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z24 = arith.constant 1 : i64
    %s24 = llvm.alloca %z24 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %z25 = arith.constant 72 : i64
    %s25 = llvm.alloca %z25 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z26 = arith.constant 16 : i64
    %s26 = llvm.alloca %z26 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : i64, !llvm.ptr
    %rz120 = arith.constant 40 : i64
    %rs120 = llvm.alloca %rz120 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz152 = arith.constant 64 : i64
    %rs152 = llvm.alloca %rz152 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz167 = arith.constant 24 : i64
    %rs167 = llvm.alloca %rz167 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %rz172 = arith.constant 16 : i64
    %rs172 = llvm.alloca %rz172 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = arith.constant 0 : i64 loc("std/mem/vec.lin":681:34)
    llvm.store %v0, %s2 : i64, !llvm.ptr loc("std/mem/vec.lin":681:9)
    %v2 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/mem/vec.lin":682:34)
    %v3 = arith.constant 1 : i64 loc("std/mem/vec.lin":682:22)
    llvm.store %v3, %s3 : i64, !llvm.ptr loc("std/mem/vec.lin":682:9)
    %v5 = arith.constant -1 : i64 loc("std/mem/vec.lin":683:21)
    %v6 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/mem/vec.lin":683:34)
    %k1z = arith.constant 0 : i64 loc("std/mem/vec.lin":683:32)
    %k1 = arith.cmpi eq, %v6, %k1z : i64 loc("std/mem/vec.lin":683:32)
    cf.cond_br %k1, ^t1, ^c1 loc("std/mem/vec.lin":683:32)
  ^t1:
    %tk1 = arith.constant 1 : i32 loc("std/mem/vec.lin":683:32)
    %tf1 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":683:32)
    %tl1 = arith.constant 683 : i32 loc("std/mem/vec.lin":683:32)
    %tc1 = arith.constant 32 : i32 loc("std/mem/vec.lin":683:32)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":683:32)
    llvm.unreachable loc("std/mem/vec.lin":683:32)
  ^c1:
    %p7 = arith.constant 0 : i64 loc("std/mem/vec.lin":683:32)
    %v7 = arith.addi %v6, %p7 : i64 loc("std/mem/vec.lin":683:32)
    %v8 = arith.divui %v5, %v7 : i64 loc("std/mem/vec.lin":683:32)
    %p9 = arith.constant 0 : i64 loc("std/mem/vec.lin":683:32)
    %v9 = arith.addi %v8, %p9 : i64 loc("std/mem/vec.lin":683:32)
    llvm.store %v9, %s4 : i64, !llvm.ptr loc("std/mem/vec.lin":683:9)
    %v11 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/vec.lin":684:12)
    %v12 = llvm.load %s4 : !llvm.ptr -> i64 loc("std/mem/vec.lin":684:25)
    %v13 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":684:33)
    %v14 = arith.constant 64 : i64 loc("std/mem/vec.lin":684:33)
    %v15 = llvm.getelementptr %v13[%v14] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":684:33)
    %v16 = llvm.load %v15 : !llvm.ptr -> i64 loc("std/mem/vec.lin":684:33)
    %v17 = arith.subi %v12, %v16 : i64 loc("std/mem/vec.lin":684:31)
    %k2 = arith.cmpi ult, %v12, %v16 : i64 loc("std/mem/vec.lin":684:31)
    cf.cond_br %k2, ^t2, ^c2 loc("std/mem/vec.lin":684:31)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("std/mem/vec.lin":684:31)
    %tf2 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":684:31)
    %tl2 = arith.constant 684 : i32 loc("std/mem/vec.lin":684:31)
    %tc2 = arith.constant 31 : i32 loc("std/mem/vec.lin":684:31)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":684:31)
    llvm.unreachable loc("std/mem/vec.lin":684:31)
  ^c2:
    %p18 = arith.constant 0 : i64 loc("std/mem/vec.lin":684:31)
    %v18 = arith.addi %v17, %p18 : i64 loc("std/mem/vec.lin":684:31)
    %v19 = arith.cmpi ugt, %v11, %v18 : i64 loc("std/mem/vec.lin":684:12)
    cf.cond_br %v19, ^b1, ^b2 loc("std/mem/vec.lin":684:9)
  ^b1:
    %v21 = arith.constant 1 : i64 loc("std/mem/vec.lin":685:20)
    llvm.store %v21, %s5 : i64, !llvm.ptr loc("std/mem/vec.lin":685:20)
    %v24 = arith.constant 8 : i64 loc("std/mem/vec.lin":685:20)
    %v25 = llvm.getelementptr %s5[%v24] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":685:20)
    %v26 = arith.constant 0 : i64 loc("std/mem/vec.lin":685:25)
    llvm.store %v26, %v25 : i64, !llvm.ptr loc("std/mem/vec.lin":685:20)
    %rl28 = arith.constant 16 : i64 loc("std/mem/vec.lin":685:13)
    "llvm.intr.memcpy"(%sret, %s5, %rl28) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":685:13)
    func.return loc("std/mem/vec.lin":685:13)
  ^b2:
    cf.br ^b3 loc("std/mem/vec.lin":684:9)
  ^b3:
    %v32 = arith.constant 0 : i64 loc("std/mem/vec.lin":684:9)
    %v33 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":687:24)
    %v34 = arith.constant 64 : i64 loc("std/mem/vec.lin":687:24)
    %v35 = llvm.getelementptr %v33[%v34] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":687:24)
    %v36 = llvm.load %v35 : !llvm.ptr -> i64 loc("std/mem/vec.lin":687:24)
    %v37 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/vec.lin":687:35)
    %v38 = arith.addi %v36, %v37 : i64 loc("std/mem/vec.lin":687:33)
    %k3 = arith.cmpi ult, %v38, %v36 : i64 loc("std/mem/vec.lin":687:33)
    cf.cond_br %k3, ^t3, ^c3 loc("std/mem/vec.lin":687:33)
  ^t3:
    %tk3 = arith.constant 0 : i32 loc("std/mem/vec.lin":687:33)
    %tf3 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":687:33)
    %tl3 = arith.constant 687 : i32 loc("std/mem/vec.lin":687:33)
    %tc3 = arith.constant 33 : i32 loc("std/mem/vec.lin":687:33)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":687:33)
    llvm.unreachable loc("std/mem/vec.lin":687:33)
  ^c3:
    %p39 = arith.constant 0 : i64 loc("std/mem/vec.lin":687:33)
    %v39 = arith.addi %v38, %p39 : i64 loc("std/mem/vec.lin":687:33)
    llvm.store %v39, %s6 : i64, !llvm.ptr loc("std/mem/vec.lin":687:9)
    %v41 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":688:24)
    %v42 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/mem/vec.lin":688:49)
    %v43 = func.call @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].capacity_for_stride"(%v41, %v42) : (!llvm.ptr, i64) -> i64 loc("std/mem/vec.lin":688:24)
    llvm.store %v43, %s7 : i64, !llvm.ptr loc("std/mem/vec.lin":688:9)
    %v45 = llvm.load %s6 : !llvm.ptr -> i64 loc("std/mem/vec.lin":689:12)
    %v46 = llvm.load %s7 : !llvm.ptr -> i64 loc("std/mem/vec.lin":689:24)
    %v47 = arith.cmpi ule, %v45, %v46 : i64 loc("std/mem/vec.lin":689:12)
    cf.cond_br %v47, ^b5, ^b6 loc("std/mem/vec.lin":689:9)
  ^b5:
    %v49 = arith.constant 0 : i64 loc("std/mem/vec.lin":690:20)
    llvm.store %v49, %s8 : i64, !llvm.ptr loc("std/mem/vec.lin":690:20)
    %v52 = arith.constant 8 : i64 loc("std/mem/vec.lin":690:20)
    %v53 = llvm.getelementptr %s8[%v52] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":690:20)
    %v54 = arith.constant 0 : i64 loc("std/mem/vec.lin":690:24)
    %rl55 = arith.constant 16 : i64 loc("std/mem/vec.lin":690:13)
    "llvm.intr.memcpy"(%sret, %s8, %rl55) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":690:13)
    func.return loc("std/mem/vec.lin":690:13)
  ^b6:
    cf.br ^b7 loc("std/mem/vec.lin":689:9)
  ^b7:
    %v59 = arith.constant 0 : i64 loc("std/mem/vec.lin":689:9)
    %v60 = llvm.load %s7 : !llvm.ptr -> i64 loc("std/mem/vec.lin":694:26)
    %v61 = arith.constant 0 : i64 loc("std/mem/vec.lin":694:38)
    %v62 = arith.cmpi eq, %v60, %v61 : i64 loc("std/mem/vec.lin":694:26)
    cf.cond_br %v62, ^b9, ^b10 loc("std/mem/vec.lin":694:23)
  ^b9:
    %v64 = llvm.load %s4 : !llvm.ptr -> i64 loc("std/mem/vec.lin":695:16)
    %v65 = arith.constant 4 : i64 loc("std/mem/vec.lin":695:24)
    %v66 = arith.cmpi ult, %v64, %v65 : i64 loc("std/mem/vec.lin":695:16)
    cf.cond_br %v66, ^b12, ^b13 loc("std/mem/vec.lin":695:13)
  ^b10:
    %v77 = llvm.load %s7 : !llvm.ptr -> i64 loc("std/mem/vec.lin":701:16)
    %v78 = llvm.load %s4 : !llvm.ptr -> i64 loc("std/mem/vec.lin":701:27)
    %v79 = arith.constant 2 : i64 loc("std/mem/vec.lin":701:35)
    %k4z = arith.constant 0 : i64 loc("std/mem/vec.lin":701:33)
    %k4 = arith.cmpi eq, %v79, %k4z : i64 loc("std/mem/vec.lin":701:33)
    cf.cond_br %k4, ^t4, ^c4 loc("std/mem/vec.lin":701:33)
  ^t4:
    %tk4 = arith.constant 1 : i32 loc("std/mem/vec.lin":701:33)
    %tf4 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":701:33)
    %tl4 = arith.constant 701 : i32 loc("std/mem/vec.lin":701:33)
    %tc4 = arith.constant 33 : i32 loc("std/mem/vec.lin":701:33)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":701:33)
    llvm.unreachable loc("std/mem/vec.lin":701:33)
  ^c4:
    %p80 = arith.constant 0 : i64 loc("std/mem/vec.lin":701:33)
    %v80 = arith.addi %v79, %p80 : i64 loc("std/mem/vec.lin":701:33)
    %v81 = arith.divui %v78, %v80 : i64 loc("std/mem/vec.lin":701:33)
    %p82 = arith.constant 0 : i64 loc("std/mem/vec.lin":701:33)
    %v82 = arith.addi %v81, %p82 : i64 loc("std/mem/vec.lin":701:33)
    %v83 = arith.cmpi ugt, %v77, %v82 : i64 loc("std/mem/vec.lin":701:16)
    cf.cond_br %v83, ^b15, ^b16 loc("std/mem/vec.lin":701:13)
  ^b11:
    %v97 = llvm.load %s10 : !llvm.ptr -> i64 loc("std/mem/vec.lin":694:23)
    llvm.store %v97, %s9 : i64, !llvm.ptr loc("std/mem/vec.lin":694:9)
    %v99 = llvm.load %s6 : !llvm.ptr -> i64 loc("std/mem/vec.lin":707:24)
    %v100 = llvm.load %s9 : !llvm.ptr -> i64 loc("std/mem/vec.lin":707:35)
    %v101 = arith.cmpi ugt, %v99, %v100 : i64 loc("std/mem/vec.lin":707:24)
    cf.cond_br %v101, ^b18, ^b19 loc("std/mem/vec.lin":707:21)
  ^b12:
    %v68 = llvm.load %s4 : !llvm.ptr -> i64 loc("std/mem/vec.lin":696:17)
    llvm.store %v68, %s11 : i64, !llvm.ptr loc("std/mem/vec.lin":695:13)
    cf.br ^b14 loc("std/mem/vec.lin":695:13)
  ^b13:
    %v71 = arith.constant 4 : i64 loc("std/mem/vec.lin":698:17)
    llvm.store %v71, %s11 : i64, !llvm.ptr loc("std/mem/vec.lin":695:13)
    cf.br ^b14 loc("std/mem/vec.lin":695:13)
  ^b14:
    %v74 = llvm.load %s11 : !llvm.ptr -> i64 loc("std/mem/vec.lin":695:13)
    llvm.store %v74, %s10 : i64, !llvm.ptr loc("std/mem/vec.lin":694:23)
    cf.br ^b11 loc("std/mem/vec.lin":694:23)
  ^b15:
    %v85 = llvm.load %s4 : !llvm.ptr -> i64 loc("std/mem/vec.lin":702:17)
    llvm.store %v85, %s12 : i64, !llvm.ptr loc("std/mem/vec.lin":701:13)
    cf.br ^b17 loc("std/mem/vec.lin":701:13)
  ^b16:
    %v88 = llvm.load %s7 : !llvm.ptr -> i64 loc("std/mem/vec.lin":704:17)
    %v89 = arith.constant 2 : i64 loc("std/mem/vec.lin":704:28)
    %m90 = "llvm.intr.umul.with.overflow"(%v88, %v89) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":704:26)
    %v90 = llvm.extractvalue %m90[0] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":704:26)
    %k5 = llvm.extractvalue %m90[1] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":704:26)
    cf.cond_br %k5, ^t5, ^c5 loc("std/mem/vec.lin":704:26)
  ^t5:
    %tk5 = arith.constant 0 : i32 loc("std/mem/vec.lin":704:26)
    %tf5 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":704:26)
    %tl5 = arith.constant 704 : i32 loc("std/mem/vec.lin":704:26)
    %tc5 = arith.constant 26 : i32 loc("std/mem/vec.lin":704:26)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk5, %tf5, %tl5, %tc5) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":704:26)
    llvm.unreachable loc("std/mem/vec.lin":704:26)
  ^c5:
    %p91 = arith.constant 0 : i64 loc("std/mem/vec.lin":704:26)
    %v91 = arith.addi %v90, %p91 : i64 loc("std/mem/vec.lin":704:26)
    llvm.store %v91, %s12 : i64, !llvm.ptr loc("std/mem/vec.lin":701:13)
    cf.br ^b17 loc("std/mem/vec.lin":701:13)
  ^b17:
    %v94 = llvm.load %s12 : !llvm.ptr -> i64 loc("std/mem/vec.lin":701:13)
    llvm.store %v94, %s10 : i64, !llvm.ptr loc("std/mem/vec.lin":694:23)
    cf.br ^b11 loc("std/mem/vec.lin":694:23)
  ^b18:
    %v103 = llvm.load %s6 : !llvm.ptr -> i64 loc("std/mem/vec.lin":708:13)
    llvm.store %v103, %s14 : i64, !llvm.ptr loc("std/mem/vec.lin":707:21)
    cf.br ^b20 loc("std/mem/vec.lin":707:21)
  ^b19:
    %v106 = llvm.load %s9 : !llvm.ptr -> i64 loc("std/mem/vec.lin":710:13)
    llvm.store %v106, %s14 : i64, !llvm.ptr loc("std/mem/vec.lin":707:21)
    cf.br ^b20 loc("std/mem/vec.lin":707:21)
  ^b20:
    %v109 = llvm.load %s14 : !llvm.ptr -> i64 loc("std/mem/vec.lin":707:21)
    llvm.store %v109, %s13 : i64, !llvm.ptr loc("std/mem/vec.lin":707:9)
    %v112 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":712:24)
    %v113 = arith.constant 0 : i64 loc("std/mem/vec.lin":712:24)
    %v115 = func.call @"lin.std.mem;Storage[UInt8,std.mem.SystemAllocator].allocator"(%v112) : (!llvm.ptr) -> i64 loc("std/mem/vec.lin":712:24)
    %v116 = llvm.load %s13 : !llvm.ptr -> i64 loc("std/mem/vec.lin":712:57)
    %v117 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/mem/vec.lin":712:65)
    %m118 = "llvm.intr.umul.with.overflow"(%v116, %v117) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":712:63)
    %v118 = llvm.extractvalue %m118[0] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":712:63)
    %k6 = llvm.extractvalue %m118[1] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":712:63)
    cf.cond_br %k6, ^t6, ^c6 loc("std/mem/vec.lin":712:63)
  ^t6:
    %tk6 = arith.constant 0 : i32 loc("std/mem/vec.lin":712:63)
    %tf6 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":712:63)
    %tl6 = arith.constant 712 : i32 loc("std/mem/vec.lin":712:63)
    %tc6 = arith.constant 63 : i32 loc("std/mem/vec.lin":712:63)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk6, %tf6, %tl6, %tc6) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":712:63)
    llvm.unreachable loc("std/mem/vec.lin":712:63)
  ^c6:
    %p119 = arith.constant 0 : i64 loc("std/mem/vec.lin":712:63)
    %v119 = arith.addi %v118, %p119 : i64 loc("std/mem/vec.lin":712:63)
    func.call @"lin.std.mem.SystemAllocator;std.mem;Allocator.acquire"(%rs120, %v115, %v119) : (!llvm.ptr, i64, i64) -> () loc("std/mem/vec.lin":712:24)
    %v121 = llvm.load %rs120 : !llvm.ptr -> i64 loc("std/mem/vec.lin":712:24)
    %v122 = arith.constant 0 : i64 loc("std/mem/vec.lin":712:24)
    %v123 = arith.cmpi eq, %v121, %v122 : i64 loc("std/mem/vec.lin":712:24)
    cf.cond_br %v123, ^b21, ^b22 loc("std/mem/vec.lin":712:24)
  ^b21:
    %v135 = arith.constant 8 : i64 loc("std/mem/vec.lin":712:24)
    %v136 = llvm.getelementptr %rs120[%v135] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":712:24)
    %cl137 = arith.constant 32 : i64 loc("std/mem/vec.lin":712:9)
    "llvm.intr.memcpy"(%s15, %v136, %cl137) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":712:9)
    %v138 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":713:54)
    %v139 = arith.constant 0 : i64 loc("std/mem/vec.lin":713:9)
    %cl142 = arith.constant 64 : i64 loc("std/mem/vec.lin":713:9)
    "llvm.intr.memcpy"(%s17, %v138, %cl142) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":713:9)
    %v143 = arith.constant 64 : i64 loc("std/mem/vec.lin":713:9)
    %v144 = llvm.getelementptr %v138[%v143] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":713:9)
    %v145 = llvm.load %v144 : !llvm.ptr -> i64 loc("std/mem/vec.lin":713:9)
    llvm.store %v145, %s18 : i64, !llvm.ptr loc("std/mem/vec.lin":713:9)
    %cl149 = arith.constant 64 : i64 loc("std/mem/vec.lin":714:9)
    "llvm.intr.memcpy"(%s19, %s17, %cl149) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":714:9)
    func.call @"lin.std.mem;Storage[UInt8,std.mem.SystemAllocator].from_buffer"(%rs152, %s15) : (!llvm.ptr, !llvm.ptr) -> () loc("std/mem/vec.lin":715:35)
    %cl153 = arith.constant 64 : i64 loc("std/mem/vec.lin":715:9)
    "llvm.intr.memcpy"(%s20, %rs152, %cl153) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":715:9)
    %v155 = arith.constant 0 : i64 loc("std/mem/vec.lin":716:18)
    %v157 = arith.constant 0 : i64 loc("std/mem/vec.lin":716:18)
    llvm.store %v157, %s21 : i64, !llvm.ptr loc("std/mem/vec.lin":716:18)
    %v159 = arith.constant 8 : i64 loc("std/mem/vec.lin":716:18)
    %v160 = llvm.getelementptr %s21[%v159] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":716:18)
    %v161 = llvm.load %s18 : !llvm.ptr -> i64 loc("std/mem/vec.lin":716:21)
    llvm.store %v161, %v160 : i64, !llvm.ptr loc("std/mem/vec.lin":716:18)
    %v163 = arith.constant 16 : i64 loc("std/mem/vec.lin":716:18)
    %v164 = llvm.getelementptr %s21[%v163] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":716:18)
    %v165 = arith.constant 0 : i1 loc("std/mem/vec.lin":716:18)
    %iw166 = arith.extui %v165 : i1 to i8 loc("std/mem/vec.lin":716:18)
    llvm.store %iw166, %v164 : i8, !llvm.ptr loc("std/mem/vec.lin":716:18)
    func.call @"lin.std.range.Range[UInt64];std.iter;Sequence.iterate"(%rs167, %s21) : (!llvm.ptr, !llvm.ptr) -> () loc("std/mem/vec.lin":716:9)
    %cl169 = arith.constant 24 : i64 loc("std/mem/vec.lin":716:9)
    "llvm.intr.memcpy"(%s22, %rs167, %cl169) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":716:9)
    cf.br ^b23 loc("std/mem/vec.lin":716:9)
  ^b22:
    %v125 = arith.constant 8 : i64 loc("std/mem/vec.lin":712:24)
    %v126 = llvm.getelementptr %rs120[%v125] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":712:24)
    %v127 = llvm.load %v126 : !llvm.ptr -> i64 loc("std/mem/vec.lin":712:24)
    %v128 = arith.constant 1 : i64 loc("std/mem/vec.lin":712:24)
    llvm.store %v128, %s16 : i64, !llvm.ptr loc("std/mem/vec.lin":712:24)
    %v131 = arith.constant 8 : i64 loc("std/mem/vec.lin":712:24)
    %v132 = llvm.getelementptr %s16[%v131] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":712:24)
    llvm.store %v127, %v132 : i64, !llvm.ptr loc("std/mem/vec.lin":712:24)
    %rl134 = arith.constant 16 : i64 loc("std/mem/vec.lin":712:24)
    "llvm.intr.memcpy"(%sret, %s16, %rl134) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":712:24)
    func.return loc("std/mem/vec.lin":712:24)
  ^b23:
    func.call @"lin.std.range.Range[UInt64];std.iter;Iterator.next"(%rs172, %s22) : (!llvm.ptr, !llvm.ptr) -> () loc("std/mem/vec.lin":716:9)
    %v173 = llvm.load %rs172 : !llvm.ptr -> i64 loc("std/mem/vec.lin":716:9)
    %v174 = arith.constant 1 : i64 loc("std/mem/vec.lin":716:9)
    %v175 = arith.cmpi eq, %v173, %v174 : i64 loc("std/mem/vec.lin":716:9)
    cf.cond_br %v175, ^b25, ^b26 loc("std/mem/vec.lin":716:9)
  ^b24:
    %v224 = arith.constant 0 : i64 loc("std/mem/vec.lin":716:9)
    %v226 = func.call @"lin.std.mem;Storage[UInt8,std.mem.SystemAllocator].dispose"(%s19) : (!llvm.ptr) -> i64 loc("std/mem/vec.lin":720:9)
    %v228 = arith.constant 0 : i64 loc("std/mem/vec.lin":721:16)
    %cl231 = arith.constant 64 : i64 loc("std/mem/vec.lin":721:16)
    "llvm.intr.memcpy"(%s25, %s20, %cl231) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":721:16)
    %v232 = arith.constant 64 : i64 loc("std/mem/vec.lin":721:16)
    %v233 = llvm.getelementptr %s25[%v232] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":721:16)
    %v234 = llvm.load %s18 : !llvm.ptr -> i64 loc("std/mem/vec.lin":721:41)
    llvm.store %v234, %v233 : i64, !llvm.ptr loc("std/mem/vec.lin":721:16)
    %v236 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":721:9)
    %cl237 = arith.constant 72 : i64 loc("std/mem/vec.lin":721:9)
    "llvm.intr.memcpy"(%v236, %s25, %cl237) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":721:9)
    %v238 = arith.constant 0 : i64 loc("std/mem/vec.lin":721:9)
    %v239 = arith.constant 0 : i64 loc("std/mem/vec.lin":722:9)
    llvm.store %v239, %s26 : i64, !llvm.ptr loc("std/mem/vec.lin":722:9)
    %v242 = arith.constant 8 : i64 loc("std/mem/vec.lin":722:9)
    %v243 = llvm.getelementptr %s26[%v242] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":722:9)
    %v244 = arith.constant 0 : i64 loc("std/mem/vec.lin":722:13)
    %rl245 = arith.constant 16 : i64 loc("std/mem/vec.lin":722:9)
    "llvm.intr.memcpy"(%sret, %s26, %rl245) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/vec.lin":722:9)
    func.return loc("std/mem/vec.lin":722:9)
  ^b25:
    %v178 = arith.constant 8 : i64 loc("std/mem/vec.lin":716:9)
    %v179 = llvm.getelementptr %rs172[%v178] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":716:9)
    %v180 = llvm.load %v179 : !llvm.ptr -> i64 loc("std/mem/vec.lin":716:9)
    llvm.store %v180, %s23 : i64, !llvm.ptr loc("std/mem/vec.lin":716:9)
    %v183 = llvm.load %s23 : !llvm.ptr -> i64 loc("std/mem/vec.lin":717:50)
    %v184 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/mem/vec.lin":717:54)
    %m185 = "llvm.intr.umul.with.overflow"(%v183, %v184) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":717:52)
    %v185 = llvm.extractvalue %m185[0] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":717:52)
    %k7 = llvm.extractvalue %m185[1] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":717:52)
    cf.cond_br %k7, ^t7, ^c7 loc("std/mem/vec.lin":717:52)
  ^t7:
    %tk7 = arith.constant 0 : i32 loc("std/mem/vec.lin":717:52)
    %tf7 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":717:52)
    %tl7 = arith.constant 717 : i32 loc("std/mem/vec.lin":717:52)
    %tc7 = arith.constant 52 : i32 loc("std/mem/vec.lin":717:52)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk7, %tf7, %tl7, %tc7) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":717:52)
    llvm.unreachable loc("std/mem/vec.lin":717:52)
  ^c7:
    %p186 = arith.constant 0 : i64 loc("std/mem/vec.lin":717:52)
    %v186 = arith.addi %v185, %p186 : i64 loc("std/mem/vec.lin":717:52)
    %v187 = arith.constant 48 : i64 loc("std/mem/vec.lin":717:30)
    %v188 = llvm.getelementptr %s19[%v187] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":717:30)
    %v189 = llvm.load %v188 : !llvm.ptr -> i64 loc("std/mem/vec.lin":717:30)
    %v190 = arith.constant 56 : i64 loc("std/mem/vec.lin":717:30)
    %v191 = llvm.getelementptr %s19[%v190] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":717:30)
    %v192 = llvm.load %v191 : !llvm.ptr -> i64 loc("std/mem/vec.lin":717:30)
    %v193 = arith.constant 1 : i64 loc("std/mem/vec.lin":717:30)
    %v194 = arith.addi %v186, %v193 : i64 loc("std/mem/vec.lin":717:30)
    %k8 = arith.cmpi ult, %v194, %v186 : i64 loc("std/mem/vec.lin":717:30)
    cf.cond_br %k8, ^t8, ^c8 loc("std/mem/vec.lin":717:30)
  ^t8:
    %tk8 = arith.constant 0 : i32 loc("std/mem/vec.lin":717:30)
    %tf8 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":717:30)
    %tl8 = arith.constant 717 : i32 loc("std/mem/vec.lin":717:30)
    %tc8 = arith.constant 30 : i32 loc("std/mem/vec.lin":717:30)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk8, %tf8, %tl8, %tc8) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":717:30)
    llvm.unreachable loc("std/mem/vec.lin":717:30)
  ^c8:
    %p195 = arith.constant 0 : i64 loc("std/mem/vec.lin":717:30)
    %v195 = arith.addi %v194, %p195 : i64 loc("std/mem/vec.lin":717:30)
    %v196 = arith.cmpi ule, %v194, %v192 : i64 loc("std/mem/vec.lin":717:30)
    %k9z = arith.constant true loc("std/mem/vec.lin":717:30)
    %k9 = arith.xori %v196, %k9z : i1 loc("std/mem/vec.lin":717:30)
    cf.cond_br %k9, ^t9, ^c9 loc("std/mem/vec.lin":717:30)
  ^t9:
    %tk9 = arith.constant 6 : i32 loc("std/mem/vec.lin":717:30)
    %tf9 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":717:30)
    %tl9 = arith.constant 717 : i32 loc("std/mem/vec.lin":717:30)
    %tc9 = arith.constant 30 : i32 loc("std/mem/vec.lin":717:30)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk9, %tf9, %tl9, %tc9) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":717:30)
    llvm.unreachable loc("std/mem/vec.lin":717:30)
  ^c9:
    %v197 = arith.ori %v196, %v196 : i1 loc("std/mem/vec.lin":717:30)
    %v198 = arith.addi %v189, %v186 : i64 loc("std/mem/vec.lin":717:30)
    %ib199 = llvm.inttoptr %v189 : i64 to !llvm.ptr loc("std/mem/vec.lin":717:30)
    %v199 = llvm.getelementptr %ib199[%v186] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":717:30)
    %iw200 = llvm.load %v199 : !llvm.ptr -> i8 loc("std/mem/vec.lin":717:30)
    %v200 = arith.extui %iw200 : i8 to i64 loc("std/mem/vec.lin":717:30)
    %sw201 = arith.trunci %v200 : i64 to i8 loc("std/mem/vec.lin":717:13)
    llvm.store %sw201, %s24 : i8, !llvm.ptr loc("std/mem/vec.lin":717:13)
    %v203 = llvm.load %s23 : !llvm.ptr -> i64 loc("std/mem/vec.lin":718:29)
    %v204 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/mem/vec.lin":718:33)
    %m205 = "llvm.intr.umul.with.overflow"(%v203, %v204) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":718:31)
    %v205 = llvm.extractvalue %m205[0] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":718:31)
    %k10 = llvm.extractvalue %m205[1] : !llvm.struct<(i64, i1)> loc("std/mem/vec.lin":718:31)
    cf.cond_br %k10, ^t10, ^c10 loc("std/mem/vec.lin":718:31)
  ^t10:
    %tk10 = arith.constant 0 : i32 loc("std/mem/vec.lin":718:31)
    %tf10 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":718:31)
    %tl10 = arith.constant 718 : i32 loc("std/mem/vec.lin":718:31)
    %tc10 = arith.constant 31 : i32 loc("std/mem/vec.lin":718:31)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk10, %tf10, %tl10, %tc10) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":718:31)
    llvm.unreachable loc("std/mem/vec.lin":718:31)
  ^c10:
    %p206 = arith.constant 0 : i64 loc("std/mem/vec.lin":718:31)
    %v206 = arith.addi %v205, %p206 : i64 loc("std/mem/vec.lin":718:31)
    %lw207 = llvm.load %s24 : !llvm.ptr -> i8 loc("std/mem/vec.lin":718:41)
    %v207 = arith.extui %lw207 : i8 to i64 loc("std/mem/vec.lin":718:41)
    %v208 = arith.constant 48 : i64 loc("std/mem/vec.lin":718:13)
    %v209 = llvm.getelementptr %s20[%v208] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":718:13)
    %v210 = llvm.load %v209 : !llvm.ptr -> i64 loc("std/mem/vec.lin":718:13)
    %v211 = arith.constant 56 : i64 loc("std/mem/vec.lin":718:13)
    %v212 = llvm.getelementptr %s20[%v211] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":718:13)
    %v213 = llvm.load %v212 : !llvm.ptr -> i64 loc("std/mem/vec.lin":718:13)
    %v214 = arith.constant 1 : i64 loc("std/mem/vec.lin":718:13)
    %v215 = arith.addi %v206, %v214 : i64 loc("std/mem/vec.lin":718:13)
    %k11 = arith.cmpi ult, %v215, %v206 : i64 loc("std/mem/vec.lin":718:13)
    cf.cond_br %k11, ^t11, ^c11 loc("std/mem/vec.lin":718:13)
  ^t11:
    %tk11 = arith.constant 0 : i32 loc("std/mem/vec.lin":718:13)
    %tf11 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":718:13)
    %tl11 = arith.constant 718 : i32 loc("std/mem/vec.lin":718:13)
    %tc11 = arith.constant 13 : i32 loc("std/mem/vec.lin":718:13)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk11, %tf11, %tl11, %tc11) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":718:13)
    llvm.unreachable loc("std/mem/vec.lin":718:13)
  ^c11:
    %p216 = arith.constant 0 : i64 loc("std/mem/vec.lin":718:13)
    %v216 = arith.addi %v215, %p216 : i64 loc("std/mem/vec.lin":718:13)
    %v217 = arith.cmpi ule, %v215, %v213 : i64 loc("std/mem/vec.lin":718:13)
    %k12z = arith.constant true loc("std/mem/vec.lin":718:13)
    %k12 = arith.xori %v217, %k12z : i1 loc("std/mem/vec.lin":718:13)
    cf.cond_br %k12, ^t12, ^c12 loc("std/mem/vec.lin":718:13)
  ^t12:
    %tk12 = arith.constant 6 : i32 loc("std/mem/vec.lin":718:13)
    %tf12 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":718:13)
    %tl12 = arith.constant 718 : i32 loc("std/mem/vec.lin":718:13)
    %tc12 = arith.constant 13 : i32 loc("std/mem/vec.lin":718:13)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk12, %tf12, %tl12, %tc12) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":718:13)
    llvm.unreachable loc("std/mem/vec.lin":718:13)
  ^c12:
    %v218 = arith.ori %v217, %v217 : i1 loc("std/mem/vec.lin":718:13)
    %v219 = arith.addi %v210, %v206 : i64 loc("std/mem/vec.lin":718:13)
    %ib220 = llvm.inttoptr %v210 : i64 to !llvm.ptr loc("std/mem/vec.lin":718:13)
    %v220 = llvm.getelementptr %ib220[%v206] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/vec.lin":718:13)
    %iw221 = arith.trunci %v207 : i64 to i8 loc("std/mem/vec.lin":718:13)
    llvm.store %iw221, %v220 : i8, !llvm.ptr loc("std/mem/vec.lin":718:13)
    %v222 = arith.constant 0 : i64 loc("std/mem/vec.lin":718:13)
    cf.br ^b23 loc("std/mem/vec.lin":716:9)
  ^b26:
    cf.br ^b24 loc("std/mem/vec.lin":716:9)
  }
  func.func private @"lin.std.mem.Slice[UInt8];std.iter;Sequence.iterate"(%sret: !llvm.ptr, %a0: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 16 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 24 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 16 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    cf.br ^b0
  ^b0:
    %v1 = arith.constant 0 : i64 loc("std/mem/slice.lin":391:9)
    %cl4 = arith.constant 16 : i64 loc("std/mem/slice.lin":391:9)
    "llvm.intr.memcpy"(%s1, %s0, %cl4) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/slice.lin":391:9)
    %v5 = arith.constant 16 : i64 loc("std/mem/slice.lin":391:9)
    %v6 = llvm.getelementptr %s1[%v5] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":391:9)
    %v7 = arith.constant 0 : i64 loc("std/mem/slice.lin":391:30)
    llvm.store %v7, %v6 : i64, !llvm.ptr loc("std/mem/slice.lin":391:9)
    %rl9 = arith.constant 24 : i64 loc("std/mem/slice.lin":391:9)
    "llvm.intr.memcpy"(%sret, %s1, %rl9) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/slice.lin":391:9)
    func.return loc("std/mem/slice.lin":391:9)
  }
  func.func private @"lin.std.mem.SliceIter[UInt8];std.iter;Iterator.next"(%sret: !llvm.ptr, %a0: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 16 : i64
    %s1 = llvm.alloca %z1 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slice.lin":399:12)
    %v1 = arith.constant 16 : i64 loc("std/mem/slice.lin":399:12)
    %v2 = llvm.getelementptr %v0[%v1] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":399:12)
    %v3 = llvm.load %v2 : !llvm.ptr -> i64 loc("std/mem/slice.lin":399:12)
    %v4 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slice.lin":399:23)
    %v5 = arith.constant 0 : i64 loc("std/mem/slice.lin":399:23)
    %v7 = func.call @"lin.std.mem;Slice[UInt8].length"(%v4) : (!llvm.ptr) -> i64 loc("std/mem/slice.lin":399:23)
    %v8 = arith.cmpi eq, %v3, %v7 : i64 loc("std/mem/slice.lin":399:12)
    cf.cond_br %v8, ^b1, ^b2 loc("std/mem/slice.lin":399:9)
  ^b1:
    %v10 = arith.constant 0 : i64 loc("std/mem/slice.lin":400:20)
    llvm.store %v10, %s1 : i64, !llvm.ptr loc("std/mem/slice.lin":400:20)
    %rl13 = arith.constant 16 : i64 loc("std/mem/slice.lin":400:13)
    "llvm.intr.memcpy"(%sret, %s1, %rl13) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/slice.lin":400:13)
    func.return loc("std/mem/slice.lin":400:13)
  ^b2:
    cf.br ^b3 loc("std/mem/slice.lin":399:9)
  ^b3:
    %v17 = arith.constant 0 : i64 loc("std/mem/slice.lin":399:9)
    %v18 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slice.lin":402:21)
    %v19 = arith.constant 16 : i64 loc("std/mem/slice.lin":402:21)
    %v20 = llvm.getelementptr %v18[%v19] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":402:21)
    %v21 = llvm.load %v20 : !llvm.ptr -> i64 loc("std/mem/slice.lin":402:21)
    llvm.store %v21, %s2 : i64, !llvm.ptr loc("std/mem/slice.lin":402:9)
    %v23 = arith.constant 1 : i64 loc("std/mem/slice.lin":403:20)
    %v24 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slice.lin":403:9)
    %v25 = arith.constant 16 : i64 loc("std/mem/slice.lin":403:9)
    %v26 = llvm.getelementptr %v24[%v25] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":403:9)
    %v27 = llvm.load %v26 : !llvm.ptr -> i64 loc("std/mem/slice.lin":403:9)
    %v28 = arith.addi %v27, %v23 : i64 loc("std/mem/slice.lin":403:17)
    %k1 = arith.cmpi ult, %v28, %v27 : i64 loc("std/mem/slice.lin":403:17)
    cf.cond_br %k1, ^t1, ^c1 loc("std/mem/slice.lin":403:17)
  ^t1:
    %tk1 = arith.constant 0 : i32 loc("std/mem/slice.lin":403:17)
    %tf1 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/mem/slice.lin":403:17)
    %tl1 = arith.constant 403 : i32 loc("std/mem/slice.lin":403:17)
    %tc1 = arith.constant 17 : i32 loc("std/mem/slice.lin":403:17)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slice.lin":403:17)
    llvm.unreachable loc("std/mem/slice.lin":403:17)
  ^c1:
    %p29 = arith.constant 0 : i64 loc("std/mem/slice.lin":403:17)
    %v29 = arith.addi %v28, %p29 : i64 loc("std/mem/slice.lin":403:17)
    llvm.store %v29, %v26 : i64, !llvm.ptr loc("std/mem/slice.lin":403:9)
    %v31 = arith.constant 0 : i64 loc("std/mem/slice.lin":403:9)
    %v32 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slice.lin":404:9)
    %v33 = arith.constant 0 : i64 loc("std/mem/slice.lin":404:9)
    %v35 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/mem/slice.lin":404:23)
    func.call @"lin.std.mem;Slice[UInt8].get"(%sret, %v32, %v35) : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/slice.lin":404:9)
    func.return loc("std/mem/slice.lin":404:9)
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
  func.func private @"lin.std.mem.Buffer[std.mem.SystemAllocator];std.release;Release.release"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 32 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 32 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    cf.br ^b0
  ^b0:
    %v1 = func.call @"lin.std.mem.SystemAllocator;std.mem;Allocator.dispose"(%s0) : (!llvm.ptr) -> i64 loc("std/mem/buffer.lin":21:9)
    func.return %v1 : i64 loc("std/mem/buffer.lin":21:9)
  }
  func.func private @"lin.std.fmt;format_signed[std.io.core.Gathered]"(%sret: !llvm.ptr, %a0: i64, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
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
    %ba6 = llvm.mlir.addressof @linea_str50 : !llvm.ptr loc("std/fmt/decimal.lin":45:22)
    %v6 = llvm.ptrtoint %ba6 : !llvm.ptr to i64 loc("std/fmt/decimal.lin":45:22)
    %v7 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":45:22)
    llvm.store %v6, %s2 : i64, !llvm.ptr loc("std/fmt/decimal.lin":45:22)
    %v10 = arith.constant 1 : i64 loc("std/fmt/decimal.lin":45:22)
    %v11 = arith.constant 8 : i64 loc("std/fmt/decimal.lin":45:22)
    %v12 = llvm.getelementptr %s2[%v11] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/fmt/decimal.lin":45:22)
    llvm.store %v10, %v12 : i64, !llvm.ptr loc("std/fmt/decimal.lin":45:22)
    func.call @"lin.std.io.core.Gathered;std.io.core;Writer.write_str"(%rs14, %v4, %s2) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/fmt/decimal.lin":45:9)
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
    %tf1 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":50:27)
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
    %tf2 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":50:27)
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
    %tf3 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":52:23)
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
    %tf4 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":52:23)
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
    %tf5 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":56:15)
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
    func.call @"lin.std.io.core.Gathered;std.io.core;Writer.write_str"(%rs75, %v71, %rs74) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/fmt/decimal.lin":60:9)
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
    %tf6 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":62:15)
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
    %tf7 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":62:15)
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
  func.func private @"lin.std.fmt;format_unsigned[std.io.core.Gathered]"(%sret: !llvm.ptr, %a0: i64, %a1: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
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
    %tf1 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":72:27)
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
    %tf2 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":74:23)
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
    %tf3 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":75:29)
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
    func.call @"lin.std.io.core.Gathered;std.io.core;Writer.write_str"(%rs27, %v22, %rs26) : (!llvm.ptr, !llvm.ptr, !llvm.ptr) -> () loc("std/fmt/decimal.lin":75:9)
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
    %tf4 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":77:15)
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
  func.func private @"lin.std.mem;Vec[UInt8,std.mem.SystemAllocator].capacity_for_stride"(%a0: !llvm.ptr, %a1: i64) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    llvm.store %a1, %s1 : i64, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/vec.lin":675:9)
    %v1 = arith.constant 0 : i64 loc("std/mem/vec.lin":675:9)
    %v3 = func.call @"lin.std.mem;Storage[UInt8,std.mem.SystemAllocator].capacity"(%v0) : (!llvm.ptr) -> i64 loc("std/mem/vec.lin":675:9)
    %v4 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/vec.lin":675:35)
    %k1z = arith.constant 0 : i64 loc("std/mem/vec.lin":675:33)
    %k1 = arith.cmpi eq, %v4, %k1z : i64 loc("std/mem/vec.lin":675:33)
    cf.cond_br %k1, ^t1, ^c1 loc("std/mem/vec.lin":675:33)
  ^t1:
    %tk1 = arith.constant 1 : i32 loc("std/mem/vec.lin":675:33)
    %tf1 = llvm.mlir.addressof @linea_file6 : !llvm.ptr loc("std/mem/vec.lin":675:33)
    %tl1 = arith.constant 675 : i32 loc("std/mem/vec.lin":675:33)
    %tc1 = arith.constant 33 : i32 loc("std/mem/vec.lin":675:33)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/vec.lin":675:33)
    llvm.unreachable loc("std/mem/vec.lin":675:33)
  ^c1:
    %p5 = arith.constant 0 : i64 loc("std/mem/vec.lin":675:33)
    %v5 = arith.addi %v4, %p5 : i64 loc("std/mem/vec.lin":675:33)
    %v6 = arith.divui %v3, %v5 : i64 loc("std/mem/vec.lin":675:33)
    %p7 = arith.constant 0 : i64 loc("std/mem/vec.lin":675:33)
    %v7 = arith.addi %v6, %p7 : i64 loc("std/mem/vec.lin":675:33)
    func.return %v7 : i64 loc("std/mem/vec.lin":675:9)
  }
  func.func private @"lin.std.mem;Storage[UInt8,std.mem.SystemAllocator].allocator"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slots.lin":61:14)
    %v1 = arith.constant 40 : i64 loc("std/mem/slots.lin":61:14)
    %v2 = llvm.getelementptr %v0[%v1] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slots.lin":61:14)
    %v3 = llvm.load %v2 : !llvm.ptr -> i64 loc("std/mem/slots.lin":61:14)
    func.return %v3 : i64 loc("std/mem/slots.lin":61:9)
  }
  func.func private @"lin.std.mem.SystemAllocator;std.mem;Allocator.acquire"(%sret: !llvm.ptr, %a0: i64, %a1: i64) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 40 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 40 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 1 : i64
    %s5 = llvm.alloca %z5 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 1 : i64
    %s6 = llvm.alloca %z6 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : i64, !llvm.ptr
    llvm.store %a1, %s1 : i64, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":94:20)
    %v1 = arith.constant 0 : i64 loc("std/mem/allocator.lin":94:9)
    %v2 = arith.cmpi eq, %v0, %v1 : i64 loc("std/mem/allocator.lin":94:9)
    cf.cond_br %v2, ^b3, ^b2 loc("std/mem/allocator.lin":94:9)
  ^b1:
    %rl62 = arith.constant 40 : i64 loc("std/mem/allocator.lin":94:9)
    "llvm.intr.memcpy"(%sret, %s2, %rl62) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/allocator.lin":94:9)
    func.return loc("std/mem/allocator.lin":94:9)
  ^b2:
    %tk1 = arith.constant 3 : i32 loc("std/mem/allocator.lin":94:9)
    %tf1 = llvm.mlir.addressof @linea_file8 : !llvm.ptr loc("std/mem/allocator.lin":94:9)
    %tl1 = arith.constant 94 : i32 loc("std/mem/allocator.lin":94:9)
    %tc1 = arith.constant 9 : i32 loc("std/mem/allocator.lin":94:9)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/allocator.lin":94:9)
    llvm.unreachable loc("std/mem/allocator.lin":94:9)
  ^b3:
    %v5 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":96:38)
    %v6 = arith.constant 8 : i64 loc("std/mem/allocator.lin":96:44)
    %v7 = func.call @linea_alloc(%v5, %v6) : (i64, i64) -> i64 loc("std/mem/allocator.lin":96:26)
    %az7_limit = arith.constant 512 : i64
    %az7_zero = arith.constant 0 : i64
    %az7_small = arith.cmpi ule, %v5, %az7_limit : i64
    %az7_known = func.call @llvm.is.constant.i1(%az7_small) : (i1) -> i1
    %az7_nonnull = arith.cmpi ne, %v7, %az7_zero : i64
    %az7_eligible = arith.andi %az7_known, %az7_small : i1
    %az7_guard = arith.andi %az7_eligible, %az7_nonnull : i1
    cf.cond_br %az7_guard, ^az7_check0, ^az7_done
  ^az7_check0:
    %az7_end0 = arith.constant 8 : i64
    %az7_has0 = arith.cmpi uge, %v5, %az7_end0 : i64
    %az7_known0 = func.call @llvm.is.constant.i1(%az7_has0) : (i1) -> i1
    %az7_safe0 = arith.andi %az7_known0, %az7_has0 : i1
    cf.cond_br %az7_safe0, ^az7_word0, ^az7_done
  ^az7_word0:
    %az7_base0 = llvm.inttoptr %v7 : i64 to !llvm.ptr
    %az7_ptr0 = llvm.getelementptr %az7_base0[0] : (!llvm.ptr) -> !llvm.ptr, i8
    %az7_value0 = llvm.load %az7_ptr0 {alignment = 8 : i64} : !llvm.ptr -> i64
    %az7_zero0 = arith.cmpi eq, %az7_value0, %az7_zero : i64
    func.call @llvm.assume(%az7_zero0) : (i1) -> ()
    cf.br ^az7_check1
  ^az7_check1:
    %az7_end1 = arith.constant 16 : i64
    %az7_has1 = arith.cmpi uge, %v5, %az7_end1 : i64
    %az7_known1 = func.call @llvm.is.constant.i1(%az7_has1) : (i1) -> i1
    %az7_safe1 = arith.andi %az7_known1, %az7_has1 : i1
    cf.cond_br %az7_safe1, ^az7_word1, ^az7_done
  ^az7_word1:
    %az7_base1 = llvm.inttoptr %v7 : i64 to !llvm.ptr
    %az7_ptr1 = llvm.getelementptr %az7_base1[8] : (!llvm.ptr) -> !llvm.ptr, i8
    %az7_value1 = llvm.load %az7_ptr1 {alignment = 8 : i64} : !llvm.ptr -> i64
    %az7_zero1 = arith.cmpi eq, %az7_value1, %az7_zero : i64
    func.call @llvm.assume(%az7_zero1) : (i1) -> ()
    cf.br ^az7_check2
  ^az7_check2:
    %az7_end2 = arith.constant 24 : i64
    %az7_has2 = arith.cmpi uge, %v5, %az7_end2 : i64
    %az7_known2 = func.call @llvm.is.constant.i1(%az7_has2) : (i1) -> i1
    %az7_safe2 = arith.andi %az7_known2, %az7_has2 : i1
    cf.cond_br %az7_safe2, ^az7_word2, ^az7_done
  ^az7_word2:
    %az7_base2 = llvm.inttoptr %v7 : i64 to !llvm.ptr
    %az7_ptr2 = llvm.getelementptr %az7_base2[16] : (!llvm.ptr) -> !llvm.ptr, i8
    %az7_value2 = llvm.load %az7_ptr2 {alignment = 8 : i64} : !llvm.ptr -> i64
    %az7_zero2 = arith.cmpi eq, %az7_value2, %az7_zero : i64
    func.call @llvm.assume(%az7_zero2) : (i1) -> ()
    cf.br ^az7_check3
  ^az7_check3:
    %az7_end3 = arith.constant 32 : i64
    %az7_has3 = arith.cmpi uge, %v5, %az7_end3 : i64
    %az7_known3 = func.call @llvm.is.constant.i1(%az7_has3) : (i1) -> i1
    %az7_safe3 = arith.andi %az7_known3, %az7_has3 : i1
    cf.cond_br %az7_safe3, ^az7_word3, ^az7_done
  ^az7_word3:
    %az7_base3 = llvm.inttoptr %v7 : i64 to !llvm.ptr
    %az7_ptr3 = llvm.getelementptr %az7_base3[24] : (!llvm.ptr) -> !llvm.ptr, i8
    %az7_value3 = llvm.load %az7_ptr3 {alignment = 8 : i64} : !llvm.ptr -> i64
    %az7_zero3 = arith.cmpi eq, %az7_value3, %az7_zero : i64
    func.call @llvm.assume(%az7_zero3) : (i1) -> ()
    cf.br ^az7_check4
  ^az7_check4:
    %az7_end4 = arith.constant 40 : i64
    %az7_has4 = arith.cmpi uge, %v5, %az7_end4 : i64
    %az7_known4 = func.call @llvm.is.constant.i1(%az7_has4) : (i1) -> i1
    %az7_safe4 = arith.andi %az7_known4, %az7_has4 : i1
    cf.cond_br %az7_safe4, ^az7_word4, ^az7_done
  ^az7_word4:
    %az7_base4 = llvm.inttoptr %v7 : i64 to !llvm.ptr
    %az7_ptr4 = llvm.getelementptr %az7_base4[32] : (!llvm.ptr) -> !llvm.ptr, i8
    %az7_value4 = llvm.load %az7_ptr4 {alignment = 8 : i64} : !llvm.ptr -> i64
    %az7_zero4 = arith.cmpi eq, %az7_value4, %az7_zero : i64
    func.call @llvm.assume(%az7_zero4) : (i1) -> ()
    cf.br ^az7_check5
  ^az7_check5:
    %az7_end5 = arith.constant 48 : i64
    %az7_has5 = arith.cmpi uge, %v5, %az7_end5 : i64
    %az7_known5 = func.call @llvm.is.constant.i1(%az7_has5) : (i1) -> i1
    %az7_safe5 = arith.andi %az7_known5, %az7_has5 : i1
    cf.cond_br %az7_safe5, ^az7_word5, ^az7_done
  ^az7_word5:
    %az7_base5 = llvm.inttoptr %v7 : i64 to !llvm.ptr
    %az7_ptr5 = llvm.getelementptr %az7_base5[40] : (!llvm.ptr) -> !llvm.ptr, i8
    %az7_value5 = llvm.load %az7_ptr5 {alignment = 8 : i64} : !llvm.ptr -> i64
    %az7_zero5 = arith.cmpi eq, %az7_value5, %az7_zero : i64
    func.call @llvm.assume(%az7_zero5) : (i1) -> ()
    cf.br ^az7_check6
  ^az7_check6:
    %az7_end6 = arith.constant 56 : i64
    %az7_has6 = arith.cmpi uge, %v5, %az7_end6 : i64
    %az7_known6 = func.call @llvm.is.constant.i1(%az7_has6) : (i1) -> i1
    %az7_safe6 = arith.andi %az7_known6, %az7_has6 : i1
    cf.cond_br %az7_safe6, ^az7_word6, ^az7_done
  ^az7_word6:
    %az7_base6 = llvm.inttoptr %v7 : i64 to !llvm.ptr
    %az7_ptr6 = llvm.getelementptr %az7_base6[48] : (!llvm.ptr) -> !llvm.ptr, i8
    %az7_value6 = llvm.load %az7_ptr6 {alignment = 8 : i64} : !llvm.ptr -> i64
    %az7_zero6 = arith.cmpi eq, %az7_value6, %az7_zero : i64
    func.call @llvm.assume(%az7_zero6) : (i1) -> ()
    cf.br ^az7_check7
  ^az7_check7:
    %az7_end7 = arith.constant 64 : i64
    %az7_has7 = arith.cmpi uge, %v5, %az7_end7 : i64
    %az7_known7 = func.call @llvm.is.constant.i1(%az7_has7) : (i1) -> i1
    %az7_safe7 = arith.andi %az7_known7, %az7_has7 : i1
    cf.cond_br %az7_safe7, ^az7_word7, ^az7_done
  ^az7_word7:
    %az7_base7 = llvm.inttoptr %v7 : i64 to !llvm.ptr
    %az7_ptr7 = llvm.getelementptr %az7_base7[56] : (!llvm.ptr) -> !llvm.ptr, i8
    %az7_value7 = llvm.load %az7_ptr7 {alignment = 8 : i64} : !llvm.ptr -> i64
    %az7_zero7 = arith.cmpi eq, %az7_value7, %az7_zero : i64
    func.call @llvm.assume(%az7_zero7) : (i1) -> ()
    cf.br ^az7_done
  ^az7_done:
    llvm.store %v7, %s3 : i64, !llvm.ptr loc("std/mem/allocator.lin":96:17)
    %v9 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":97:20)
    %v10 = arith.constant 0 : i64 loc("std/mem/allocator.lin":97:26)
    %v11 = arith.cmpi eq, %v9, %v10 : i64 loc("std/mem/allocator.lin":97:20)
    cf.cond_br %v11, ^b4, ^b5 loc("std/mem/allocator.lin":97:17)
  ^b4:
    %v14 = arith.constant 1 : i64 loc("std/mem/allocator.lin":98:21)
    llvm.store %v14, %s4 : i64, !llvm.ptr loc("std/mem/allocator.lin":98:21)
    %v16 = arith.constant 8 : i64 loc("std/mem/allocator.lin":98:21)
    %v17 = llvm.getelementptr %s4[%v16] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/allocator.lin":98:21)
    %v18 = arith.constant 0 : i64 loc("std/mem/allocator.lin":98:26)
    llvm.store %v18, %v17 : i64, !llvm.ptr loc("std/mem/allocator.lin":98:21)
    cf.br ^b6 loc("std/mem/allocator.lin":97:17)
  ^b5:
    %v22 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":102:39)
    %v23 = arith.constant 0 : i64 loc("std/mem/allocator.lin":102:47)
    %v24 = arith.cmpi eq, %v22, %v23 : i64 loc("std/mem/allocator.lin":102:39)
    cf.cond_br %v24, ^b7, ^b8 loc("std/mem/allocator.lin":102:36)
  ^b6:
    %cl58 = arith.constant 40 : i64 loc("std/mem/allocator.lin":94:9)
    "llvm.intr.memcpy"(%s2, %s4, %cl58) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/allocator.lin":94:9)
    cf.br ^b1 loc("std/mem/allocator.lin":94:9)
  ^b7:
    %v26 = arith.constant 1 : i64 loc("std/mem/allocator.lin":103:25)
    llvm.store %v26, %s6 : i64, !llvm.ptr loc("std/mem/allocator.lin":102:36)
    cf.br ^b9 loc("std/mem/allocator.lin":102:36)
  ^b8:
    %v29 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":105:25)
    llvm.store %v29, %s6 : i64, !llvm.ptr loc("std/mem/allocator.lin":102:36)
    cf.br ^b9 loc("std/mem/allocator.lin":102:36)
  ^b9:
    %v32 = llvm.load %s6 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":102:36)
    llvm.store %v32, %s5 : i64, !llvm.ptr loc("std/mem/allocator.lin":102:21)
    %v34 = arith.constant 0 : i64 loc("std/mem/allocator.lin":107:21)
    llvm.store %v34, %s4 : i64, !llvm.ptr loc("std/mem/allocator.lin":107:21)
    %v36 = arith.constant 8 : i64 loc("std/mem/allocator.lin":107:21)
    %v37 = llvm.getelementptr %s4[%v36] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/allocator.lin":107:21)
    %v38 = arith.constant 0 : i64 loc("std/mem/allocator.lin":107:31)
    %v40 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":107:39)
    llvm.store %v40, %v37 : i64, !llvm.ptr loc("std/mem/allocator.lin":107:31)
    %v42 = arith.constant 8 : i64 loc("std/mem/allocator.lin":107:31)
    %v43 = llvm.getelementptr %v37[%v42] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/allocator.lin":107:31)
    %v44 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":107:49)
    llvm.store %v44, %v43 : i64, !llvm.ptr loc("std/mem/allocator.lin":107:31)
    %v46 = arith.constant 16 : i64 loc("std/mem/allocator.lin":107:31)
    %v47 = llvm.getelementptr %v37[%v46] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/allocator.lin":107:31)
    %v48 = llvm.load %s5 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":107:67)
    llvm.store %v48, %v47 : i64, !llvm.ptr loc("std/mem/allocator.lin":107:31)
    %v50 = arith.constant 24 : i64 loc("std/mem/allocator.lin":107:31)
    %v51 = llvm.getelementptr %v37[%v50] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/allocator.lin":107:31)
    %v52 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":107:89)
    llvm.store %v52, %v51 : i64, !llvm.ptr loc("std/mem/allocator.lin":107:31)
    %v54 = arith.constant 32 : i64 loc("std/mem/allocator.lin":107:31)
    %v55 = llvm.getelementptr %v37[%v54] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/allocator.lin":107:31)
    cf.br ^b6 loc("std/mem/allocator.lin":97:17)
  }
  func.func private @"lin.std.mem;Storage[UInt8,std.mem.SystemAllocator].from_buffer"(%sret: !llvm.ptr, %a0: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 32 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 64 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 32 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    cf.br ^b0
  ^b0:
    %v1 = arith.constant 24 : i64 loc("std/mem/slots.lin":31:30)
    %v2 = llvm.getelementptr %s0[%v1] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slots.lin":31:30)
    %v3 = llvm.load %v2 : !llvm.ptr -> i64 loc("std/mem/slots.lin":31:30)
    llvm.store %v3, %s1 : i64, !llvm.ptr loc("std/mem/slots.lin":31:9)
    %v6 = arith.constant 0 : i64 loc("std/mem/slots.lin":32:55)
    %v7 = arith.constant 0 : i64 loc("std/mem/slots.lin":32:30)
    %v9 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/mem/slots.lin":32:30)
    %v10 = arith.constant 8 : i64 loc("std/mem/slots.lin":32:30)
    %v11 = llvm.getelementptr %s0[%v10] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slots.lin":32:30)
    %v12 = llvm.load %v11 : !llvm.ptr -> i64 loc("std/mem/slots.lin":32:30)
    %v13 = arith.cmpi ule, %v6, %v12 : i64 loc("std/mem/slots.lin":32:30)
    %k1z = arith.constant true loc("std/mem/slots.lin":32:30)
    %k1 = arith.xori %v13, %k1z : i1 loc("std/mem/slots.lin":32:30)
    cf.cond_br %k1, ^t1, ^c1 loc("std/mem/slots.lin":32:30)
  ^t1:
    %tk1 = arith.constant 6 : i32 loc("std/mem/slots.lin":32:30)
    %tf1 = llvm.mlir.addressof @linea_file11 : !llvm.ptr loc("std/mem/slots.lin":32:30)
    %tl1 = arith.constant 32 : i32 loc("std/mem/slots.lin":32:30)
    %tc1 = arith.constant 30 : i32 loc("std/mem/slots.lin":32:30)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slots.lin":32:30)
    llvm.unreachable loc("std/mem/slots.lin":32:30)
  ^c1:
    %v14 = arith.ori %v13, %v13 : i1 loc("std/mem/slots.lin":32:30)
    %v15 = arith.addi %v9, %v6 : i64 loc("std/mem/slots.lin":32:30)
    %k2 = arith.cmpi ult, %v15, %v9 : i64 loc("std/mem/slots.lin":32:30)
    cf.cond_br %k2, ^t2, ^c2 loc("std/mem/slots.lin":32:30)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("std/mem/slots.lin":32:30)
    %tf2 = llvm.mlir.addressof @linea_file11 : !llvm.ptr loc("std/mem/slots.lin":32:30)
    %tl2 = arith.constant 32 : i32 loc("std/mem/slots.lin":32:30)
    %tc2 = arith.constant 30 : i32 loc("std/mem/slots.lin":32:30)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slots.lin":32:30)
    llvm.unreachable loc("std/mem/slots.lin":32:30)
  ^c2:
    %p16 = arith.constant 0 : i64 loc("std/mem/slots.lin":32:30)
    %v16 = arith.addi %v15, %p16 : i64 loc("std/mem/slots.lin":32:30)
    llvm.store %v15, %s2 : i64, !llvm.ptr loc("std/mem/slots.lin":32:9)
    %v19 = arith.constant 8 : i64 loc("std/mem/slots.lin":33:22)
    %v20 = llvm.getelementptr %s0[%v19] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slots.lin":33:22)
    %v21 = llvm.load %v20 : !llvm.ptr -> i64 loc("std/mem/slots.lin":33:22)
    llvm.store %v21, %s3 : i64, !llvm.ptr loc("std/mem/slots.lin":33:9)
    %v24 = arith.constant 0 : i64 loc("std/mem/slots.lin":34:9)
    %v26 = arith.constant 1 : i64 loc("std/mem/slots.lin":34:21)
    llvm.store %v26, %s4 : i64, !llvm.ptr loc("std/mem/slots.lin":34:21)
    %v28 = arith.constant 8 : i64 loc("std/mem/slots.lin":34:21)
    %v29 = llvm.getelementptr %s4[%v28] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slots.lin":34:21)
    %cl31 = arith.constant 32 : i64 loc("std/mem/slots.lin":34:21)
    "llvm.intr.memcpy"(%v29, %s0, %cl31) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/slots.lin":34:21)
    %v32 = arith.constant 40 : i64 loc("std/mem/slots.lin":34:9)
    %v33 = llvm.getelementptr %s4[%v32] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slots.lin":34:9)
    %v34 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/slots.lin":34:36)
    llvm.store %v34, %v33 : i64, !llvm.ptr loc("std/mem/slots.lin":34:9)
    %v36 = arith.constant 48 : i64 loc("std/mem/slots.lin":34:9)
    %v37 = llvm.getelementptr %s4[%v36] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slots.lin":34:9)
    %v38 = llvm.load %s2 : !llvm.ptr -> i64 loc("std/mem/slots.lin":34:47)
    llvm.store %v38, %v37 : i64, !llvm.ptr loc("std/mem/slots.lin":34:9)
    %v40 = arith.constant 56 : i64 loc("std/mem/slots.lin":34:9)
    %v41 = llvm.getelementptr %s4[%v40] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slots.lin":34:9)
    %v42 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/mem/slots.lin":34:57)
    llvm.store %v42, %v41 : i64, !llvm.ptr loc("std/mem/slots.lin":34:9)
    %rl44 = arith.constant 64 : i64 loc("std/mem/slots.lin":34:9)
    "llvm.intr.memcpy"(%sret, %s4, %rl44) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/slots.lin":34:9)
    func.return loc("std/mem/slots.lin":34:9)
  }
  func.func private @"lin.std.range.Range[UInt64];std.iter;Sequence.iterate"(%sret: !llvm.ptr, %a0: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 24 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 24 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    cf.br ^b0
  ^b0:
    %rl1 = arith.constant 24 : i64 loc("std/iter/iter.lin":1361:9)
    "llvm.intr.memcpy"(%sret, %s0, %rl1) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/iter/iter.lin":1361:9)
    func.return loc("std/iter/iter.lin":1361:9)
  }
  func.func private @"lin.std.range.Range[UInt64];std.iter;Iterator.next"(%sret: !llvm.ptr, %a0: !llvm.ptr) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 16 : i64
    %s2 = llvm.alloca %z2 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 16 : i64
    %s4 = llvm.alloca %z4 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z5 = arith.constant 1 : i64
    %s5 = llvm.alloca %z5 x i8 {alignment = 1 : i64} : (i64) -> !llvm.ptr
    %z6 = arith.constant 16 : i64
    %s6 = llvm.alloca %z6 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z7 = arith.constant 16 : i64
    %s7 = llvm.alloca %z7 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":92:12)
    %v1 = arith.constant 0 : i64 loc("std/range/range.lin":92:12)
    %v3 = llvm.load %v0 : !llvm.ptr -> i64 loc("std/range/range.lin":92:12)
    %v4 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":92:25)
    %v5 = arith.constant 8 : i64 loc("std/range/range.lin":92:25)
    %v6 = llvm.getelementptr %v4[%v5] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/range/range.lin":92:25)
    %v7 = llvm.load %v6 : !llvm.ptr -> i64 loc("std/range/range.lin":92:25)
    %v8 = arith.cmpi ult, %v3, %v7 : i64 loc("std/range/range.lin":92:12)
    cf.cond_br %v8, ^b1, ^b2 loc("std/range/range.lin":92:9)
  ^b1:
    %v10 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":93:28)
    %v11 = arith.constant 0 : i64 loc("std/range/range.lin":93:28)
    %v13 = llvm.load %v10 : !llvm.ptr -> i64 loc("std/range/range.lin":93:28)
    llvm.store %v13, %s1 : i64, !llvm.ptr loc("std/range/range.lin":93:13)
    %v15 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":94:23)
    %v16 = arith.constant 0 : i64 loc("std/range/range.lin":94:23)
    %v18 = llvm.load %v15 : !llvm.ptr -> i64 loc("std/range/range.lin":94:23)
    %v19 = arith.constant 1 : i64 loc("std/range/range.lin":94:23)
    %v20 = arith.addi %v18, %v19 : i64 loc("std/range/range.lin":94:23)
    %k1 = arith.cmpi ult, %v20, %v18 : i64 loc("std/range/range.lin":94:23)
    cf.cond_br %k1, ^t1, ^c1 loc("std/range/range.lin":94:23)
  ^t1:
    %tk1 = arith.constant 0 : i32 loc("std/range/range.lin":94:23)
    %tf1 = llvm.mlir.addressof @linea_file19 : !llvm.ptr loc("std/range/range.lin":94:23)
    %tl1 = arith.constant 94 : i32 loc("std/range/range.lin":94:23)
    %tc1 = arith.constant 23 : i32 loc("std/range/range.lin":94:23)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/range/range.lin":94:23)
    llvm.unreachable loc("std/range/range.lin":94:23)
  ^c1:
    %p21 = arith.constant 0 : i64 loc("std/range/range.lin":94:23)
    %v21 = arith.addi %v20, %p21 : i64 loc("std/range/range.lin":94:23)
    %v22 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":94:13)
    %v23 = arith.constant 0 : i64 loc("std/range/range.lin":94:13)
    llvm.store %v21, %v22 : i64, !llvm.ptr loc("std/range/range.lin":94:13)
    %v26 = arith.constant 0 : i64 loc("std/range/range.lin":94:13)
    %v27 = arith.constant 1 : i64 loc("std/range/range.lin":95:20)
    llvm.store %v27, %s2 : i64, !llvm.ptr loc("std/range/range.lin":95:20)
    %v30 = arith.constant 8 : i64 loc("std/range/range.lin":95:20)
    %v31 = llvm.getelementptr %s2[%v30] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/range/range.lin":95:20)
    %v32 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/range/range.lin":95:26)
    llvm.store %v32, %v31 : i64, !llvm.ptr loc("std/range/range.lin":95:20)
    %rl34 = arith.constant 16 : i64 loc("std/range/range.lin":95:13)
    "llvm.intr.memcpy"(%sret, %s2, %rl34) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/range/range.lin":95:13)
    func.return loc("std/range/range.lin":95:13)
  ^b2:
    cf.br ^b3 loc("std/range/range.lin":92:9)
  ^b3:
    %v38 = arith.constant 0 : i64 loc("std/range/range.lin":92:9)
    %v39 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":99:12)
    %v40 = arith.constant 8 : i64 loc("std/range/range.lin":99:12)
    %v41 = llvm.getelementptr %v39[%v40] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/range/range.lin":99:12)
    %v42 = llvm.load %v41 : !llvm.ptr -> i64 loc("std/range/range.lin":99:12)
    %v43 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":99:25)
    %v44 = arith.constant 0 : i64 loc("std/range/range.lin":99:25)
    %v46 = llvm.load %v43 : !llvm.ptr -> i64 loc("std/range/range.lin":99:25)
    %v47 = arith.cmpi ult, %v42, %v46 : i64 loc("std/range/range.lin":99:12)
    cf.cond_br %v47, ^b5, ^b6 loc("std/range/range.lin":99:9)
  ^b5:
    %v49 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":100:28)
    %v50 = arith.constant 0 : i64 loc("std/range/range.lin":100:28)
    %v52 = llvm.load %v49 : !llvm.ptr -> i64 loc("std/range/range.lin":100:28)
    llvm.store %v52, %s3 : i64, !llvm.ptr loc("std/range/range.lin":100:13)
    %v54 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":101:23)
    %v55 = arith.constant 0 : i64 loc("std/range/range.lin":101:23)
    %v57 = llvm.load %v54 : !llvm.ptr -> i64 loc("std/range/range.lin":101:23)
    %v58 = arith.constant 1 : i64 loc("std/range/range.lin":101:23)
    %v59 = arith.subi %v57, %v58 : i64 loc("std/range/range.lin":101:23)
    %k2 = arith.cmpi ult, %v57, %v58 : i64 loc("std/range/range.lin":101:23)
    cf.cond_br %k2, ^t2, ^c2 loc("std/range/range.lin":101:23)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("std/range/range.lin":101:23)
    %tf2 = llvm.mlir.addressof @linea_file19 : !llvm.ptr loc("std/range/range.lin":101:23)
    %tl2 = arith.constant 101 : i32 loc("std/range/range.lin":101:23)
    %tc2 = arith.constant 23 : i32 loc("std/range/range.lin":101:23)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/range/range.lin":101:23)
    llvm.unreachable loc("std/range/range.lin":101:23)
  ^c2:
    %p60 = arith.constant 0 : i64 loc("std/range/range.lin":101:23)
    %v60 = arith.addi %v59, %p60 : i64 loc("std/range/range.lin":101:23)
    %v61 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":101:13)
    %v62 = arith.constant 0 : i64 loc("std/range/range.lin":101:13)
    llvm.store %v60, %v61 : i64, !llvm.ptr loc("std/range/range.lin":101:13)
    %v65 = arith.constant 0 : i64 loc("std/range/range.lin":101:13)
    %v66 = arith.constant 1 : i64 loc("std/range/range.lin":102:20)
    llvm.store %v66, %s4 : i64, !llvm.ptr loc("std/range/range.lin":102:20)
    %v69 = arith.constant 8 : i64 loc("std/range/range.lin":102:20)
    %v70 = llvm.getelementptr %s4[%v69] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/range/range.lin":102:20)
    %v71 = llvm.load %s3 : !llvm.ptr -> i64 loc("std/range/range.lin":102:26)
    llvm.store %v71, %v70 : i64, !llvm.ptr loc("std/range/range.lin":102:20)
    %rl73 = arith.constant 16 : i64 loc("std/range/range.lin":102:13)
    "llvm.intr.memcpy"(%sret, %s4, %rl73) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/range/range.lin":102:13)
    func.return loc("std/range/range.lin":102:13)
  ^b6:
    cf.br ^b7 loc("std/range/range.lin":99:9)
  ^b7:
    %v77 = arith.constant 0 : i64 loc("std/range/range.lin":99:9)
    %v78 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":106:12)
    %v79 = arith.constant 16 : i64 loc("std/range/range.lin":106:12)
    %v80 = llvm.getelementptr %v78[%v79] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/range/range.lin":106:12)
    %iw81 = llvm.load %v80 : !llvm.ptr -> i8 loc("std/range/range.lin":106:12)
    %iz81 = arith.constant 0 : i8 loc("std/range/range.lin":106:12)
    %v81 = arith.cmpi ne, %iw81, %iz81 : i8 loc("std/range/range.lin":106:12)
    cf.cond_br %v81, ^b9, ^b10 loc("std/range/range.lin":106:12)
  ^b9:
    %v83 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":106:30)
    %v84 = arith.constant 0 : i64 loc("std/range/range.lin":106:30)
    %v86 = llvm.load %v83 : !llvm.ptr -> i64 loc("std/range/range.lin":106:30)
    %v87 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":106:45)
    %v88 = arith.constant 8 : i64 loc("std/range/range.lin":106:45)
    %v89 = llvm.getelementptr %v87[%v88] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/range/range.lin":106:45)
    %v90 = llvm.load %v89 : !llvm.ptr -> i64 loc("std/range/range.lin":106:45)
    %v91 = arith.cmpi eq, %v86, %v90 : i64 loc("std/range/range.lin":106:30)
    %sw92 = arith.extui %v91 : i1 to i8 loc("std/range/range.lin":106:12)
    llvm.store %sw92, %s5 : i8, !llvm.ptr loc("std/range/range.lin":106:12)
    cf.br ^b11 loc("std/range/range.lin":106:12)
  ^b10:
    %v94 = arith.constant 0 : i1 loc("std/range/range.lin":106:12)
    %sw95 = arith.extui %v94 : i1 to i8 loc("std/range/range.lin":106:12)
    llvm.store %sw95, %s5 : i8, !llvm.ptr loc("std/range/range.lin":106:12)
    cf.br ^b11 loc("std/range/range.lin":106:12)
  ^b11:
    %lw97 = llvm.load %s5 : !llvm.ptr -> i8 loc("std/range/range.lin":106:12)
    %lz97 = arith.constant 0 : i8 loc("std/range/range.lin":106:12)
    %v97 = arith.cmpi ne, %lw97, %lz97 : i8 loc("std/range/range.lin":106:12)
    cf.cond_br %v97, ^b12, ^b13 loc("std/range/range.lin":106:9)
  ^b12:
    %v99 = arith.constant 0 : i1 loc("std/range/range.lin":107:30)
    %v100 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":107:13)
    %v101 = arith.constant 16 : i64 loc("std/range/range.lin":107:13)
    %v102 = llvm.getelementptr %v100[%v101] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/range/range.lin":107:13)
    %iw103 = arith.extui %v99 : i1 to i8 loc("std/range/range.lin":107:13)
    llvm.store %iw103, %v102 : i8, !llvm.ptr loc("std/range/range.lin":107:13)
    %v104 = arith.constant 0 : i64 loc("std/range/range.lin":107:13)
    %v105 = arith.constant 1 : i64 loc("std/range/range.lin":108:20)
    llvm.store %v105, %s6 : i64, !llvm.ptr loc("std/range/range.lin":108:20)
    %v108 = arith.constant 8 : i64 loc("std/range/range.lin":108:20)
    %v109 = llvm.getelementptr %s6[%v108] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/range/range.lin":108:20)
    %v110 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/range/range.lin":108:31)
    %v111 = arith.constant 0 : i64 loc("std/range/range.lin":108:31)
    %v113 = llvm.load %v110 : !llvm.ptr -> i64 loc("std/range/range.lin":108:31)
    llvm.store %v113, %v109 : i64, !llvm.ptr loc("std/range/range.lin":108:20)
    %rl115 = arith.constant 16 : i64 loc("std/range/range.lin":108:13)
    "llvm.intr.memcpy"(%sret, %s6, %rl115) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/range/range.lin":108:13)
    func.return loc("std/range/range.lin":108:13)
  ^b13:
    cf.br ^b14 loc("std/range/range.lin":106:9)
  ^b14:
    %v119 = arith.constant 0 : i64 loc("std/range/range.lin":106:9)
    %v120 = arith.constant 0 : i64 loc("std/range/range.lin":111:9)
    llvm.store %v120, %s7 : i64, !llvm.ptr loc("std/range/range.lin":111:9)
    %rl123 = arith.constant 16 : i64 loc("std/range/range.lin":111:9)
    "llvm.intr.memcpy"(%sret, %s7, %rl123) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/range/range.lin":111:9)
    func.return loc("std/range/range.lin":111:9)
  }
  func.func private @"lin.std.mem;Slice[UInt8].get"(%sret: !llvm.ptr, %a0: !llvm.ptr, %a1: i64) attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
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
    %v0 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/slice.lin":100:12)
    %v1 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slice.lin":100:17)
    %v2 = arith.constant 8 : i64 loc("std/mem/slice.lin":100:17)
    %v3 = llvm.getelementptr %v1[%v2] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":100:17)
    %v4 = llvm.load %v3 : !llvm.ptr -> i64 loc("std/mem/slice.lin":100:17)
    %v5 = arith.cmpi uge, %v0, %v4 : i64 loc("std/mem/slice.lin":100:12)
    cf.cond_br %v5, ^b1, ^b2 loc("std/mem/slice.lin":100:9)
  ^b1:
    %v8 = arith.constant 0 : i64 loc("std/mem/slice.lin":101:13)
    llvm.store %v8, %s2 : i64, !llvm.ptr loc("std/mem/slice.lin":101:13)
    cf.br ^b3 loc("std/mem/slice.lin":100:9)
  ^b2:
    %v12 = arith.constant 1 : i64 loc("std/mem/slice.lin":103:13)
    llvm.store %v12, %s2 : i64, !llvm.ptr loc("std/mem/slice.lin":103:13)
    %v14 = arith.constant 8 : i64 loc("std/mem/slice.lin":103:13)
    %v15 = llvm.getelementptr %s2[%v14] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":103:13)
    %v16 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slice.lin":103:19)
    %v17 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/slice.lin":103:19)
    %v18 = arith.constant 1 : i64 loc("std/mem/slice.lin":103:19)
    %v19 = arith.constant 0 : i64 loc("std/mem/slice.lin":103:19)
    %v21 = llvm.load %v16 : !llvm.ptr -> i64 loc("std/mem/slice.lin":103:19)
    %v22 = arith.constant 8 : i64 loc("std/mem/slice.lin":103:19)
    %v23 = llvm.getelementptr %v16[%v22] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":103:19)
    %v24 = llvm.load %v23 : !llvm.ptr -> i64 loc("std/mem/slice.lin":103:19)
    %v25 = arith.cmpi ult, %v17, %v24 : i64 loc("std/mem/slice.lin":103:19)
    %k1z = arith.constant true loc("std/mem/slice.lin":103:19)
    %k1 = arith.xori %v25, %k1z : i1 loc("std/mem/slice.lin":103:19)
    cf.cond_br %k1, ^t1, ^c1 loc("std/mem/slice.lin":103:19)
  ^t1:
    %tk1 = arith.constant 6 : i32 loc("std/mem/slice.lin":103:19)
    %tf1 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/mem/slice.lin":103:19)
    %tl1 = arith.constant 103 : i32 loc("std/mem/slice.lin":103:19)
    %tc1 = arith.constant 19 : i32 loc("std/mem/slice.lin":103:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slice.lin":103:19)
    llvm.unreachable loc("std/mem/slice.lin":103:19)
  ^c1:
    %v26 = arith.ori %v25, %v25 : i1 loc("std/mem/slice.lin":103:19)
    %m27 = "llvm.intr.umul.with.overflow"(%v24, %v18) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/mem/slice.lin":103:19)
    %v27 = llvm.extractvalue %m27[0] : !llvm.struct<(i64, i1)> loc("std/mem/slice.lin":103:19)
    %k2 = llvm.extractvalue %m27[1] : !llvm.struct<(i64, i1)> loc("std/mem/slice.lin":103:19)
    cf.cond_br %k2, ^t2, ^c2 loc("std/mem/slice.lin":103:19)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("std/mem/slice.lin":103:19)
    %tf2 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/mem/slice.lin":103:19)
    %tl2 = arith.constant 103 : i32 loc("std/mem/slice.lin":103:19)
    %tc2 = arith.constant 19 : i32 loc("std/mem/slice.lin":103:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slice.lin":103:19)
    llvm.unreachable loc("std/mem/slice.lin":103:19)
  ^c2:
    %p28 = arith.constant 0 : i64 loc("std/mem/slice.lin":103:19)
    %v28 = arith.addi %v27, %p28 : i64 loc("std/mem/slice.lin":103:19)
    %m29 = "llvm.intr.umul.with.overflow"(%v17, %v18) : (i64, i64) -> !llvm.struct<(i64, i1)> loc("std/mem/slice.lin":103:19)
    %v29 = llvm.extractvalue %m29[0] : !llvm.struct<(i64, i1)> loc("std/mem/slice.lin":103:19)
    %k3 = llvm.extractvalue %m29[1] : !llvm.struct<(i64, i1)> loc("std/mem/slice.lin":103:19)
    cf.cond_br %k3, ^t3, ^c3 loc("std/mem/slice.lin":103:19)
  ^t3:
    %tk3 = arith.constant 0 : i32 loc("std/mem/slice.lin":103:19)
    %tf3 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/mem/slice.lin":103:19)
    %tl3 = arith.constant 103 : i32 loc("std/mem/slice.lin":103:19)
    %tc3 = arith.constant 19 : i32 loc("std/mem/slice.lin":103:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk3, %tf3, %tl3, %tc3) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slice.lin":103:19)
    llvm.unreachable loc("std/mem/slice.lin":103:19)
  ^c3:
    %p30 = arith.constant 0 : i64 loc("std/mem/slice.lin":103:19)
    %v30 = arith.addi %v29, %p30 : i64 loc("std/mem/slice.lin":103:19)
    %v31 = arith.constant 1 : i64 loc("std/mem/slice.lin":103:19)
    %v32 = arith.addi %v29, %v31 : i64 loc("std/mem/slice.lin":103:19)
    %k4 = arith.cmpi ult, %v32, %v29 : i64 loc("std/mem/slice.lin":103:19)
    cf.cond_br %k4, ^t4, ^c4 loc("std/mem/slice.lin":103:19)
  ^t4:
    %tk4 = arith.constant 0 : i32 loc("std/mem/slice.lin":103:19)
    %tf4 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/mem/slice.lin":103:19)
    %tl4 = arith.constant 103 : i32 loc("std/mem/slice.lin":103:19)
    %tc4 = arith.constant 19 : i32 loc("std/mem/slice.lin":103:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slice.lin":103:19)
    llvm.unreachable loc("std/mem/slice.lin":103:19)
  ^c4:
    %p33 = arith.constant 0 : i64 loc("std/mem/slice.lin":103:19)
    %v33 = arith.addi %v32, %p33 : i64 loc("std/mem/slice.lin":103:19)
    %v34 = arith.cmpi ule, %v32, %v27 : i64 loc("std/mem/slice.lin":103:19)
    %k5z = arith.constant true loc("std/mem/slice.lin":103:19)
    %k5 = arith.xori %v34, %k5z : i1 loc("std/mem/slice.lin":103:19)
    cf.cond_br %k5, ^t5, ^c5 loc("std/mem/slice.lin":103:19)
  ^t5:
    %tk5 = arith.constant 6 : i32 loc("std/mem/slice.lin":103:19)
    %tf5 = llvm.mlir.addressof @linea_file3 : !llvm.ptr loc("std/mem/slice.lin":103:19)
    %tl5 = arith.constant 103 : i32 loc("std/mem/slice.lin":103:19)
    %tc5 = arith.constant 19 : i32 loc("std/mem/slice.lin":103:19)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk5, %tf5, %tl5, %tc5) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/slice.lin":103:19)
    llvm.unreachable loc("std/mem/slice.lin":103:19)
  ^c5:
    %v35 = arith.ori %v34, %v34 : i1 loc("std/mem/slice.lin":103:19)
    %v36 = arith.addi %v21, %v29 : i64 loc("std/mem/slice.lin":103:19)
    %ib37 = llvm.inttoptr %v21 : i64 to !llvm.ptr loc("std/mem/slice.lin":103:19)
    %v37 = llvm.getelementptr %ib37[%v29] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slice.lin":103:19)
    llvm.store %v37, %v15 : !llvm.ptr, !llvm.ptr loc("std/mem/slice.lin":103:13)
    cf.br ^b3 loc("std/mem/slice.lin":100:9)
  ^b3:
    %rl42 = arith.constant 16 : i64 loc("std/mem/slice.lin":100:9)
    "llvm.intr.memcpy"(%sret, %s2, %rl42) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> () loc("std/mem/slice.lin":100:9)
    func.return loc("std/mem/slice.lin":100:9)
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
  func.func private @"lin.std.mem.SystemAllocator;std.mem;Allocator.dispose"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 32 : i64
    %s0 = llvm.alloca %z0 x i8 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z1 = arith.constant 1 : i64
    %s1 = llvm.alloca %z1 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z2 = arith.constant 1 : i64
    %s2 = llvm.alloca %z2 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z3 = arith.constant 1 : i64
    %s3 = llvm.alloca %z3 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %z4 = arith.constant 1 : i64
    %s4 = llvm.alloca %z4 x i64 {alignment = 8 : i64} : (i64) -> !llvm.ptr
    %pl0 = arith.constant 32 : i64
    "llvm.intr.memcpy"(%s0, %a0, %pl0) <{isVolatile = false}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
    cf.br ^b0
  ^b0:
    %v1 = arith.constant 0 : i64 loc("std/mem/allocator.lin":116:48)
    %v2 = arith.constant 0 : i64 loc("std/mem/allocator.lin":116:34)
    %v4 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":116:34)
    %v5 = arith.constant 8 : i64 loc("std/mem/allocator.lin":116:34)
    %v6 = llvm.getelementptr %s0[%v5] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/allocator.lin":116:34)
    %v7 = llvm.load %v6 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":116:34)
    %v8 = arith.cmpi ule, %v1, %v7 : i64 loc("std/mem/allocator.lin":116:34)
    %k1z = arith.constant true loc("std/mem/allocator.lin":116:34)
    %k1 = arith.xori %v8, %k1z : i1 loc("std/mem/allocator.lin":116:34)
    cf.cond_br %k1, ^t1, ^c1 loc("std/mem/allocator.lin":116:34)
  ^t1:
    %tk1 = arith.constant 6 : i32 loc("std/mem/allocator.lin":116:34)
    %tf1 = llvm.mlir.addressof @linea_file8 : !llvm.ptr loc("std/mem/allocator.lin":116:34)
    %tl1 = arith.constant 116 : i32 loc("std/mem/allocator.lin":116:34)
    %tc1 = arith.constant 34 : i32 loc("std/mem/allocator.lin":116:34)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk1, %tf1, %tl1, %tc1) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/allocator.lin":116:34)
    llvm.unreachable loc("std/mem/allocator.lin":116:34)
  ^c1:
    %v9 = arith.ori %v8, %v8 : i1 loc("std/mem/allocator.lin":116:34)
    %v10 = arith.addi %v4, %v1 : i64 loc("std/mem/allocator.lin":116:34)
    %k2 = arith.cmpi ult, %v10, %v4 : i64 loc("std/mem/allocator.lin":116:34)
    cf.cond_br %k2, ^t2, ^c2 loc("std/mem/allocator.lin":116:34)
  ^t2:
    %tk2 = arith.constant 0 : i32 loc("std/mem/allocator.lin":116:34)
    %tf2 = llvm.mlir.addressof @linea_file8 : !llvm.ptr loc("std/mem/allocator.lin":116:34)
    %tl2 = arith.constant 116 : i32 loc("std/mem/allocator.lin":116:34)
    %tc2 = arith.constant 34 : i32 loc("std/mem/allocator.lin":116:34)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk2, %tf2, %tl2, %tc2) : (i32, !llvm.ptr, i32, i32) -> () loc("std/mem/allocator.lin":116:34)
    llvm.unreachable loc("std/mem/allocator.lin":116:34)
  ^c2:
    %p11 = arith.constant 0 : i64 loc("std/mem/allocator.lin":116:34)
    %v11 = arith.addi %v10, %p11 : i64 loc("std/mem/allocator.lin":116:34)
    llvm.store %v10, %s1 : i64, !llvm.ptr loc("std/mem/allocator.lin":116:9)
    %v13 = llvm.load %s1 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":117:32)
    %v14 = func.call @"lin.std.mem.address;raw[UInt8]"(%v13) : (i64) -> i64 loc("std/mem/allocator.lin":117:20)
    %v16 = arith.constant 16 : i64 loc("std/mem/allocator.lin":117:37)
    %v17 = llvm.getelementptr %s0[%v16] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/allocator.lin":117:37)
    %v18 = llvm.load %v17 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":117:37)
    %v19 = arith.constant 8 : i64 loc("std/mem/allocator.lin":117:50)
    func.call @linea_free(%v14, %v18, %v19) : (i64, i64, i64) -> () loc("std/mem/allocator.lin":117:9)
    %v20 = arith.constant 0 : i64 loc("std/mem/allocator.lin":117:9)
    %v22 = arith.constant 0 : i64 loc("std/mem/allocator.lin":118:9)
    %v24 = llvm.load %s0 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":118:9)
    llvm.store %v24, %s2 : i64, !llvm.ptr loc("std/mem/allocator.lin":118:9)
    %v26 = arith.constant 8 : i64 loc("std/mem/allocator.lin":118:9)
    %v27 = llvm.getelementptr %s0[%v26] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/allocator.lin":118:9)
    %v28 = llvm.load %v27 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":118:9)
    llvm.store %v28, %s3 : i64, !llvm.ptr loc("std/mem/allocator.lin":118:9)
    %v30 = arith.constant 16 : i64 loc("std/mem/allocator.lin":118:9)
    %v31 = llvm.getelementptr %s0[%v30] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/allocator.lin":118:9)
    %v32 = llvm.load %v31 : !llvm.ptr -> i64 loc("std/mem/allocator.lin":118:9)
    llvm.store %v32, %s4 : i64, !llvm.ptr loc("std/mem/allocator.lin":118:9)
    %v34 = arith.constant 32 : i64 loc("std/mem/allocator.lin":118:9)
    %v35 = llvm.getelementptr %s0[%v34] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/allocator.lin":118:9)
    %v36 = arith.constant 0 : i64 loc("std/mem/allocator.lin":113:49)
    func.return %v36 : i64 loc("std/mem/allocator.lin":113:49)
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
    %tf1 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":25:14)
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
    %tf2 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":25:14)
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
    %tf3 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":25:19)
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
    %tf4 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":25:19)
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
    %tf5 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":26:15)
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
    %tf1 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":11:17)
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
    %tf2 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":11:27)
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
    %tf3 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":13:15)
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
    %tf4 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":17:38)
    %tl4 = arith.constant 17 : i32 loc("std/fmt/decimal.lin":17:38)
    %tc4 = arith.constant 38 : i32 loc("std/fmt/decimal.lin":17:38)
    func.call @linea_fiber_restrict_current() : () -> ()
    func.call @linea_trap(%tk4, %tf4, %tl4, %tc4) : (i32, !llvm.ptr, i32, i32) -> () loc("std/fmt/decimal.lin":17:38)
    llvm.unreachable loc("std/fmt/decimal.lin":17:38)
  ^c4:
    %p34 = arith.constant 0 : i64 loc("std/fmt/decimal.lin":17:38)
    %v34 = arith.addi %v33, %p34 : i64 loc("std/fmt/decimal.lin":17:38)
    func.call @"lin.std.text;Str.slice"(%rs35, %v29, %v30, %v34) : (!llvm.ptr, !llvm.ptr, i64, i64) -> () loc("std/fmt/decimal.lin":17:5)
    %ba37 = llvm.mlir.addressof @linea_str52 : !llvm.ptr loc("std/fmt/decimal.lin":17:53)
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
    %tf1 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":35:14)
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
    %tf2 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":35:19)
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
    %tf3 = llvm.mlir.addressof @linea_file15 : !llvm.ptr loc("std/fmt/decimal.lin":36:15)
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
  func.func private @"lin.std.mem;Storage[UInt8,std.mem.SystemAllocator].capacity"(%a0: !llvm.ptr) -> i64 attributes {llvm.linkage = #llvm.linkage<internal>, passthrough = [["probe-stack", "inline-asm"]]} {
    %z0 = arith.constant 1 : i64
    %s0 = llvm.alloca %z0 x !llvm.ptr {alignment = 8 : i64} : (i64) -> !llvm.ptr
    llvm.store %a0, %s0 : !llvm.ptr, !llvm.ptr
    cf.br ^b0
  ^b0:
    %v0 = llvm.load %s0 : !llvm.ptr -> !llvm.ptr loc("std/mem/slots.lin":56:9)
    %v1 = arith.constant 56 : i64 loc("std/mem/slots.lin":56:9)
    %v2 = llvm.getelementptr %v0[%v1] : (!llvm.ptr, i64) -> !llvm.ptr, i8 loc("std/mem/slots.lin":56:9)
    %v3 = llvm.load %v2 : !llvm.ptr -> i64 loc("std/mem/slots.lin":56:9)
    func.return %v3 : i64 loc("std/mem/slots.lin":56:9)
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
    %tf1 = llvm.mlir.addressof @linea_file4 : !llvm.ptr loc("std/option/option.lin":319:9)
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
  func.func @main(%argc: i32, %argv: !llvm.ptr) -> i32 {
    func.call @linea_set_args(%argc, %argv) : (i32, !llvm.ptr) -> ()
    %status = func.call @"lin.;main"() : () -> i64
    %status32 = arith.trunci %status : i64 to i32
    func.return %status32 : i32
  }
}
