{ inputs, ... }:
{
  flake.aspects.linode-tmpfs.nixos =
    { config, ... }:
    {
      imports = [ inputs.disko.nixosModules.disko ];

      disko.devices = {
        disk = {
          main = {
            type = "disk";
            device = "/dev/sda";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/nix";
              postMountHook = ''
                mkdir -p "${config.disko.rootMountPoint}/nix/"{boot,persist,home}
              '';
            };
          };
          swap = {
            type = "disk";
            device = "/dev/sdb";
            content.type = "swap";
          };
        };
        nodev = {
          "/" = {
            fsType = "tmpfs";
            mountOptions = [
              "size=25%"
              "mode=755"
            ];
          };
          "/boot" = {
            fsType = "none";
            device = "/nix/boot";
            mountOptions = [ "bind" ];
          };
          "/persist" = {
            fsType = "none";
            device = "/nix/persist";
            mountOptions = [ "bind" ];
          };
          "/home" = {
            fsType = "none";
            device = "/nix/home";
            mountOptions = [ "bind" ];
          };
        };
      };

      fileSystems."/nix".neededForBoot = true;
    };
}
