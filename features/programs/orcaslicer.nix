_: {
  flake.aspects.orcaslicer.homeManager =
    {
      pkgs,
      ...
    }:
    {
      home.packages = with pkgs; [
        orca-slicer
      ];
      #
      # # allow orca-slicer to be open bambu studio links
      xdg.mimeApps = {
        associations.added."model/step" = "OrcaSlicer.desktop";
        defaultApplications = {
          "model/step" = "OrcaSlicer.desktop";
          "x-scheme-handler/orcaslicer" = "OrcaSlicer.desktop";
          "x-scheme-handler/bambustudio" = "OrcaSlicer.desktop"; # makerworld
          "x-scheme-handler/prusaslicer" = "OrcaSlicer.desktop"; # printables
        };
      };
    };
}
