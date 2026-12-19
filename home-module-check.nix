# Builds a Home Manager configuration with programs.muse-code, and asks the real
# binary to read the result. Muse ignores or refuses what it does not like at
# run time, so evaluating the module is not enough.
{
  pkgs,
  muse-code,
  homeModule,
}:

let
  # Fetched here and not a flake input, so that consumers do not get a Home
  # Manager in their lock file. Nothing but this check evaluates it. The Home
  # Manager in nixpkgs is too old: it has no lib.hm.mcp. The pin is on master,
  # the branch for nixos-unstable. The weekly update does not move this pin.
  home-manager = builtins.fetchTarball {
    url = "https://github.com/nix-community/home-manager/archive/6249d08823f93dc35cb6fdfaeab58acce9de216a.tar.gz";
    sha256 = "sha256-c9rrvbLgGgexQwot/5DPVymKy+qTZk0YuGo+g38OV9I=";
  };

  filesOf =
    config:
    (import "${home-manager}/modules" {
      inherit pkgs;
      configuration = {
        imports = [
          homeModule
          config
        ];
        home = {
          username = "test";
          homeDirectory = "/home/test";
          stateVersion = "26.05";
        };
        programs.muse-code.enable = true;
      };
    }).config.home-files;

  skill = name: ''
    ---
    name: ${name}
    description: A test skill.
    ---
    Do nothing.
  '';

  full = filesOf {
    programs.mcp = {
      enable = true;
      servers = {
        stdio = {
          command = "shared";
          args = [ "--flag" ];
          env.LITERAL = "value";
        };
        secret = {
          command = "shared";
          env.TOKEN.file = "/run/secrets/token";
        };
        http = {
          url = "https://example.com/mcp";
          headers.X-Test = "value";
        };
        off = {
          command = "shared";
          enabled = false;
        };
        replaced.command = "shared";
      };
    };
    programs.muse-code = {
      enableMcpIntegration = true;
      mcpServers = {
        replaced.command = "own";
        needed = {
          command = "own";
          required = true;
        };
      };
      context = "Test rules.";
      skills = {
        from-text = skill "from-text";
        from-file = pkgs.writeText "SKILL.md" (skill "from-file");
        from-directory = pkgs.writeTextDir "SKILL.md" (skill "from-directory");
      };
    };
  };

  empty = filesOf { };

  ownOnly = filesOf {
    programs.muse-code = {
      useForeignConfig = false;
      skills.own = skill "own";
    };
  };
in
pkgs.runCommand "muse-code-home-module"
  {
    nativeBuildInputs = [
      pkgs.jq
      muse-code
    ];
  }
  ''
    export HOME=$PWD/home
    export XDG_CONFIG_HOME=$HOME/.config
    mkdir -p "$XDG_CONFIG_HOME/muse"

    test ! -e ${empty}/.config/muse

    # Linked one by one, as Home Manager does, and not copied.
    mkdir "$XDG_CONFIG_HOME/muse/skills"
    ln -s ${full}/.config/muse/{settings.json,AGENTS.md} "$XDG_CONFIG_HOME/muse/"
    ln -s ${full}/.config/muse/skills/* "$XDG_CONFIG_HOME/muse/skills/"
    test "$(cat "$XDG_CONFIG_HOME/muse/AGENTS.md")" = "Test rules."

    jq -e '.schema_version == 1' "$XDG_CONFIG_HOME/muse/settings.json"

    muse mcp list --json >servers.json 2>warnings
    cat servers.json warnings
    test ! -s warnings
    jq -e '
      [.servers[] | {key: .name, value: .}] | from_entries
      | length == 6
        and .stdio.type == "stdio" and .stdio.args == ["--flag"]
        and (.stdio.env | keys) == ["LITERAL"]
        and .secret.env == {} and (.secret.command | endswith("-wrapper"))
        and .http.type == "streamable-http" and (.http.headers | length) == 1
        and (.off.enabled | not) and .stdio.enabled
        and .replaced.command == "own"
        and .needed.required
        and ([.[] | select(.required)] | length) == 1
    ' servers.json

    muse skills list --source user --json >skills.json
    cat skills.json
    jq -e '[.skills[].id] | sort == ["from-directory", "from-file", "from-text"]' skills.json

    # useForeignConfig = false: the Claude Code and Codex skills and rules go,
    # and the module's own skills and ~/.agents/skills stay.
    export HOME=$PWD/own-only
    export XDG_CONFIG_HOME=$HOME/.config
    mkdir -p "$XDG_CONFIG_HOME/muse/skills" "$HOME/.claude" "$HOME/.codex"
    ln -s ${ownOnly}/.config/muse/settings.json "$XDG_CONFIG_HOME/muse/"
    ln -s ${ownOnly}/.config/muse/skills/* "$XDG_CONFIG_HOME/muse/skills/"
    for root in .claude .codex .agents; do
      mkdir -p "$HOME/$root/skills/from$root"
      cp ${pkgs.writeText "SKILL.md" (skill "skill")} "$HOME/$root/skills/from$root/SKILL.md"
      sed -i "s/^name: skill$/name: from$root/" "$HOME/$root/skills/from$root/SKILL.md"
    done
    jq -e '.context == {foreign_personal_rules: false, foreign_personal_skills: false}' \
      "$XDG_CONFIG_HOME/muse/settings.json"
    muse skills list --source user --json >own-only.json
    cat own-only.json
    jq -e '[.skills[].id] | sort == ["from.agents", "own"]' own-only.json

    touch $out
  ''
