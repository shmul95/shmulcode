# Credential-pair code shared by the admin command (`shmulcode resolve`) and the
# `claude` dispatcher (`--model auto`). One implementation (D-31): the dispatcher
# must decide `auto` exactly as `shmulcode resolve` does, so this is factored
# out of lib/mk-admin.nix rather than copied.
#
# SECURITY: credential files are only TESTED (-f -r -s) by consumers, never
# opened. Nothing here reads a key.
#
# `ok` carries the eval-time safety assertions; a consumer writes `assert cp.ok;`.
{ pkgs, providerTable, credentials }:
let
  lib = pkgs.lib;

  pathSafe = s: builtins.match "[A-Za-z0-9_./+{}$:@-]+" s != null;
  nonNative = lib.filterAttrs (id: _: id != providerTable.native.provider) providerTable.providers;

  _credsSafe =
    lib.assertMsg
      (builtins.all (id: nonNative ? ${id}) (builtins.attrNames credentials))
      "shmulcode admin: credentials names a provider that is not a non-native table provider"
    && lib.assertMsg
      (builtins.all (v: v == null || (builtins.isString v && pathSafe v)) (builtins.attrValues credentials))
      "shmulcode admin: credential path contains characters outside the allowed class";

  # Table provider ids/commands are interpolated into generated shell: gate them.
  _tableSafe = lib.assertMsg
    (builtins.all
      (id: builtins.match "[A-Za-z0-9][A-Za-z0-9._-]*" id != null
        && builtins.match "[A-Za-z0-9][A-Za-z0-9._-]*" nonNative.${id}.command != null)
      (builtins.attrNames nonNative))
    "shmulcode admin: table provider ids and commands must be safe shell tokens";

  # Credential pairs (D-16): baked keyFile/envFile, else the runtime default.
  credPairLines = lib.concatMapStrings
    (id:
      let
        cmd = providerTable.providers.${id}.command;
        v = credentials.${id};
      in
      if v == null
      then "          [ -z \"$cfgdir\" ] || cred_pairs+=(\"${id}=$cfgdir/${cmd}/env\")\n"
      else "          # shellcheck disable=SC2016\n          p=\"$(expand_baked ${lib.escapeShellArg v})\"\n          cred_pairs+=(${lib.escapeShellArg "${id}="}\"$p\")\n")
    (lib.attrNames credentials);
in
{
  ok = _credsSafe && _tableSafe;

  # Baked as store files; resolve.jq reads tableFile.
  tableFile = pkgs.writeText "shmulcode-provider-table.json" (builtins.toJSON providerTable);

  # auto-inputs.sh with its @COMMON@ placeholder bound to usage/common.sh (no eval-time read).
  autoInputs = pkgs.runCommand "shmulcode-auto-inputs.sh" { }
    "sed 's|@COMMON@|${../usage/common.sh}|' ${../dispatch/auto-inputs.sh} > $out";

  # WR-02: expand a baked credential path the way the launcher does
  # (`set +u; key_file="<baked>"`): every $NAME / ''${NAME} reference is
  # replaced from the environment, an unset one by an empty segment.
  # ''${XDG_RUNTIME_DIR} keeps usage_expand_path's /run/user/<uid>
  # fallback (Phase 17 D-21) because that runs first. Single left-to-right
  # pass with indirect expansion: no eval, substituted values are never
  # re-expanded. The result is never printed.
  expandBakedFn = ''
    expand_baked() {
      local s out="" name
      local re_braced='^\{([A-Za-z_][A-Za-z0-9_]*)\}(.*)$'
      local re_bare='^([A-Za-z_][A-Za-z0-9_]*)(.*)$'
      s="$(usage_expand_path "$1")"
      while [[ "$s" == *'$'* ]]; do
        out+="''${s%%\$*}"
        s="''${s#*\$}"
        if [[ "$s" =~ $re_braced ]] || [[ "$s" =~ $re_bare ]]; then
          name="''${BASH_REMATCH[1]}"
          s="''${BASH_REMATCH[2]}"
          out+="''${!name:-}"
        else
          out+='$'
        fi
      done
      printf '%s' "$out$s"
    }
  '';

  # Fills the global array `cred_pairs` (D-16); SHMULCODE_ENV_FILE is
  # deliberately ignored. Needs usage_expand_path (usage/common.sh) and
  # expand_baked in scope.
  buildCredPairsFn = ''
    shmulcode_build_cred_pairs() {
      local cfgdir="" p=""
      if [ -n "''${XDG_CONFIG_HOME:-}" ]; then
        cfgdir="$XDG_CONFIG_HOME"
      elif [ -n "''${HOME:-}" ]; then
        cfgdir="$HOME/.config"
      fi
      cred_pairs=()
      : "$cfgdir" "$p" # unused when every credential path is baked / none is
    ${credPairLines}}
  '';
}
