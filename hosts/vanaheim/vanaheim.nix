_: {
  flake.aspects = { aspects, ... }: {
    vanaheim = {
      includes = with aspects; [
        # CORE
        linode-tmpfs
        core
        impermanence
        cpu-amd

        # SERVICES
        ssh
        sops
        gpg
        home-manager

        # HOMELAB
        grafana
        prometheus
        alertmanager
        alloy
        loki
        netbird-server
        netbird-client
        beszel
        ntfy
      ];

      nixos =
        {
          lib,
          pkgs,
          ...
        }:
        {

          imports = [
            ./_hardware-configuration.nix
          ];

          networking = {
            hostName = "vanaheim";
          };

          services = {
            prometheus.alertmanager.extraFlags = [ "--cluster.listen-address=" ];

            fail2ban = {
              enable = true;
              bantime = "1h";
              maxretry = 5;
            };
          };

          boot = {
            kernelPackages = pkgs.linuxPackages_latest;

            loader = {
              systemd-boot.enable = lib.mkForce false;
              efi.canTouchEfiVariables = lib.mkForce false;
              grub = {
                enable = true;
                device = "nodev";
              };
            };
          };

          modules = {
            boot = {
              enableKernelTweaks = true;
              impermanence.rootMode = "tmpfs";
            };

            networking.optimizeTcp = true;

            os = {
              mainUser = "spector";
              autoLogin = false;
            };

          };
        };

      homeManager = {
      };
    };
  };
}
