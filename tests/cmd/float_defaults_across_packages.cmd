Check exported floating constants and defaults in a separate package. The
second command uses the checked-library cache built by the first.

  $ mkdir app settings
  $ printf '{"kind":"library","name":"settings"}\n' > settings/linea.json
  $ printf 'pub let rate: Float32 = 1.0000000596046447753906250000000001\n\npub let zero: Float64 = -0.0\n\npub fn bits(value: Float32 = rate, sign: Float64 = zero) -> Bool {\n    value.to_bits() == 1065353217 && sign.to_bits() == 9223372036854775808\n}\n' > settings/settings.lin
  $ printf '{"dependencies":{"settings":{"path":"../settings"}}}\n' > app/linea.json
  $ printf 'import settings\nimport std.tensor\n\nfn main() -> UInt8 {\n    if !settings.bits() || settings.bits(sign: 0.0) { return 1 }\n    if settings.rate.to_bits() != 1065353217 { return 2 }\n    if tensor.adamw_beta2.to_bits() != Float64(0.999).to_bits() { return 3 }\n    0\n}\n' > app/main.lin
  $ LINEA_CACHE_DIR="$PWD/cache" linea run app
  $ test -n "$(ls -A cache)"
  $ LINEA_CACHE_DIR="$PWD/cache" linea run app
  $ LINEA_CACHE_DIR= linea run app
