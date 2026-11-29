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
/^  }$/ { current="" }
END {
 for(f in definitions) if(arithmetic(f)) {
  vector[f]=wf_count(f,"addf","f32",1);scalar[f]=wf_count(f,"addf","f32",0)
  nan[f]=wf_count(f,"cmpf:uno","f32",1);canonical[f]=nan[f];selected[f]=wf_count(f,"select","f32",1)
  scalar_nan[f]=wf_count(f,"cmpf:uno","f32",0);loaded[f]=wf_count(f,"load","f32",1);stored[f]=wf_count(f,"store","f32",1)
  wf_require(f,"addf","f32",4,1)
 }
 if(addresses!=3) fail("expected three authored generic function addresses")
 if(targets[1]==targets[2] || targets[1]!=targets[3]) fail("explicit plain/requested/plain choices collapsed")
 for(i=1;i<=3;i++) if(definitions[targets[i]]!=1 || edges[targets[i]]!=1) fail("selected function body or arithmetic edge missing")
 p=callees[targets[1]]; q=callees[targets[2]]
 if(p==q || callees[targets[3]]!=p) fail("selected arithmetic targets collapsed")
 if(definitions[p]!=1 || scalar[p]<1 || vector[p] || scalar_nan[p]<1) fail("ordinary arithmetic control changed")
 if(definitions[q]!=1 || vector[q]!=1 || scalar[q] || nan[q]!=1 || canonical[q]!=1 || selected[q]!=1 || loaded[q]!=2 || stored[q]!=1) fail("explicit target lacks strict requested addition")
 if(failed) exit 1
 print "explicit plain/requested/plain function values retain selected targets"
 print "ordinary pointer ABI and strict per-lane vector arithmetic retained"
}
