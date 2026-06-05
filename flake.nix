{
  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs, ... }@inputs: 
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      # Load the generator script from above
      flakeLoader = import ./iterator.nix { inherit (pkgs) lib; };
    in
    {
      # Dynamically build your flake attributes using `self`
      packages.x86_64-linux = flakeLoader {
        inherit self;
        src = "${self}/packages"; # Scopes it strictly to a directory inside the flake
        inputs = { inherit pkgs; };
      };
    };
}
