# Scope all checks to the three authored function addresses and their actual
# arithmetic callees; unrelated vector instructions cannot satisfy this gate.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function generic(name) { return name ~ /^lin[.];generic_twice\[/ }
function arithmetic(name) { return name ~ /^lin[.][[]Float32;4[]];;Compute[.]twice/ }
function fail(message) { print "explicit function value: " message > "/dev/stderr"; failed=1 }
/^  func.func .*@".*[{]$/ {
 current=symbol($0)
 if(generic(current)||arithmetic(current)) {
  definitions[current]++
  if($0 !~ /[(]%sret: !llvm[.]ptr, %a0: !llvm[.]ptr[)] attributes/) fail("ordinary function ABI changed")
 }
}
current=="lin.;main" && /func.constant @"/ {
 target=symbol($0)
 if(generic(target)) {
  targets[++addresses]=target
  if($0 !~ /: [(]!llvm[.]ptr, !llvm[.]ptr[)] -> [(][)]/) fail("function address signature changed")
 }
}
generic(current) && /func.call @"/ {
 target=symbol($0)
 if(arithmetic(target)) { callees[current]=target; edges[current]++ }
}
arithmetic(current) {
 if($3=="arith.addf") {
  if($0 ~ /: vector<4xf32>( loc[(]|$)/) vector[current]++
  else if($0 ~ /: f32( loc[(]|$)/) scalar[current]++
  else fail("arithmetic shape changed")
 }
 if($0 ~ /arith.cmpf uno/ && $0 ~ /: vector<4xf32>/) nan[current]++
 if($0 ~ /arith.constant dense<0x7FC00000> : vector<4xf32>/) canonical[current]++
 if($0 ~ /arith.select/ && $0 ~ /vector<4xi1>, vector<4xf32>/) selected[current]++
 if($0 ~ /arith.cmpf uno/ && $0 ~ /: f32( loc[(]|$)/) scalar_nan[current]++
 if($0 ~ /llvm.load/ && $0 ~ /-> vector</) {
  if($0 !~ /alignment = 4 : i64.*-> vector<4xf32>/) fail("array input extent or alignment changed")
  loaded[current]++
 }
 if($0 ~ /llvm.store/ && $0 ~ /: vector</) {
  if($0 !~ /alignment = 4 : i64.*: vector<4xf32>/) fail("array output extent or alignment changed")
  stored[current]++
 }
 if($0 ~ /tensor<|fastmath|reassoc|arith.fma/) fail("strict floating semantics changed")
}
/^  }$/ { current="" }
END {
 if(addresses!=3) fail("expected three authored generic function addresses")
 if(targets[1]==targets[2] || targets[1]!=targets[3]) fail("explicit plain/requested/plain choices collapsed")
 for(i=1;i<=3;i++) if(definitions[targets[i]]!=1 || edges[targets[i]]!=1) fail("selected function body or arithmetic edge missing")
 p=callees[targets[1]]; q=callees[targets[2]]
 if(p==q || callees[targets[3]]!=p) fail("selected arithmetic targets collapsed")
 if(definitions[p]!=1 || scalar[p]<1 || vector[p] || scalar_nan[p]<1) fail("ordinary arithmetic control changed")
 if(definitions[q]!=1 || vector[q]!=1 || scalar[q] || nan[q]!=1 || canonical[q]!=1 || selected[q]!=1 || loaded[q]!=2 || stored[q]!=1) fail("explicit target lacks strict packed addition")
 if(failed) exit 1
 print "explicit plain/requested/plain function values retain selected targets"
 print "ordinary pointer ABI and strict per-lane vector arithmetic retained"
}
