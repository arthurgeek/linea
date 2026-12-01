function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
/^  func.func .*@".*[{]$/ { current=symbol($0) }
current=="lin.;main" && /func.constant @"lin[.];generic_twice\[/ {
 count++
 if(count==1) ordinary=symbol($0)
 if(count==2) {
  requested=symbol($0)
  if(mode=="target") { sub(/func.constant @"[^"]*"/, "func.constant @\"" ordinary "\""); changed++ }
 }
}
current==requested && /func.call @".*Compute[.]twice/ { arithmetic=symbol($0) }
current==arithmetic && $3=="arith.addf" && /vector</ && mode=="operation" { sub(/arith[.]addf/,"arith.subf"); changed++ }
{ print }
/^  }$/ { current="" }
END { if(changed!=1) { print "expected exactly one function-value mutation" > "/dev/stderr"; exit 1 } }
