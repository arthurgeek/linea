# Inspect source entries, rather than unrelated vector helper bodies.
BEGIN { if (operation == "") operation = "func.call"; definitions = packed = 0 }
function finish() {
    if (!active) return
    definitions++
    if (loads && stores && calls) packed++
    active = loads = stores = calls = 0
}
/func.func / {
    finish()
    declaration = $0
    gsub(/"/, "", declaration)
    prefix = "@source." source
    start = index(declaration, prefix)
    following = substr(declaration, start + length(prefix), 1)
    active = start != 0 && (following == "." || following == "(")
}
active && /llvm.load.*vector</ { loads++ }
active && /llvm[.](intr[.]masked[.])?store.*vector</ { stores++ }
active && index($0, operation) && /vector</ { calls++ }
END {
    finish()
    if (definitions != expected || packed != 1) {
        print "expected one live vector entry among " expected " source instances; got " packed " among " definitions > "/dev/stderr"
        exit 1
    }
}
