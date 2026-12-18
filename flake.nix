{
  description = "The project's pinned development environment";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      each = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in {
      # What the process's own tools need.  Add the product's toolchain
      # here, so that a developer, an agent and CI build with the same one.
      devShells = each (pkgs: {
        default = pkgs.mkShell { packages = [ pkgs.python3 pkgs.git pkgs.cargo pkgs.rustc pkgs.openssl ]; };
      } // pkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
        wayland = pkgs.mkShell {
          packages = [
            pkgs.gobject-introspection pkgs.gtk4
            (pkgs.python3.withPackages (p: [ p.pygobject3 p.pycairo ]))
          ];
        };
      });
    };
}
