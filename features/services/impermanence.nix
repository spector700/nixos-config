_: {
  flake.aspects.impermanence.nixos =
    {
      lib,
      config,
      inputs,
      pkgs,
      ...
    }:
    let
      inherit (lib)
        mkOption
        types
        mkIf
        ;
      cfg = config.modules.boot.impermanence;
    in
    {
      imports = [ inputs.impermanence.nixosModules.impermanence ];

      options.modules.boot.impermanence = {
        enable = mkOption {
          default = true;
          type = types.bool;
          description = "Enable impermanent root and persistent state.";
        };

        rootMode = mkOption {
          default = "btrfs";
          type = types.enum [
            "btrfs"
            "tmpfs"
          ];
          description = "Method used to provide an impermanent root filesystem.";
        };

        removeOldRootsAfterDays = mkOption {
          default = 20;
          type = types.ints.unsigned;
          description = "Number of days to retain archived root Btrfs subvolumes.";
        };
      };

      config = mkIf cfg.enable {
        assertions = [
          {
            assertion =
              if cfg.rootMode == "tmpfs" then
                config.fileSystems."/".fsType == "tmpfs"
              else
                config.fileSystems."/".fsType == "btrfs"
                && config.fileSystems."/".device == "/dev/root_vg/root"
                && builtins.elem "subvol=/root" config.fileSystems."/".options;
            message = "Impermanence requires a tmpfs root or the configured Btrfs root subvolume.";
          }
        ];

        boot.initrd.systemd = mkIf (cfg.rootMode == "btrfs") {
          initrdBin = with pkgs; [
            btrfs-progs
            coreutils
            util-linux
            findutils
          ];

          services.prune-subvolumes = {
            requiredBy = [ "initrd.target" ];
            before = [ "local-fs-pre.target" ];
            after = [
              "initrd-root-device.target"
              "systemd-hibernate-resume.service"
              "systemd-cryptsetup@crypted.service"
            ];

            unitConfig.DefaultDependencies = false;
            serviceConfig = {
              Type = "oneshot";
              # also print to TTY
              StandardOutput = "journal+console";
              StandardError = "journal+console";
            };

            script = ''
              set -euo pipefail
              mkdir -p /btrfs_tmp
              mount -o subvolid=5 /dev/root_vg/root /btrfs_tmp
              trap 'umount /btrfs_tmp' EXIT

              btrfs subvolume show /btrfs_tmp/root >/dev/null
              mkdir -p /btrfs_tmp/old_roots
              archive="/btrfs_tmp/old_roots/$(date +%Y-%m-%d_%H:%M:%S)"
              if [[ -e "$archive" ]]; then
                echo "Archive already exists: $archive" >&2
                exit 1
              fi
              mv /btrfs_tmp/root "$archive"
              if ! btrfs subvolume create /btrfs_tmp/root; then
                echo "Failed to create root; restoring the previous root" >&2
                mv "$archive" /btrfs_tmp/root
                exit 1
              fi
              touch "$archive" || echo "Warning: failed to update archive timestamp: $archive" >&2

              delete_old_root() {
                local root="$1" subvolume children
                btrfs subvolume show "$root" >/dev/null || return 1
                # Children must be deleted before their parents.
                children=$(btrfs subvolume list -o "$root" | cut -f 9- -d ' ' | sort -r) || return 1
                while IFS= read -r subvolume; do
                  [[ -z "$subvolume" ]] || btrfs subvolume delete "/btrfs_tmp/$subvolume" || return 1
                done <<< "$children"
                btrfs subvolume delete "$root"
              }

              while IFS= read -r -d "" old_root; do
                [[ "$old_root" == "$archive" ]] && continue
                delete_old_root "$old_root" || echo "Warning: failed to prune $old_root" >&2
              done < <(find /btrfs_tmp/old_roots -mindepth 1 -maxdepth 1 -type d -mtime +${toString cfg.removeOldRootsAfterDays} -print0)
            '';
          };
        };

        fileSystems."/persist".neededForBoot = true;

        environment = {
          systemPackages =
            let
              # Running this will show what changed during boot to potentially use for persisting
              impermanence-fsdiff = pkgs.writeShellScriptBin "impermanence-fsdiff" ''
                set -euo pipefail
                _mount_drive=''${1:-"$(findmnt -n -o SOURCE -T / | sed 's/\[.*$//')"}
                _tmp_root=$(mktemp -d)
                _mounted=false
                cleanup() {
                  if "$_mounted"; then
                    sudo umount "$_tmp_root" || return 1
                  fi
                  rmdir "$_tmp_root"
                }
                trap cleanup EXIT
                sudo mount -o subvolid=5 "$_mount_drive" "$_tmp_root"
                _mounted=true

                OLD_TRANSID=$(sudo btrfs subvolume show "$_tmp_root/root" | awk '/^[[:space:]]*Gen at creation:/ { print $4 }')
                if ! [[ "$OLD_TRANSID" =~ ^[0-9]+$ ]]; then
                  echo "Could not determine the root subvolume's creation generation" >&2
                  exit 1
                fi

                sudo btrfs subvolume find-new "$_tmp_root/root" "$OLD_TRANSID" | sed '$d' | cut -f17- -d' ' | sort | uniq |
                  while read -r path; do
                    path="/$path"
                    if [ -L "$path" ]; then
                      : # The path is a symbolic link, so is probably handled by NixOS already
                    elif [ -d "$path" ]; then
                      : # The path is a directory, ignore
                    else
                      echo "$path"
                    fi
                  done
              '';
            in
            lib.optional (cfg.rootMode == "btrfs") impermanence-fsdiff;

          persistence."/persist" = {
            hideMounts = true;
            directories = [
              "/etc/NetworkManager/system-connections"
              "/etc/secureboot"
              "/var/db/sudo"
              "/var/lib/flatpak"
              "/var/lib/libvirt"
              "/var/lib/nixos"
              "/var/lib/systemd/coredump"
              "/var/log/journal"
            ];
            files = [ "/etc/machine-id" ];
          };
        };
      };
    };
}
