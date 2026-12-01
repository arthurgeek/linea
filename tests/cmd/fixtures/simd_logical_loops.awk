# Shared scalar-loop and prepared-vector facts. Widths come from the emitted
# types; clients still prove the selected source identities and exact extents.
function wf_fail(s) {print "SIMD logical loop: " s > "/dev/stderr";failed=1}
function wf_symbol(s) { sub(/^.*@"/, "", s); sub(/".*$/, "", s); return s }
function wf_clean(s) { gsub(/^[ \t]+|[ \t,]+$/, "", s); return s }
function wf_type(s) { sub(/ loc[(].*$/, "", s); sub(/^.*: /, "", s); sub(/^i1, /,"",s); if(s ~ /vector</) {sub(/^.*vector<[0-9]+x/,"",s);sub(/>.*/,"",s)} return wf_clean(s) }
function wf_source_name(name) { sub(/[$]21profiles\[[0-9,]+\]$/, "", name); sub(/[$]2421simd/, "$21simd", name); return name }
function wf_bytes(t) { return t=="f64"||t=="i64"?8:t=="f32"||t=="i32"?4:t=="i16"?2:t=="i8"?1:0 }
function wf_group(f, loop,    g) { g=f SUBSEP loop; if (!(g in wf_seen)) { wf_seen[g]=1; wf_groups[f,++wf_group_count[f]]=g; wf_owner[g]=f; wf_loop[g]=loop } return g }
function wf_count(f,op,t,requested,    i,g,n) { n=0; if(wf_explicit_function[f] && !requested)return 0; for(i=1;i<=wf_group_count[f];i++){g=wf_groups[f,i];if ((wf_requested[g]+0)==requested) n+=wf_ops[g,op,t]} return n }
function wf_require(f,op,t,n,publish,    i,g,r,j,k,value) {
 for(i=1;i<=wf_group_count[f];i++) {
  g=wf_groups[f,i]; if (!wf_requested[g]) continue
  if(wf_explicit[g]) {wf_packet_require(f,g,op,t,n,publish);continue}
  if (!wf_zero[g] || wf_limit[g]!=n || wf_step[g]!=1) wf_fail("requested loop does not retain exact logical extent " n " in " f)
  wf_reach(g)
  if(wf_store_value[g]!="")for(k=1;k<=wf_load_count[g];k++)if(!wf_live[g,wf_load_ids[g,k]])wf_fail("requested computation ignores an exact scalar input load in " f)
  if(wf_store_value[g]=="")for(k=1;k<=wf_validation_count[g];k++)if(!wf_live[g,wf_validation_nodes[g,k]])wf_fail("validation arithmetic does not contribute to its carried result in " f)
  if(wf_store_value[g]!="" && wf_raw_count[g]) {
   wf_float_reach(g)
   for(k=1;k<=wf_raw_count[g];k++){r=wf_raw_ids[g,k];value=wf_raw_value[r];if(!wf_float_math_live[g,value])wf_fail("requested scalar arithmetic does not contribute to the stored result in " f)}
  }
  if(wf_store_value[g]!="" && op ~ /^(addi|subi|muli|divsi|divui|remsi|remui)$/ && wf_ops[g,op,t] && (wf_node_op[f,wf_store_value[g]]!=op || wf_node_type[f,wf_store_value[g]]!=t))wf_fail("stored integer scalar is not the expected narrow arithmetic result in " f)
  if(wf_store_value[g]!="" && wf_stored_type[g]=="i8" && wf_node_op[f,wf_store_value[g]]!="select" && op ~ /^cmp[fi]$/ && (wf_node_op[f,wf_store_value[g]]!="extui" || wf_node_op[f,wf_children[f,wf_store_value[g],1]]!=op))wf_fail("Bool byte store does not encode its numeric predicate in " f)
  if (wf_relaxed[g]) wf_fail("requested loop relaxes floating point in " f)
  if (wf_stored_type[g]!="" && !wf_copy[f,wf_stored_base[g],n*wf_bytes(wf_stored_type[g])]) wf_fail("requested result loses exact final snapshot copy in " f)
  if (publish && wf_stored_type[g]!="" && !wf_copy_to[f,wf_first_param[f],wf_stored_base[g],n*wf_bytes(wf_stored_type[g])]) wf_fail("requested array result is not published to its canonical sret parameter in " f)
  if (wf_fixed[g]) wf_fail("raw requested loop contains an authored vector width in " f)
  if (wf_bad_memory[g]) wf_fail("requested loop access changes exact scalar index/alignment in " f)
  if (t ~ /^f/ && op!="negf") for(j=1;j<=wf_raw_count[g];j++) {r=wf_raw_ids[g,j];if(wf_raw_op[r]==op && wf_raw_type[r]==t && wf_canonical[r]!=1) wf_fail("requested arithmetic loses canonical NaN result in " f)}
 }
}
function wf_packet_require(f,g,op,t,n,publish,    bytes,k,raw) {
 bytes=wf_bytes(wf_stored_type[g]); if(!bytes)bytes=wf_bytes(t)
 if(!wf_zero[g] || wf_step[g]!=1 || wf_packet_width[g]<2 || wf_limit[g]*wf_packet_width[g]>n || wf_limit[g]<1)wf_fail("invalid prepared packet extent in " f)
 if(wf_cleanup[f,wf_limit[g]*wf_packet_width[g]]!=1 || !wf_bound[f,n])wf_fail("prepared packet loses the exact scalar remainder in " f)
 if(wf_bad_memory[g])wf_fail("prepared packet changes its exact scalar alignment or byte stride in " f)
 if(wf_relaxed[g])wf_fail("prepared packet relaxes floating point in " f)
 wf_reach(g)
 for(k=1;k<=wf_load_count[g];k++)if(!wf_live[g,wf_load_ids[g,k]])wf_fail("prepared computation ignores an input load in " f)
 if(t ~ /^f/) {wf_float_reach(g);for(k=1;k<=wf_raw_count[g];k++){raw=wf_raw_ids[g,k];if(wf_raw_op[raw]==op && wf_canonical[raw]!=1)wf_fail("prepared arithmetic loses canonical NaN in " f)}}
 if(wf_stored_type[g]!="" && !wf_copy[f,wf_stored_base[g],n*bytes])wf_fail("prepared result loses its complete snapshot in " f)
 if(publish && wf_stored_type[g]!="" && !wf_copy_to[f,wf_first_param[f],wf_stored_base[g],n*bytes])wf_fail("prepared result is not published to its sret parameter in " f)
}
/^  func.func .*@".*[{]$/ { wf_function=wf_symbol($0); wf_signature=$0;sub(/^.*@"[^"]+"[(]/,"",wf_signature);sub(/:.*$/,"",wf_signature);wf_first_param[wf_function]=wf_clean(wf_signature); wf_depth=0; wf_current=wf_group(wf_function,0) }
wf_function!="" && /^[ \t]*%[^ ]+ = arith[.]constant [-0-9]+ : index/ { wf_constant[wf_function,$1]=$4+0 }
wf_function!="" && /^[ \t]*%[^ ]+ = arith[.]constant [-0-9]+ : i64/ { wf_constant[wf_function,$1]=$4+0 }
wf_function!="" && /(^[ \t]*scf[.]for | = scf[.]for )/ {
 wf_text=$0;sub(/^.*scf[.]for /,"",wf_text);split(wf_text,wf_for," ")
 wf_id=++wf_next[wf_function];wf_current=wf_group(wf_function,wf_id);wf_stack[++wf_depth]=wf_current
 if($0 ~ /iter_args[(]/) {wf_result=$1;sub(/:[0-9]+$/,"",wf_result);wf_validation[wf_function,wf_result "#0"]=1;wf_validation[wf_function,wf_result "#1"]=1}
 wf_index[wf_function,wf_for[1]]=wf_id;wf_scale[wf_function,wf_for[1]]=1
 wf_zero[wf_current]=((wf_function SUBSEP wf_for[3]) in wf_constant) && wf_constant[wf_function,wf_for[3]]==0
 wf_limit[wf_current]=wf_constant[wf_function,wf_for[5]];wf_step[wf_current]=wf_constant[wf_function,wf_for[7]]
}
wf_function!="" && /^[ \t]*%[^ ]+ = arith[.]index_cast / { wf_index[wf_function,$1]=wf_index[wf_function,$4];wf_scale[wf_function,$1]=wf_scale[wf_function,$4] }
wf_function!="" && /^[ \t]*%[^ ]+ = arith[.]muli / {
 wf_a=$4;sub(/,$/,"",wf_a);wf_b=$5
 if ((wf_function SUBSEP wf_b) in wf_constant) {wf_index[wf_function,$1]=wf_index[wf_function,wf_a];wf_scale[wf_function,$1]=wf_scale[wf_function,wf_a]*wf_constant[wf_function,wf_b]}
 else if ((wf_function SUBSEP wf_a) in wf_constant) {wf_index[wf_function,$1]=wf_index[wf_function,wf_b];wf_scale[wf_function,$1]=wf_scale[wf_function,wf_b]*wf_constant[wf_function,wf_a]}
}
wf_function!="" && /^[ \t]*%[^ ]+ = arith[.]addi / {
 wf_a=$4;sub(/,$/,"",wf_a);wf_b=$5
 if(wf_index[wf_function,wf_a] && ((wf_function SUBSEP wf_b) in wf_constant) && wf_constant[wf_function,wf_b]==0) {wf_index[wf_function,$1]=wf_index[wf_function,wf_a];wf_scale[wf_function,$1]=wf_scale[wf_function,wf_a]}
}
wf_function!="" && /^[ \t]*%[^ ]+_cleanup = arith[.]constant / {wf_cleanup[wf_function,$4+0]++}
wf_function!="" && /^[ \t]*%[^ ]+ = arith[.]cmpi ult,/ {wf_bound[wf_function,wf_constant[wf_function,$6]]=1}
wf_function!="" && /^[ \t]*%[^ ]+ = llvm[.]getelementptr / {
 wf_offset=$0;sub(/^.*\[/,"",wf_offset);sub(/\].*$/,"",wf_offset);wf_pointee=$0;sub(/ loc[(].*$/,"",wf_pointee);sub(/^.*, /,"",wf_pointee)
 wf_base=$4;sub(/\[.*$/,"",wf_base);wf_ptr_base[wf_function,$1]=wf_base
 wf_ptr_index[wf_function,$1]=wf_index[wf_function,wf_offset];wf_ptr_scale[wf_function,$1]=wf_scale[wf_function,wf_offset]*wf_bytes(wf_pointee)
}
wf_function!="" && /^[ \t]*%[^ ]+ = arith[.](mulf|addf|subf|divf|negf|cmpf|cmpi|select|extui|extsi|trunci|addi|subi|muli|divsi|divui|remsi|remui|andi|ori|minui) / {
 wf_op=$3;sub(/^arith[.]/,"",wf_op);wf_t=wf_type($0);if(!(wf_op=="muli" && wf_index[wf_function,$1])) {wf_ops[wf_current,wf_op,wf_t]++;wf_ops[wf_current,wf_op,"*"]++}
 if(wf_op=="cmpf" || wf_op=="cmpi") {wf_pred=$4;sub(/,$/,"",wf_pred);wf_ops[wf_current,wf_op ":" wf_pred,wf_t]++}
 if(wf_op ~ /^(mulf|addf|subf|divf|negf)$/) {wf_r=wf_current SUBSEP $1;wf_raw[wf_r]=1;wf_raw_value[wf_r]=$1;wf_raw_ids[wf_current,++wf_raw_count[wf_current]]=wf_r;wf_raw_group[wf_r]=wf_current;wf_raw_op[wf_r]=wf_op;wf_raw_type[wf_r]=wf_t}
 if(wf_op=="cmpf" && $4=="uno,") {wf_a=$5;sub(/,$/,"",wf_a);wf_b=$6;if(wf_a==wf_b) wf_nan[wf_current,$1]=wf_a}
 if(wf_op=="select") {wf_a=$4;sub(/,$/,"",wf_a);wf_b=$5;sub(/,$/,"",wf_b);wf_c=$6;if(wf_nan[wf_current,wf_a]==wf_c && wf_quiet[wf_current,wf_b]) {wf_canonical[wf_current SUBSEP wf_c]++;wf_canonical_value[wf_current,$1]=wf_c}}
}
wf_function!="" && /^[ \t]*%[^ ]+ = arith[.]constant / && /0x7FC00000|0x7FF8000000000000/ {wf_quiet[wf_current,$1]=1}
wf_function!="" && /vector</ {wf_fixed[wf_current]=1}
wf_function!="" && (/^[ \t]*%[^ ]+ = llvm[.]load / || /^[ \t]*llvm[.]store /) {
 wf_t=$0;sub(/ loc[(].*$/,"",wf_t)
 if($0 ~ / = llvm[.]load /) {sub(/^.*-> /,"",wf_t);wf_pointer=$4;wf_alignment=$0}
 else {sub(/^.*: /,"",wf_t);sub(/,.*$/,"",wf_t);wf_pointer=$3;wf_alignment=$0}
 wf_lanes=1
 if(wf_t ~ /vector</) {wf_lanes=wf_t;sub(/^.*vector</,"",wf_lanes);sub(/x.*/,"",wf_lanes);wf_t=wf_type($0);wf_explicit[wf_current]=1;wf_requested[wf_current]=1;wf_explicit_function[wf_function]=1;if(wf_packet_width[wf_current] && wf_packet_width[wf_current]!=wf_lanes)wf_fail("inconsistent packet memory width");wf_packet_width[wf_current]=wf_lanes}
 wf_width=wf_bytes(wf_t)
 if($0 ~ / = llvm[.]load /) wf_ops[wf_current,"load",wf_t]++; else {wf_ops[wf_current,"store",wf_t]++;wf_store_value[wf_current]=$2;sub(/,$/,"",wf_store_value[wf_current]);wf_stored_type[wf_current]=wf_t;wf_stored_base[wf_current]=wf_ptr_base[wf_function,wf_pointer]}
 if(wf_depth && wf_width) {
  if(wf_ptr_index[wf_function,wf_pointer]!=wf_loop[wf_current] || wf_ptr_scale[wf_function,wf_pointer]!=wf_width*wf_lanes || wf_alignment !~ ("alignment = " wf_width " : i64")) wf_bad_memory[wf_current]=1
 }
}
wf_function!="" && /^[ \t]*}/ && wf_depth>0 {
 if($0 ~ /loop_annotation = #llvm[.]loop_annotation<vectorize = <disable = false>>/) wf_requested[wf_current]=1
 wf_depth--;wf_current=wf_depth?wf_stack[wf_depth]:wf_group(wf_function,0)
}
/^  }$/ {wf_function="";wf_depth=0}

wf_function!="" && / = "llvm[.]intr[.][su]mul[.]with[.]overflow"/ {wf_ops[wf_current,"muli","*"]++}

wf_function!="" && /^[ \t]*%[^ ]+ = arith[.]/ {
 for(wf_i=4;wf_i<=NF;wf_i++) {wf_operand=$wf_i;sub(/,$/,"",wf_operand);if(wf_validation[wf_function,wf_operand])wf_validation[wf_function,$1]=1}
}
wf_function!="" && /^[ \t]*cf[.]cond_br / {wf_cond=$2;sub(/,$/,"",wf_cond);if(wf_validation[wf_function,wf_cond])wf_guards[wf_function]++}

wf_function!="" && /fastmath|reassoc|contract|arith[.]fma|llvm[.]intr[.]fma/ {wf_relaxed[wf_current]=1}
wf_function!="" && /"llvm[.]intr[.]memcpy"[(]/ {
 wf_text=$0;sub(/^.*"llvm[.]intr[.]memcpy"[(]/,"",wf_text);sub(/[)].*$/,"",wf_text);split(wf_text,wf_args,",")
 wf_destination=wf_clean(wf_args[1]);wf_source=wf_clean(wf_args[2]);wf_length=wf_clean(wf_args[3]);if((wf_function SUBSEP wf_length) in wf_constant){wf_copy[wf_function,wf_source,wf_constant[wf_function,wf_length]]++;wf_copy_to[wf_function,wf_destination,wf_source,wf_constant[wf_function,wf_length]]++}
}

# SSA uses are indexed once by their actual function. A loop's reachable set is
# computed once from its store/yields; no program-sized table is allocated for
# each selected function and no scan over unrelated function values is needed.
function wf_reach(g,    top,k,value,child,i,f) {
 if(wf_reached[g])return
 wf_reached[g]=1;f=wf_owner[g];top=0
 if(wf_store_value[g]!="")wf_work[++top]=wf_store_value[g]
 else for(k=1;k<=wf_yield_count[g];k++)wf_work[++top]=wf_yield[g,k]
 while(top) {
  value=wf_work[top--];if(wf_live[g,value])continue
  wf_live[g,value]=1
  for(i=1;i<=wf_child_count[f,value];i++){child=wf_children[f,value,i];if(!wf_live[g,child])wf_work[++top]=child}
 }
}
function wf_float_reach(g,    top,value,raw,k,f,op) {
 if(wf_float_reached[g])return
 wf_float_reached[g]=1;f=wf_owner[g];top=0;wf_work[++top]=wf_store_value[g]
 while(top) {
  value=wf_work[top--];if(wf_float_live[g,value])continue
  wf_float_live[g,value]=1
  raw=wf_canonical_value[g,value]
  if(raw!="")value=raw
  op=wf_node_op[f,value]
  if(op ~ /^(mulf|addf|subf|divf|negf)$/) {
   if(raw=="" && op!="negf")wf_fail("raw float reaches stored result without canonicalization in " f)
   wf_float_math_live[g,value]=1
   for(k=1;k<=wf_child_count[f,value];k++)wf_work[++top]=wf_children[f,value,k]
  } else if(op=="broadcast") {
   for(k=1;k<=wf_child_count[f,value];k++)wf_work[++top]=wf_children[f,value,k]
  } else if(op!="load" && op!="constant" && value!="") wf_fail("unexpected requested float result definition in " f)
 }
}
wf_function!="" && /^[ \t]*%[^ ]+ = (arith[.]|llvm[.]load |vector[.]broadcast )/ {
 wf_node=$1;wf_node_op[wf_function,wf_node]=$3;sub(/^arith[.]|^llvm[.]|^vector[.]/,"",wf_node_op[wf_function,wf_node]);wf_node_type[wf_function,wf_node]=wf_type($0);if($3=="llvm.load")sub(/^.*-> /,"",wf_node_type[wf_function,wf_node])
 if($3!="arith.constant" && $3!="llvm.load")for(wf_i=4;wf_i<=NF && $wf_i!=":";wf_i++) {
  wf_operand=$wf_i;sub(/,$/,"",wf_operand)
  if(wf_operand ~ /^%/)wf_children[wf_function,wf_node,++wf_child_count[wf_function,wf_node]]=wf_operand
 }
 if(wf_depth && $3 ~ /^arith[.]/ && $3!="arith.constant" && $3!="arith.index_cast" && !wf_index[wf_function,wf_node])wf_validation_nodes[wf_current,++wf_validation_count[wf_current]]=wf_node
 if($3=="llvm.load" && wf_bytes(wf_node_type[wf_function,wf_node]))wf_load_ids[wf_current,++wf_load_count[wf_current]]=wf_node
}
wf_function!="" && /^[ \t]*scf[.]yield / {
 for(wf_i=2;wf_i<=NF && $wf_i!=":";wf_i++){wf_operand=$wf_i;sub(/,$/,"",wf_operand);if(wf_operand ~ /^%/)wf_yield[wf_current,++wf_yield_count[wf_current]]=wf_operand}
}
