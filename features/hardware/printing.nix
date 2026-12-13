_: {
  flake.aspects.printing.nixos =
    {
      config,
      lib,
      ...
    }:
    let
      inherit (lib) mkIf;
    in
    {
      services.printing = {
        enable = true;
        # Driverless IPP Everywhere queue, created once with:
        #   lpadmin -p hp-printer -E -v ipp://HPC85ACF1BB858.local/ipp/print -m everywhere
        # drivers = with pkgs; [ hplip ]; # only for HP-specific features (scanning, ink levels)

        browsedConf = ''
          BrowseDNSSDSubTypes _cups,_print
          BrowseLocalProtocols all
          BrowseRemoteProtocols all

          BrowseProtocols all
        '';
      };

      environment.persistence."/persist".directories = mkIf config.modules.boot.impermanence.enable [
        "/var/lib/cups"
      ];
    };
}
