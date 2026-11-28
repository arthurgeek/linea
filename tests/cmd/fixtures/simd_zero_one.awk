# Follow actual source calls. Zero contexts may be shared; no vector<0> exists.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function family(name) {
    if (name ~ /^lin[.]array_kernel;twice\[[01]\]([$]21simd\[[01]+\])?$/) return "twice"
    if (name ~ /^lin[.]std[.]simd;equal\[Float32,[01]\]([$]21simd\[[01]+\])?$/) return "equal"
    if (name ~ /^lin[.]std[.]simd;select\[Float32,[01]\]([$]21simd\[[01]+\])?$/) return "select"
    return ""
}
function width(name) { return name ~ /twice\[0\]|\[Float32,0\]/ ? 0 : 1 }
function fail(message) { print "SIMD zero/one gate: " message > "/dev/stderr"; failed=1 }
function wrapper(name,target,arity, i,args,types) {
    printf "  func.func @%s(",name
    for(i=0;i<arity;i++) { if(i) printf ", "; printf "%%p%d: !llvm.ptr",i; args=args (i ? ", " : "") "%p" i; types=types (i ? ", " : "") "!llvm.ptr" }
    printf ") {\n    func.call @\"%s\"(%s) : (%s) -> ()\n    func.return\n  }\n",target,args,types
}
/^  func.func .*@".*[{]$/ {
    current=symbol($0); kind=family(current); n=width(current)
    if(kind) {
        definitions[current]++
        header=$0; pointers=gsub(/!llvm[.]ptr/,"",header)
        if(pointers!=(kind=="twice" ? 2 : kind=="equal" ? 3 : 4)) fail("changed ordinary " kind " array ABI")
    }
}
current=="lin.;main" && /func.call @"/ {
    target=symbol($0); f=family(target); w=width(target)
    if(f) targets[f,w,++calls[f,w]]=target
}
kind && n==1 {
    if($0 ~ /vector</ && $0 !~ /vector<1x(f32|i1|i8)>/) fail("one-lane body exceeds its extent")
    if($0 ~ /llvm.load/ && $0 ~ /-> vector<1xf32>/) { floats[current]++; if($0 !~ /alignment = 4 : i64/) fail("overstated float alignment") }
    if($0 ~ /llvm.load/ && $0 ~ /-> vector<1xi8>/) { bools[current]++; if($0 !~ /alignment = 1 : i64/) fail("overstated Bool alignment") }
    if($0 ~ /arith.addf.*: vector<1xf32>/) add[current]++
    if($0 ~ /arith.cmpf oeq.*: vector<1xf32>/) equal[current]++
    if($0 ~ /arith.extui.*vector<1xi1> to vector<1xi8>/) byte[current]++
    if($0 ~ /arith.select.*vector<1xf32>/) select[current]++
    if($0 ~ /arith.cmpi ne.*: vector<1xi8>/) decoded[current]++
}
/vector<0x|tensor</ { fail("invalid zero/one vector representation") }
/^  }$/ { current=""; kind="" }
{
    if(emit_wrappers) {
        if($0=="}") {
            for(i=1;i<=2;i++) {
                wrapper("test_zero_twice" i,targets["twice",0,i],2)
                wrapper("test_zero_equal" i,targets["equal",0,i],3)
                wrapper("test_zero_select" i,targets["select",0,i],4)
            }
            wrapper("test_one_twice",targets["twice",1,3],2)
            wrapper("test_one_equal",targets["equal",1,3],3)
            wrapper("test_one_select",targets["select",1,4],4)
        }
        print
    }
}
END {
    for(i=1;i<=3;i++) { f=i==1 ? "twice" : i==2 ? "equal" : "select"; if(calls[f,0]!=2) fail("missing paired zero " f " source calls"); for(j=1;j<=2;j++) if(definitions[targets[f,0,j]]!=1) fail("missing selected zero body") }
    a=targets["twice",1,3]; e=targets["equal",1,3]; s=targets["select",1,4]
    if(calls["twice",1]!=3 || calls["equal",1]!=3 || calls["select",1]!=4) fail("missing one-lane source calls")
    if(definitions[a]!=1 || add[a]!=1 || floats[a]!=2) fail("direct requested one-lane arithmetic missing")
    if(definitions[e]!=1 || equal[e]!=1 || floats[e]!=2 || byte[e]!=1) fail("direct requested one-lane Bool comparison missing")
    if(definitions[s]!=1 || select[s]!=1 || floats[s]!=2 || bools[s]!=1 || decoded[s]!=1) fail("direct requested one-lane Bool selection missing")
    if(mode!="direct" && (targets["twice",1,2]!=a || targets["equal",1,2]!=e || targets["select",1,2]!=s)) fail("managed one-lane request was lost before the selected consumer")
    if(add[targets["twice",1,1]] || equal[targets["equal",1,1]] || select[targets["select",1,1]]) fail("ordinary controls unexpectedly use vector operations")
    if(failed) exit 1
    if(!emit_wrappers) print mode=="direct" ? "direct zero fallback and exact one-lane arithmetic/Bool source mechanism verified" : "zero fallback and direct/managed one-lane arithmetic/Bool requests preserve exact extents"
}
