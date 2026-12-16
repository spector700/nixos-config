_: {
  flake.aspects = { aspects, ... }: {
    alfheim = {
      includes = with aspects; [
        # CORE
        lvm-btrfs
        core
        impermanence
        cpu-amd
        gpu-nvidia

        # SERVICES
        avahi
        ssh
        sops
        bluetooth
        printing
        home-manager
        gpg
        openrgb
        nextcloud-client
        nas
        syncthing
        sunshine
        openrazer
        stylix

        # PROGRAMS
        hyprland
        dms
        gaming
        thunar
        vscode
        opencode
        codex
        obs
        davinci-resolve
        orcaslicer
      ];

      nixos = { pkgs, ... }: {

        imports = [
          ./_hardware-configuration.nix
        ];

        networking.hostName = "alfheim";

        nix.settings = {
          substituters = [ "https://cache.numtide.com" ];
          trusted-public-keys = [ "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g=" ];
        };

        programs.nix-ld.enable = true;

        boot = {
          kernelPackages = pkgs.linuxPackages_latest;
          # For openrgb to work
          kernelParams = [ "acpi_enforce_resources=lax" ];
          # For building this system on other systems
          binfmt.emulatedSystems = [ "aarch64-linux" ];
        };

        hardware = {
          # Udev rules for vial
          keyboard.qmk.enable = true;
        };

        modules = {
          boot = {
            enableKernelTweaks = true;
          };

          networking.optimizeTcp = true;

          hardware.gpu = "nvidia";

          os = {
            mainUser = "spector";
            autoLogin = true;
          };

          disko.disk = "/dev/sda";

          desktop = {
            monitors = [
              {
                name = "DP-2";
                resolution = "3440x1440";
                position = "1152x420";
                refreshRate = 100;
                scale = "1.25";
                primary = true;
                workspaces = [
                  1
                  2
                  3
                  7
                  8
                  9
                ];
              }
              {
                name = "DP-3";
                resolution = "3840x2160";
                scale = "1.875";
                refreshRate = 60;
                rotation = "transform,1";
                workspaces = [
                  4
                  5
                  6
                ];
              }
            ];
          };
        };
      };

      homeManager = { pkgs, inputs, ... }: {

        home.packages = with pkgs; [
          gimp
          feishin
          music-assistant-desktop
          vial
          brave
          inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.herdr-app
        ];
      };
    };
  };
}
