{ ... }:

{
  perSystem = { pkgs, ... }: {
    packages.facebook-poke-back = pkgs.callPackage ../../packages/facebook-poke-back { };
  };
}
