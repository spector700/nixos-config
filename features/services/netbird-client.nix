_: {
  flake.aspects.netbird-client.nixos =
    {
      config,
      inputs,
      lib,
      ...
    }:
    let
      inherit (lib) mkIf optional;
    in
    {
      services.netbird = {
        enable = true;
        # The NetBird reverse proxy uses UDP 51820 on the same host.
        clients.default = {
          port = 51821;
          openFirewall = false;
          login = {
            enable = true;
            setupKeyFile = config.sops.secrets."netbird/client-setup-key".path;
            systemdDependencies = optional config.sops.useSystemdActivation "sops-install-secrets.service";
          };
        };
      };

      sops = {
        secrets = {
          domain.sopsFile = "${inputs.nix-secrets}/sops/shared.yaml";
          "netbird/client-setup-key" = { };
        };
        templates."netbird-client.env".content = ''
          NB_MANAGEMENT_URL=https://${config.sops.placeholder.domain}
        '';
      };

      systemd.services.netbird-login = {
        # Start login on activation even if netbird.service was already running.
        wantedBy = [ "multi-user.target" ];
        serviceConfig.EnvironmentFile = config.sops.templates."netbird-client.env".path;
      };

      environment.persistence."/persist".directories = mkIf config.modules.boot.impermanence.enable [
        "/var/lib/netbird"
      ];
    };
}
