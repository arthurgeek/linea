# Follow source calls and their actual result destinations.
function consumer(name) { return simd_source(name) == "lin.array_kernel;twice" }
function dispatch(name) { return name ~ /^lin[.];dispatch\[(Plain|Requested)\]([$].*)?$/ }
function argument(line, n, text,args) { text=line; sub(/^.*@"[^"]+"[(]/,"",text); split(text,args,","); text=args[n]; sub(/^[ \t]*/,"",text); sub(/[ \t)].*$/,"",text); return text }
function fail(message) { print "SIMD associated type: " message > "/dev/stderr"; failed=1 }
/^  func.func .*@".*[{]$/ {
    current=simd_symbol($0)
    if(consumer(current) || dispatch(current) || simd_source(current) ~ /^lin[.](Plain|Requested);;Provider[.]values$/) {
        definitions[current]++
        if($0 !~ /[(]%sret: !llvm[.]ptr, %a0: !llvm[.]ptr[)] attributes/) fail("source array ABI changed")
    }
}
current=="lin.;main" && /func.call @"/ {
    target=simd_symbol($0)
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
dispatch(current) && /func.call @"/ && simd_source(simd_symbol($0)) ~ /^lin[.](Plain|Requested);;Provider[.]values$/ {
    factory[current]=simd_symbol($0)
    if(argument($0,1)!="%sret" || $0 !~ /: [(]!llvm[.]ptr, !llvm[.]ptr[)] -> [(][)]/) fail("dispatch changed associated return ABI")
}
/^  }$/ { current="" }
END {
    if(providers!=3 || calls!=3) fail("expected three provider-to-consumer source pairs")
    for(i=1;i<=3;i++) {
        expected=i==2 ? "Requested" : "Plain"
        if(provider[i] !~ ("^lin[.];dispatch\\[" expected "\\]([$].*)?$")) fail("wrong associated provider order")
        if(simd_source(factory[provider[i]])!="lin." expected ";;Provider.values" || definitions[factory[provider[i]]]!=1) fail("dispatch did not select its authored provider")
        if(supplied[i]!=supplied[1]) fail("providers no longer read identical ordinary input")
        root=(from[i] in origin) ? origin[from[i]] : from[i]
        if(root!=produced[i]) fail("consumer is disconnected from its associated result")
    }
    plain=target_of[1]; q=target_of[2]
    if(plain==q || target_of[3]!=plain) fail("associated request did not preserve plain/requested/plain selection")
    if(definitions[plain]!=1 || scalar[plain]<1 || vector[plain]) fail("ordinary control lost scalar arithmetic")
    if(definitions[q]!=1 || vector[q]!=1) fail("selected associated consumer lacks strict packed addition")
    if(failed) exit 1
    print "associated and Self result provenance selects plain/requested/plain unchanged consumers"
    print "ordinary ABI, requested Float32 addition and canonical per-lane NaNs retained"
}
