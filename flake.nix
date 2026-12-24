{
  description = "shmulcode — provider-multiplexed Claude Code launchers";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    import-tree.url = "github:vic/import-tree";

    # Checks-only: provides `lib.homeManagerConfiguration` for the Phase 5
    # activation check. Never used by packages or the HM module export.
    # `follows` prevents a duplicate nixpkgs in consumers' lock files.
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Pack composition (Phase 10). The packs follow shmulcode's nixpkgs (shmulcode
    # keeps its own pin, so claude-code is unchanged and one nixpkgs serves the
    # whole chain). import-tree is NOT followed: gsd and rea use different,
    # API-incompatible import-tree flakes.
    gsd = {
      url = "github:shmul95/get-shmul-done";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
      inputs.flake-parts.follows = "flake-parts";
    };
    rea = {
      url = "github:shmul95/rea-pack";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
      inputs.flake-parts.follows = "flake-parts";
    };
    # shmulsidian pack (Phase 14): vault MCP + scripts. Only nixpkgs to follow;
    # its module is imported through packModules like gsd and rea.
    shmulsidian-pack = {
      url = "github:shmul95/shmulsidian-pack";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # claudium: dedicated Chromium for Claude Code. Its CLAUDE.md pointer is
    # composed by the host (programs.shmulcode.claudium.claudeMdFragment).
    claudium = {
      url = "github:shmul95/claudium";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" "aarch64-linux" ];
      imports = [ (inputs.import-tree ./modules) ];
    };
}
