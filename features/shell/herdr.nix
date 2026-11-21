{ inputs, ... }:
{
  flake.aspects.herdr.homeManager =
    { lib, pkgs, ... }:
    let
      # Plugin manifests are linked during Home Manager activation.
      plugins = [
        inputs.herdr-float
        inputs.herdr-splits
        inputs.herdr-resurrect
      ];
      manifests = builtins.toJSON (map (plugin: "${plugin}/herdr-plugin.toml") plugins);

      # Switch tabs when navigating past the edge of a pane.
      tabStep = pkgs.writeShellApplication {
        name = "herdr-tab-step";
        runtimeInputs = [ pkgs.jq ];
        text = ''
          herdr="''${HERDR_BIN_PATH:-herdr}"
          case "''${1:-}" in
            next) step=1 ;;
            prev) step=-1 ;;
            *) echo "usage: herdr-tab-step <next|prev>" >&2; exit 2 ;;
          esac
          ws=$("$herdr" pane current --current | jq -r '.result.pane.workspace_id')
          target=$("$herdr" tab list --workspace "$ws" | jq -r --argjson step "$step" '
            .result.tabs as $t
            | ($t | map(.focused) | index(true)) as $i
            | $t[($i + $step) % ($t | length)].tab_id
          ')
          exec "$herdr" tab focus "$target"
        '';
      };

      # Leave navigation to the splits plugin inside Vim or away from an edge.
      navOrTab = pkgs.writeShellApplication {
        name = "herdr-nav-or-tab";
        runtimeInputs = [
          pkgs.jq
          pkgs.gnugrep
          tabStep
        ];
        text = ''
          dir="$1"
          herdr="''${HERDR_BIN_PATH:-herdr}"
          case "$dir" in left) step=prev ;; right) step=next ;; esac
          if [ -n "''${step:-}" ] \
            && "$herdr" pane edges --current | jq -e --arg d "$dir" '.result.edges[$d] and (.result.edges.layout.zoomed | not)' >/dev/null \
            && ! "$herdr" pane process-info --current | grep -qiE '"name"[[:space:]]*:[[:space:]]*"(g?(view|l?n?vim?x?)(diff)?)"'; then
            exec herdr-tab-step "$step"
          fi
          exec ${lib.getExe pkgs.bash} ${inputs.herdr-splits}/scripts/herdr-nav.sh "$dir"
        '';
      };

      action = key: command: description: {
        inherit key command description;
        type = "plugin_action";
      };

      navigation = key: direction: {
        inherit key;
        type = "shell";
        command = "${lib.getExe navOrTab} ${direction}";
        description = "Navigate ${direction} (tab at edge)";
      };
    in
    {
      programs.herdr = {
        enable = true;
        settings = {
          onboarding = false;
          # theme.name = "catppuccin";

          # Follow the current pane's directory when opening a new terminal.
          terminal = {
            shell_mode = "auto";
            new_cwd = "follow";
          };

          experimental.pane_history = true;

          keys = {
            prefix = "ctrl+a";
            new_tab = "prefix+t";
            next_tab = "prefix+n";
            previous_tab = "prefix+p";
            switch_tab = "prefix+1..9";
            switch_workspace = "prefix+shift+1..9";
            focus_pane_left = "prefix+h";
            focus_pane_down = "prefix+j";
            focus_pane_up = "prefix+k";
            focus_pane_right = "prefix+l";
            split_vertical = "prefix+v";
            split_horizontal = "prefix+minus";

            command = [
              # Floating shell and pane navigation.
              (action "prefix+f" "herdr-float.toggle" "Toggle floating shell")
              (navigation "alt+h" "left")
              (action "alt+j" "herdr-splits.nav-down" "Navigate down")
              (action "alt+k" "herdr-splits.nav-up" "Navigate up")
              (navigation "alt+l" "right")

              # Resize the focused pane.
              (action "ctrl+alt+h" "herdr-splits.resize-left" "Resize left")
              (action "ctrl+alt+j" "herdr-splits.resize-down" "Resize down")
              (action "ctrl+alt+k" "herdr-splits.resize-up" "Resize up")
              (action "ctrl+alt+l" "herdr-splits.resize-right" "Resize right")

              # Save and restore terminal layouts.
              (action "prefix+ctrl+s" "ntindle.herdr-resurrect.save" "Resurrect: save snapshot")
              (action "prefix+ctrl+r" "ntindle.herdr-resurrect.restore" "Resurrect: restore last snapshot")
            ];
          };

          ui = {
            status_indicators = "symbols";
            window_title = "{hostname}: {workspace}";
            tab_bar_position = "top";
            hide_tab_bar_when_single_tab = true;
            tab_bar_right = [ { type = "zoom"; } ];
            tab_bar_right_separator = " · ";
            sidebar_collapsed_mode = "hidden";
            sidebar_start_collapsed = true;
            sidebar.agents.rows = [
              [
                "state_icon"
                "workspace"
                "tab"
              ]
              [ "terminal_title_stripped" ]
            ];
          };
        };
      };

      # Restore saved layouts automatically; the allowlist permits all commands.
      xdg.configFile."herdr/plugins/config/ntindle.herdr-resurrect/settings.json".text = builtins.toJSON {
        autoRestore = true;
      };
      xdg.configFile."herdr/plugins/config/ntindle.herdr-resurrect/allowlist.txt".text = "*\n";

      # Runtime tools used by Herdr.
      home.packages = [
        tabStep
        pkgs.fzf
        pkgs.jq
        pkgs.tmux
        pkgs.nodejs
      ];

      # Register missing plugins without unlinking other installed plugins.
      home.activation.herdrPlugins = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        registered="$(${lib.getExe pkgs.herdr} plugin list --json 2>/dev/null || true)"
        printf '%s' "$registered" | ${lib.getExe pkgs.jq} -r \
          --argjson desired ${lib.escapeShellArg manifests} \
          '($desired - [.result.plugins[]?.manifest_path?])[]' \
          | while read -r manifest; do
              [ -n "$manifest" ] && ${lib.getExe pkgs.herdr} plugin link "$manifest" --enabled >/dev/null 2>&1 || true
            done
      '';
    };
}
