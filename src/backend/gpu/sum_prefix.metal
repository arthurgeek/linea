struct LineaCompensatedShape { uint outputs; uint stride; uint extent; uint initial; };

// Finite normal words of magnitude >= 2^-100 are integer multiples of
// 2^-123. Every intermediate in the admitted prefix is such a multiple,
// so subtraction/cancellation cannot produce a nonzero denormal. The term bound 2^80 and accumulator bound 2^110
// ensure the next four scalar operations cannot overflow.
static inline bool linea_compensated_admitted(uint word) {
    uint magnitude = word & 0x7fffffffu;
    return magnitude == 0u || (magnitude >= 0x0d800000u && magnitude <= 0x67800000u);
}
