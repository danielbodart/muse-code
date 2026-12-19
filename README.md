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

## Why use this flake

- **Current releases.** A job reads Meta's release feed each hour. It tags each
  new release, so you can follow or pin a version.
- **Checked downloads.** The update script checks the SHA-256 and the size of
  each binary against Meta's manifest. Nix checks the hash again at each fetch.
- **Tested before release.** CI builds and runs the binary on `x86_64-linux` and
  `aarch64-linux` before a release lands on `trunk`.
- **Unchanged binary.** The package installs Meta's static binary as it is. It
  has no wrapper and no runtime dependencies.
- **Package and overlay.** Use `packages.<system>.default`, or add
  `pkgs.muse-code` with `overlays.default`.
- **Home Manager module.** `programs.muse-code` writes the configuration. It
  adds the MCP servers in `programs.mcp`, your rules file and your skills.
- **Safe MCP default.** A server is optional unless you mark it as required. If
  an optional server does not start, Muse Code continues without it.
- **Own configuration only.** Set `useForeignConfig = false` to stop Muse Code
  from reading the Claude Code and Codex rules and skills.

## Install

### NixOS

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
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

The flake has a module, `programs.muse-code`. It installs the package and
writes the configuration:

```nix
{
  imports = [ inputs.muse-code.homeModules.default ];

  programs.mcp = {
    enable = true;
    servers.docs.url = "https://example.com/mcp";
  };

  programs.muse-code = {
    enable = true;
    enableMcpIntegration = true;
    context = ./AGENTS.md;
  };
}
```

| Option | Effect |
| --- | --- |
| `package` | The package to install. `null` installs nothing. |
| `useForeignConfig` | `false` stops Muse Code from reading the Claude Code and Codex configuration. |
| `enableMcpIntegration` | Adds the servers in `programs.mcp.servers`. |
| `mcpServers` | Adds servers for Muse Code only. They replace shared servers with the same name. |
| `settings` | The content of `settings.json`. |
| `context` | Your rules for all projects, as text or a path. |
| `skills` | Skills, as a directory or an attribute set. |

The files go in `$XDG_CONFIG_HOME/muse`. Before you use the module, read these
notes:

- **Home Manager version.** The module needs `lib.hm.mcp`. The `master` and
  `release-26.05` branches have it. Older versions do not.
- **Read-only settings.** If the module writes `settings.json`, Muse Code cannot
  change it. Commands such as `muse mcp add` and `muse skills disable` fail.
  Make the change in Nix.
- **MCP servers are optional by default.** Muse Code skips an optional server
  that does not start. Set `mode = "required"` to stop the run instead.
- **Header variables.** Muse Code reads `${VAR}` in a server's configuration. The
  module does not convert the syntax of other agents, such as `{env:VAR}`.
- **Rules from other agents.** Muse Code uses `context` if you set it. If not, it
  uses `~/.claude/CLAUDE.md` or `~/.codex/AGENTS.md`.
- **Skills from other agents.** Muse Code also reads `~/.agents/skills`,
  `~/.claude/skills` and `~/.codex/skills`. If two skills have the same name, it
  uses one and skips the other. A skill in `skills` has priority.
- **Only the Muse Code configuration.** Set `useForeignConfig = false`. Muse
  Code then does not read the rules and skills of Claude Code and Codex. It still
  reads `$XDG_CONFIG_HOME/muse` and `~/.agents/skills`.

To install only the package:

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

## No binary cache

This flake has no binary cache. There is nothing to compile or patch, so Nix
downloads the binary directly from Meta. The download is more than 400 MB.

For the same reason, you can make the flake use your own nixpkgs without a
loss:

```nix
inputs.muse-code.inputs.nixpkgs.follows = "nixpkgs";
```

## Sandbox

Muse Code runs shell commands in a bubblewrap sandbox. It uses the `bwrap` on
your `PATH` if that one is suitable. If not, it uses the copy inside its own
binary. For this reason, the package has no wrapper and no dependency on
bubblewrap.

The sandbox needs unprivileged user namespaces. NixOS enables them by default.

## Development

```bash
nix develop                   # curl, jq, shellcheck, nixfmt
nix flake check               # build the package, test the module, run shellcheck, check the pin
./scripts/update.sh           # update sources.json (downloads both binaries)
./scripts/update.sh --check   # exit non-zero if a newer release exists
./scripts/update.sh --force   # download and write again, even if current
```

## License

The packaging in this repository is MIT. Muse Code is proprietary Meta software
and has its own terms. This Git repository contains no Meta binaries.
