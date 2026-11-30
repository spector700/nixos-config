{
  description = "Nixos System Configuration";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    import-tree.url = "github:vic/import-tree";
    flake-aspects.url = "github:denful/flake-aspects";

    llm-agents.url = "github:numtide/llm-agents.nix/9e137fb04294426cdd3a8f97d5a6835c9124e13f";

    herdr-float = {
      url = "github:meerzulee/herdr-float";
      flake = false;
    };

    herdr-splits = {
      url = "github:lmilojevicc/herdr-splits.nvim";
      flake = false;
    };

    herdr-resurrect = {
      url = "github:cantona/herdr-resurrect";
      flake = false;
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # my sops-nix private repo
    nix-secrets = {
      url = "git+ssh://git@github.com/spector700/nix-secrets.git?ref=main&shallow=1";
      flake = false;
    };

    # declareable filesystem
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # A tree-wide formatter
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    pre-commit-hooks = {
      url = "github:cachix/pre-commit-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zen-browser = {
      url = "github:youwen5/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    niri-flake = {
      url = "github:bugeats/niri-flake/7e196a5ce0bf209d3aca844bb31edce5284d6484";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    dms = {
      url = "github:duxlabs-dev/dux-shell/stable";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Codex desktop
    codex-desktop-linux.url = "github:ilysenko/codex-desktop-linux";
    # Nix discord
    nixcord.url = "github:kaylorben/nixcord";
    # The good version
    davinci.url = "git+https://git.voidarc.co.uk/voidarc/nixos.davinci";
    # Color theming
    stylix.url = "github:danth/stylix";
    # persist files on boot
    impermanence.url = "github:nix-community/impermanence";
    # create nix project automatically
    dev-assistant.url = "github:spector700/DevAssistant";
    # my neovim flake
    Akari.url = "github:spector700/Akari";
    # gaming tweaks and addons
    gaming.url = "github:fufexan/nix-gaming";
  };

  outputs =
    inputs@{ self, flake-parts, ... }:
    let
      # custom lib functions
      lib' = import ./lib;
      # main user for location
      user = "spector";
      # Location of the nixos config
      location = "/home/${user}/nixos-config";
    in
    flake-parts.lib.mkFlake { inherit inputs; } {
      # systems for which the `perSystem` attributes will be built
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      imports = [
        inputs.treefmt-nix.flakeModule
        inputs.flake-aspects.flakeModule
        inputs.flake-parts.flakeModules.modules

        # the flake utilities
        ./flake
        ./pkgs
        # Automaticly search for modules
        (inputs.import-tree [
          ./features
          ./hosts
        ])
      ];

      flake = {
        # entry-point for nixosConfigurations
        nixosConfigurations = import ./hosts/_hosts.nix {
          inherit
            inputs
            self
            lib'
            location
            ;
        };
      };
    };
}
