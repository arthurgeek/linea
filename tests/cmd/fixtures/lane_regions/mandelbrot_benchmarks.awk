# Follow calls through the benchmark and window workers to the recurrence.
function symbol(line) {
    if (match(line, /@("[^"]*"|[[:alnum:]_.-]+)/))
        return substr(line, RSTART, RLENGTH)
    return ""
}

function check(name, expected, start, first, last, current, next_symbol, i, packed, recurrence, color, outer, scalar_dispatch, simd_dispatch) {
    start = "@\"source.\\22" name "\\22\""
    if (!defined[start]) {
        print "missing benchmark entry: " name > "/dev/stderr"
        return 0
    }
    ++walk
    first = last = 1
    queue[last] = start
    visited[start] = walk
    while (first <= last) {
        current = queue[first++]
        packed += divergent[current]
        recurrence += current == "@source.fractal.escape_rounds"
        color += current == "@source.visible_color"
        outer += current ~ /^@source[.]std[.]tensor[.]outer_map_tiles_in_mode([.]instance[0-9]+)?$/
        scalar_dispatch += current ~ /^@source[.]std[.]tensor[.]outer_map_tiles_into([.]instance[0-9]+)?$/
        simd_dispatch += current ~ /^@source[.]std[.]tensor[.]outer_map_simd_tiles_into([.]instance[0-9]+)?$/
        for (i = 1; i <= edges[current]; ++i) {
            next_symbol = target[current, i]
            if (visited[next_symbol] != walk && defined[next_symbol]) {
                visited[next_symbol] = walk
                queue[++last] = next_symbol
            }
        }
    }
    if ((packed > 0) == expected && recurrence && color && outer && (scalar_dispatch > 0) == !expected && (simd_dispatch > 0) == expected)
        return 1
    print "unexpected numerical call path: " name > "/dev/stderr"
    return 0
}

function find_callee(start, pattern, need_divergence, first, last, current, next_symbol, i) {
    if (!defined[start])
        return ""
    ++walk
    first = last = 1
    queue[last] = start
    visited[start] = walk
    while (first <= last) {
        current = queue[first++]
        if (current ~ pattern && (!need_divergence || divergent[current]))
            return current
        for (i = 1; i <= edges[current]; ++i) {
            next_symbol = target[current, i]
            if (visited[next_symbol] != walk && defined[next_symbol]) {
                visited[next_symbol] = walk
                queue[++last] = next_symbol
            }
        }
    }
    return ""
}

function color_path(tile, color, recurrence, numerical) {
    color = find_callee(tile, "^@source[.]" color "$", 0)
    if (color == "")
        return 0
    numerical = find_callee(color, "^@source[.]fractal[.]" recurrence "$", 0)
    return find_callee(numerical, "^@source[.]fractal[.]escape_rounds$", 0) != ""
}

# Follow actual window calls through the shared outer-map dispatch, the
# joined worker and each concrete tile. Each coloring kernel must reach the
# original recurrence in both scalar and packed mode, and no scalar dispatch
# may reach a packed recurrence.
function check_window_workers(entry, dispatch, expected, tile, regular, periodic, packed, scalar_regular, scalar_periodic, packed_regular, packed_periodic, ok) {
    ok = 1
    for (dispatch in defined) {
        if (dispatch !~ /^@source[.]std[.]tensor[.]outer_map_(simd_)?tiles_into([.]instance[0-9]+)?$/)
            continue
        if (!find_callee(entry, "^" dispatch "$", 0))
            continue
        expected = dispatch ~ /outer_map_simd_tiles_into/
        if (!find_callee(dispatch, "^@source[.]std[.]tensor[.]outer_map_tiles_in_mode([.]instance[0-9]+)?$", 0))
            return 0
        for (tile in defined) {
            if (tile !~ /^@source[.]std[.]tensor[.]outer_map_tile([.]instance[0-9]+)?$/)
                continue
            if (!find_callee(dispatch, "^" tile "$", 0))
                continue
            regular = color_path(tile, "visible_color", "visible_escape_rounds")
            periodic = color_path(tile, "periodic_color", "visible_escape_rounds_periodic")
            if (!(regular || periodic))
                continue
            packed = find_callee(tile, "^@linea[.]lanes[.]", 1) != ""
            if (packed != expected) {
                print "wrong SIMD mode for window dispatch: " dispatch > "/dev/stderr"
                ok = 0
            }
            if (expected && packed) {
                packed_regular = packed_regular || regular
                packed_periodic = packed_periodic || periodic
            } else if (!expected && !packed) {
                scalar_regular = scalar_regular || regular
                scalar_periodic = scalar_periodic || periodic
            }
        }
    }
    if (!(packed_regular && packed_periodic))
        print "shared outer-map worker does not reach both color paths with packed recurrence" > "/dev/stderr"
    if (!(scalar_regular && scalar_periodic))
        print "shared outer-map worker does not reach both ordinary color paths and their shared recurrence" > "/dev/stderr"
    return ok && packed_regular && packed_periodic && scalar_regular && scalar_periodic
}

/^  (func[.]func|llvm[.]func) / {
    owner = symbol($0)
    defined[owner] = 1
    next
}
/^  }$/ { owner = "" }
owner && / (func[.]call|func[.]constant|llvm[.]call|llvm[.]mlir[.]addressof) @/ {
    target[owner, ++edges[owner]] = symbol($0)
}
owner && /%(div|pair)_result:[0-9]+ = scf[.]while/ { divergent[owner] = 1 }

END {
    if (window) {
        entry = find_callee("@source.main", "^@source[.]show_window([.]instance[0-9]+)?$", 0)
        exit !check_window_workers(entry)
    }
    ok = check("Mandelbrot sequential CPU", 0)
    ok = check("Mandelbrot parallel CPU", 0) && ok
    exit !(check("Mandelbrot SIMD", 1) && ok)
}
