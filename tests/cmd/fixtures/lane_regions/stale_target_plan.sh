#!/bin/sh
case "${LINEA_TEST_STALE_PROTOCOL:-}" in
    response)
        "$LINEA_REAL_TARGET_PLAN" | sed -E 's/"protocol":[0-9]+/"protocol":2/; s/"scalar_affine":(true|false),//g'
        exit
        ;;
    refusal)
        printf '%s\n' '{"protocol":2,"reason":"unsupported_version","status":"protocol_error"}'
        exit 2
        ;;
esac
# Keep the real target, helper identity and body binding. Emulate a helper
# from before support for the first NaN comparison in the recurrence query.
"$LINEA_REAL_TARGET_PLAN" |
    sed -E 's/"regions":\[.*\],"request_digest"/"regions":[{"id":0,"status":"refused","reason":"unsupported_operation","operation_id":3}],"request_digest"/'
