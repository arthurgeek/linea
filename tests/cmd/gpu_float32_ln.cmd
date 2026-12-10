A resident map of the ordinary Float32 logarithm compiles to validated
Vulkan 1.1 images in every binary32 arithmetic profile without opening a device.

  $ cat > logarithm.lin <<'LINEA'
  > import std.gpu
  >
  > fn logarithm_element(value: Float32) -> Float32 {
  >     value.ln()
  > }
  >
  > fn main() -> UInt8 {
  >     defer let device = gpu.Device.open().unwrap()
  >     defer let input = device.matrix([[Float32(2.0), 4.0]]).unwrap()
  >     defer let output = input.map(logarithm_element).unwrap()
  >     defer let host = gpu.download(output).unwrap()
  >     UInt8(host.length())
  > }
  > LINEA
  $ for profile in software guarded preserve guarded-fma preserve-fma; do
  >   linea dump-mlir --function=logarithm_element --target=gpu --stage=image --gpu-profile="$profile" logarithm.lin > "$profile.dis" || exit
  >   grep -q 'OpEntryPoint GLCompute' "$profile.dis" || exit
  > done
