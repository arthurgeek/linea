; Synthetic checker input, not native-code qualification evidence.
define internal i64 @"lin.;main"() {
  call void @"lin.std.bench;black_box[[Float32;4]]"(ptr %input, ptr %source)
  call void @"lin.std.bench;black_box[[Float32;4]]$21simd[1]"(ptr %requested, ptr %input)
  call void @"lin.std.bench;black_box[[Float32;4]]"(ptr %factors, ptr %source)
  call void @"lin.array_kernel;step"(ptr %plain_result, ptr %input, ptr %factors)
  call void @"lin.std.bench;black_box[[Float32;4]]"(ptr %observed_plain, ptr %plain_result)
  call void @"lin.array_kernel;step$21simd[10]"(ptr %packed_result, ptr %requested, ptr %factors)
  call void @"lin.std.bench;black_box[[Float32;4]]$21simd[1]"(ptr %observed_packed, ptr %packed_result)
}
define internal void @"lin.array_kernel;step"() {
  %product = fmul float %x, %factor
  %answer = fadd float %product, %x
}
define internal void @"lin.array_kernel;step$21simd[10]"() {
  %product = fmul <2 x float> %x, %factor
  %answer = fadd <2 x float> %product, %x
}
define internal void @"lin.std.bench;black_box[[Float32;4]]"() {
  call void asm sideeffect "", "r,~{memory}"(ptr %value)
}
define internal void @"lin.std.bench;black_box[[Float32;4]]$21simd[1]"() {
  call void asm sideeffect "", "r,~{memory}"(ptr %value)
}
