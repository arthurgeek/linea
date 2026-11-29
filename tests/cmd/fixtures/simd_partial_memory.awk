# This fixture owns two 130-Float32 heap allocations and a private 129-element
# snapshot. Follow the SAME packed input SSA through that snapshot to the second
# heap owner. Duplicate temporary stores cannot count as result publication.
function pointer(line, parts) {split(line,parts,"ptr ");line=parts[2];sub(/[, ].*$/,"",line);return line}
/^define.* @main\(/ {selected=1;found=1;next}
selected && /^}/ {selected=0}
selected && / = alloca \[(516 x i8|129 x float)\]/ {root[$1]="snapshot"}
selected && / = (tail )?call i64 @linea_alloc\(i64 520,/ {root[$1]="heap" ++heaps}
selected && / = add( [a-z]+)* i64 / {
 text=$0;sub(/^.* i64 /,"",text);split(text,operands,",");if(operands[1] in root)root[$1]=root[operands[1]]
}
selected && / = inttoptr i64 / {if($5 in root)root[$1]=root[$5]}
selected && / = getelementptr / {base=pointer($0);if(base in root)root[$1]=root[base]}
selected && /load <([2-9]|[1-9][0-9]+) x float>, ptr/ && /align 4/ {
 if(root[pointer($0)]=="heap1")loaded[$1]=1
}
selected && /store <([2-9]|[1-9][0-9]+) x float>/ {
 value=$5;sub(/,$/,"",value);destination=root[pointer($0)]
 if(value in loaded) {
  if(destination=="snapshot")snapshot[value]=1
  if(destination=="heap2" && /align 4/)output[value]=1
 }
}
END {
 for(value in loaded)if(snapshot[value] && output[value])copied++
 if(!found || heaps!=2 || copied==0) {
  print "missing packed source-owner to private snapshot to output-owner transfer" > "/dev/stderr";exit 1
 }
 print "public partial load and store retain packed snapshot transfers"
}
