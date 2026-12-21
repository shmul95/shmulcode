# lib/usage-package.nix — the two usage commands, built for a given pkgs.
#
#   shmulcode-usage-refresh   timer job: provider quota/balance -> cache
#   shmulcode-statusline      status line wrapper: caches Claude's rate_limits,
#                             appends the usage bars as a second line
#
# `manifest` (a store path of the JSON the HM module renders) becomes the
# default SHMULCODE_USAGE_MANIFEST. It holds only provider names, public
# endpoints and key-file PATHS, never a key.
#
# Built with substitute/wrapProgram rather than reading the scripts into Nix
# strings: the SEC-01 lint forbids eval-time file reads in this flake.
{ pkgs, manifest ? null }:
let
  lib = pkgs.lib;
  common = pkgs.runCommand "shmulcode-usage-common.sh" { } "cp ${../usage/common.sh} $out";
  path = lib.makeBinPath [ pkgs.jq pkgs.curl pkgs.coreutils pkgs.util-linux ];
  mk = name: file: pkgs.runCommand name
    {
      nativeBuildInputs = [ pkgs.makeWrapper pkgs.shellcheck ];
      meta.mainProgram = name;
    }
    ''
      mkdir -p $out/bin
      {
        echo '#!${pkgs.bash}/bin/bash'
        sed 's|@COMMON@|${common}|' ${file}
      } > $out/bin/${name}
      chmod +x $out/bin/${name}
      # The scripts manage their own shell options (no errexit: a status line
      # wrapper must never die on a failed command), so lint them as written.
      shellcheck -s bash -e SC1091 $out/bin/${name}
      wrapProgram $out/bin/${name} --prefix PATH : ${path} \
        ${lib.optionalString (manifest != null) "--set-default SHMULCODE_USAGE_MANIFEST ${manifest}"}
    '';
in
{
  refresh = mk "shmulcode-usage-refresh" ../usage/refresh.sh;
  statusline = mk "shmulcode-statusline" ../usage/statusline.sh;
}
