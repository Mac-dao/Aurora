# Aurora CLI

The command-line backend used by Aurora. See the [main README](../../README.md)
for installation and usage.

Build from the repository root:

```sh
cargo build --release -p aurora-cli
# output: target/release/aurora
```

Run without arguments for the numbered menu:

```sh
./bin/aurora
```

The `auth`, `device`, `account`, `sideload`, `sign`, `install` and `extract`
subcommands remain available for scripts. Run `./bin/aurora --help` for the
current summary; the interactive menu is the recommended entry point.
