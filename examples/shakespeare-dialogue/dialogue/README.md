# MiniGPT dialogue analysis

The standalone `shakespeare-dialogue` example reads an archive, the original corpus and saved
continuations. It verifies the archive identity, corpus hash, upstream
split and character vocabulary before indexing the training prefix.
It does not build a model or open a device.

```fish
set corpus ~/Downloads/linea-mini-gpt/tiny-shakespeare.txt
set result (mktemp -d)
mkdir "$result/metrics" "$result/events"
./shakespeare-dialogue step2000.safetensors "$corpus" --output "$result" \
    --prompt 'MENENIUS:' --generation generation.txt
```

For a panel, replace the final two options with `--manifest manifest.json`.
Schema 1 contains `checkpoint_sha256`, `corpus_sha256`, `context` and
`samples`. Each sample has `prompt` including the colon, `seed`, `path`
relative to the current directory or absolute, `sha256` and `tokens`.
Duplicate prompt/seed pairs, wrong lengths and hash mismatches fail
before analysis. Each output is created atomically in a fresh directory.

`--buckets 256,512,1024` sets inclusive cutoffs. `--drift-threshold 2`
sets the primary rule. Traces also cover thresholds 1, 2 and 3.
`--trials 512` sets the draws per continuation per control.

## Reference

The fixed reference applies to SHA-256
`86c4e6aa9db7c042ec79f339dcb96d42b0075e16b8fc2e86bf0ca57e2dc565ed`.
The upstream character split ends at byte 1,003,854 exclusive. The
[public-domain MIT Moby Shakespeare edition](https://shakespeare.mit.edu/)
provides play titles, first and last speeches and speaker labels.
The final play is partial.

| Opening byte | Speaker | Edition |
|---:|---|---|
| 0 | First Citizen | [Coriolanus](https://shakespeare.mit.edu/coriolanus/full.html) |
| 154470 | GLOUCESTER | [Richard III](https://shakespeare.mit.edu/richardiii/full.html) |
| 317027 | KING RICHARD II | [Richard II](https://shakespeare.mit.edu/richardii/full.html) |
| 442994 | SAMPSON | [Romeo and Juliet](https://shakespeare.mit.edu/romeo_juliet/full.html) |
| 576460 | WARWICK | [Henry VI Part 3](https://shakespeare.mit.edu/3henryvi/full.html) |
| 710427 | ARCHIDAMUS | [The Winter's Tale](https://shakespeare.mit.edu/winters_tale/full.html) |
| 846171 | DUKE VINCENTIO | [Measure for Measure](https://shakespeare.mit.edu/measure/full.html) |
| 966133 | SLY | [The Taming of the Shrew](https://shakespeare.mit.edu/taming_shrew/full.html) |

The opening speeches and all distinct paragraph labels were compared
with the edition. Five labels lack an exact speaker tag, the inline
collective `Senators, &C` and four empty ghost labels in Richard III.
These count as generic roles. The training report includes raw labels
and a separate count breaking adjacency at empty speeches. Inspect the
five repeated labels in `training-repeats.csv`. For example, the MIT
edition has an empty VOLUMNIA tag before VIRGILIA in Coriolanus 2.1,
where the corpus repeats VOLUMNIA.

Membership means occurrence within these training ranges. JULIET
occurs in both Romeo and Juliet and Measure for Measure. Generic roles
use a conservative editorial list. The alias map joins MARCIUS and
CORIOLANUS, established by Coriolanus 1.9, and Nurse and NURSE, the
same role in Romeo and Juliet. Other spellings remain distinct.

## Definitions

Historical quality uses the heading and word rules from revision
`06eb2532a`. Headings begin after two line feeds or at corpus start.
They have a leading ASCII letter, at most 39 more letters, spaces or
characters from `.&',-`, then a colon and LF. Words use ASCII letters
and interior apostrophes, folded to lowercase. Repeated phrases count
each distinct repeated sequence once. Longest match counts exact
training bytes. The suffix index separates samples before a single
training traversal. Historical association uses the uninterrupted
prefix. New transitions exclude play boundaries. Validation contributes
only to the validation-only vocabulary category.

The dialogue parser accepts horizontal whitespace, CRLF and adjacent
headings. An invalid or incomplete paragraph heading is a barrier.
A verse line ending in a colon immediately after a heading qualifies
only if it is a recognized label or a single valid word. Unknown labels
remain distinct. Turns start at changed headings and end at the next
change, barrier or sample end. Prompt-inclusive edges are separate.

Strict consistency counts heading occurrences, restricted to non-generic
speakers assigned to one play. Distinct consistency counts canonical
speakers once within that same population. Inclusive adds compatible ambiguous
labels to the numerator and all ambiguous non-generic labels to the
denominator. Effective uses all heading candidates as its denominator.
An ambiguous prompt retains its play set and leaves the setting
unresolved. A blank rate means a zero denominator.

A heading is measured at its first letter. Token positions start at
1 and byte offsets at 0. The first prediction with a truncated prompt
is context minus prompt length plus two, counting the colon. The first
prediction with no prompt token is context plus one.

Only consecutive unambiguous labels in a single alternative setting
confirm drift. Generic, unknown, ambiguous and malformed evidence
resets the pending streak. Changes take effect at the confirming
heading. Assigned continuity starts at the prompt and carries the confirmed state
forward. Supported continuity starts at the first compatible unambiguous
generated heading and stops at the next heading. Leading text and spans
after unresolved headings are unresolved. An incompatible heading stops
support even before drift is confirmed. These spans describe speaker
evidence, not the semantic content of a speech.

A sample that never switches is right-censored at its budget.
Mean observed drift time is conditional on drift. Recovery probability
uses drifting generations as its denominator.

Independent draws sample training occurrences uniformly. First order
starts at the supplied speaker, samples unsmoothed empirical successors
and falls back to marginal frequencies for missing successors. Both
keep observed positions. Matched passages sample uniformly from
occurrences of the supplied speaker with room for the full budget after
its colon in the same training play. No eligible start yields an
undefined control. Controls start at seed 551039. The 1,000 bootstrap
resamples use seed 917731 and whole continuations. Intervals describe
this panel, which has repeated prompts and seeds.

Aggregate files report pooled numerators and denominators, means over
defined generations, sample standard deviation and paired differences.
Long continuity may also result from generated text reinforcing its
own setting.
