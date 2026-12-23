{ ... }:

{
  perSystem = { pkgs, ... }: {
    packages.social-feed-blocker = pkgs.callPackage ../../packages/social-feed-blocker { };
  };
}
