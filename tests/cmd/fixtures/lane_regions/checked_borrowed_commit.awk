# The second store uses the first store's staged value. Both publish together.
function operand(token) { sub(/,$/, "", token); return token }
$3=="llvm.getelementptr" && $4~/_slice_base[0-9]+\[/ { view_pointer[$1]=1 }
$3=="llvm.load" && /vector</ && view_pointer[$4] { reread=1 }
$3=="arith.extsi" && /vector</ { input[$1]=$4 }
$3=="arith.select" && /vector</ { input[$1]=$6 }
$3=="arith.divsi" && /vector</ { divisor=$5; divisions++ }
$3=="vector.reduction" && $4=="<or>," { failed[$1]=1 }
$3=="arith.xori" && failed[operand($4)] { valid[$1]=1 }
$1=="scf.if" { publish=valid[$2] }
$1=="scf.yield" { publish=0 }
$1=="llvm.store" && /vector</ {
    if (!publish || !view_pointer[operand($3)]) bad=1
    stores[++count]=operand($2)
}
END {
    while (divisor in input) divisor=input[divisor]
    if (bad || reread || divisions!=1 || count!=2 || divisor!=stores[1]) {
        print "checked borrowed packet lost staged forwarding or guarded publication" > "/dev/stderr"
        exit 1
    }
}
