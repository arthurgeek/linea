function fail(message) { print "SIMD guarded arrays: " message > "/dev/stderr"; failed=1 }
END {
 f="lin.;main"
 if(wf_count(f,"addf","f32",1)!=1 || wf_count(f,"addf","f64",1)!=1) fail("expected exact requested Float32 and Float64 additions")
 wf_require(f,"addf","f32",3);wf_require(f,"addf","f64",3)
 if(failed)exit 1
 print "Float32 uses exactly three elements with scalar alignment"
 print "Float64 uses exactly three elements with scalar alignment"
}
