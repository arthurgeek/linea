# A valid scalar-typed but unrelated parameter source inside the actual Q body.
/^  func.func / {active=($0 ~ /broadcast_kernel;divide.*[$]2421simd/)}
active && /^[ \t]*%[^ ]+ = vector[.]broadcast / {
 print "    %unrelated_scalar = arith.constant 0.000000e+00 : f32"
 sub(/vector[.]broadcast %[^ ]+/,"vector.broadcast %unrelated_scalar");changed++
}
{print}
/^  }$/ {active=0}
END {if(changed!=1)exit 1}
