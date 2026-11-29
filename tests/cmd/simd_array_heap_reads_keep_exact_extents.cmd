Heap-backed SIMD arrays retain exact byte extents at a guard page. Raw inspection
asserts exact logical loops; separate post-vectorization checks require actual
packed arithmetic. Native executions exercise both unoptimized
and optimized loads against the checked allocator's protected boundary.

  $ linea emit-mlir "$LINEA_ROOT"/tests/simd/vector_odd_width_guard_ending.lin > lowered
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_guard_width.awk lowered
  Float32 uses exactly three elements with scalar alignment
  Float64 uses exactly three elements with scalar alignment
  $ mlir-opt lowered -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/simd/vector_odd_width_guard_ending.lin
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/simd/vector_odd_width_guard_ending.lin
  $ checker="$LINEA_ROOT/tests/cmd/fixtures/simd_array_guard_width.awk"
  $ reject() { if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" "$1" > actual 2>&1; then cat actual; echo "checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed '/_limit = arith.constant 3 : index/s/3 : index/4 : index/' lowered > rounded-width
  $ reject rounded-width rounded-read-width
  rounded-read-width rejected
  $ sed '/arith.addf/s/arith.addf/arith.mulf/' lowered > wrong-operation
  $ reject wrong-operation replaced-addition
  replaced-addition rejected
  $ sed 's/alignment = 4 : i64/alignment = 16 : i64/g' lowered > wrong-alignment
  $ reject wrong-alignment hardware-alignment-on-scalar-storage
  hardware-alignment-on-scalar-storage rejected

Packed arithmetic is checked after production vectorization, independently of
raw loop annotations. The source main may inline into its generated entry.

  $ native_checker="$LINEA_ROOT/tests/cmd/fixtures/simd_guarded_native.awk"; target=$(uname -m)
  $ case "$(uname -s):$target" in Darwin:arm64|Darwin:x86_64|Linux:aarch64|Linux:x86_64) ;; *) echo "unsupported native qualification target: $(uname -s):$target"; exit 1;; esac
  $ linea dump-llvm -O0 --scope=all "$LINEA_ROOT/tests/simd/vector_odd_width_guard_ending.lin" > optimized-O0
  $ awk -v mode=llvm -f "$native_checker" optimized-O0
  selected N3 Float32/Float64 additions contain target-packed arithmetic
  $ linea dump-llvm -O3 --scope=all "$LINEA_ROOT/tests/simd/vector_odd_width_guard_ending.lin" > optimized-O3
  $ awk -v mode=llvm -f "$native_checker" optimized-O3
  selected N3 Float32/Float64 additions contain target-packed arithmetic
  $ linea dump-asm -O0 --scope=all "$LINEA_ROOT/tests/simd/vector_odd_width_guard_ending.lin" > native-O0
  $ awk -v mode=native -v target="$target" -f "$native_checker" native-O0
  selected N3 Float32/Float64 additions contain target-packed arithmetic
  $ linea dump-asm -O3 --scope=all "$LINEA_ROOT/tests/simd/vector_odd_width_guard_ending.lin" > native-O3
  $ awk -v mode=native -v target="$target" -f "$native_checker" native-O3
  selected N3 Float32/Float64 additions contain target-packed arithmetic
  $ sed -E 's/fadd (<[0-9]+ x double>)/fsub \1/g' optimized-O0 > wrong-native-operation
  $ opt -passes=verify -disable-output wrong-native-operation
  $ if awk -v mode=llvm -f "$native_checker" wrong-native-operation > actual 2>&1; then cat actual; echo "accepted missing selected packed double addition"; exit 1; fi

An unrelated function's packed operation cannot repair the missing source one.

  $ awk '/fsub <[0-9]+ x double>/ && !shape { match($0, /<[0-9]+ x double>/); shape=substr($0,RSTART,RLENGTH) } { print } END { if(!shape)exit 1; print "define " shape " @unrelated_oracle_vector() {"; print "  %x = fadd " shape " zeroinitializer, zeroinitializer"; print "  ret " shape " %x"; print "}" }' wrong-native-operation > unrelated-native-operation
  $ opt -passes=verify -disable-output unrelated-native-operation
  $ if awk -v mode=llvm -f "$native_checker" unrelated-native-operation > actual 2>&1; then cat actual; echo "accepted unrelated packed double addition"; exit 1; fi
