{
  description = "Panopticom's shared GitHub Actions";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      forAllSystems = f: nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAllSystems (pkgs: {
        # Everything the actions' scripts call, for self-hosted runners with a bare PATH (NixOS's
        # runner module only adds bash, coreutils, git, tar and gzip).
        ci-tools = pkgs.buildEnv {
          name = "github-actions-ci-tools";
          paths = with pkgs; [ coreutils gawk gnugrep gnused findutils diffutils gnutar gzip xz zstd unzip file jq curl git-lfs flock ];
        };
      });

      checks = forAllSystems (pkgs: {
        scripts = pkgs.runCommand "github-actions-scripts" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
          cd ${self}
          shellcheck -x */*.sh
          touch $out
        '';
      });
    };
}
