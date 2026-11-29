# A valid scalar-typed but unrelated parameter source inside the actual Q body.
/^  func.func / {active=($0 ~ /broadcast_kernel;divide.*[$]21simd/)}
active && /^[ \t]*%[^ ]+ = arith[.]divf / {
 print "    %unrelated_scalar = arith.constant 0.000000e+00 : f32"
 sub(/arith[.]divf %[^,]+,/,"arith.divf %unrelated_scalar,");changed++
}
{print}
/^  }$/ {active=0}
END {if(changed!=1)exit 1}
