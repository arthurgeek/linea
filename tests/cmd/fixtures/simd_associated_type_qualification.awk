# Check actual source calls and value provenance, not a global vector search.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function consumer(name) { return name ~ /^lin[.]array_kernel;twice([$]21simd\[1\])?$/ }
function dispatch(name) { return name ~ /^lin[.];dispatch\[(Plain|Requested)\]([$].*)?$/ }
function argument(line, n, text,args) { text=line; sub(/^.*@"[^"]+"[(]/,"",text); split(text,args,","); text=args[n]; sub(/^[ \t]*/,"",text); sub(/[ \t)].*$/,"",text); return text }
function fail(message) { print "SIMD associated type: " message > "/dev/stderr"; failed=1 }
/^  func.func .*@".*[{]$/ {
    current=symbol($0)
    if(consumer(current) || dispatch(current) || current ~ /^lin[.](Plain|Requested);;Provider[.]values$/) {
        definitions[current]++
        if($0 !~ /[(]%sret: !llvm[.]ptr, %a0: !llvm[.]ptr[)] attributes/) fail("source array ABI changed")
    }
}
current=="lin.;main" && /func.call @"/ {
    target=symbol($0)
    if(dispatch(target)) {
        provider[++providers]=target; produced[providers]=argument($0,1); supplied[providers]=argument($0,2)
        origin[produced[providers]]=produced[providers]
        if($0 !~ /: [(]!llvm[.]ptr, !llvm[.]ptr[)] -> [(][)]/) fail("provider call ABI changed")
    }
    if(consumer(target)) {
        target_of[++calls]=target; from[ calls ]=argument($0,2)
        if($0 !~ /: [(]!llvm[.]ptr, !llvm[.]ptr[)] -> [(][)]/) fail("consumer call ABI changed")
    }
}
current=="lin.;main" && / = arith.constant [0-9]+ : i64/ { constant[$1]=$5+0 }
current=="lin.;main" && /"llvm.intr.memcpy"/ {
    line=$0; sub(/^.*"llvm[.]intr[.]memcpy"[(]/,"",line); sub(/[)].*$/,"",line); split(line,args,",")
    for(i=1;i<=3;i++) gsub(/^[ \t]+|[ \t]+$/,"",args[i])
    if(constant[args[3]]==16) origin[args[1]]=(args[2] in origin) ? origin[args[2]] : args[2]
}
dispatch(current) && /func.call @"lin[.](Plain|Requested);;Provider[.]values"/ {
    factory[current]=symbol($0)
    if(argument($0,1)!="%sret" || $0 !~ /: [(]!llvm[.]ptr, !llvm[.]ptr[)] -> [(][)]/) fail("dispatch changed associated return ABI")
}
consumer(current) {
    if($3=="arith.addf") {
        if($0 ~ /: vector<4xf32>( loc[(]|$)/) vector[current]++
        else if($0 ~ /: f32( loc[(]|$)/) scalar[current]++
        else fail("source add changed scalar/vector shape")
    }
    if($0 ~ /arith.cmpf uno/ && $0 ~ /: vector<4xf32>/) nan[current]++
    if($0 ~ /arith.constant dense<0x7FC00000> : vector<4xf32>/) canonical[current]++
    if($0 ~ /arith.select/ && $0 ~ /vector<4xi1>, vector<4xf32>/) selected[current]++
    if($0 ~ /arith.cmpf uno/ && $0 ~ /: f32( loc[(]|$)/) scalar_nan[current]++
    if($0 ~ /llvm.load/ && $0 ~ /-> vector</) {
        if($0 !~ /alignment = 4 : i64.*-> vector<4xf32>/) fail("consumer overreads/overaligns ordinary array storage")
        loaded[current]++
    }
    if($0 ~ /llvm.store/ && $0 ~ /: vector</) { if($0 !~ /alignment = 4 : i64.*: vector<4xf32>/) fail("consumer overwrites/overaligns result storage"); stored[current]++ }
    if($0 ~ /tensor<|fastmath|reassoc|arith.fma/) fail("consumer changed strict numeric semantics")
}
/^  }$/ { current="" }
END {
    if(providers!=3 || calls!=3) fail("expected three provider-to-consumer source pairs")
    for(i=1;i<=3;i++) {
        expected=i==2 ? "Requested" : "Plain"
        if(provider[i] !~ ("^lin[.];dispatch\\[" expected "\\]([$].*)?$")) fail("wrong associated provider order")
        if(factory[provider[i]]!="lin." expected ";;Provider.values") fail("dispatch did not select its authored provider")
        if(supplied[i]!=supplied[1]) fail("providers no longer read identical ordinary input")
        root=(from[i] in origin) ? origin[from[i]] : from[i]
        if(root!=produced[i]) fail("consumer is disconnected from its associated result")
    }
    plain=target_of[1]; q=target_of[2]
    if(plain==q || target_of[3]!=plain) fail("associated request did not preserve plain/requested/plain selection")
    if(definitions[plain]!=1 || scalar[plain]<1 || vector[plain] || scalar_nan[plain]<1) fail("ordinary control lost scalar canonical arithmetic")
    if(definitions[q]!=1 || vector[q]!=1 || scalar[q] || nan[q]!=1 || canonical[q]!=1 || selected[q]!=1 || loaded[q]!=2 || stored[q]!=1) fail("selected associated consumer lacks strict packed addition")
    if(failed) exit 1
    print "associated and Self result provenance selects plain/requested/plain unchanged consumers"
    print "ordinary ABI, packed Float32 addition and canonical per-lane NaNs retained"
}
