// Strict round-to-nearest, ties-to-even binary64 division over integer bits.
// Vulkan's native floating divide cannot establish the required rounding.
// No Float64 capability, floating operation, or integer divide is used here.

spirv.func @linea_f64_div_shift(%significand: i64) -> i32 "None" attributes {sym_visibility = "private"} {
  // A nonzero binary64 significand has at most 53 bits. Scan one i32 half
  // and return the distance of its highest set bit from bit 52.
  %half = spirv.Constant 32 : i32
  %high_word = spirv.ShiftRightLogical %significand, %half : i64, i32
  %high = spirv.UConvert %high_word : i64 to i32
  %low = spirv.UConvert %significand : i64 to i32
  %zero = spirv.Constant 0 : i32
  %upper = spirv.INotEqual %high, %zero : i32
  %bits = spirv.Select %upper, %high, %low : i1, i32
  %highest = spirv.GL.FindUMsb %bits : i32
  %upper_target = spirv.Constant 20 : i32
  %lower_target = spirv.Constant 52 : i32
  %target = spirv.Select %upper, %upper_target, %lower_target : i1, i32
  %distance = spirv.ISub %target, %highest : i32
  spirv.ReturnValue %distance : i32
}

spirv.func @linea_f64_div_pack(%sign: i64, %exponent: i32, %extended: i64) -> i64 "None" attributes {sym_visibility = "private"} {
  // The leading bit is at bit 55. Shift subnormal results before rounding
  // and keep a sticky bit so the answer rounds once even at the boundary.
  %zero = spirv.Constant 0 : i64
  %one = spirv.Constant 1 : i64
  %zero32 = spirv.Constant 0 : i32
  %one32 = spirv.Constant 1 : i32
  %subnormal = spirv.SLessThan %exponent, %one32 : i32
  %subnormal_shift = spirv.ISub %one32, %exponent : i32
  %distance = spirv.Select %subnormal, %subnormal_shift, %zero32 : i1, i32
  %word_mask = spirv.Constant 63 : i32
  %narrow_shift = spirv.BitwiseAnd %distance, %word_mask : i32
  %shifted = spirv.ShiftRightLogical %extended, %narrow_shift : i64, i32
  %low_limit = spirv.ShiftLeftLogical %one, %narrow_shift : i64, i32
  %low_mask = spirv.ISub %low_limit, %one : i64
  %low = spirv.BitwiseAnd %extended, %low_mask : i64
  %lost = spirv.INotEqual %low, %zero : i64
  %sticky = spirv.Select %lost, %one, %zero : i1, i64
  %short_jam = spirv.BitwiseOr %shifted, %sticky : i64
  %all_lost = spirv.UGreaterThan %distance, %word_mask : i32
  // extended is nonzero, so shifting all of it leaves only the sticky bit.
  %jammed = spirv.Select %all_lost, %one, %short_jam : i1, i64
  %biased = spirv.Select %subnormal, %one32, %exponent : i1, i32

  %three = spirv.Constant 3 : i32
  %fraction = spirv.ShiftRightLogical %jammed, %three : i64, i32
  %seven = spirv.Constant 7 : i64
  %tail = spirv.BitwiseAnd %jammed, %seven : i64
  %half = spirv.Constant 4 : i64
  %above_half = spirv.UGreaterThan %tail, %half : i64
  %at_half = spirv.IEqual %tail, %half : i64
  %parity = spirv.BitwiseAnd %fraction, %one : i64
  %odd = spirv.INotEqual %parity, %zero : i64
  %tie_odd = spirv.LogicalAnd %at_half, %odd : i1
  %round_up = spirv.LogicalOr %above_half, %tie_odd : i1
  %increment = spirv.Select %round_up, %one, %zero : i1, i64
  %rounded = spirv.IAdd %fraction, %increment : i64

  // A rounded significand can carry into the next exponent. The same
  // hidden-bit test encodes both subnormals and a carry to smallest normal.
  %carry_limit = spirv.Constant 9007199254740992 : i64
  %carry = spirv.IEqual %rounded, %carry_limit : i64
  %raised_fraction = spirv.ShiftRightLogical %rounded, %one32 : i64, i32
  %significand = spirv.Select %carry, %raised_fraction, %rounded : i1, i64
  %raise = spirv.Select %carry, %one32, %zero32 : i1, i32
  %normal_exp = spirv.IAdd %biased, %raise : i32
  %hidden = spirv.Constant 4503599627370496 : i64
  %small = spirv.ULessThan %significand, %hidden : i64
  %encoded_exp = spirv.Select %small, %zero32, %normal_exp : i1, i32
  %wide_exp = spirv.UConvert %encoded_exp : i32 to i64
  %exp_shift = spirv.Constant 52 : i32
  %exp_bits = spirv.ShiftLeftLogical %wide_exp, %exp_shift : i64, i32
  %fraction_mask = spirv.Constant 4503599627370495 : i64
  %fraction_bits = spirv.BitwiseAnd %significand, %fraction_mask : i64
  %finite_bits = spirv.BitwiseOr %exp_bits, %fraction_bits : i64
  %infinity_exponent = spirv.Constant 2047 : i32
  %overflow = spirv.SGreaterThanEqual %encoded_exp, %infinity_exponent : i32
  %infinity = spirv.Constant 9218868437227405312 : i64
  %magnitude = spirv.Select %overflow, %infinity, %finite_bits : i1, i64
  %answer = spirv.BitwiseOr %sign, %magnitude : i64
  spirv.ReturnValue %answer : i64
}

spirv.func @linea_f64_div(%a: i64, %b: i64) -> i64 "None" attributes {sym_visibility = "private"} {
  %quotient = spirv.Variable : !spirv.ptr<i64, Function>
  %remainder = spirv.Variable : !spirv.ptr<i64, Function>
  %step = spirv.Variable : !spirv.ptr<i32, Function>
  %zero = spirv.Constant 0 : i64
  %one = spirv.Constant 1 : i64
  %zero32 = spirv.Constant 0 : i32
  %one32 = spirv.Constant 1 : i32
  %magnitude_mask = spirv.Constant 9223372036854775807 : i64
  %sign_mask = spirv.Constant -9223372036854775808 : i64
  %infinity = spirv.Constant 9218868437227405312 : i64
  %mag_a = spirv.BitwiseAnd %a, %magnitude_mask : i64
  %mag_b = spirv.BitwiseAnd %b, %magnitude_mask : i64
  %signs = spirv.BitwiseXor %a, %b : i64
  %sign = spirv.BitwiseAnd %signs, %sign_mask : i64

  %a_zero = spirv.IEqual %mag_a, %zero : i64
  %b_zero = spirv.IEqual %mag_b, %zero : i64
  %a_special = spirv.UGreaterThanEqual %mag_a, %infinity : i64
  %b_special = spirv.UGreaterThanEqual %mag_b, %infinity : i64
  %any_zero = spirv.LogicalOr %a_zero, %b_zero : i1
  %any_special = spirv.LogicalOr %a_special, %b_special : i1
  %special_case = spirv.LogicalOr %any_zero, %any_special : i1
  spirv.mlir.selection {
    spirv.BranchConditional %special_case, ^special, ^ordinary
  ^special:
    %a_nan = spirv.UGreaterThan %mag_a, %infinity : i64
    %b_nan = spirv.UGreaterThan %mag_b, %infinity : i64
    %any_nan = spirv.LogicalOr %a_nan, %b_nan : i1
    %both_zero = spirv.LogicalAnd %a_zero, %b_zero : i1
    %both_special = spirv.LogicalAnd %a_special, %b_special : i1
    %indeterminate = spirv.LogicalOr %both_zero, %both_special : i1
    %nan_result = spirv.LogicalOr %any_nan, %indeterminate : i1
    %infinite_result = spirv.LogicalOr %a_special, %b_zero : i1
    %absolute = spirv.Select %infinite_result, %infinity, %zero : i1, i64
    %signed = spirv.BitwiseOr %sign, %absolute : i64
    %canonical_nan = spirv.Constant 9221120237041090560 : i64
    %result = spirv.Select %nan_result, %canonical_nan, %signed : i1, i64
    spirv.ReturnValue %result : i64
  ^ordinary:
    spirv.mlir.merge
  }

  // Both inputs are finite and nonzero. Restore the implicit normal bit,
  // normalize subnormal significands, and carry their adjusted exponents.
  %exp_shift = spirv.Constant 52 : i32
  %hidden = spirv.Constant 4503599627370496 : i64
  %fraction_mask = spirv.Constant 4503599627370495 : i64
  %a_exp_wide = spirv.ShiftRightLogical %mag_a, %exp_shift : i64, i32
  %b_exp_wide = spirv.ShiftRightLogical %mag_b, %exp_shift : i64, i32
  %a_exp = spirv.UConvert %a_exp_wide : i64 to i32
  %b_exp = spirv.UConvert %b_exp_wide : i64 to i32
  %a_normal = spirv.INotEqual %a_exp, %zero32 : i32
  %b_normal = spirv.INotEqual %b_exp, %zero32 : i32
  %a_hidden = spirv.Select %a_normal, %hidden, %zero : i1, i64
  %b_hidden = spirv.Select %b_normal, %hidden, %zero : i1, i64
  %a_fraction = spirv.BitwiseAnd %mag_a, %fraction_mask : i64
  %b_fraction = spirv.BitwiseAnd %mag_b, %fraction_mask : i64
  %a_significand = spirv.BitwiseOr %a_fraction, %a_hidden : i64
  %b_significand = spirv.BitwiseOr %b_fraction, %b_hidden : i64
  %a_shift = spirv.FunctionCall @linea_f64_div_shift(%a_significand) : (i64) -> i32
  %b_shift = spirv.FunctionCall @linea_f64_div_shift(%b_significand) : (i64) -> i32
  %a_effective_exp = spirv.Select %a_normal, %a_exp, %one32 : i1, i32
  %b_effective_exp = spirv.Select %b_normal, %b_exp, %one32 : i1, i32
  %a_exp_adjusted = spirv.ISub %a_effective_exp, %a_shift : i32
  %b_exp_adjusted = spirv.ISub %b_effective_exp, %b_shift : i32
  %a_normalized = spirv.ShiftLeftLogical %a_significand, %a_shift : i64, i32
  %divisor = spirv.ShiftLeftLogical %b_significand, %b_shift : i64, i32

  // Normalize the quotient to [1, 2) before peeling off its leading one.
  %below_one = spirv.ULessThan %a_normalized, %divisor : i64
  %a_doubled = spirv.ShiftLeftLogical %a_normalized, %one32 : i64, i32
  %numerator = spirv.Select %below_one, %a_doubled, %a_normalized : i1, i64
  %difference = spirv.ISub %a_exp_adjusted, %b_exp_adjusted : i32
  %bias = spirv.Constant 1023 : i32
  %quotient_exp = spirv.IAdd %difference, %bias : i32
  %below_adjustment = spirv.Select %below_one, %one32, %zero32 : i1, i32
  %exponent = spirv.ISub %quotient_exp, %below_adjustment : i32

  // Restoring division extracts the next 55 binary digits. At each step
  // the remainder is below a 53-bit divisor, so doubling fits 54 bits.
  // The quotient starts at 1 and grows to at most 56 bits.
  %initial_remainder = spirv.ISub %numerator, %divisor : i64
  %rounds = spirv.Constant 55 : i32
  spirv.Store "Function" %quotient, %one : i64
  spirv.Store "Function" %remainder, %initial_remainder : i64
  spirv.Store "Function" %step, %zero32 : i32
  spirv.mlir.loop {
    spirv.Branch ^header
  ^header:
    %position = spirv.Load "Function" %step : i32
    %more = spirv.ULessThan %position, %rounds : i32
    spirv.BranchConditional %more, ^body, ^done
  ^body:
    %prior_remainder = spirv.Load "Function" %remainder : i64
    %doubled = spirv.ShiftLeftLogical %prior_remainder, %one32 : i64, i32
    %subtract = spirv.UGreaterThanEqual %doubled, %divisor : i64
    %difference_remainder = spirv.ISub %doubled, %divisor : i64
    %next_remainder = spirv.Select %subtract, %difference_remainder, %doubled : i1, i64
    %bit = spirv.Select %subtract, %one, %zero : i1, i64
    %prefix = spirv.Load "Function" %quotient : i64
    %shifted_prefix = spirv.ShiftLeftLogical %prefix, %one32 : i64, i32
    %next_quotient = spirv.BitwiseOr %shifted_prefix, %bit : i64
    spirv.Store "Function" %quotient, %next_quotient : i64
    spirv.Store "Function" %remainder, %next_remainder : i64
    spirv.Branch ^continue
  ^continue:
    %next_step = spirv.IAdd %position, %one32 : i32
    spirv.Store "Function" %step, %next_step : i32
    spirv.Branch ^header
  ^done:
    spirv.mlir.merge
  }
  %quotient_bits = spirv.Load "Function" %quotient : i64
  %remaining = spirv.Load "Function" %remainder : i64
  %inexact = spirv.INotEqual %remaining, %zero : i64
  %sticky = spirv.Select %inexact, %one, %zero : i1, i64
  %extended = spirv.BitwiseOr %quotient_bits, %sticky : i64
  %answer = spirv.FunctionCall @linea_f64_div_pack(%sign, %exponent, %extended) : (i64, i32, i64) -> i64
  spirv.ReturnValue %answer : i64
}
