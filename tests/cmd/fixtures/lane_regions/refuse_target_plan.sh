#!/bin/sh
# Retain the real target and body binding for the single map request.
case "$LINEA_TEST_VECTOR_REFUSAL" in
    unsupported_width)
        "$LINEA_REAL_TARGET_PLAN" | sed -E \
            -e 's/"fixed_register_bits":[0-9]+/"fixed_register_bits":0/' \
            -e 's/"regions":\[.*\],"request_digest"/"regions":[{"id":0,"status":"refused","reason":"no_fixed_vector_candidate","candidates":[]}],"request_digest"/'
        ;;
    missing_costs)
        "$LINEA_REAL_TARGET_PLAN" | sed -E \
            -e 's/"fixed_register_bits":[0-9]+/"fixed_register_bits":128/' \
            -e 's/"regions":\[.*\],"request_digest"/"regions":[{"id":0,"status":"refused","reason":"invalid_vector_costs","candidates":[{"vf":2,"max_interleave":1,"prefer_umax_i32":false,"prefer_umax_i64":false,"scalar_affine":false,"vector_cost":{"status":"invalid"}},{"vf":4,"max_interleave":1,"prefer_umax_i32":false,"prefer_umax_i64":false,"scalar_affine":false,"vector_cost":{"status":"invalid"}}]}],"request_digest"/'
        ;;
    *) exit 2 ;;
esac
