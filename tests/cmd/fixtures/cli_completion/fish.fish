set -gx PATH (pwd) $PATH
source probe.fish; or exit 1
set -l quoted (complete -C 'probe "two wo')
test "$quoted" = 'two words'; or exit 1
set -l escaped (complete -C 'probe two\ wo')
test "$escaped" = 'two words'; or exit 1
set -l child (complete -C 'probe "two words" --on')
test "$child" = --only; or exit 1
set -l multiline (complete -C 'probe "two words" "a
b" --on')
test "$multiline" = --only; or exit 1
set -l attached (complete -C 'probe --device=me')
test "$attached" = --device=media-file; or exit 1
set -l short (complete -C 'probe -qdme')
test "$short" = -qdmedia-file; or exit 1
set -l duplicate (complete -C 'probe --device=cpu --device me')
test (count $duplicate) -eq 0; or exit 1
