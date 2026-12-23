<div align="center">

  <img src="./assets/iglot.svg" alt="The Iglot Programming Language">

  <br>

[Repository](https://codeberg.org/caelondev/iglot) · [Documentation](https://caelondev.codeberg.page/iglot-docs/) · [Issues](https://codeberg.org/caelondev/iglot/issues)

  <br>

  <a href="https://notbyai.fyi/">
    <img src="./assets/not-by-ai.svg" alt="written by a human, not by AI" height="42">
  </a>

</div>

Iglot is a statically typed language written in Zig. I wanted something type-safe and fast for scripting that wasn't bloated or hard to read, and I couldn't find one, so I made it.

> [!NOTE]
> **Fun fact:** it's named after Iglot, a stuffed fox I had as a kid. I named him myself.

> Work in progress. The syntax and the compiler change a lot, so things will break.

## Building

You need [Zig](https://ziglang.org/) 0.17.0 or newer.

```bash
git clone https://codeberg.org/caelondev/iglot.git
cd iglot
zig build -Doptimize=ReleaseFast
./zig-out/bin/iglot run yourfile.iglot
```

## What it looks like

### Hello, World!

```iglot
module main;

fn main() void: {
  print#({ "Hello, World!\n" });
}
```

### Fibonacci

```iglot
module main;

fn fib(n :: int) int: {
  if n <= 1: return n;
  return fib(n - 1) + fib(n - 2);
}

fn main() void: {
  value ::= fib(20);
  print#({ value, '\n' });
}
```

## Documentation

To get started with Iglot, visit the [official documentation](https://caelondev.codeberg.page/iglot-docs/), which walks through the language's syntax and core features.

## Editor support

Editor support files, such as syntax highlighting grammars, live in [editors/](./editors/). Setup instructions for each editor are in [docs/editors.md](./docs/editors.md).

## Roadmap

The current goal is 0.1.0: getting the core language features fully functional before anything else is added.

## Contributing

Bug reports and ideas are welcome. If you want to change something big, open an issue first so we can talk about it before you write a lot of code.

## License

[AGPL-3.0](./LICENSE)
