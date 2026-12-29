# 465. Unique reflected names

Status: Accepted — 2026-12-27.

Extends [0464](0464-reflected-product-field-names.md).

## Context

The same spelling can be introduced by a field name, a replacement name
or a list of alternate names. Each library decides which of these belong
to one set and what a collision means. For example, a JSON decoder must
distinguish a duplicate schema spelling from two spellings in one document.

## Decision

A product component template can require uniqueness using
`component.require_unique(name, message, label)`. The name is a component
name, an annotation name or an annotation argument supplying literal
names. A list contributes its elements in order. Compare decoded spellings
in a set local to one expanded template member. Selected branches contribute
their names. A collision reports the library's diagnostic at the later name.
A raw diagnostic message or label can include `{name}` to show the repeated spelling.
A named group separates independent sets. A prefix and a tuple element
selector let a template compare transformed names and projected values
with direct names. The argument template uses these operations for
long and short switches, aliases, and positional names within one record.
The existing traversal still compares names across flattened records.

The JSON codecs check member names, and decoding also checks alias names.
Decoding settles the selected member through the existing object decoder.
An explicit null counts as present. If a document supplies multiple
spellings of the same field, decoding reports DuplicateKey. A skipped field
uses a declared default when decoded and has no wire member.

HTTP parameter records may rename their wire parameters. A route group
checks its written patterns for duplicate spellings before expansion. The
existing router validates method, path syntax and pattern equivalence
during registration. Its endpoint, allocation and release contracts apply.

## Consequences

The index holds only the spellings selected for one member and is released
at the end of expansion. There is no runtime uniqueness scan of the schema.
The object decoder and router still reject malformed or conflicting inputs
that depend on the actual document or pattern.

## Alternatives considered

An all-pairs comparison would repeat work as a record grew. A runtime-only
check would delay a diagnostic available at the source declaration.
