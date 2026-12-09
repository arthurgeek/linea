A host submission over a narrowed row range produces a typed binary device
image. The image binds two inputs and one output and performs the unsigned
conversion and Float32 addition without requiring 64-bit shader integers.

  $ printf 'import std.gpu\nimport std.mem\n\n@(copyable, derive(Release))\nstruct Reading { ignored: UInt64, baseline: Float32, count: UInt32 }\n\nfn adjust(row: Reading) -> Float32 {\n    row.baseline + Float32(row.count)\n}\n\nfn main() -> Result[UInt8, gpu.GpuError] {\n    defer let device = gpu.Device.open()?\n    defer var rows: @soa mem.Vec[Reading] = mem.Vec.new()\n    &rows.reserve(23).unwrap()\n    &rows.push(.{ ignored = 38, baseline = -0.5, count = 4 }).unwrap()\n    &rows.push(.{ ignored = 56, baseline = 2.25, count = 7 }).unwrap()\n    let tail = rows.as_slice().subspan(start: 1, count: 1).unwrap()\n    let job = gpu.submit_rows[Reading, Float32](device, tail, adjust)?\n    defer let result = job.wait()?\n    .Ok(if result.dimensions() == [UInt64(1)] { 0 } else { 1 })\n}\n' > row.lin
  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded --function=adjust row.lin > row.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_zip"' row.dis
  $ grep -q 'OpDecorate %input Binding 0' row.dis
  $ grep -q 'OpDecorate %output Binding 1' row.dis
  $ grep -q 'OpDecorate %right Binding 2' row.dis
  $ grep -q 'OpDecorate %_runtimearr_uint ArrayStride 4' row.dis
  $ grep -q 'OpConvertUToF %float' row.dis
  $ grep -q 'OpFAdd %float' row.dis
  $ if grep -q 'OpCapability Int64' row.dis; then exit 1; fi
