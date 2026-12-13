_: {
  flake.aspects.beszel.nixos =
    { config, lib, ... }:
    let
      inherit (lib) mkIf;

      hubPort = 8090;
    in
    {
      services.beszel = {
        hub = {
          enable = true;
          # Bound on all interfaces; only the NetBird interface opens the port.
          host = "0.0.0.0";
          port = hubPort;
          # Agents register over WebSocket with a universal token, so the hub
          # never needs to dial back into them over SSH.
          environment.DISABLE_SSH = "true";
        };

        agent = {
          enable = true;
          environment.HUB_URL = "http://127.0.0.1:${toString hubPort}";
          # The token is a secret and must come from SOPS. systemd reads the
          # file before dropping privileges, so the dynamic user needs no access.
          # environmentFile = config.sops.templates."beszel-agent.env".path;
        };
      };

      # Created in the hub UI after the first start, then added to sops
      sops = {
        secrets."beszel/token" = { };
        templates."beszel-agent.env".content = ''
          TOKEN=${config.sops.placeholder."beszel/token"}
        '';
      };

      networking.firewall.interfaces."wt0".allowedTCPPorts = [ hubPort ];

      systemd.tmpfiles.rules = [ "d /var/lib/private 0700 root root -" ];

      environment.persistence."/persist".directories = mkIf config.modules.boot.impermanence.enable [
        "/var/lib/private/beszel-hub"
        "/var/lib/private/beszel-agent"
      ];
    };
}
