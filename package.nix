{
  lib,
  stdenvNoCC,
  fetchurl,
  versionCheckHook,
}:

let
  # Written by scripts/update.sh, which cross-checks every hash in it against
  # the bytes of the binary it names before it lands.
  pinned = builtins.fromJSON (builtins.readFile ./sources.json);

  inherit (stdenvNoCC.hostPlatform) system;

  source =
    pinned.sources.${system}
      or (throw "muse-code: this flake does not package a release for ${system}");
in

stdenvNoCC.mkDerivation {
  pname = "muse-code";
  inherit (pinned) version;

  # A bare executable, not an archive. The name is explicit because the URL
  # ends in a query string, which is not a valid store path name.
  src = fetchurl {
    name = "muse-${pinned.version}-${pinned.build}-${system}";
    inherit (source) url hash;
  };
  dontUnpack = true;

  # The binary is static, so there is no interpreter or RPATH to patch. It is
  # also left alone on purpose: it carries its own bubblewrap and runs its
  # sandbox helper from its own image, and unmodified bytes are still the
  # bytes Meta's checksum describes.
  dontStrip = true;
  dontPatchELF = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/muse
    runHook postInstall
  '';

  # `muse --version` needs no network and no login, so it runs in the build
  # sandbox. versionCheckHook gives it a throwaway HOME. The cmp holds the
  # package to the promise above.
  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];
  postInstallCheck = ''
    cmp $src $out/bin/muse
  '';

  # Meta's full release name is <version>-<build>, 1.4.28-R10562.1.
  passthru.build = pinned.build;

  meta = {
    description = "Muse Code (muse), the terminal coding agent from Meta";
    homepage = "https://dev.meta.ai/docs/muse-code";
    changelog = "https://dev.meta.ai/docs/muse-code/changelog";
    # Proprietary. Nix refuses to evaluate this until nixpkgs.config.allowUnfree
    # (or an allowUnfreePredicate naming "muse-code") permits it.
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = "muse";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
}
