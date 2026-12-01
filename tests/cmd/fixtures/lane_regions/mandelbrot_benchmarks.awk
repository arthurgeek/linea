# Follow direct calls and callable addresses through the benchmark and task
# specializations. The ordinary contiguous entry must reach the scalar row.
function symbol(line) {
    if (match(line, /@("[^"]*"|[[:alnum:]_.-]+)/))
        return substr(line, RSTART, RLENGTH)
    return ""
}

function check(name, expected, start, first, last, current, next_symbol, i, packed, scalar) {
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
        scalar += current == "@source.fractal.escape_rounds"
        for (i = 1; i <= edges[current]; ++i) {
            next_symbol = target[current, i]
            if (visited[next_symbol] != walk && defined[next_symbol]) {
                visited[next_symbol] = walk
                queue[++last] = next_symbol
            }
        }
    }
    if ((packed > 0) == expected && (expected || scalar))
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

function check_window_worker(entry, name, worker, regular, periodic, regular_packed, periodic_packed, packed, scalar) {
    for (worker in defined) {
        if (worker !~ ("^@source[.]" name "([.]instance[0-9]+)?$"))
            continue
        if (!find_callee(entry, "^" worker "$", 0))
            continue
        regular = find_callee(worker, "^@source[.]escape_tile([.]instance[0-9]+)?$", 0)
        periodic = find_callee(worker, "^@source[.]escape_tile_periodic([.]instance[0-9]+)?$", 0)
        if (regular == "" || periodic == "")
            continue
        regular_packed = find_callee(regular, "^@linea[.]lanes[.]", 1) != ""
        periodic_packed = find_callee(periodic, "^@linea[.]lanes[.]", 1) != ""
        packed = packed || (regular_packed && periodic_packed)
        scalar = scalar || (!regular_packed && !periodic_packed)
    }
    if (!packed)
        print name " does not reach both packed escape recurrences" > "/dev/stderr"
    if (!scalar)
        print name " does not reach both ordinary escape recurrences" > "/dev/stderr"
    return packed && scalar
}

# The explicit executor launches a coordinator independently of the local
# task.map fallback. Check the callback given to that launch, not just the
# presence of a packed worker elsewhere in the benchmark.
function check_coordinators(name, worker, start, mapper, i, launch, entry, packed, scalar) {
    start = "@\"source.\\22" name "\\22\""
    for (mapper in defined) {
        if (mapper !~ /^@source[.]map_on_while[.]instance[0-9]+$/)
            continue
        if (!find_callee(start, "^" mapper "$", 0))
            continue
        for (i = 1; i <= edges[mapper]; ++i) {
            launch = target[mapper, i]
            if (launch !~ /^@source[.]std[.]task[.]start([.]instance[0-9]+)?$/)
                continue
            entry = find_callee(launch, "^@native[.]runtime[.]source[.]std[.]task[.]run_body[.]", 0)
            if (!entry || !find_callee(entry, "^@source[.]" worker "[.]", 0))
                continue
            if (find_callee(entry, "^@linea[.]lanes[.]", 1))
                packed = 1
            else
                scalar = 1
        }
    }
    if (!packed || !scalar)
        print "missing ordinary or packed persistent coordinator: " name > "/dev/stderr"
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
        buffered = check_window_worker(entry, "color_work")
        full = check_window_worker(entry, "write_view_rows")
        exit !(buffered && full)
    }
    ok = check("Mandelbrot CPU contiguous", 0)
    ok = check("Mandelbrot CPU four workers contiguous rows", 0) && ok
    ok = check("Mandelbrot CPU SIMD", 1) && ok
    ok = check("Mandelbrot CPU four workers + SIMD", 1) && ok
    ok = check("Mandelbrot window joined framebuffer SIMD boundary (1920 x 1536)", 1) && ok
    ok = check_coordinators("Mandelbrot window framebuffer SIMD boundary (1920 x 1536)", "write_direct_tile") && ok
    ok = check_coordinators("Mandelbrot window retained output automatic workers + SIMD (1920 x 1536)", "color_work") && ok
    exit !ok
}
