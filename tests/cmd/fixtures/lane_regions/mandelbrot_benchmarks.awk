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

/^  (func[.]func|llvm[.]func) / {
    owner = symbol($0)
    defined[owner] = 1
    next
}
/^  }$/ { owner = "" }
owner && / (func[.]call|llvm[.]call|llvm[.]mlir[.]addressof) @/ {
    target[owner, ++edges[owner]] = symbol($0)
}
owner && /%div_result:[0-9]+ = scf[.]while/ { divergent[owner] = 1 }

END {
    ok = check("Mandelbrot CPU contiguous", 0)
    ok = check("Mandelbrot CPU four workers contiguous rows", 0) && ok
    ok = check("Mandelbrot CPU SIMD", 1) && ok
    ok = check("Mandelbrot CPU four workers + SIMD", 1) && ok
    exit !ok
}
