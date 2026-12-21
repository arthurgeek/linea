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
