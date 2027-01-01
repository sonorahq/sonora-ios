{
  description = "Builds Sonora for iOS on Linux";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      swift = pkgs.callPackage ./nix/swift.nix { };
    in
    {
      packages.${system} = { inherit swift; };

      # Everything the scripts need but Apple's SDKs, which scripts/sdk takes out of an Xcode.xip.
      # rustup, the C compiler and clang are for scripts/icon and for a core compiled from SONORA_CORE.
      devShells.${system}.default = pkgs.mkShellNoCC {
        packages = [
          pkgs.curl
          pkgs.jq
          pkgs.lld
          pkgs.python3
          pkgs.rcodesign
          pkgs.rustup
          pkgs.stdenv.cc
          swift
        ];
        LIBCLANG_PATH = "${swift}/lib";
        SWIFTC = "${swift}/bin/swiftc";
      };

      formatter.${system} = pkgs.nixfmt;
    };
}
