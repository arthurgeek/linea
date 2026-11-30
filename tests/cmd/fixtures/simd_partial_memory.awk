# Trace the source heap owner into its private snapshot, then trace a packed
# load from that snapshot to the destination heap owner.
function pointer(line, parts) {split(line,parts,"ptr ");line=parts[2];sub(/[, ].*$/,"",line);return line}
function argumentPointer(argument, words, count) {
    count=split(argument,words,/[[:space:]]+/)
    return words[count]
}
/^define.* @main\(/ {selected=1;found=1;next}
selected && /^}/ {selected=0}
selected && / = alloca \[(516 x i8|129 x float)\]/ {root[$1]="snapshot"}
selected && / = (tail )?call i64 @linea_alloc\(i64 520,/ {root[$1]="heap" ++heaps}
selected && / = add( [a-z]+)* i64 / {
    text=$0;sub(/^.* i64 /,"",text);split(text,operands,",")
    if(operands[1] in root)root[$1]=root[operands[1]]
}
selected && / = inttoptr i64 / {if($5 in root)root[$1]=root[$5]}
selected && / = getelementptr / {base=pointer($0);if(base in root)root[$1]=root[base]}
selected && /call void @llvm[.]memcpy.*i64 (512|516),/ {
    text=$0;sub(/^.*@llvm[.]memcpy[^\(]*\(/,"",text);split(text,operands,",")
    if(root[argumentPointer(operands[1])]=="snapshot" &&
       root[argumentPointer(operands[2])]=="heap1") initialized=1
}
selected && /load <([2-9]|[1-9][0-9]+) x float>, ptr/ {
    source=root[pointer($0)]
    if(source=="heap1" || (source=="snapshot" && initialized)) loaded[$1]=source
}
selected && /store <([2-9]|[1-9][0-9]+) x float>/ {
    value=$5;sub(/,$/,"",value);destination=root[pointer($0)]
    if(loaded[value]=="heap1" && destination=="snapshot") {
        initialized=1
        saved[value]=1
    }
    if(destination=="heap2" && (loaded[value]=="snapshot" || saved[value])) copied++
}
END {
    if(!found || heaps!=2 || copied==0) {
        print "missing packed source-owner to private snapshot to output-owner transfer" > "/dev/stderr"
        exit 1
    }
    print "public partial load and store retain packed snapshot transfers"
}
