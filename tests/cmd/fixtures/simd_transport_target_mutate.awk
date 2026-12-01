# Replace the second selected source call with the first call's actual target.
# This changes provenance without inventing a specialization/profile suffix.
/^  func.func .*@".*[{]$/ { current=wf_symbol($0) }
current=="lin.;main" && /func.call @"/ {
 target=wf_symbol($0)
 source=wf_source_name(target); sub(/[$]21simd\[[01]+\]$/, "", source)
 if(source=="lin.transport;" wanted) {
  calls++
  if(calls==1) first=target
  if(calls==2) {sub(/func.call @"[^"]*"/, "func.call @\"" first "\"");changed++}
 }
}
{print}
/^  }$/ {current=""}
END {if(changed!=1)exit 1}
