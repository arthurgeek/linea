#!/bin/sh
# Keep the real target, helper identity and body binding. Emulate a helper
# from before support for the first NaN comparison in the recurrence query.
"$LINEA_REAL_TARGET_PLAN" |
    sed -E 's/"regions":\[.*\],"request_digest"/"regions":[{"id":0,"status":"refused","reason":"unsupported_operation","operation_id":3}],"request_digest"/'
