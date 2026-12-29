// The enclosing translated software callback supplies binary32 arithmetic
// and the canonical inverse-deviation implementation. The ordered row path
// is the existing GPU normalization algorithm, including overflow scaling.
struct LineaNormShape { uint rows; uint width; uint scalar; uint reserved; };

static inline bool linea_norm_admitted(uint word, uint minimum, uint maximum) {
    uint magnitude = word & 0x7fffffffu;
    return magnitude == 0u || (magnitude >= minimum && magnitude <= maximum);
}

static inline uint linea_norm_scale(uint anchor) {
    uint magnitude = anchor & 0x7fffffffu;
    return linea_f32_gt(magnitude, 1399379109u) ? magnitude : 0x3f800000u;
}

static inline uint linea_norm_offset(uint value, uint anchor, uint scale) {
    if (scale == 0x3f800000u) return linea_f32_sub(value, anchor);
    return linea_f32_div(linea_f32_sub(linea_f32_mul(0x3f000000u, value),
        linea_f32_mul(0x3f000000u, anchor)), linea_f32_mul(0x3f000000u, scale));
}

static inline uint linea_norm_maximum(uint prior, uint value) {
    if (linea_f32_ne(prior, prior)) return prior;
    if (linea_f32_ne(value, value) || linea_f32_gt(value, prior)) return value;
    return prior;
}

static inline uint linea_norm_gradient_maximum(uint prior, uint value) {
    if (linea_f32_ne(prior, prior)) return prior;
    if (linea_f32_ne(value, value) || linea_f32_gt(value, prior)) return value;
    uint negative = linea_f32_sub(0u, value);
    return linea_f32_gt(negative, prior) ? negative : prior;
}
