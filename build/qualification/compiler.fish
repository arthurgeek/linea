# Capture the executable that will actually run. A development shell exposes
# a launcher, whose bytes are independent of the compiler it selects.
function qualification_compiler -a requested destination
    if set -q LINEA_PROFILE_RUNTIME_SUMMARY; or set -q LINEA_PROFILE_RUNTIME_TRACE
        echo 'Clear inherited LINEA_PROFILE_RUNTIME_SUMMARY and LINEA_PROFILE_RUNTIME_TRACE before qualification.' >&2
        return 1
    end
    if test -L "$requested"
        echo 'Use a regular compiler executable or the checkout launcher.' >&2
        return 1
    end
    set -l compiler (realpath "$requested"); or return 1
    set -l launcher (realpath build/bin/linea); or return 1
    if test "$compiler" = "$launcher"
        set compiler ("$launcher" --print-compiler-path); or return 1
        set compiler (realpath "$compiler"); or return 1
    else if string match -q '*/build/bin/linea' -- "$compiler"; and test (head -c 2 "$compiler") = '#!'
        echo 'Use the current checkout launcher or pass an explicit compiler executable.' >&2
        return 1
    end
    test -f "$compiler"; and test -x "$compiler"; or return 1
    set -l identity (dirname "$compiler")/linea-identity
    test -x "$identity"; and not test -L "$identity"; or return 1
    "$identity" verify "$compiler" "$LINEA_DEV_GPU" > "$destination/compiler.build.json"; or return 1
    set -l revision (git rev-parse --verify HEAD); or return 1
    printf '%s\n' "$compiler" > "$destination/compiler.path"; or return 1
    printf '%s\n' "$revision" > "$destination/checkout.revision"; or return 1
    git diff --binary HEAD -- > "$destination/checkout.patch"; or return 1
    git ls-files --others --exclude-standard > "$destination/checkout.untracked"; or return 1
    shasum -a 256 "$compiler" > "$destination/compiler.sha256"; or return 1
    printf '%s\n' "$compiler"
end
