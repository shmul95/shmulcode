# Phase 19 (D-09, D-32): an unset or empty XDG_RUNTIME_DIR must not collapse a
# baked keyFile/envFile path to /agenix/...; the launcher falls back to
# /run/user/<uid> and the exit-78 message names the expanded path. Offline, with
# a stub claude. A canary stands in for the key and must never be printed.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      mkLauncher = import ../lib/mk-launcher.nix;
      resolver = import ../lib/resolve-env-file.nix { inherit lib; };

      stub = pkgs.writeShellApplication {
        name = "claude";
        text = ''
          echo "STUB-RAN"
        '';
      };

      kf = mkLauncher {
        inherit pkgs;
        claudePackage = stub;
        name = "xdgkey";
        keyFile = "\${XDG_RUNTIME_DIR}/agenix/zai-key";
        keyVar = "ANTHROPIC_API_KEY";
        extraEnv = { ANTHROPIC_BASE_URL = "https://example.invalid"; };
      };

      ef = mkLauncher {
        inherit pkgs;
        claudePackage = stub;
        name = "xdgenv";
        envFile = "\$XDG_RUNTIME_DIR/agenix/x.env";
      };

      # A longer variable name must never be rewritten (evaluation-time proof).
      unchanged = resolver.expandXdgRuntime "\${XDG_RUNTIME_DIRFOO}/x" == "\${XDG_RUNTIME_DIRFOO}/x"
        && resolver.expandXdgRuntime "\$XDG_RUNTIME_DIRFOO/x" == "\$XDG_RUNTIME_DIRFOO/x"
        && resolver.expandXdgRuntime "\$XDG_RUNTIME_DIR/a" == "\${__xrd}/a"
        && resolver.expandXdgRuntime "\${XDG_RUNTIME_DIR}/a" == "\${__xrd}/a";
    in
    assert lib.assertMsg unchanged "expandXdgRuntime rewrote the wrong tokens";
    {
      checks.launcher-xdg = pkgs.runCommand "shmulcode-launcher-xdg"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.gnugrep ]; }
        ''
          set -euo pipefail
          OUT=$out
          fail() { echo "FAIL: $*" >&2; exit 1; }
          pass() { echo "ok - $*"; }
          uid=$(id -u)
          KW=${kf}/bin/xdgkey
          EW=${ef}/bin/xdgenv
          export HOME="$TMPDIR/h"; mkdir -p "$HOME"

          # keyFile, XDG_RUNTIME_DIR unset
          set +e
          err=$(env -u XDG_RUNTIME_DIR "$KW" 2>&1 >/dev/null); rc=$?
          set -e
          [ "$rc" -eq 78 ] || fail "keyFile/unset: expected 78, got $rc"
          echo "$err" | grep -F "/run/user/$uid/agenix/zai-key" >/dev/null || fail "keyFile/unset: expanded path not named: $err"
          if echo "$err" | grep -F ': /agenix/zai-key' >/dev/null; then fail "keyFile/unset: collapsed path: $err"; fi
          pass "keyFile with XDG_RUNTIME_DIR unset"

          # keyFile, XDG_RUNTIME_DIR empty
          set +e
          err=$(XDG_RUNTIME_DIR= "$KW" 2>&1 >/dev/null); rc=$?
          set -e
          [ "$rc" -eq 78 ] || fail "keyFile/empty: expected 78, got $rc"
          echo "$err" | grep -F "/run/user/$uid/agenix/zai-key" >/dev/null || fail "keyFile/empty: expanded path not named: $err"
          if echo "$err" | grep -F ': /agenix/zai-key' >/dev/null; then fail "keyFile/empty: collapsed path: $err"; fi
          pass "keyFile with XDG_RUNTIME_DIR empty"

          # baked envFile, bare form
          set +e
          err=$(env -u XDG_RUNTIME_DIR "$EW" 2>&1 >/dev/null); rc=$?
          set -e
          [ "$rc" -eq 78 ] || fail "envFile/unset: expected 78, got $rc"
          echo "$err" | grep -F "/run/user/$uid/agenix/x.env" >/dev/null || fail "envFile/unset: expanded path not named: $err"
          if echo "$err" | grep -F ': /agenix/x.env' >/dev/null; then fail "envFile/unset: collapsed path: $err"; fi
          pass "baked envFile with XDG_RUNTIME_DIR unset"

          # positive control: a real runtime dir with a 0600 key file launches
          rt="$TMPDIR/rt"; mkdir -p "$rt/agenix"
          printf '%s\n' 'XDG-CANARY-KEY-0000' > "$rt/agenix/zai-key"
          chmod 600 "$rt/agenix/zai-key"
          set +e
          XDG_RUNTIME_DIR="$rt" "$KW" >"$TMPDIR/out" 2>"$TMPDIR/err"; rc=$?
          set -e
          [ "$rc" -eq 0 ] || fail "positive control: expected 0, got $rc"
          grep -F 'STUB-RAN' "$TMPDIR/out" >/dev/null || fail "positive control: stub did not run"
          if cat "$TMPDIR/out" "$TMPDIR/err" | grep -F 'XDG-CANARY-KEY-0000' >/dev/null; then fail "canary key leaked to output"; fi
          pass "positive control"

          # canary must not appear in any failing run either
          if echo "$err" | grep -F 'XDG-CANARY-KEY-0000' >/dev/null; then fail "canary key leaked"; fi
          touch "$OUT"
        '';
    };
}
