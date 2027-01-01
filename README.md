# spin-index

The package index for [Spinel](https://github.com/matz/spinel): a git-hosted map
from package names to their repositories and releases. There is no registry
server; `spin` clones this repo into its cache and resolves
`[dependencies] name = "constraint"` entries against it.

## Browsing

<https://saeki-mototsune.github.io/spin-index/> lists every registered spin. It
is rebuilt whenever that fork's `main` changes, and daily to refresh the numbers
from GitHub; to build it yourself, run `ruby site/build.rb --offline` and serve
`site/_out/`.

## Format

One TOML file per package, `packages/<name>.toml`:

```toml
name = "ansi"
repo = "https://github.com/you/spinel-ansi"

[[release]]
version = "1.0.0"
ref = "a94a8fe5ccb19ba61c4c0873d391e987982fbbd3"  # full commit SHA in `repo`
```

- `version` follows `x.y.z`; constraints in spin.toml are `"~> x.y"`,
  `">= x.y.z"`, exact, or `"*"`.
- Selection is MVS: `spin` picks the **lowest** release satisfying every
  constraint, and `gem.lock` pins the outcome.
- Same name as a rubygems.org gem means "the same library, possibly a
  subset-compatible port"; diverging forks must rename (`foo-spinel`).

## Adding a package

Open a pull request adding or updating `packages/<name>.toml`. Each release's
`ref` must be a full commit SHA reachable in `repo` whose tree contains a
`spin.toml` with the matching `version`.
