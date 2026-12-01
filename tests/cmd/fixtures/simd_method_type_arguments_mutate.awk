# Two input passes follow the actual chosen chain independently of body order.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function dispatch(name) { return name ~ /^lin[.];dispatch\[/ }
function made(name) { return name ~ /[.]make([$]|[[]|$)/ }
function doubled(name) { return name ~ /[.]doubled([$]|[[]|$)/ }
function consumer(name) { name=wf_source_name(name); return name ~ /^lin[.]array_kernel;twice([$]21simd\[1\])?$/ }
FNR==1 { current="" }
FNR==NR {
 if($0 ~ /^  func.func .*@".*[{]$/) current=symbol($0)
 if($0 ~ /func.call @"/) {
  target=symbol($0)
  if(current=="lin.;main" && dispatch(target)) { first_calls++; if(first_calls==1) plain=target; if(first_calls==2) requested=target }
  if(dispatch(current) && made(target)) make_target[current]=target
  if(made(current) && doubled(target)) double_target[current]=target
  if(doubled(current) && consumer(target)) leaf[current]=target
 }
 if($0 ~ /^  }$/) current=""
 next
}
FNR==1 { requested_leaf=leaf[double_target[make_target[requested]]] }
/^  func.func .*@".*[{]$/ { current=symbol($0) }
current=="lin.;main" && /func.call @"/ {
 target=symbol($0)
 if(dispatch(target)) {
  second_calls++
  if(second_calls==2 && mode=="target") { sub(/func.call @"[^"]*"/,"func.call @\"" plain "\""); changed++ }
 }
}
current==requested_leaf && $3=="arith.addf" && /vector</ && mode=="operation" { sub(/arith[.]addf/,"arith.subf"); changed++ }
{ print }
/^  }$/ { current="" }
END { if(changed!=1) { print "expected exactly one source method-chain mutation" > "/dev/stderr"; exit 1 } }
