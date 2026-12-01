# Actual post-vectorization output, scoped to the source function containing
# the two guarded N=3 additions, including its generated entry after inlining. Unrelated library/memcpy vectors never count.
function fail(s) {print "guarded native SIMD: " s > "/dev/stderr";failed=1}
function quoted(s) {sub(/^[^"]*"/,"",s);sub(/".*$/,"",s);return s}
mode=="llvm" && /^define / {active=($0 ~ /(@"lin[.];main"|@main)[(]/);if(active)found++}
mode=="llvm" && active && /^[ \t]*%[^ ]+ = fadd / {
 if(/ = fadd (fast|contract|reassoc|afn|nsz|nnan|ninf|arcp) /)fail("relaxed addition")
 text=$0
 if(match(text,/<[0-9]+ x (float|double)>/)) {
  shape=substr(text,RSTART+1,RLENGTH-2);split(shape,a," ");n=a[1]+0;t=a[3]
  if(n<2)fail("operation is not packed")
  packed[t]++
 } else if($0 ~ /fadd (float|double) /) { }
 else fail("unexpected selected addition type")
}
mode=="llvm" && /^}/ {active=0}
mode=="native" {
 if(/^[ \t]*[.#;][ \t]*-- End function/ || /^[ \t]*[.]size[ \t]/ || /^[.]Lfunc_end[0-9]+:/)active=0
 if(/^"_?lin[.][^"]*":/) {name=quoted($0);sub(/^_/,"",name);active=name=="lin.;main";if(active)found++}
 if(/^_?main:/) {active=1;found++}
 if(active) {
  if(target ~ /^(arm64|aarch64)/) {
   if(/^[ \t]*fadd([.][24]s[ \t]|[ \t]+v[0-9]+[.][24]s[, \t])/)packed["float"]++
   if(/^[ \t]*fadd([.]2d[ \t]|[ \t]+v[0-9]+[.]2d[, \t])/)packed["double"]++
   if(/^[ \t]*f(mla|mls|madd|msub)([. \t])/)fail("fused arithmetic")
  } else if(target ~ /^x86_64/) {
   if(/^[ \t]*v?addps[ \t]/)packed["float"]++
   if(/^[ \t]*v?addpd[ \t]/)packed["double"]++
   if(/^[ \t]*v?f(n?madd|n?msub)[0-9]*p[sd][ \t]/)fail("fused arithmetic")
  } else fail("unsupported native qualification target " target)
 }
}
END {
 if(found<1 || packed["float"]<1 || packed["double"]<1)fail("selected N3 Float32/Float64 packed additions missing")
 if(mode!="llvm" && mode!="native")fail("unknown input mode")
 if(failed)exit 1
 print "selected N3 Float32/Float64 additions contain target-packed arithmetic"
}
