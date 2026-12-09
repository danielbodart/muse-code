# The Home Manager module, programs.muse-code. It has the same shape as Home
# Manager's own programs.codex, so one source of rules, skills and MCP servers
# can feed both.
#
# The docs give neither the path of the user rules file nor the MCP format that
# `muse mcp add` writes. Both were read off the binary, 1.4.28.
self:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.muse-code;
  jsonFormat = pkgs.formats.json { };
  inherit (lib.hm.strings) isPathLike;

  # `mode` and `required` are two names for one setting, and Muse refuses the
  # whole configuration if an entry has both. The default is written out
  # because it depends on the spelling of the block: an unmarked server is
  # optional under `mcpServers`, and the docs say required under `mcp_servers`.
  mkServer =
    name: server:
    lib.hm.mcp.transformMcpServer {
      inherit server;
      extraTransforms = [
        (s: lib.optionalAttrs ((s.required or null) == null) { mode = "optional"; } // s)
        lib.hm.mcp.addType
        (lib.hm.mcp.wrapEnvFilesCommand { inherit pkgs name; })
      ];
    };

  sharedServers = lib.optionalAttrs (
    cfg.enableMcpIntegration && config.programs.mcp.enable
  ) config.programs.mcp.servers;
  mcpServers = lib.mapAttrs mkServer (sharedServers // cfg.mcpServers);

  # A value in `settings` wins over the one that useForeignConfig sets.
  settings =
    lib.recursiveUpdate (lib.optionalAttrs (!cfg.useForeignConfig) {
      context = {
        foreign_personal_rules = false;
        foreign_personal_skills = false;
      };
    }) cfg.settings
    // lib.optionalAttrs (mcpServers != { }) { inherit mcpServers; };

  # Muse follows a link to a skill's directory, but ignores a skill whose
  # SKILL.md is itself a link. So every skill is linked as a directory that
  # holds a real file.
  mkSkill =
    name: content:
    lib.nameValuePair "muse/skills/${name}" {
      source =
        if isPathLike content && lib.pathIsDirectory content then
          content
        else
          pkgs.runCommandLocal "muse-skill-${name}" { } ''
            mkdir "$out"
            cp ${if isPathLike content then "${content}" else pkgs.writeText "SKILL.md" content} "$out/SKILL.md"
          '';
    };

  skills =
    if isPathLike cfg.skills then
      lib.mapAttrs (name: _: cfg.skills + "/${name}") (
        lib.filterAttrs (_: type: type == "directory" || type == "symlink") (builtins.readDir cfg.skills)
      )
    else
      cfg.skills;
in
{
  options.programs.muse-code = {
    enable = lib.mkEnableOption "Muse Code, Meta's terminal coding agent";

    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = lib.literalExpression "muse-code.packages.\${system}.default";
      description = "The package to install. Set it to `null` to manage only the configuration.";
    };

    useForeignConfig = lib.mkOption {
      type = lib.types.bool;
      default = true;
      example = false;
      description = ''
        Whether Muse Code also reads the personal configuration of Claude Code
        and Codex. This is the upstream behaviour.

        If `false`, Muse Code does not read the skills in {file}`~/.claude/skills`
        and {file}`$CODEX_HOME/skills`. It also does not use
        {file}`~/.claude/CLAUDE.md` or {file}`$CODEX_HOME/AGENTS.md` as your
        rules. It still reads {file}`$XDG_CONFIG_HOME/muse` and
        {file}`~/.agents/skills`. The module sets
        `context.foreign_personal_rules` and `context.foreign_personal_skills` to
        `false` in {file}`settings.json`.
      '';
    };

    enableMcpIntegration = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether to add the servers in {option}`programs.mcp.servers`. A server in
        {option}`programs.muse-code.mcpServers` replaces a shared server with the
        same name.
      '';
    };

    mcpServers = lib.mkOption {
      type = lib.types.attrsOf jsonFormat.type;
      default = { };
      example = lib.literalExpression ''
        {
          docs.url = "https://example.com/mcp";
          tools = {
            command = "my-mcp-server";
            args = [ "--stdio" ];
          };
        }
      '';
      description = ''
        MCP servers for Muse Code only. The `type` is set from `url` or `command`.

        A server is optional unless you set `mode = "required"`. Muse Code skips
        an optional server that does not start. A required one stops the run.
      '';
    };

    settings = lib.mkOption {
      inherit (jsonFormat) type;
      default = { };
      description = ''
        Content of {file}`$XDG_CONFIG_HOME/muse/settings.json`. The module adds
        `schema_version`. If there are no settings and no MCP servers, it does
        not write the file.
      '';
    };

    context = lib.mkOption {
      type = lib.types.either lib.types.lines lib.types.path;
      default = "";
      example = lib.literalExpression "./AGENTS.md";
      description = ''
        Your rules for all projects, as text or as a path to a file. The module
        writes them to {file}`$XDG_CONFIG_HOME/muse/AGENTS.md`.
      '';
    };

    skills = lib.mkOption {
      type = lib.types.either (lib.types.attrsOf (lib.types.either lib.types.lines lib.types.path)) lib.types.path;
      default = { };
      example = lib.literalExpression "./skills";
      description = ''
        Skills to link into {file}`$XDG_CONFIG_HOME/muse/skills`. The value is a
        directory with one folder for each skill, or an attribute set. Each
        attribute is the text of a {file}`SKILL.md`, a path to one, or a path to
        a skill's directory.

        Muse Code also reads {file}`~/.agents/skills`. Unless
        {option}`programs.muse-code.useForeignConfig` is `false`, it also reads
        {file}`~/.claude/skills` and {file}`~/.codex/skills`. Do not repeat
        skills that are already there.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !(cfg.settings ? mcpServers || cfg.settings ? mcp_servers);
        message = "Set MCP servers in `programs.muse-code.mcpServers`, not in `programs.muse-code.settings`.";
      }
      {
        assertion = !isPathLike cfg.skills || lib.pathIsDirectory cfg.skills;
        message = "`programs.muse-code.skills` must be a directory when it is a path.";
      }
    ];

    home.packages = lib.mkIf (cfg.package != null) [ cfg.package ];

    xdg.configFile = lib.mkMerge [
      (lib.mkIf (settings != { }) {
        "muse/settings.json".source = jsonFormat.generate "muse-settings.json" (
          { schema_version = 1; } // settings
        );
      })
      (lib.mkIf (cfg.context != "") {
        "muse/AGENTS.md" =
          if isPathLike cfg.context then { source = cfg.context; } else { text = cfg.context; };
      })
      (lib.mapAttrs' mkSkill skills)
    ];
  };
}
