# muse-code

A Nix flake for Meta's **Muse Code**, the `muse` terminal coding agent, on
Linux.

Meta publishes Muse Code as one static binary for each platform, and lists each
release in a small JSON feed. This flake packages that binary without changes.
It keeps the pin current automatically.

This flake is not official. Meta does not maintain or endorse it.

```nix
{
  inputs.muse-code.url = "github:danielbodart/muse-code";
}
```

## Install

### NixOS

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    muse-code.url = "github:danielbodart/muse-code";
  };

  outputs = { nixpkgs, muse-code, ... }: {
    nixosConfigurations.yourhost = nixpkgs.lib.nixosSystem {
      modules = [
        ({ pkgs, ... }: {
          environment.systemPackages = [
            muse-code.packages.${pkgs.stdenv.hostPlatform.system}.default
          ];
        })
      ];
    };
  };
}
```

### Home Manager

```nix
home.packages = [ inputs.muse-code.packages.${pkgs.stdenv.hostPlatform.system}.default ];
```

### Try it without an install

```bash
nix run github:danielbodart/muse-code
```

### Overlay and unfree

Muse Code is proprietary, so the package is marked unfree. The flake's own
outputs allow this for themselves.

The overlay, `muse-code.overlays.default`, adds `pkgs.muse-code`. It uses your
nixpkgs configuration, so you must allow the package there:

```nix
nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "muse-code" ];
```

## Platforms

This flake supports `x86_64-linux` and `aarch64-linux`. Meta also publishes
macOS and Windows builds. This flake does not package them.

## Provenance

Meta publishes no signature for the Linux binaries. It publishes:

- a channel document on `api.meta.ai`, which names the current version;
- a manifest on `lookaside.facebook.com`, with a SHA-256 and a size for each
  binary;
- the binaries, on the same host as the manifest.

The trust chain is **TLS to Meta, then the hash in the manifest**. The hash and
the binary come from the same publisher. The hash cannot protect you if that
publisher is compromised. The chain of
[claude-desktop](https://github.com/danielbodart/claude-desktop) is stronger,
because it starts from a pinned PGP key.

`scripts/update.sh` does these checks before it writes `sources.json`:

| Check | What it catches |
| --- | --- |
| Each URL is exactly the expected URL for the version | A feed that names one release and links to another, or to another host |
| The manifest describes the version that the channel names | A channel and a manifest that disagree |
| The manifest lists both architectures | A release that is only partly published |
| The SHA-256 and size of each download match the manifest | A damaged or changed download |

Nix checks the hash again when it fetches the binary. CI also downloads both
binaries on each push and pull request. It fails if `sources.json` disagrees
with the feed for the same release.

## Pin a version

Each release has a tag, `v<version>`. For example,
`github:danielbodart/muse-code/v1.4.28` pins one release.

Meta's full release name includes a build, as in `1.4.28-R10562.1`.
`sources.json` records it as `build`. If Meta publishes the same version again
with a new build, the new tag is `v<version>.<build>`, without the `R`. Existing
tags do not move.

## Updates

- **Each hour**, `upstream.yml` reads the feed. For a new release, it builds and
  runs the package on both architectures. If both pass, it commits to `trunk`,
  adds the tag and creates a GitHub release.
- **Each week**, `update.yml` updates `flake.lock`, with the same build and run
  first. This does not make a release.
- If the hourly job fails, it opens an issue with the label `auto-failure`. The
  next successful run closes the issue.

Meta's `install.sh` installs a launcher script that updates the binary in the
background. This flake does not include that launcher, so `muse` changes only
when you update your flake input.

## Binary cache

CI pushes both architectures to `https://danielbodart.cachix.org`. The flake
offers this cache through `nixConfig`, but Nix applies that only for a trusted
user. On NixOS, set it in your configuration:

```nix
nix.settings = {
  substituters = [ "https://danielbodart.cachix.org" ];
  trusted-public-keys = [
    "danielbodart.cachix.org-1:751qv4GxLFJCThWMEw1WL6kUqY0DpF6oqPqsLKnnEwU="
  ];
};
```

Without the cache, Nix downloads the binary from Meta, which is more than
400 MB. There is nothing to compile.

## Sandbox

Muse Code runs shell commands in a bubblewrap sandbox. It uses the `bwrap` on
your `PATH` if that one is suitable. If not, it uses the copy inside its own
binary. For this reason, the package has no wrapper and no dependency on
bubblewrap.

The sandbox needs unprivileged user namespaces. NixOS enables them by default.

## Development

```bash
nix develop                   # curl, jq, shellcheck, nixfmt
nix flake check               # build the package, run shellcheck, check the pin
./scripts/update.sh           # update sources.json (downloads both binaries)
./scripts/update.sh --check   # exit non-zero if a newer release exists
./scripts/update.sh --force   # download and write again, even if current
```

## License

The packaging in this repository is MIT. Muse Code is proprietary Meta software
and has its own terms. This Git repository contains no Meta binaries.
