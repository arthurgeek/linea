Device inspection preserves imported helper signatures through production conversion.

  $ linea dump-mlir --target=gpu --function=twice "$LINEA_ROOT"/tests/cmd/fixtures/inspection_device.lin > lowered
  $ grep -c 'func.func.*source.increment.*linkage_attributes' lowered
  1
  $ grep -c 'spirv.func.*linea_f32_mul.*linkage_attributes' lowered
  1
  $ linea dump-mlir --target=gpu --stage=spirv --function=twice "$LINEA_ROOT"/tests/cmd/fixtures/inspection_device.lin > structured
  $ grep -c 'spirv.func.*source.increment.*linkage_attributes' structured
  1
  $ grep -c 'spirv.func.*linea_f32_mul.*linkage_attributes' structured
  1
  $ grep -c linea_gpu_image structured || test $? -eq 1
  0
  $ linea dump-mlir --scope=all --target=gpu --stage=lowered "$LINEA_ROOT"/tests/cmd/fixtures/inspection_device.lin > all-lowered
  $ grep -c 'linkage_attributes = #spirv.linkage_attributes' all-lowered || test $? -eq 1
  0
  $ linea dump-mlir --scope=all --target=gpu --stage=spirv "$LINEA_ROOT"/tests/cmd/fixtures/inspection_device.lin > all-structured
  $ grep -c 'spirv.module' all-structured
  1
  $ linea dump-mlir --target=gpu --function=main "$LINEA_ROOT"/tests/cmd/fixtures/inspection_device.lin
  error: no admitted GPU implementation matches the selected source functions
  [64]
  $ linea build --keep "$LINEA_ROOT"/tests/cmd/fixtures/inspection_device.lin -o device
  $ set -- device.gpu-*.guarded-fma.spv
  $ for profile in software guarded preserve guarded-fma preserve-fma; do
  >   suffix=".$profile"
  >   if [ "$profile" = software ]; then suffix=""; fi
  >   spirv-dis "${1%.guarded-fma.spv}$suffix.spv" > expected || exit
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function=twice "$LINEA_ROOT"/tests/cmd/fixtures/inspection_device.lin > image || exit
  >   sed -n '/^; SPIR-V/,$p' image > actual
  >   cmp expected actual || exit
  > done
  $ linea dump-mlir --target=gpu --gpu-profile=guarded-fma missing.lin
  error: --gpu-profile requires --target=gpu --stage=image
  [64]
  $ linea dump-mlir --target=host --stage=image missing.lin
  error: --stage=image requires --target=gpu
  [64]
