---
name: linea
description: Write, check, test and troubleshoot Linea applications with the installed compiler and standard library. Use for Linea source, API lookup, ownership diagnostics and derived codecs or commands. For compiler development use the repository contributor guide.
---

# Author Linea applications

Use the compiler and references from one installation. In the installed distribution this file lives under `share/linea/skills/linea`. The companion `std` directory contains the library sources from that build. From the installation prefix, use `bin/linea` for checks and `share/linea` for lookup. In a checkout, use the corresponding build under `zig-out`.

## Find the actual contract

Search the module directory for the public declaration and read its documentation, bounds, defaults, error variants and ownership clauses. For example, from `share/linea` run:

```fish
rg -n -B 5 'pub (fn|trait) (field|Decode|Encode)\b' std/json
rg -n -B 3 '@annotation|pub fn option' std/cli/arguments.lin
rg -n -B 5 'pub (fn|trait) (serve|Api|Procedure)\b' std/http
```

Follow module re-exports and inspect the implementation for the concrete type and allocator. Use the [language rules](../../docs/linea-semantics.md) to look up a diagnostic by its bracketed name. For a first program see the [language tour](../../docs/learn/01-linea-in-an-hour.md).

## Write and verify

- Start with the domain records and explicit error type. Use the [calling conventions](../../docs/learn/02-calling-things.md) and [error contracts](../../docs/learn/03-errors.md) to determine who owns each result. A consuming position moves an aggregate. Arrange settlement for every exit with `defer` or transfer ownership explicitly. Check [borrowing](../../docs/learn/06-borrowing.md) before returning a view, and [allocation](../../docs/learn/07-memory.md) before choosing an arena.
- Read [the CLI declarations](../../std/cli/arguments.lin) for generated help, option spelling, explicit supply and subcommands. Prefer `cli.run` for ordinary entry points. For refinements, distinguish the accepted values from the spelling a parser accepts.
- Use [JSON encoding](../../std/json/encode.lin) and [decoding](../../std/json/decode.lin) to select field policies, defaults and an explicit enum format. Validate a supplied null separately from an absent member. For HTTP see [the contract](../../std/http/api.lin) and [networking](../../docs/learn/09-networking.md). Check the handler's state and allocator against its router.
- For array layout and arithmetic see [numerical values](../../docs/learn/16-numerical-values.md) and [GPU tensors](../../docs/learn/15-gpu-tensors.md). Check the installed backend and actual device before promising GPU execution. For foreign code see [calling C](../../docs/learn/11-calling-c.md).
- Run `linea check FILE` after edits, `linea test FILE` for [tests](../../docs/learn/10-testing.md), and `linea run FILE -- ARGUMENTS` to exercise the application. Check generated help and invalid inputs as well as ordinary execution.

## Offline exercises

From `share/linea`, run the following with the matching executable. The first two programs should exit successfully. The third should report an escaping observation and the fourth should reject an invalid refinement.

```fish
../../bin/linea run recipes/structured_refinement.lin
../../bin/linea run recipes/http_contract.lin
../../bin/linea check recipes/try_cannot_return_an_observation_of_local_storage.lin
../../bin/linea check recipes/an_empty_refinement_leaves_its_matches_unjudged.lin
```
