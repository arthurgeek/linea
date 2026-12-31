# Examples

Every program here is complete: it compiles, runs, and carries its own tests.
Their expected exit status and output live in `tests/examples/`. GPU examples
carry formatting goldens there and run through `zig build test-gpu-language`
in the Nix shell, because executing them requires a GPU. The programs
show what a task looks like in Linea; the [guide](../docs/learn/README.md)
explains each construct. Within a level the programs run from simplest to most
involved, so reading top to bottom is a path through the language, ending with
[guest-book](guest-book/main.lin), a complete web application backed by SQLite.

## First programs

Values, functions, control flow, and ordinary errors.

- [hello.lin](hello.lin): prints a greeting; `main`, `let`, and `Result`.
- [greet.lin](greet.lin): greets each name on the command line; arguments and loops.
- [launch_sequence.lin](launch_sequence.lin): prints a countdown; ranges and `for`.
- [room_diagonal.lin](room_diagonal.lin): measures room diagonals; floats and conversions.
- [periodic_signal.lin](periodic_signal.lin): samples a cosine and a sine; floating-point math.
- [growth_forecast.lin](growth_forecast.lin): compares annual and continuous growth; loops and a stopping condition.
- [savings_planner.lin](savings_planner.lin): plans growing monthly deposits; default arguments.
- [character_counts.lin](character_counts.lin): counts letters, digits, and whitespace; `match` and bytes.
- [temperature_extremes.lin](temperature_extremes.lin): finds a week's coldest and warmest readings; `copied`, `min` and `max`.
- [temperature_readings.lin](temperature_readings.lin): calibrates and averages readings; `for read` and `for inout`.
- [numerical_values.lin](numerical_values.lin): advances points with an ordinary array function and SIMD-qualified inputs, rearranges components, and applies fixed matrices.
- [simd_arrays.lin](simd_arrays.lin): calls one ordinary array function with plain and SIMD-qualified arrays; strict floating-point tests.
- [loyalty_points.lin](loyalty_points.lin): awards points under two reward plans; structs holding functions.
- [print_orders.lin](print_orders.lin): prices print jobs; structs, defaults, and `..base` updates.
- [shipping_quotes.lin](shipping_quotes.lin): quotes delivery from a rate card; enums and explicit `copy`.
- [tournament_board.lin](tournament_board.lin): updates scores and prints standings; arrays, indexing and a stable `sort_by`.
- [office_directory.lin](office_directory.lin): updates and looks up contacts; `Index` and `^1` indexing.
- [accounts](accounts/main.lin): withdraws from an account; modules, named arguments, and errors.

## Everyday applications

Strings, collections, parsing, and files.

- [grocery_receipt.lin](grocery_receipt.lin): prints an aligned receipt; text formatting and padding.
- [recipe_quantities.lin](recipe_quantities.lin): prints each ingredient in its own unit; one trait implemented for two applications of a generic type.
- [delivery_route.lin](delivery_route.lin): prints where a route starts, ends and passes; `first`, `last`, `String.join`, and a panic reported at the caller's line.
- [prime_sieve.lin](prime_sieve.lin): counts primes below a limit; `Vec` as a runtime-sized table.
- [warehouse_stock.lin](warehouse_stock.lin): totals deliveries per warehouse; `Map` and `@derive`.
- [parcel_inspection.lin](parcel_inspection.lin): stops at the first overweight parcel; iterator chains.
- [parcel_manifest.lin](parcel_manifest.lin): builds a shipping manifest with a lent counter, then chains late deliveries from two scanners.
- [upcoming_leap_years.lin](upcoming_leap_years.lin): lists the next five leap years from a walk of years that never ends; lazy `filter` and `take`.
- [trail_profile.lin](trail_profile.lin): reports a hike's climb, longest ascent and summit from its marker elevations; `windows`, `scan`, `peekable`, `position` and `rev`.
- [pricing_rules.lin](pricing_rules.lin): prices a cart through a list of rules; closures in a `Vec`.
- [frequency_report.lin](frequency_report.lin): counts how often each line appears in a file and lists them most frequent first; reading `lines()`, counting with a `Map`, and sorting with `Vec.sort_by`.
- [server_settings.lin](server_settings.lin): reads a listen address from `key = value` lines; `lines()`, `split_once`, and `let ... else`.
- [form-letters](form-letters/main.lin): fills a letter template per order; files embedded with `embed`, `split_once`, JSON decoding and string building.
- [json_settings.lin](json_settings.lin): reads, validates, and prints settings as JSON; `json.decode`, `json.decode_file`, and `json.encode_line`.
- [disk_usage.lin](disk_usage.lin): adds up the bytes and files under each entry of a directory and lists its largest files; a lazy `fs.Walk` in a lent `for`, an entry error reported without stopping the walk, and `walk.close()`.
- [json_inventory.lin](json_inventory.lin): totals an inventory and adds a summary; loading with `json.read_file` and editing a `json.Value` document.
- [uptime_report.lin](uptime_report.lin): summarizes a log of health checks per service; reading JSON Lines lazily with `json.Lines` and writing them with `json.encode_line`.
- [notes](notes/main.lin): manages personal tasks and notes with priority and tags; CLI argument parsing, subcommands, atomic JSON storage, tabular formatting, and JSON output.
- [discounts](discounts/main.lin): applies a validated discount; newtypes with `where` checks and opaque types.

## Resource-aware code

Ownership transfer, `defer let`, and explicit endings.

- [histogram.lin](histogram.lin): groups request durations into ranges; a `@linear` type that must be closed.
- [payment_batch.lin](payment_batch.lin): commits or rolls back each payment; `@linear` values moved out of a `Vec`.
- [knight_moves.lin](knight_moves.lin): finds shortest knight routes; several tables in one `Arena`.

## Generic libraries

Traits, allocator parameters, borrow contracts, and `From`.

- [cash_register.lin](cash_register.lin): totals coins and notes; a trait and a bounded generic function.
- [packing_checklist.lin](packing_checklist.lin): reports how much of two checklists is done; a length parameter, `let n: UInt64`, for arrays of any length.
- [field-labels](field-labels/main.lin) defines a typed field annotation in a library and uses it to derive a heading from a record.
- [network_allowlist.lin](network_allowlist.lin): checks connections against rules; a generic type and `Equatable` bounds.
- [release_comparison.lin](release_comparison.lin): plans an upgrade from release versions; derived ordering.
- [temperature_conversion.lin](temperature_conversion.lin): converts sensor readings; `From` and `TryFrom` conversions.
- [electricity_bill.lin](electricity_bill.lin): bills JSON meter readings; `From` impls so `?` joins several error types.
- [config_editor.lin](config_editor.lin): sets one key and saves atomically; `parse_in` and `render_in` that take an allocator beside system forms, and `carries` borrow contracts.

## Streams and recovery

Reading input that may be malformed or never ends, and recovering from bad records.

- [log_filter.lin](log_filter.lin): filters log records from stdin; buffered streams and recovery from bad records.

## Child processes

Starting other programs, reading what they print and learning how they ended.

- [build_steps.lin](build_steps.lin): runs a project's build steps as shell commands, stopping at the first that fails; `process.Command`, captured output, exit statuses, and every child waited for.

## Tasks

Work on several tasks at once, through sessions the compiler checks or through combinators that start and join the tasks for you.

- [party_guest_list.lin](party_guest_list.lin): collects a party's guest list from explicit system-thread tasks; `task.start`, gathering answers in invitation order over sessions before `close` joins each task, and a guest list owned by the party alone.
- [reading_times.lin](reading_times.lin): estimates how long each article of a newsletter takes to read on explicit system-thread tasks; `task.prepare`, gathering each result over a session before `close` joins the task, and texts every task reads.
- [delivery_routes.lin](delivery_routes.lin): plans each delivery van's route on a shared fiber loop and finds the first van that cannot finish within a shift; `task.map`, `task.lazy_map` stopped early with `defer var`, `task.join`, and one `task.Policy` switching between `.Threads(4)` and `.Sequential`.
- [chat_room.lin](chat_room.lin): hears every member through one wait set; sessions and timer waits share two fiber carriers.
- [race_against_a_timeout.lin](race_against_a_timeout.lin): races two quote services against a timer on a fiber loop, then collects late replies and joins every task.

## Numerical tensors on CPU and GPU

The shared pipeline runs on CPU storage and explicitly checks GPU capability.
The GPU-only programs require a Vulkan device; on Apple silicon the Nix shell
supplies MoltenVK. These examples propagate errors with `?` and keep intermediate
device results resident. See the [tensor chapter](../docs/learn/15-gpu-tensors.md).

- [tensor_pipeline.lin](tensor_pipeline.lin): runs one generic matrix, map, zip and reduction algorithm on CPU storage, then on a device when available; explicit uploads, downloads, capability recovery and exact-bit comparison.
- Normalizes rows with one stable softmax function, selected with `-- --device cpu`, `-- --device metal` or `-- --device vulkan`. Its test compares CPU and device probabilities bit for bit. [tensor_softmax.lin](tensor_softmax.lin)
- [heat_diffusion.lin](heat_diffusion.lin): simulates a rod with fixed-temperature endpoints using one generic tensor stencil and checks its discrete analytic solution. Run on CPU by default, pass `-- --gpu` for resident execution, or `-- --steps 12` for more timesteps. Select an explicit backend using `-- --device metal` or `-- --device vulkan`; `-- --device auto` selects an available GPU or CPU.
- [gpu_readings.lin](gpu_readings.lin): calibrates readings with an ordinary function and reduces their resident tensor to a total.
- [gpu_matrix.lin](gpu_matrix.lin): multiplies matrices, maps over the resident product and downloads the final result.

- [benchmark_execution](benchmark_execution/main.lin): compares ordinary CPU arrays, SIMD, parallel tasks using the available processors, and GPU compute for one function.
- [Mandelbrot](mandelbrot/README.md): an SDL window with CPU, SIMD, and GPU modes, explicit `--device cpu|gpu|metal|vulkan|auto` selection, plus benchmarks that measure the effect of `@simd` on the same escape-count computation.
- [nn_classifier.lin](nn_classifier.lin) defines a two-layer XOR classifier with persistent named parameters and shared CPU/GPU training plans. Pass `--gpu` or an explicit `--device metal` or `--device vulkan` for resident execution. It prints initial and final loss and the predicted class and scores for every input. Use `linea run examples/nn_classifier.lin -- 0 1` to query a pair, or `linea run examples/nn_classifier.lin -- --gpu 1 0` to train on a GPU and query it.
- [xor_basic.lin](xor_basic.lin) trains a seeded classifier with statically compatible dense layers and reports accuracy and initial and final loss. Pass `-- --device metal` or `-- --device vulkan` to select resident execution.
- [MNIST](mnist/main.lin) trains a handwritten-digit classifier with shared CPU/GPU execution, shuffled batches, held-out evaluation and full training checkpoints. Supply a directory containing the four uncompressed official IDX files. The `--help` option lists training, evaluation, device and checkpoint settings.
- [MiniGPT](mini-gpt/README.md) trains a configurable Transformer on characters or bytes, evaluates held-out text, resumes checkpoints and generates continuations. Use `--device cpu` or select a GPU backend.
- [sensor_regression.lin](sensor_regression.lin) predicts two noisy continuous readings from three inputs using changing batches. The held-out stream has 37 readings. The example reuses one prepared predictor for two batches of 16, then scores the final five and combines metrics by target count. Run `linea run examples/sensor_regression.lin -- --device cpu`. The default run reports training-mean MSE 1.0056 and held-out RMSE 0.0133. Run `linea test examples/sensor_regression.lin` to check the uneven batches, custom loss, exact continuation and weights-only transfer.
- [temporal_classifier.lin](temporal_classifier.lin) learns a shared filter on successive two-channel changes. Each pair ends at the same observation, so a last-step classifier can only get one of the pair right. Run `linea run examples/temporal_classifier.lin -- --device cpu`. The default run reports 50% for the baseline and 100% for the temporal model. Shuffling the three time steps independently in each held-out sequence with seed 2027 reduces accuracy to 53.1%.

The XOR examples accept `--steps` or `-n` with a positive update count. For
example, run `linea run examples/xor_basic.lin -- --cpu -n 150`. The interactive
classifier also accepts a pair of literal bits, as in
`linea run examples/nn_classifier.lin -- --device cpu 1 0`.

For MNIST, decompress the official IDX files into `./data`. Keep the names
`train-images-idx3-ubyte`, `train-labels-idx1-ubyte`, `t10k-images-idx3-ubyte`
and `t10k-labels-idx1-ubyte`. The loader checks the headers, image dimensions,
split sizes, file lengths and label ranges before training.

```fish
linea run examples/mnist/ -- ./data --device cpu --updates 100 --save first.safetensors
linea run examples/mnist/ -- ./data --device metal --updates 100 --resume first.safetensors --save next.safetensors
```

The checkpoint supplies the sampler state, so an explicit `--seed` conflicts
with `--resume`. Changing the training bytes invalidates the checkpoint.
The program reports loss and accuracy before and after training on the same
held-out images. Use `--eval-batches` to select 1 to 100 batches of 100 images.

For a real-data check, use seed 42, 1,800 updates and all 100 evaluation
batches. Require a lower held-out loss and at least 95% accuracy on the 10,000
test images. This allows at most 500 errors after three passes over the 60,000
training images. The small synthetic IDX tests exercise loading and validation.

XOR and MNIST default to CPU. Choose one of `--cpu`, `--gpu` or `--device`.
Use `--help` for the available options or `--generate-completions fish` to
generate shell completions.

## TCP servers

Sockets, connections, and what a server owes each one.

- [tcp_echo.lin](tcp_echo.lin): echoes text over TCP; a server, a client, `io.read_text`, and `defer let` for connections.
- [visitor_counter.lin](visitor_counter.lin): numbers visitors across connections; state shared by a server.
- [bounded_echo.lin](bounded_echo.lin): an echo server a slow client cannot hold up; one deadline shared by every read and write, and size caps.
- [wait_for_service.lin](wait_for_service.lin): waits until a service accepts connections; retries with `time.Backoff` under one `time.Deadline`, tested on a simulated clock.

## Web services

HTTP routing, request bodies, and responses, from two routes to a full JSON service, and clients that call such services.

- [storage_plan.lin](storage_plan.lin) derives a router, typed client operations and an OpenAPI 3.1 document from a service trait. Run `linea run examples/storage_plan.lin -- --port 8080 --docs` and visit `http://127.0.0.1:8080/openapi.json`. Use `--export-openapi` for JSON or `--export-yaml` for YAML on standard output.
- [hello_http.lin](hello_http.lin): an HTTP service with two routes; routing and JSON bodies.
- [word_count_server.lin](word_count_server.lin): counts the lines, words and bytes of posted text, as `wc` does; a typed `text_to_json` endpoint under the service's body limits, tested through `http.TestExchange` assertions.
- [party_rsvp.lin](party_rsvp.lin): collects party replies from a web form; a handler run as a CGI program with `http.serve_cgi`.
- [site-icon](site-icon/main.lin): serves a page and the icon a browser shows on its tab, as a CGI program; files embedded with `embed` and `embed_bytes`, and bytes answered with `http.bytes`.
- [countdown-server](countdown-server/main.lin): streams a countdown one line a second; path values, streamed responses, and timer waits on a shared fiber loop.
- [welcome_back.lin](welcome_back.lin): greets a visitor by name and counts visits in a cookie; reading and setting cookies, and escaping user text in HTML.
- [calendar-export](calendar-export/main.lin): serves a year's calendar as CSV; writing a response as it is produced.
- [http-json-echo](http-json-echo/main.lin): a JSON service with headers, forms, and shared counters; the largest example.
- [github-issues](github-issues/main.lin): lists a GitHub repository's open issues page by page; an `http.Client` reusing one connection, a token from the environment, JSON decoded into types that read only the fields they need, the `Link` header and rate-limit headers, tested against a local server answering recorded responses.
- [link-checker](link-checker/main.lin): reports the broken and moved links a file lists; fetching in parallel through `task.lazy_map` with a bounded number in flight, each link reported as its check finishes through `order: .Completion`, and redirects reported rather than followed.

## A whole application

A complete program combining a C library wrapper, embedded assets, and HTTP routing.

- [guest-book](guest-book/main.lin): HTTP fibers call a restricted system-thread SQLite owner to sign and list a guest book; the reusable [SQLite package](../packages/sqlite/), linear statements, embedded templates, a cookie and escaped HTML.
