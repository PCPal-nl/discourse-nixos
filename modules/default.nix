# Replaces the Discourse module of nixpkgs and provides the matching package.
{
  disabledModules = [ "services/web-apps/discourse.nix" ];
  imports = [ ./discourse.nix ];
  nixpkgs.overlays = [ (import ../overlay.nix) ];
}
