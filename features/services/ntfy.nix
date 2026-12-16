_: {
  flake.aspects.ntfy.nixos =
    { config, lib, ... }:
    let
      inherit (lib) mkIf;
    in
    {
      services.ntfy-sh = {
        enable = true;
        settings = {
          # The public URL is supplied at runtime via NTFY_BASE_URL.
          base-url = "http://127.0.0.1:2586";
          listen-http = "0.0.0.0:2586";
          auth-default-access = "deny-all";
          behind-proxy = true;
          auth-access = [
            "spector:*:rw"
            # For matrix
            "*:up*:write-only"
          ];
        };
        environmentFile = config.sops.templates."ntfy.env".path;
      };

      sops = {
        secrets = {
          domain = { };
          "ntfy/password-hash" = { };
        };
        templates."ntfy.env" = {
          restartUnits = [ "ntfy-sh.service" ];
          content = ''
            NTFY_BASE_URL=https://ntfy.${config.sops.placeholder.domain}
            NTFY_AUTH_USERS='spector:${config.sops.placeholder."ntfy/password-hash"}:user'
          '';
        };
      };

      systemd.tmpfiles.rules = [ "d /var/lib/private 0700 root root -" ];

      systemd.services.ntfy-sh.unitConfig.RequiresMountsFor =
        mkIf config.modules.boot.impermanence.enable
          [ "/var/lib/private/ntfy-sh" ];

      system.activationScripts.ntfyPrivatePermissions = mkIf config.modules.boot.impermanence.enable {

        deps = [ "createPersistentStorageDirs" ];
        text = "chmod 0700 /var/lib/private";
      };
      environment.persistence."/persist".directories = mkIf config.modules.boot.impermanence.enable [
        "/var/lib/private/ntfy-sh"
      ];
    };
}
