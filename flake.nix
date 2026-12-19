{
  description = "Meta's Muse Code (muse) for Linux, pinned to Meta's release feed and cross-checked against the bytes";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      # Meta publishes Muse Code for Linux, macOS and Windows. This flake
      # packages the two Linux builds, x86_64 and aarch64.
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      forAllSystems = nixpkgs.lib.genAttrs systems;

      # The upstream binary is proprietary, so the flake enables unfree for its
      # own outputs. Consumers who take the overlay instead get their own
      # nixpkgs config, and will need allowUnfree set there.
      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfree = true;
        };

      overlay = final: prev: {
        muse-code = final.callPackage ./package.nix { };
      };
    in
    {
      overlays.default = overlay;

      # programs.muse-code for Home Manager. The two names are one module.
      homeModules = {
        default = self.homeModules.muse-code;
        # The key lets two modules import it without declaring the options twice.
        muse-code = {
          key = "muse-code#homeModules.muse-code";
          _file = ./home-module.nix;
          imports = [ (import ./home-module.nix self) ];
        };
      };

      packages = forAllSystems (
        system:
        let
          muse-code = (pkgsFor system).callPackage ./package.nix { };
        in
        {
          inherit muse-code;
          default = muse-code;
        }
      );

      apps = forAllSystems (system: {
        default = self.apps.${system}.muse-code;
        muse-code = {
          type = "app";
          program = nixpkgs.lib.getExe self.packages.${system}.muse-code;
          meta.description = "Run Muse Code";
        };
      });

      # `nix flake check` builds these. The package build is the real test: it
      # runs `muse --version` as its installCheck, so a green build means the
      # binary starts.
      checks = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
        in
        {
          inherit (self.packages.${system}) muse-code;

          home-module = import ./home-module-check.nix {
            inherit pkgs;
            inherit (self.packages.${system}) muse-code;
            homeModule = self.homeModules.default;
          };

          # sources.json is machine-written, and everything the build trusts
          # is in it. This catches a hand edit that leaves it inconsistent
          # with itself: a URL for another version, another architecture's
          # binary under the wrong system, or a hash that is not sha256.
          sources-are-consistent =
            pkgs.runCommand "muse-code-sources-are-consistent" { nativeBuildInputs = [ pkgs.jq ]; }
              ''
                jq -e '
                  . as $s
                  | ($s.version | test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))
                    and ($s.build | test("^R[0-9]+(\\.[0-9]+)?$"))
                    and ($s.sources | keys == ["aarch64-linux", "x86_64-linux"])
                    and ("https://lookaside.facebook.com/lookaside/muse/download/?channel=muse&version=\($s.version)-\($s.build)&file=" as $base
                      | $s.sources."x86_64-linux".url == $base + "muse-x86-linux"
                        and $s.sources."aarch64-linux".url == $base + "muse-aarch64-linux")
                    and ($s.sources | to_entries | all(.value.hash | test("^sha256-[A-Za-z0-9+/]{43}=$")))
                ' ${./sources.json} >/dev/null || {
                  echo "sources.json is not self-consistent" >&2
                  exit 1
                }
                touch $out
              '';

          shellcheck = pkgs.runCommand "muse-code-shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
            shellcheck ${./scripts/update.sh}
            touch $out
          '';
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = pkgsFor system;
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              coreutils
              curl
              jq
              nixfmt
              shellcheck
            ];
          };
        }
      );

      formatter = forAllSystems (system: (pkgsFor system).nixfmt);
    };
}
