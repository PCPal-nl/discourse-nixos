# Builds a complete NixOS system with this module, including the NixOS manual.
#
#   nix build .#checks.x86_64-linux.system -L          or          nix-build tests/system.nix
#
# VM tests leave the manual out, so `upgrade.nix` does not notice when the manual fails to build.
{
  nixpkgs ? <nixpkgs>,
  system ? pkgs.stdenv.hostPlatform.system or builtins.currentSystem,
  pkgs ? null,
}:
(import (nixpkgs + "/nixos") {
  inherit system;
  configuration =
    { pkgs, ... }:
    {
      imports = [ ../modules ];
      boot.loader.grub.devices = [ "nodev" ];
      fileSystems."/" = {
        device = "none";
        fsType = "tmpfs";
      };
      system.stateVersion = "26.11";
      services.postgresql.package = pkgs.postgresql_15;
      services.discourse = {
        enable = true;
        hostname = "forum.example.org";
        enableACME = false;
        secretKeyBaseFile = "/run/keys/secret-key-base";
        admin = {
          email = "admin@example.org";
          username = "admin";
          fullName = "Admin";
          passwordFile = "/run/keys/admin-password";
        };
      };
    };
}).config.system.build.toplevel
