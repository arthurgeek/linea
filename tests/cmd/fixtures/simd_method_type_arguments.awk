# Follow the actual source call chain and whole-array result/input pointers.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function dispatch(name) { return name ~ /^lin[.];dispatch\[/ }
function made(name) { return name ~ /[.]make([$]|[[]|$)/ }
function doubled(name) { return name ~ /[.]doubled([$]|[[]|$)/ }
function fresh(name) { return name ~ /^lin[.];fresh\[/ }
function consumer(name) { return name ~ /^lin[.]array_kernel;twice([$]21simd\[1\])?$/ }
function trim(text) { gsub(/^[ \t]+|[ \t]+$/,"",text); return text }
function argument(line,n,text,a) { text=line; sub(/^.*@"[^"]+"[(]/,"",text); sub(/[)].*$/, "",text); split(text,a,","); return trim(a[n]) }
function root(f,p) { return ((f SUBSEP p) in origin) ? origin[f,p] : p }
function fail(message) { print "method type requests: " message > "/dev/stderr"; failed=1 }
/^  func.func .*@".*[{]$/ { current=symbol($0); definitions[current]++; abi[current]=($0 ~ /[(]%sret: !llvm[.]ptr, %a0: !llvm[.]ptr[)] attributes/) }
/ = arith.constant [0-9]+ : i64/ { constant[current,$1]=$4+0 }
/llvm.store .*: !llvm.ptr, !llvm.ptr/ {
 text=$0;sub(/^.*llvm.store[ \t]+/,"",text);sub(/[ \t]*:.*/,"",text);split(text,parts,",");pointer[current,trim(parts[2])]=root(current,trim(parts[1]))
}
/ = llvm.load .*: !llvm.ptr -> !llvm.ptr/ { origin[current,$1]=pointer[current,$4] }
/"llvm.intr.memcpy"/ {
 text=$0;sub(/^.*"llvm[.]intr[.]memcpy"[(]/,"",text);sub(/[)].*$/,"",text);split(text,parts,",")
 for(j=1;j<=3;j++) parts[j]=trim(parts[j])
 if(constant[current,parts[3]]==16) origin[current,parts[1]]=root(current,parts[2])
}
/func.call @"/ {
 target=symbol($0)
 if(current=="lin.;main" && dispatch(target)) { path[++calls]=target; input[calls]=root(current,argument($0,2)); output[calls]=argument($0,1) }
 if(dispatch(current) && made(target)) {
  make_target[current]=target; make_edges[current]++
  if(argument($0,1)!="%sret" || root(current,argument($0,2))!="%a0") fail("dispatch lost original array call/result connection")
 }
 if(made(current) && fresh(target)) {
  fresh_edges[current]++; fresh_result[current]=argument($0,1)
  if(root(current,argument($0,2))!="%a0") fail("associated factory lost original input")
 }
 if(made(current) && doubled(target)) {
  double_target[current]=target; double_edges[current]++
  if(argument($0,1)!="%sret" || root(current,argument($0,2))!=fresh_result[current]) fail("associated result is disconnected from doubled input/output")
 }
 if(doubled(current) && consumer(target)) {
  leaf[current]=target; leaf_edges[current]++
  if(argument($0,1)!="%sret" || root(current,argument($0,2))!="%a0") fail("doubled lost original array call/result connection")
 }
}
consumer(current) {
 if($3=="arith.addf") {
  if($0 ~ /: vector<4xf32>( loc[(]|$)/) vector[current]++
  else if($0 ~ /: f32( loc[(]|$)/) scalar[current]++
  else fail("leaf arithmetic changed shape")
 }
 if($0 ~ /arith.cmpf uno/ && $0 ~ /: vector<4xf32>/) nan[current]++
 if($0 ~ /arith.constant dense<0x7FC00000> : vector<4xf32>/) canonical[current]++
 if($0 ~ /arith.select/ && $0 ~ /vector<4xi1>, vector<4xf32>/) selected[current]++
 if($0 ~ /arith.cmpf uno/ && $0 ~ /: f32( loc[(]|$)/) scalar_nan[current]++
 if($0 ~ /llvm.load/ && $0 ~ /-> vector</) { if($0 !~ /alignment = 4 : i64.*-> vector<4xf32>/) fail("leaf input extent/alignment changed"); loaded[current]++ }
 if($0 ~ /llvm.store/ && $0 ~ /: vector</) { if($0 !~ /alignment = 4 : i64.*: vector<4xf32>/) fail("leaf result extent/alignment changed"); stored[current]++ }
 if($0 ~ /tensor<|fastmath|reassoc|arith.fma/) fail("leaf strict arithmetic changed")
}
/^  }$/ { current="" }
END {
 if(calls!=3) fail("expected three authored dispatch calls")
 for(i=1;i<=3;i++) {
  if(input[i]!=input[1] || output[i]==input[i]) fail("dispatch input/output independence changed")
  for(j=1;j<i;j++) if(output[j]==output[i]) fail("caller result slots alias")
  a=path[i];b=make_target[a];c=double_target[b];d=leaf[c]
  if(definitions[a]!=1 || definitions[b]!=1 || definitions[c]!=1 || definitions[d]!=1 || !abi[a] || !abi[b] || !abi[c] || !abi[d]) fail("selected source body or ordinary ABI missing")
  if(make_edges[a]!=1 || fresh_edges[b]!=1 || double_edges[b]!=1 || leaf_edges[c]!=1) fail("selected source call chain missing")
  chains[i,1]=a;chains[i,2]=b;chains[i,3]=c;chains[i,4]=d
 }
 for(j=1;j<=4;j++) if(chains[1,j]==chains[2,j] || chains[1,j]!=chains[3,j]) fail("plain/requested/plain selected chain collapsed")
 p=chains[1,4];q=chains[2,4]
 if(scalar[p]<1 || vector[p] || scalar_nan[p]<1) fail("ordinary leaf lost scalar canonical addition")
 if(vector[q]!=1 || scalar[q] || nan[q]!=1 || canonical[q]!=1 || selected[q]!=1 || loaded[q]!=2 || stored[q]!=1) fail("requested leaf lost strict packed addition")
 if(failed) exit 1
 print "bound method and inherited Self retain plain/requested/plain source call chains"
 print "ordinary array ABI, result connections and strict packed Float32 addition retained"
}
