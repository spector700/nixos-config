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
        avahi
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
      ];

      nixos =
        {
          inputs,
          config,
          lib,
          pkgs,
          ...
        }:
        let
          secretsPath = (toString inputs.nix-secrets) + "/sops";

          # macAddress = "92:00:06:ed:33:ca";
          # networkInterface = "enp1s0";
          # ipv6Address = "2600:3c00::2000:f3ff:fe46:3c30::1";
          # gateway = "fe80::1";
        in
        {

          imports = [
            ./_hardware-configuration.nix
          ];

          sops.secrets.ip = {
            sopsFile = "${secretsPath}/${config.networking.hostName}.yaml";
          };

          networking = {
            hostName = "vanaheim";

            # interfaces."${networkInterface}" = {
            #   ipv6.addresses = [
            #     {
            #       address = "${ipv6Address}";
            #       prefixLength = 64;
            #     }
            #   ];
            # };
            # defaultGateway6 = {
            #   address = "${gateway}";
            #   interface = "${networkInterface}";
            # };
          };

          services = {
            prometheus.alertmanager.extraFlags = [ "--cluster.listen-address=" ];

            # rename the external interface based on the MAC of the interface
            # udev.extraRules = ''SUBSYSTEM=="net", ATTR{address}=="${macAddress}", NAME="${networkInterface}"'';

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
