# Zebra at its release tag, fetched by hash, and the same tree with patches/zebra applied.
# ci/check-patches.sh (checks.<system>.patches) holds the series to its allowlist.
{ pkgs }:

let
  version = "8.0.0";

  upstream = pkgs.fetchFromGitHub {
    owner = "ZcashFoundation";
    repo = "zebra";
    rev = "v${version}";
    hash = "sha256-MaCqW/fljkfuYhCx/c7UoUYK0DfgiNnR4LWvvrfPUZc=";
  };

  patchDir = ../patches/zebra;
in
{
  inherit version upstream;

  patched = pkgs.applyPatches {
    name = "zebra-src-${version}-patched";
    src = upstream;
    # readDir lists names sorted, so the series applies in order.
    patches = map (name: patchDir + "/${name}") (builtins.attrNames (builtins.readDir patchDir));
  };
}
