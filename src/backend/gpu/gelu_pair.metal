// Full-precision Gaussian-CDF GELU and local slope. The finite admitted
// interval uses fused Float32 arithmetic and the native precise exponential.
// Every other bit pattern uses the linked strict evaluation (signed zero
// has an exact direct result). See the semantic activation ADR.
static inline uint2 linea_gelu_pair_value_slope(uint bits)
{
    uint magnitude = bits & 0x7fffffffu;
    if (magnitude == 0u) return uint2(bits, 0x3f000000u);
    if (magnitude <= 0x35800000u || magnitude >= 0x41000000u ||
        ((bits & 0x80000000u) != 0 && magnitude >= 0x3f4033c6u && magnitude <= 0x3f40b6d8u))
        return linea_split_entry(bits);
    float x = as_type<float>(bits);
    float a = as_type<float>(magnitude);
    float t = (a - 2.0f) / (a + 2.0f);
    float p = 0.000014659116097f;
    p = fma(p, t, -0.000054636409580f);
    p = fma(p, t, -0.00018689324633f);
    p = fma(p, t, 0.00010549088877f);
    p = fma(p, t, 0.00087074961821f);
    p = fma(p, t, 0.00084725754396f);
    p = fma(p, t, -0.0019652340572f);
    p = fma(p, t, -0.0067430825325f);
    p = fma(p, t, -0.00046737593666f);
    p = fma(p, t, 0.036720627884f);
    p = fma(p, t, 0.028797227494f);
    p = fma(p, t, -0.33140452305f);
    p = fma(p, t, 0.67240800620f);
    float factor = p / (a + 2.0f);
    float exponential = precise::exp(-0.5f * a * a);
    float value_tail = -a * factor * exponential;
    float slope_tail = (factor - a * 0.3989422804014327f) * exponential;
    float value = x < 0.0f ? value_tail : x + value_tail;
    float slope = x < 0.0f ? slope_tail : 1.0f - slope_tail;
    return uint2(as_type<uint>(value), as_type<uint>(slope));
}
