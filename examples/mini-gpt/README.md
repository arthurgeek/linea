# MiniGPT byte batches

Run the example and its tests with Linea.

```sh
linea run examples/mini-gpt
linea test examples/mini-gpt
```

Each raw byte maps directly to a token ID from 0 through 255. The example
splits the 151-byte fixture at offset 80 before sampling, then uses seed 42
for training and seed 43 for validation. A full sample reads 65 consecutive
bytes inside its split. The first 64 are input tokens and the last 64 are
the next-byte targets. Sampling is with replacement.

The fixture uses a small context in its tests to show every token and target,
including byte values that cannot stand alone as UTF-8 characters. The main
program demonstrates batch preparation for the full 64-token context.
