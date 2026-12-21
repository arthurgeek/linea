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

set -l choice (complete -C 'probe --mode=me')
test "$choice" = --mode=metal; or exit 1
set -l short_choice (complete -C 'probe -qmvu')
test "$short_choice" = -qmvulkan; or exit 1
set -l pending_choice (complete -C 'probe "two words" --mode m')
test "$pending_choice" = metal; or exit 1
set -l unknown_choice (complete -C 'probe --mode=no')
test (count $unknown_choice) -eq 0; or exit 1

# Loading a second generated completion must retain both registrations.
source other.fish; or exit 1
functions -q __linea_70726f6265_complete; or exit 1
functions -q __linea_6f74686572_complete; or exit 1
set -l other_mode (complete -C 'other --mode=re')
test "$other_mode" = --mode=remote; or exit 1
set -l first_mode (complete -C 'probe --mode=me')
test "$first_mode" = --mode=metal; or exit 1
