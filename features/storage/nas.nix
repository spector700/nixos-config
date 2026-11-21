_: {
  flake.aspects.nas = {
    nixos =
      {
        config,
        pkgs,
        ...
      }:
      {
        sops.secrets."credentials/nas" = { };

        environment.systemPackages = [ pkgs.cifs-utils ];

        fileSystems."/mnt/zepher" = {
          device = "//192.168.1.129/rootshare";
          fsType = "cifs";
          options = [
            "credentials=${config.sops.secrets."credentials/nas".path}"
            "_netdev"
            "noauto"
            "x-systemd.automount"
            "x-systemd.idle-timeout=600"
            "uid=1000"
            "gid=100"
          ];
        };
      };

    homeManager =
      { config, lib, ... }:
      let
        inherit (lib) mkIf;
      in
      {
        programs.yazi.keymap.mgr.prepend_keymap = mkIf config.programs.yazi.enable [
          {
            on = [
              "g"
              "z"
            ];
            run = "cd /mnt/zepher";
            desc = "Go to Zepher NAS";
          }
        ];
      };
  };
}
