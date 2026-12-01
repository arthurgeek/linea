function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function consumer(name) { name=wf_source_name(name); return name ~ /^lin[.]array_kernel;twice([$]21simd\[1\])?$/ }
/^  func.func .*@".*[{]$/ { current=symbol($0) }
current=="lin.;main" && /func.call @"/ {
 target=symbol($0)
 if(consumer(target)) {
  count++
  if(count==1) ordinary=target
  if(count==2) {
   requested=target
   if(mode=="target") { sub(/func.call @"[^"]*"/, "func.call @\"" ordinary "\""); changed++ }
  }
 }
}
current==requested && $3=="arith.addf" && /vector</ && mode=="operation" { sub(/arith[.]addf/,"arith.subf"); changed++ }
{ print }
/^  }$/ { current="" }
END { if(changed!=1) { print "expected exactly one nested associated mutation" > "/dev/stderr"; exit 1 } }
