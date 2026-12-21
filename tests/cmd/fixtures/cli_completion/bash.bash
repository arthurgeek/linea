#!/bin/bash
set -e
export PATH="$PWD:$PATH"
source probe.bash
COMP_LINE='probe "two wo'
COMP_POINT=${#COMP_LINE}
COMP_WORDS=(probe '"two wo')
COMP_CWORD=1
_linea_70726f6265_complete
test "${COMPREPLY[*]}" = 'two words'
COMP_LINE='probe two\ wo'
COMP_POINT=${#COMP_LINE}
COMP_WORDS=(probe 'two\ wo')
COMP_CWORD=1
_linea_70726f6265_complete
test "${COMPREPLY[*]}" = 'two words'
COMP_LINE='probe "two words" "a
b" --on'
COMP_POINT=${#COMP_LINE}
COMP_WORDS=(probe '"two words"' '"a
b"' --on)
COMP_CWORD=3
_linea_70726f6265_complete
test "${COMPREPLY[*]}" = --only
COMP_LINE='probe --device=me'
COMP_POINT=${#COMP_LINE}
COMP_WORDS=(probe --device = me)
COMP_CWORD=3
_linea_70726f6265_complete
test "${COMPREPLY[*]}" = media-file
# Bash 3.2's interactive completion supplies a full word in COMP_WORDS but
# its function argument two is the value after the Readline '=' word break.
COMP_WORDS=(probe --device=me)
COMP_CWORD=1
_linea_70726f6265_complete probe me probe
test "${COMPREPLY[*]}" = media-file
COMP_LINE='probe -qdme'
COMP_POINT=${#COMP_LINE}
COMP_WORDS=(probe -qdme)
COMP_CWORD=1
_linea_70726f6265_complete
test "${COMPREPLY[*]}" = -qdmedia-file
COMP_LINE='probe --device=cpu --device me'
COMP_POINT=${#COMP_LINE}
COMP_WORDS=(probe --device = cpu --device me)
COMP_CWORD=5
_linea_70726f6265_complete
test "${#COMPREPLY[@]}" = 0

COMP_LINE='probe --mode=me'
COMP_POINT=${#COMP_LINE}
COMP_WORDS=(probe --mode = me)
COMP_CWORD=3
_linea_70726f6265_complete
test "${COMPREPLY[*]}" = metal
COMP_WORDS=(probe --mode=me)
COMP_CWORD=1
_linea_70726f6265_complete probe me probe
test "${COMPREPLY[*]}" = metal
COMP_LINE='probe -qmvu'
COMP_POINT=${#COMP_LINE}
COMP_WORDS=(probe -qmvu)
COMP_CWORD=1
_linea_70726f6265_complete
test "${COMPREPLY[*]}" = -qmvulkan
COMP_LINE='probe "two words" --mode m'
COMP_POINT=${#COMP_LINE}
COMP_WORDS=(probe '"two words"' --mode m)
COMP_CWORD=3
_linea_70726f6265_complete
test "${COMPREPLY[*]}" = metal

# Loading another script must keep both functions and registrations independent.
source other.bash
complete -p probe | grep -q _linea_70726f6265_complete
complete -p other | grep -q _linea_6f74686572_complete
COMP_LINE='other --mode=re'
COMP_POINT=${#COMP_LINE}
COMP_WORDS=(other --mode = re)
COMP_CWORD=3
_linea_6f74686572_complete
test "${COMPREPLY[*]}" = remote
COMP_LINE='probe --mode=me'
COMP_POINT=${#COMP_LINE}
COMP_WORDS=(probe --mode = me)
COMP_CWORD=3
_linea_70726f6265_complete
test "${COMPREPLY[*]}" = metal

# A modern Readline cursor counts characters in UTF-8; legacy Bash counts
# bytes. Mid-token completion must stop at the cursor, including after
# quoted accents, Japanese characters and emoji.
for completion_locale in C.UTF-8 en_US.UTF-8; do
    if LC_ALL="$completion_locale" locale charmap 2>/dev/null | grep -qi 'UTF-8'; then
        export LC_ALL="$completion_locale"
        break
    fi
done
completion_point() {
    if (( BASH_VERSINFO[0] < 4 )); then
        local LC_ALL=C
    fi
    COMP_POINT=${#1}
}
COMP_LINE='probe "two words" "café 日本😀" --only'
completion_point 'probe "two words" "café 日本😀" --on'
COMP_WORDS=(probe '"two words"' '"café 日本😀"' --only)
COMP_CWORD=3
_linea_70726f6265_complete probe --on '"café 日本😀"'
test "${#COMPREPLY[@]}" = 1
test "${COMPREPLY[0]}" = --only

# Attached filenames containing literal newlines or spaces are one
# candidate each, even with a multibyte prefix and a mid-token cursor.
prefix='café-日本😀'
newline_file="$prefix"$'\nlast'
space_file="$prefix space"
plain_file="$prefix.txt"
touch -- "$newline_file" "$space_file" "$plain_file"
COMP_LINE="probe --device=${prefix}TAIL"
completion_point "probe --device=$prefix"
COMP_WORDS=(probe --device = "${prefix}TAIL")
COMP_CWORD=3
_linea_70726f6265_complete probe "$prefix" =
test "${#COMPREPLY[@]}" = 3
for expected in "$newline_file" "$space_file" "$plain_file"; do
    found=
    for item in "${COMPREPLY[@]}"; do
        if [[ $item == "$expected" ]]; then found=yes; fi
    done
    test "$found" = yes
done
COMP_LINE="probe -qd$prefix"
completion_point "$COMP_LINE"
COMP_WORDS=(probe "-qd$prefix")
COMP_CWORD=1
_linea_70726f6265_complete probe "-qd$prefix" probe
test "${#COMPREPLY[@]}" = 3
for expected in "$newline_file" "$space_file" "$plain_file"; do
    found=
    for item in "${COMPREPLY[@]}"; do
        if [[ $item == "-qd$expected" ]]; then found=yes; fi
    done
    test "$found" = yes
done

# The optional helper must run in the caller's locale, and produce the
# same attached and mid-token value. Simulate its documented output
# variables when the distribution does not ship bash-completion.
original_locale=$LC_ALL
_get_comp_words_by_ref() {
    test "$LC_ALL" = "$original_locale"
    words=(probe '"two words"' '"café 日本😀"' --only)
    cword=3
    cur=--on
}
COMP_LINE='probe "two words" "café 日本😀" --only'
completion_point 'probe "two words" "café 日本😀" --on'
COMP_WORDS=(probe '"two words"' '"café 日本😀"' --only)
COMP_CWORD=3
_linea_70726f6265_complete probe --on '"café 日本😀"'
test "${COMPREPLY[0]}" = --only

# A distribution helper may refuse a completion or use nonzero intermediate
# shell statuses. Calling it conditionally protects callers using errexit.
_get_comp_words_by_ref() {
    words=(incomplete helper output)
    cword=0
    cur=bad
    return 1
}
_linea_70726f6265_complete probe --on '"café 日本😀"'
test "${#COMPREPLY[@]}" = 1
test "${COMPREPLY[0]}" = --only
unset -f _get_comp_words_by_ref

# Literal executable paths can contain spaces and Unicode.
path='./probe copy café-日本😀'
source probe-path.bash
complete -p "$path" | grep -q '_linea_'
namespace=$(printf '%s' "$path" | od -An -tx1 | tr -d ' \n')
COMP_LINE="\"$path\" --mode=me"
completion_point "$COMP_LINE"
COMP_WORDS=("\"$path\"" --mode = me)
COMP_CWORD=3
"_linea_${namespace}_complete" "$path" me =
test "${COMPREPLY[0]}" = metal
