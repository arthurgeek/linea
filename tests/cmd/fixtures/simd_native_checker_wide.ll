; Verifier-valid arithmetic-width control. Four exact scalar-aligned memory
; lanes are expanded to eight SSA lanes; unused lanes never reach memory.
define i64 @"lin.;main"() {
  %source = alloca [4 x float], align 4
  %input = alloca [4 x float], align 4
  %requested = alloca [4 x float], align 4
  %factors = alloca [4 x float], align 4
  %plain_result = alloca [4 x float], align 4
  %packed_result = alloca [4 x float], align 4
  %observed_plain = alloca [4 x float], align 4
  %observed_packed = alloca [4 x float], align 4
  store <4 x float> <float 1.0, float 2.0, float 3.0, float 4.0>, ptr %source, align 4
  call void @"lin.std.bench;black_box[[Float32;4]]"(ptr %input, ptr %source)
  call void @"lin.std.bench;black_box[[Float32;4]]$21simd[1]"(ptr %requested, ptr %input)
  call void @"lin.std.bench;black_box[[Float32;4]]"(ptr %factors, ptr %source)
  call void @"lin.array_kernel;step"(ptr %plain_result, ptr %input, ptr %factors)
  call void @"lin.std.bench;black_box[[Float32;4]]"(ptr %observed_plain, ptr %plain_result)
  call void @"lin.array_kernel;step$21simd[10]"(ptr %packed_result, ptr %requested, ptr %factors)
  call void @"lin.std.bench;black_box[[Float32;4]]$21simd[1]"(ptr %observed_packed, ptr %packed_result)
  ret i64 0
}
define void @"lin.array_kernel;step"(ptr %out, ptr %left, ptr %right) {
  %x = load float, ptr %left, align 4
  %factor = load float, ptr %right, align 4
  %product = fmul float %x, %factor
  %answer = fadd float %product, %x
  store float %answer, ptr %out, align 4
  ret void
}
define void @"lin.array_kernel;step$21simd[10]"(ptr %out, ptr %left, ptr %right) {
  %x4 = load <4 x float>, ptr %left, align 4
  %factor4 = load <4 x float>, ptr %right, align 4
  %x = shufflevector <4 x float> %x4, <4 x float> poison, <8 x i32> <i32 0, i32 1, i32 2, i32 3, i32 poison, i32 poison, i32 poison, i32 poison>
  %factor = shufflevector <4 x float> %factor4, <4 x float> poison, <8 x i32> <i32 0, i32 1, i32 2, i32 3, i32 poison, i32 poison, i32 poison, i32 poison>
  %product = fmul <8 x float> %x, %factor
  %answer = fadd <8 x float> %product, %x
  %result = shufflevector <8 x float> %answer, <8 x float> poison, <4 x i32> <i32 0, i32 1, i32 2, i32 3>
  store <4 x float> %result, ptr %out, align 4
  ret void
}
define void @"lin.std.bench;black_box[[Float32;4]]"(ptr %out, ptr %value) {
  %x = load <4 x float>, ptr %value, align 4
  store <4 x float> %x, ptr %out, align 4
  call void asm sideeffect "", "r,~{memory}"(ptr %value)
  ret void
}
define void @"lin.std.bench;black_box[[Float32;4]]$21simd[1]"(ptr %out, ptr %value) {
  %x = load <4 x float>, ptr %value, align 4
  store <4 x float> %x, ptr %out, align 4
  call void asm sideeffect "", "r,~{memory}"(ptr %value)
  ret void
}
