; Verifier-valid def-use checker control, not native memory qualification.
declare i64 @linea_alloc(i64, i64)
define i32 @main() {
  %temporary = alloca [516 x i8], align 16
  %source_owner = call i64 @linea_alloc(i64 520, i64 8)
  %output_owner = call i64 @linea_alloc(i64 520, i64 8)
  %source_address = add i64 %source_owner, 4
  %output_address = add i64 %output_owner, 4
  %source = inttoptr i64 %source_address to ptr
  %output = inttoptr i64 %output_address to ptr
  %value = load <4 x float>, ptr %source, align 4
  store <4 x float> %value, ptr %temporary, align 16
  %saved = load <4 x float>, ptr %temporary, align 16
  store <4 x float> %saved, ptr %output, align 4
  ret i32 0
}
