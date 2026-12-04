# Follow calls through the benchmark and window workers to the recurrence.
function symbol(line) {
    if (match(line, /@("[^"]*"|[[:alnum:]_.-]+)/))
        return substr(line, RSTART, RLENGTH)
    return ""
}

function check(name, expected, start, first, last, current, next_symbol, i, packed, recurrence, color) {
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
        for (i = 1; i <= edges[current]; ++i) {
            next_symbol = target[current, i]
            if (visited[next_symbol] != walk && defined[next_symbol]) {
                visited[next_symbol] = walk
                queue[++last] = next_symbol
            }
        }
    }
    if ((packed > 0) == expected && recurrence && color)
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

function check_window_worker(entry, name, worker, regular, periodic, regular_packed, periodic_packed, packed, scalar) {
    for (worker in defined) {
        if (worker !~ ("^@source[.]" name "([.]instance[0-9]+)?$"))
            continue
        if (!find_callee(entry, "^" worker "$", 0))
            continue
        regular = find_callee(worker, "^@source[.]visible_tile([.]instance[0-9]+)?$", 0)
        periodic = find_callee(worker, "^@source[.]periodic_tile([.]instance[0-9]+)?$", 0)
        if (!color_path(regular, "visible_color", "visible_escape_rounds") ||
            !color_path(periodic, "periodic_color", "visible_escape_rounds_periodic"))
            continue
        regular_packed = find_callee(regular, "^@linea[.]lanes[.]", 1) != ""
        periodic_packed = find_callee(periodic, "^@linea[.]lanes[.]", 1) != ""
        packed = packed || (regular_packed && periodic_packed)
        scalar = scalar || (!regular_packed && !periodic_packed)
    }
    if (!packed)
        print name " does not reach both color paths with packed recurrence" > "/dev/stderr"
    if (!scalar)
        print name " does not reach both ordinary color paths and their shared recurrence" > "/dev/stderr"
    return packed && scalar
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
        exit !check_window_worker(entry, "write_view_rows")
    }
    ok = check("Mandelbrot sequential CPU", 0)
    ok = check("Mandelbrot parallel CPU", 0) && ok
    exit !(check("Mandelbrot SIMD", 1) && ok)
}
