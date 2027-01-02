Homogeneous tuples and named records share the private device aggregate ABI.
Mixed scalar fields remain outside device admission.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_homogeneous_records.lin"
  $ for profile in software guarded-fma; do
  >   for function in tuple_value record_value; do
  >     linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function="$function" "$fixture" > "$function.dis" || exit
  >     grep -q 'OpEntryPoint GLCompute' "$function.dis" || exit
  >   done
  > done
  $ if linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=mixed_value "$fixture" > mixed.dis 2> mixed.err; then
  >   exit 1
  > else
  >   test "$?" -eq 64 && test ! -s mixed.dis && grep -q 'no production guarded-fma GPU image' mixed.err
  > fi
