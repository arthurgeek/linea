Native command-buffer comparisons use device durations for each alternating
pair and retain the existing operation timing CSV for elapsed-time comparisons.

  $ if command -v fish >/dev/null 2>&1; then env LINEA_PROFILE_RUNTIME_SUMMARY=inherited.json fish --no-config -c 'source "$LINEA_ROOT/build/qualification/compiler.fish"; qualification_compiler "$argv[1]" .' "$(command -v linea)" > refusal 2>&1 && exit 1; grep -q '^Clear inherited LINEA_PROFILE_RUNTIME_SUMMARY' refusal && test ! -e compiler.build.json && test ! -e inherited.json; fi
  $ linea build -O3 "$LINEA_ROOT/build/qualification/numerical-bench-summary.lin" -o summary
  $ printf 'operation,sample,host_elapsed_ns,gpu_elapsed_ns,encode_ns,first,last\nkernel,0,100,10,2,0,0\n' > shape-1-new.csv
  $ printf 'operation,sample,host_elapsed_ns,gpu_elapsed_ns,encode_ns,first,last\nkernel,0,100,20,2,0,0\n' > shape-1-old.csv
  $ printf 'operation,sample,host_elapsed_ns,gpu_elapsed_ns,encode_ns,first,last\nkernel,0,100,20,2,0,0\n' > shape-2-new.csv
  $ printf 'operation,sample,host_elapsed_ns,gpu_elapsed_ns,encode_ns,first,last\nkernel,0,100,40,2,0,0\n' > shape-2-old.csv
  $ ./summary --native-paired . shape kernel new old 2 4 1 > paired.csv
  qualification=exploratory_timing_only
  $ grep -q '^shape,median,2,15.0,30.0,0.5,4,' paired.csv
  $ printf 'kernel,1,100,40,2,0,0\n' >> shape-2-old.csv
  $ ./summary --native-paired . shape kernel new old 2 4 1 > /dev/null
  [1]
