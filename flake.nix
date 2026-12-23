{
  description = "Discourse 2026.12 for NixOS, ahead of nixpkgs";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs =
    { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAll =
        f:
        nixpkgs.lib.genAttrs systems (
          system:
          f (
            import nixpkgs {
              inherit system;
              overlays = [ self.overlays.default ];
            }
          )
        );
    in
    {
      overlays.default = import ./overlay.nix;
      nixosModules.default = ./modules;
      packages = forAll (pkgs: {
        default = pkgs.discourse;
        inherit (pkgs) discourse;
      });
      checks = forAll (pkgs: {
        upgrade = import ./tests/upgrade.nix { inherit nixpkgs pkgs; };
        system = import ./tests/system.nix { inherit nixpkgs pkgs; };
      });
    };
}
