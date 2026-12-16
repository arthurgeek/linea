// Keep the top 32 bits when the high word is nonzero and fold everything
// discarded below them into the low bit. The retained word has eight bits
// below the Float32 significand, so the low bit preserves ties-to-even.
spirv.func @linea_u64_to_f32(%value: i64) -> i32 "None" attributes {sym_visibility = "private"} {
  %zero = spirv.Constant 0 : i32
  %one = spirv.Constant 1 : i32
  %word_width = spirv.Constant 32 : i32
  %fraction_width = spirv.Constant 23 : i32
  %high_bits = spirv.ShiftRightLogical %value, %word_width : i64, i32
  %high_word = spirv.UConvert %high_bits : i64 to i32
  %has_high_word = spirv.INotEqual %high_word, %zero : i32
  %nonzero_word = spirv.Select %has_high_word, %high_word, %one : i1, i32
  %highest = spirv.GL.FindUMsb %nonzero_word : i32
  %high_width = spirv.IAdd %highest, %one : i32
  %shift = spirv.Select %has_high_word, %high_width, %zero : i1, i32
  %top = spirv.ShiftRightLogical %value, %shift : i64, i32
  %top_word = spirv.UConvert %top : i64 to i32
  %restored = spirv.ShiftLeftLogical %top, %shift : i64, i32
  %discarded = spirv.INotEqual %restored, %value : i64
  %sticky = spirv.Select %discarded, %one, %zero : i1, i32
  %jammed = spirv.BitwiseOr %top_word, %sticky : i32
  %rounded = spirv.FunctionCall @linea_u32_to_f32(%jammed) : (i32) -> i32
  %exponent_increment = spirv.ShiftLeftLogical %shift, %fraction_width : i32, i32
  %result = spirv.IAdd %rounded, %exponent_increment : i32
  spirv.ReturnValue %result : i32
}
