# Shared fixtures for the dispatcher process checks (checks-dispatcher.nix and
# checks-resume.nix): the recording stub, the stub-backed surface and the bash
# prelude (config/env-file setup, run helper), so the checks cannot drift.
{ pkgs, lib }:
rec {
  recorder = pkgs.writeShellApplication {
    name = "claude";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      out="''${STUB_OUT:?}"
      : > "$out/argv"
      if [ "$#" -gt 0 ]; then printf '%s\0' "$@" >> "$out/argv"; fi
      sort -z < "/proc/$$/environ" > "$out/env"
      cat > "$out/stdin"
      exit "''${STUB_RC:-0}"
    '';
  };
  surface = import ../lib/mk-surface.nix { inherit lib; } {
    inherit pkgs;
    instances = import ../modules/_instances.nix;
    claudePackage = recorder;
  };
  dispatcher = surface.dispatcher;

  reg = import ../lib/providers.nix { inherit lib; };
  ovrSurface = import ../lib/mk-surface.nix { inherit lib; } {
    inherit pkgs;
    instances = import ../modules/_instances.nix;
    claudePackage = recorder;
    registry = reg // {
      zai = reg.zai // {
        models = reg.zai.models // { subagent = "ovr-sub"; haiku = null; sonnet = null; };
      };
    };
  };

  esc = lib.escapeShellArg;
  arr = xs: "(" + lib.escapeShellArgs xs + ")";
  kv = attrs: lib.mapAttrsToList (k: v: "${k}=${v}") attrs;

  # Shared bash prelude (routed + parity): identical credentials, env words
  # and run helper so the two checks cannot drift. Never prints an env value.
  prelude = ''
    set -euo pipefail
    fail() { echo "FAIL: $*" >&2; exit 1; }
    work="$TMPDIR/work"; rec="$TMPDIR/rec"
    mkdir -p "$work"
    DISP=${dispatcher}/bin/claude
    OVR=${ovrSurface.dispatcher}/bin/claude
    echo '{}' > "$work/none.json"
    : > "$work/empty.in"

    setup_cfg() {
      rm -rf "$work/cfg" "$work/h" "$work/state"; mkdir -p "$work/h"
      local c
      for c in zcode deepcode mimocode; do
        mkdir -p "$work/cfg/$c"
        printf 'export ANTHROPIC_API_KEY=ROUTED-CANARY-%s\n' "$c" > "$work/cfg/$c/env"
        chmod 600 "$work/cfg/$c/env"
      done
    }

    # Globals: AMB (extra env words), CACHE_PATH, STUB_RC, STDIN.
    # run_t <target> <label> -- argv...   => $work/<label>.{out,err,rc,rec}
    AMB=(); CACHE_PATH="$work/none.json"; STUB_RC=0; STDIN="$work/empty.in"
    run_t() {
      local target=$1 label=$2 got=0
      shift 3
      rm -rf "$rec"; mkdir -p "$rec"
      env -i HOME="$work/h" XDG_CONFIG_HOME="$work/cfg" XDG_STATE_HOME="$work/state" CLAUDE_CONFIG_DIR="$work/claudecfg" PATH=${pkgs.coreutils}/bin \
        STUB_OUT="$rec" STUB_RC="$STUB_RC" SHMULCODE_USAGE_CACHE="$CACHE_PATH" \
        "''${AMB[@]}" "$target" "$@" < "$STDIN" > "$work/$label.out" 2> "$work/$label.err" || got=$?
      echo "$got" > "$work/$label.rc"
      rm -rf "$work/$label.rec"; cp -r "$rec" "$work/$label.rec"
    }
    envval() { tr '\0' '\n' < "$1/env" | sed -n "s/^$2=//p"; }
    envhas() { tr '\0' '\n' < "$1/env" | grep -q "^$2="; }
    # The injected random --session-id value (plan 06) is replaced by <SID>.
    normalise_sid() {
      local f=$1 a prev=""
      mapfile -d "" -t a < "$f" || true
      local i
      for i in "''${!a[@]}"; do
        if [ "$prev" = "--session-id" ]; then a[i]="<SID>"; fi
        prev=''${a[i]}
        [ "''${a[i]}" != "<SID>" ] || prev=""
      done
      if [ "''${#a[@]}" -gt 0 ]; then printf '%s\0' "''${a[@]}"; fi
    }
  '';

}
