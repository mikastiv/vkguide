{
  description = "A Zig project";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    zig-flake.url = "github:mikastiv/zig-flake";
    zig-flake.inputs.nixpkgs.follows = "nixpkgs";
    shokado.url = "github:mikastiv/shokado-zig";
    shokado.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      perSystem =
        { pkgs, inputs', ... }:
        let
          zig = inputs'.zig-flake.packages.zig_0_17_1;
          runtimeLibs = [
            pkgs.vulkan-loader
            pkgs.wayland
            pkgs.libdecor
            pkgs.libxkbcommon
          ];
        in
        {
          devShells.default = pkgs.mkShell {
            buildInputs = runtimeLibs;
            packages = [
              zig
              pkgs.vulkan-validation-layers
              pkgs.vulkan-tools
              pkgs.pkg-config
              inputs'.shokado.packages.default
            ]
            ++ pkgs.lib.optional (zig ? zls) zig.zls;

            LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath (runtimeLibs);
          };
        };
    };
}
