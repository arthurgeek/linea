# Follow actual source calls. Zero contexts may be shared; no vector<0> exists.
function symbol(line) { sub(/^.*@"/, "", line); sub(/".*$/, "", line); return line }
function family(name) {
    if (name ~ /^lin[.]array_kernel;twice\[[01]\]([$][^ ]*)?$/) return "twice"
    if (name ~ /^lin[.]std[.]simd;equal\[Float32,[01]\]([$][^ ]*)?$/) return "equal"
    if (name ~ /^lin[.]std[.]simd;select\[Float32,[01]\]([$][^ ]*)?$/) return "select"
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
kind=="equal" && n==1 && / = arith.cmpf oeq, .* : f32/ { one_comparison[current] = $1 }
kind=="equal" && n==1 && / = arith.extui .* : i1 to i8/ {
    if ($4 == one_comparison[current]) one_mask_byte[current] = $1
}
kind=="equal" && n==1 && /llvm.store .* : i8, !llvm.ptr/ {
    if ($2 == (one_mask_byte[current] ",")) one_mask_store[current]++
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
 for(f in definitions) if(width(f)==1) {
  add[f]=wf_count(f,"addf","f32",0)+wf_count(f,"addf","f32",1);equal[f]=wf_count(f,"cmpf:oeq","f32",0);select[f]=wf_count(f,"store","f32",0)
  byte[f]=wf_count(f,"extui","i1 to i8",0);decoded[f]=wf_count(f,"cmpi:ne","i8",0)
  floats[f]=wf_count(f,"load","f32",0)+wf_count(f,"load","f32",1); scalar_floats[f]=wf_count(f,"load","f32",0);bools[f]=wf_count(f,"load","i8",0)
  wf_require(f,"addf","f32",1,1);wf_require(f,"cmpf","f32",1,1);wf_require(f,"select","f32",1,1)
 }

    for(i=1;i<=3;i++) { f=i==1 ? "twice" : i==2 ? "equal" : "select"; if(calls[f,0]!=2) fail("missing paired zero " f " source calls"); for(j=1;j<=2;j++) if(definitions[targets[f,0,j]]!=1) fail("missing selected zero body") }
    a=targets["twice",1,3]; e=targets["equal",1,3]; s=targets["select",1,4]
    if(calls["twice",1]!=3 || calls["equal",1]!=3 || calls["select",1]!=4) fail("missing one-lane source calls")
    if(definitions[a]!=1 || add[a]!=1 || floats[a]!=2) fail("direct requested one-lane arithmetic missing")
    if(definitions[e]!=1 || equal[e]!=1 || scalar_floats[e]!=2 || one_mask_store[e]!=1) fail("direct requested one-lane Bool comparison missing")
    if(definitions[s]!=1 || select[s]!=1 || scalar_floats[s]!=1 || bools[s]<1 || decoded[s]<1) fail("direct requested one-lane Bool selection missing")
    if(mode!="direct" && (targets["twice",1,2]!=a || targets["equal",1,2]!=e || targets["select",1,2]!=s)) fail("managed one-lane request was lost before the selected consumer")
    if(wf_explicit_function[targets["twice",1,1]]) fail("ordinary controls unexpectedly use vector operations")
    if(!wf_bound[a,1]) fail("one-lane arithmetic lost its exact scalar extent")
    if(failed) exit 1
    if(!emit_wrappers) print mode=="direct" ? "direct zero fallback and exact one-lane arithmetic/Bool source mechanism verified" : "zero fallback and direct/managed one-lane arithmetic/Bool requests preserve exact extents"
}
