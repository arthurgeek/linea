set -e
export PATH="$PWD:$PATH"
autoload -Uz compinit
compinit -C -D
source probe.zsh
test "$_comps[probe]" = _linea_70726f6265_complete
# Run the real completion function with the raw words and PREFIX that ZLE
# supplies. Capture compadd's arguments, since it normally needs a live ZLE.
compadd() { received=("${candidates[@]}"); }
compset() { attached="$2"; return 0; }
_files() { files=yes; return 0; }
words=(probe '"two wo')
CURRENT=2
PREFIX='two wo'
received=()
_linea_70726f6265_complete
test "${received[*]}" = 'two words'
words=(probe 'two\ wo')
CURRENT=2
PREFIX='two\ wo'
received=()
_linea_70726f6265_complete
test "${received[*]}" = 'two words'
words=(probe '"two words"' '"a
b"' --on)
CURRENT=4
PREFIX=--on
received=()
_linea_70726f6265_complete
test "${received[*]}" = --only
words=(probe --device=me)
CURRENT=2
PREFIX=--device=me
received=()
attached=
files=
_linea_70726f6265_complete
test "$attached" = --device= && test "$files" = yes
words=(probe --device=cpu --device me)
CURRENT=4
PREFIX=me
received=()
files=
_linea_70726f6265_complete
test "${#received[@]}" = 0 && test -z "$files"

words=(probe --mode=me)
CURRENT=2
PREFIX=--mode=me
received=()
attached=
files=
_linea_70726f6265_complete
test "$attached" = --mode= && test "${received[*]}" = metal && test -z "$files"
words=(probe -qmvu)
CURRENT=2
PREFIX=-qmvu
received=()
attached=
_linea_70726f6265_complete
test "$attached" = -qm && test "${received[*]}" = vulkan
words=(probe '"two words"' --mode m)
CURRENT=4
PREFIX=m
received=()
_linea_70726f6265_complete
test "${received[*]}" = metal

source other.zsh
test "$_comps[probe]" = _linea_70726f6265_complete
test "$_comps[other]" = _linea_6f74686572_complete
words=(other --mode=re)
CURRENT=2
PREFIX=--mode=re
received=()
attached=
files=
_linea_6f74686572_complete
test "$attached" = --mode= && test "${received[*]}" = remote && test -z "$files"
words=(probe --mode=me)
CURRENT=2
PREFIX=--mode=me
received=()
attached=
files=
_linea_70726f6265_complete
test "$attached" = --mode= && test "${received[*]}" = metal && test -z "$files"
