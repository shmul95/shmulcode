# bash + zsh completion files for `claude --model/--provider`.
#
# The word lists are rendered here from the models listing (the same data as
# `shmulcode models --json`), so listing and completion cannot drift. Templates
# are read by the build shell, never at evaluation time. Lists hold public
# model/provider names only; no credential field exists in the listing.
{ pkgs, listing }:
let
  lib = pkgs.lib;
  q = lib.escapeShellArg;
  words = ws: lib.concatMapStringsSep " " q ws;

  oneMForms = m: [ m.id ] ++ lib.optional m.oneM (m.id + "[1m]");
  tierRaws = p: lib.filter (t: t != null) (lib.attrValues p.tiers);
  slotsOf = p: lib.filter (s: (p.tiers.${s} or null) != null) [ "default" "opus" "sonnet" "haiku" ];
  modelsOf = id: lib.concatMap oneMForms (lib.filter (m: m.provider == id) listing.models);

  providerIds = map (p: p.id) listing.providers;
  allModels = lib.unique (
    listing.native.aliases
    ++ [ "auto" ]
    ++ lib.concatMap oneMForms listing.models
    ++ lib.concatMap tierRaws listing.providers
  );
  perProvider = p:
    if p.native
    then lib.unique (listing.native.aliases ++ [ "auto" ])
    else lib.unique ([ "auto" ] ++ slotsOf p ++ modelsOf p.id ++ tierRaws p);
  cases = indent: lib.concatMapStringsSep "\n"
    (p: "${indent}${q p.id}) cand=(${words (perProvider p)}) ;;")
    listing.providers;
in
pkgs.runCommand "shmulcode-completions"
{
  nativeBuildInputs = [ pkgs.bash pkgs.coreutils ];
  providersWords = words providerIds;
  allModelsWords = words allModels;
  bashCases = cases "        ";
  zshCases = cases "      ";
} ''
  set -euo pipefail
  shopt -u patsub_replacement 2>/dev/null || true
  subs="$(bash -c '. ${../dispatch/args.sh}; printf "%s " "''${shmulcode_args_subcommands[@]}"')"
  subs="''${subs% }"

  render() { # $1 template, $2 cases text
    local t
    t="$(<"$1")"
    t="''${t//@PROVIDERS@/$providersWords}"
    t="''${t//@SUBCOMMANDS@/$subs}"
    t="''${t//@ALL_MODELS@/$allModelsWords}"
    t="''${t//@PROVIDER_CASES@/$2}"
    printf '%s\n' "$t"
  }

  mkdir -p $out/share/bash-completion/completions $out/share/zsh/site-functions
  render ${../completions/claude.bash} "$bashCases" > $out/share/bash-completion/completions/claude
  render ${../completions/_claude} "$zshCases" > $out/share/zsh/site-functions/_claude
''
