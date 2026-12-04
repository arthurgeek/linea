// Normalize the integer to the top bit of one word and round the discarded
// eight bits to nearest, ties to even. Zero is selected without a shift of 32.
spirv.func @linea_u32_to_f32(%value: i32) -> i32 "None" attributes {sym_visibility = "private"} {
  %zero = spirv.Constant 0 : i32
  %one = spirv.Constant 1 : i32
  %eight = spirv.Constant 8 : i32
  %fraction_width = spirv.Constant 23 : i32
  %last_bit = spirv.Constant 31 : i32
  %exponent_bias_minus_one = spirv.Constant 126 : i32
  %halfway = spirv.Constant 128 : i32
  %discard_mask = spirv.Constant 255 : i32
  %nonzero = spirv.INotEqual %value, %zero : i32
  %highest = spirv.GL.FindUMsb %value : i32
  %highest_or_zero = spirv.Select %nonzero, %highest, %zero : i1, i32
  %shift = spirv.ISub %last_bit, %highest_or_zero : i32
  %normalized = spirv.ShiftLeftLogical %value, %shift : i32, i32
  %significand = spirv.ShiftRightLogical %normalized, %eight : i32, i32
  %discarded = spirv.BitwiseAnd %normalized, %discard_mask : i32
  %above_half = spirv.UGreaterThan %discarded, %halfway : i32
  %at_half = spirv.IEqual %discarded, %halfway : i32
  %low_bit = spirv.BitwiseAnd %significand, %one : i32
  %odd = spirv.INotEqual %low_bit, %zero : i32
  %ties_up = spirv.LogicalAnd %at_half, %odd : i1
  %round_up = spirv.LogicalOr %above_half, %ties_up : i1
  %round = spirv.Select %round_up, %one, %zero : i1, i32
  %rounded = spirv.IAdd %significand, %round : i32
  // Adding the leading bit supplies the final exponent increment. A 25-bit
  // rounded significand carries into the next exponent the same way.
  %exponent_base = spirv.IAdd %highest_or_zero, %exponent_bias_minus_one : i32
  %exponent_bits = spirv.ShiftLeftLogical %exponent_base, %fraction_width : i32, i32
  %bits = spirv.IAdd %exponent_bits, %rounded : i32
  %result = spirv.Select %nonzero, %bits, %zero : i1, i32
  spirv.ReturnValue %result : i32
}
