# tests/resolver-cases.nix — Phase 16 resolver + argv fixtures (tests as data).
# Imported by modules/checks-resolver.nix only (import-tree does not scan
# tests/). Hand-written literals against the CURRENT registry values —
# fixtures, not live reads: a registry change must update these deliberately,
# so a vacuous pass can never hide (CR-03).
#
# expect shapes:
#   argv case:      { name, argv, expect = { model, provider, passthrough } }
#                  or { name, argv, expect = { error = { code, message_contains } } }
#   resolve case:  { name, request, expect = { ok = true; record = {...}; } }
#                  or { name, request, expect = { ok = false; code; message_contains; } }
#   record is the FULL v1 decision record, exact-match.
{
  argv = [
    { name = "argv-01 bare"; argv = [ ]; expect = { model = null; provider = null; passthrough = [ ]; }; }
    { name = "argv-02 prompt only"; argv = [ "-p" "fix the bug" ]; expect = { model = null; provider = null; passthrough = [ "-p" "fix the bug" ]; }; }
    { name = "argv-03 --model x"; argv = [ "--model" "glm-5.4" ]; expect = { model = "glm-5.4"; provider = null; passthrough = [ ]; }; }
    { name = "argv-04 --model=x"; argv = [ "--model=glm-5.4" ]; expect = { model = "glm-5.4"; provider = null; passthrough = [ ]; }; }
    { name = "argv-05 --model plus args"; argv = [ "--model" "glm-5.4" "-p" "hi there" ]; expect = { model = "glm-5.4"; provider = null; passthrough = [ "-p" "hi there" ]; }; }
    { name = "argv-06 --provider alone"; argv = [ "--provider" "zai" ]; expect = { model = null; provider = "zai"; passthrough = [ ]; }; }
    { name = "argv-07 both = form"; argv = [ "--provider=zai" "--model" "glm-5.1" ]; expect = { model = "glm-5.1"; provider = "zai"; passthrough = [ ]; }; }
    { name = "argv-08 both, model first"; argv = [ "--model" "glm-5.4" "--provider" "zai" ]; expect = { model = "glm-5.4"; provider = "zai"; passthrough = [ ]; }; }
    { name = "argv-09 -- stops scan"; argv = [ "--" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "--" "--model" "glm-5.4" ]; }; }
    { name = "argv-10 tokens after --"; argv = [ "--model" "glm-5.4" "--" "--model" "foo" ]; expect = { model = "glm-5.4"; provider = null; passthrough = [ "--" "--model" "foo" ]; }; }
    { name = "argv-11 subcommand mcp"; argv = [ "mcp" "list" ]; expect = { model = null; provider = null; passthrough = [ "mcp" "list" ]; }; }
    { name = "argv-12 subcommand never scanned"; argv = [ "mcp" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "mcp" "--model" "glm-5.4" ]; }; }
    { name = "argv-13 subcommand config"; argv = [ "config" "set" "theme" "dark" ]; expect = { model = null; provider = null; passthrough = [ "config" "set" "theme" "dark" ]; }; }
    { name = "argv-14 subcommand update"; argv = [ "update" ]; expect = { model = null; provider = null; passthrough = [ "update" ]; }; }
    { name = "argv-15 subcommand doctor"; argv = [ "doctor" ]; expect = { model = null; provider = null; passthrough = [ "doctor" ]; }; }
    { name = "argv-16 subcommand install"; argv = [ "install" ]; expect = { model = null; provider = null; passthrough = [ "install" ]; }; }
    { name = "argv-17 subcommand setup-token"; argv = [ "setup-token" ]; expect = { model = null; provider = null; passthrough = [ "setup-token" ]; }; }
    { name = "argv-18 fail-open unknown word"; argv = [ "notacommand" "--model" "x" ]; expect = { model = "x"; provider = null; passthrough = [ "notacommand" ]; }; }
    { name = "argv-19 --modelfoo not a token"; argv = [ "--modelfoo" "x" ]; expect = { model = null; provider = null; passthrough = [ "--modelfoo" "x" ]; }; }
    { name = "argv-20 --modelx not a token"; argv = [ "--modelx" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "--modelx" "glm-5.4" ]; }; }
    { name = "argv-21 last --model wins"; argv = [ "--model" "glm-5.4" "--model" "glm-5.1" ]; expect = { model = "glm-5.1"; provider = null; passthrough = [ ]; }; }
    { name = "argv-22 last --provider wins"; argv = [ "--provider" "zai" "--provider" "deepseek" ]; expect = { model = null; provider = "deepseek"; passthrough = [ ]; }; }
    { name = "argv-23 --model missing value"; argv = [ "--model" ]; expect = { error = { code = 64; message_contains = [ "--model" "needs a value" ]; }; }; }
    { name = "argv-24 --model= empty"; argv = [ "--model=" ]; expect = { error = { code = 64; message_contains = [ "--model" ]; }; }; }
    { name = "argv-25 --provider missing value"; argv = [ "--provider" ]; expect = { error = { code = 64; message_contains = [ "--provider" "needs a value" ]; }; }; }
    { name = "argv-26 --provider= empty"; argv = [ "--provider=" ]; expect = { error = { code = 64; message_contains = [ "--provider" ]; }; }; }
    { name = "argv-27 value is a token"; argv = [ "--model" "--provider" "zai" ]; expect = { error = { code = 64; message_contains = [ "--model" "needs a value" ]; }; }; }
    { name = "argv-28 value is --"; argv = [ "--model" "--" "x" ]; expect = { error = { code = 64; message_contains = [ "--model" "needs a value" ]; }; }; }
    # WR-04: an empty separated value is the same usage error as `--flag=`
    { name = "argv-53 --model empty string"; argv = [ "--model" "" "-c" ]; expect = { error = { code = 64; message_contains = [ "--model" "needs a value" ]; }; }; }
    { name = "argv-54 --provider empty string"; argv = [ "--provider" "" ]; expect = { error = { code = 64; message_contains = [ "--provider" "needs a value" ]; }; }; }
    # IN-01: the `=` form rejects the same token values as the separated form
    { name = "argv-55 --model=<token> -> 64"; argv = [ "--model=--provider" "zai" ]; expect = { error = { code = 64; message_contains = [ "--model" "needs a value" ]; }; }; }
    { name = "argv-56 --provider=-- -> 64"; argv = [ "--provider=--" "x" ]; expect = { error = { code = 64; message_contains = [ "--provider" "needs a value" ]; }; }; }
    { name = "argv-57 --model=--model=x -> 64"; argv = [ "--model=--model=x" ]; expect = { error = { code = 64; message_contains = [ "--model" "needs a value" ]; }; }; }
    { name = "argv-29 unknown flag not consumed"; argv = [ "--foo" "--model" "glm-5.4" ]; expect = { model = "glm-5.4"; provider = null; passthrough = [ "--foo" ]; }; }
    { name = "argv-30 accepted misread"; argv = [ "--prompt" "--model" "x" ]; expect = { model = "x"; provider = null; passthrough = [ "--prompt" ]; }; }
    { name = "argv-31 claude id passes"; argv = [ "--model" "claude-opus-9" "--verbose" ]; expect = { model = "claude-opus-9"; provider = null; passthrough = [ "--verbose" ]; }; }
    { name = "argv-32 [1m] suffix intact"; argv = [ "--model" "opus[1m]" "-c" ]; expect = { model = "opus[1m]"; provider = null; passthrough = [ "-c" ]; }; }
    { name = "argv-33 = form then --"; argv = [ "--provider=zai" "--" "--model" "glm-5.4" ]; expect = { model = null; provider = "zai"; passthrough = [ "--" "--model" "glm-5.4" ]; }; }
    { name = "argv-34 order preserved"; argv = [ "--settings" "foo.json" "--model" "glm-5.4" "-c" ]; expect = { model = "glm-5.4"; provider = null; passthrough = [ "--settings" "foo.json" "-c" ]; }; }
    { name = "argv-35 trailing -- kept"; argv = [ "--model" "opus" "--" ]; expect = { model = "opus"; provider = null; passthrough = [ "--" ]; }; }
    # argv-36..52: one fixture per subcommand added by the WR-01 allowlist
    # refresh (claude 2.1.347 `--help`). Every case carries a --model token to
    # prove the subcommand argv is passed through FULL and never scanned.
    { name = "argv-36 subcommand upgrade never scanned"; argv = [ "upgrade" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "upgrade" "--model" "glm-5.4" ]; }; }
    { name = "argv-37 subcommand plugin never scanned"; argv = [ "plugin" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "plugin" "--model" "glm-5.4" ]; }; }
    { name = "argv-38 subcommand plugins never scanned"; argv = [ "plugins" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "plugins" "--model" "glm-5.4" ]; }; }
    { name = "argv-39 subcommand agents never scanned"; argv = [ "agents" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "agents" "--model" "glm-5.4" ]; }; }
    { name = "argv-40 subcommand attach never scanned"; argv = [ "attach" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "attach" "--model" "glm-5.4" ]; }; }
    { name = "argv-41 subcommand auth never scanned"; argv = [ "auth" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "auth" "--model" "glm-5.4" ]; }; }
    { name = "argv-42 subcommand auto-mode never scanned"; argv = [ "auto-mode" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "auto-mode" "--model" "glm-5.4" ]; }; }
    { name = "argv-43 subcommand accept-program never scanned"; argv = [ "accept-program" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "accept-program" "--model" "glm-5.4" ]; }; }
    { name = "argv-44 subcommand gateway never scanned"; argv = [ "gateway" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "gateway" "--model" "glm-5.4" ]; }; }
    { name = "argv-45 subcommand import never scanned"; argv = [ "import" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "import" "--model" "glm-5.4" ]; }; }
    { name = "argv-46 subcommand logs never scanned"; argv = [ "logs" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "logs" "--model" "glm-5.4" ]; }; }
    { name = "argv-47 subcommand purge never scanned"; argv = [ "purge" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "purge" "--model" "glm-5.4" ]; }; }
    { name = "argv-48 subcommand respawn never scanned"; argv = [ "respawn" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "respawn" "--model" "glm-5.4" ]; }; }
    { name = "argv-49 subcommand rm never scanned"; argv = [ "rm" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "rm" "--model" "glm-5.4" ]; }; }
    { name = "argv-50 subcommand stop never scanned"; argv = [ "stop" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "stop" "--model" "glm-5.4" ]; }; }
    { name = "argv-51 subcommand kill never scanned"; argv = [ "kill" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "kill" "--model" "glm-5.4" ]; }; }

    # SC7 fixtures argv-58..argv-74 encode the STATIC probe table from
    # 19-RESEARCH.md section (b) (real claude 2.1.347, research run date
    # 2026-12-24); they are not a live probe. `<flags> mcp --help` printed the
    # mcp usage (SUB) for boolean and value-taking global options, and the main
    # help (MAIN) after -p/--print and for optional-value / variadic options
    # that swallow the next non-dash token. `subcommand` is compared only when
    # a fixture carries the key ("" = none detected).
    { name = "argv-58 boolean global option before subcommand"; argv = [ "--verbose" "mcp" "add" "x" "--model" "y" ]; expect = { model = null; provider = null; passthrough = [ "--verbose" "mcp" "add" "x" "--model" "y" ]; subcommand = "mcp"; }; }
    { name = "argv-59 --model before subcommand routes"; argv = [ "--model" "glm-5.4" "mcp" "list" ]; expect = { model = "glm-5.4"; provider = null; passthrough = [ "mcp" "list" ]; subcommand = "mcp"; }; }
    { name = "argv-60 --provider before subcommand routes"; argv = [ "--provider" "zai" "mcp" "list" ]; expect = { model = null; provider = "zai"; passthrough = [ "mcp" "list" ]; subcommand = "mcp"; }; }
    { name = "argv-61 -p disables subcommand detection"; argv = [ "-p" "mcp" "--model" "x" ]; expect = { model = "x"; provider = null; passthrough = [ "-p" "mcp" ]; subcommand = ""; }; }
    { name = "argv-62 --debug swallows mcp as its value"; argv = [ "--debug" "mcp" "--model" "x" ]; expect = { model = "x"; provider = null; passthrough = [ "--debug" "mcp" ]; subcommand = ""; }; }
    { name = "argv-63 -r value then subcommand"; argv = [ "-r" "abc" "mcp" "--model" "y" ]; expect = { model = null; provider = null; passthrough = [ "-r" "abc" "mcp" "--model" "y" ]; subcommand = "mcp"; }; }
    { name = "argv-64 variadic --tools swallows mcp"; argv = [ "--tools" "Bash" "mcp" "--model" "x" ]; expect = { model = "x"; provider = null; passthrough = [ "--tools" "Bash" "mcp" ]; subcommand = ""; }; }
    { name = "argv-65 --add-dir then --model"; argv = [ "--add-dir" "d" "--model" "x" ]; expect = { model = "x"; provider = null; passthrough = [ "--add-dir" "d" ]; subcommand = ""; }; }
    { name = "argv-66 --mcp-config swallows mcp"; argv = [ "--mcp-config" "c" "mcp" ]; expect = { model = null; provider = null; passthrough = [ "--mcp-config" "c" "mcp" ]; subcommand = ""; }; }
    { name = "argv-67 -n value then subcommand"; argv = [ "-n" "name" "mcp" "list" ]; expect = { model = null; provider = null; passthrough = [ "-n" "name" "mcp" "list" ]; subcommand = "mcp"; }; }
    { name = "argv-68 --settings value then subcommand"; argv = [ "--settings" "f.json" "mcp" ]; expect = { model = null; provider = null; passthrough = [ "--settings" "f.json" "mcp" ]; subcommand = "mcp"; }; }
    { name = "argv-69 subcommand tail after -- untouched"; argv = [ "--verbose" "mcp" "add" "x" "--" "cmd" "--model" "y" ]; expect = { model = null; provider = null; passthrough = [ "--verbose" "mcp" "add" "x" "--" "cmd" "--model" "y" ]; subcommand = "mcp"; }; }
    { name = "argv-70 --resume swallows mcp"; argv = [ "--resume" "mcp" ]; expect = { model = null; provider = null; passthrough = [ "--resume" "mcp" ]; subcommand = ""; }; }
    { name = "argv-71 -r then dash token then subcommand"; argv = [ "-r" "-c" "mcp" ]; expect = { model = null; provider = null; passthrough = [ "-r" "-c" "mcp" ]; subcommand = "mcp"; }; }
    { name = "argv-72 --model= form before subcommand"; argv = [ "--model=glm-5.4" "--verbose" "mcp" "list" ]; expect = { model = "glm-5.4"; provider = null; passthrough = [ "--verbose" "mcp" "list" ]; subcommand = "mcp"; }; }
    { name = "argv-73 --effort value then subcommand"; argv = [ "--effort" "high" "mcp" "--model" "y" ]; expect = { model = null; provider = null; passthrough = [ "--effort" "high" "mcp" "--model" "y" ]; subcommand = "mcp"; }; }
    { name = "argv-74 --permission-mode value then --model"; argv = [ "--permission-mode" "plan" "--model" "glm-5.4" ]; expect = { model = "glm-5.4"; provider = null; passthrough = [ "--permission-mode" "plan" ]; subcommand = ""; }; }
    # argv-75..78 (CR-01): only the FIRST positional can be a subcommand; a
    # subcommand word after a prompt word is prompt text and --model still routes.
    { name = "argv-75 prompt then subcommand word still routes"; argv = [ "hello" "mcp" "--model" "x" ]; expect = { model = "x"; provider = null; passthrough = [ "hello" "mcp" ]; subcommand = ""; }; }
    { name = "argv-76 prompt words with install then --model"; argv = [ "fix" "the" "install" "script" "--model" "glm" ]; expect = { model = "glm"; provider = null; passthrough = [ "fix" "the" "install" "script" ]; subcommand = ""; }; }
    { name = "argv-77 --model then prompt with update word"; argv = [ "--model" "glm" "explain" "update" "please" ]; expect = { model = "glm"; provider = null; passthrough = [ "explain" "update" "please" ]; subcommand = ""; }; }
    { name = "argv-78 swallowed value is not the first positional"; argv = [ "--effort" "high" "mcp" "list" ]; expect = { model = null; provider = null; passthrough = [ "--effort" "high" "mcp" "list" ]; subcommand = "mcp"; }; }
    { name = "argv-52 subcommand ultrareview never scanned"; argv = [ "ultrareview" "--model" "glm-5.4" ]; expect = { model = null; provider = null; passthrough = [ "ultrareview" "--model" "glm-5.4" ]; }; }
  ];

  resolve = [
    { name = "res-01 native opus"; request = { model = "opus"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = "opus"; tier = "opus"; native = true; warning = null; auto = false; reason = null; }; }; }
    { name = "res-02 native opus[1m]"; request = { model = "opus[1m]"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = "opus[1m]"; tier = "opus"; native = true; warning = null; auto = false; reason = null; }; }; }
    { name = "res-03 native default"; request = { model = "default"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = "default"; tier = "default"; native = true; warning = null; auto = false; reason = null; }; }; }
    { name = "res-04 native best (non-slot)"; request = { model = "best"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = "best"; tier = null; native = true; warning = null; auto = false; reason = null; }; }; }
    { name = "res-05 native fable"; request = { model = "fable"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = "fable"; tier = null; native = true; warning = null; auto = false; reason = null; }; }; }
    { name = "res-06 claude-* id"; request = { model = "claude-opus-9"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = "claude-opus-9"; tier = null; native = true; warning = null; auto = false; reason = null; }; }; }
    { name = "res-07 claude-* with [1m]"; request = { model = "claude-3-7-haiku[1m]"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = "claude-3-7-haiku[1m]"; tier = null; native = true; warning = null; auto = false; reason = null; }; }; }
    { name = "res-08 zai catalog hit"; request = { model = "glm-5.4"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "glm-5.4"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-09 zai glob hit"; request = { model = "glm-9.9"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "glm-9.9"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-10 [1m] stripped for match, passed as typed"; request = { model = "glm-5.4[1m]"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "glm-5.4[1m]"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-11 deepseek stripped match"; request = { model = "deepseek-v4-pro"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "deepseek"; model = "deepseek-v4-pro"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-12 deepseek [1m] as typed"; request = { model = "deepseek-flash[1m]"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "deepseek"; model = "deepseek-flash[1m]"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-13 xiaomi catalog"; request = { model = "mimo-v2.6-pro-ultraspeed"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "xiaomi"; model = "mimo-v2.6-pro-ultraspeed"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-14 xiaomi glob"; request = { model = "mimo-v3.0-ultra"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "xiaomi"; model = "mimo-v3.0-ultra"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-15 unknown bare id -> 65"; request = { model = "totally-unknown"; provider = null; }; expect = { ok = false; code = 65; message_contains = [ "totally-unknown" ]; }; }
    { name = "res-16 case-sensitive ids -> 65"; request = { model = "GLM-5.4"; provider = null; }; expect = { ok = false; code = 65; message_contains = [ "GLM-5.4" ]; }; }
    { name = "res-17 provider zai alone -> opus fallback"; request = { model = null; provider = "zai"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "glm-5.4"; tier = "opus"; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-18 provider deepseek alone -> default"; request = { model = null; provider = "deepseek"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "deepseek"; model = "deepseek-flash[1m]"; tier = "default"; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-19 provider xiaomi alone -> default"; request = { model = null; provider = "xiaomi"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "xiaomi"; model = "mimo-v2.6-pro"; tier = "default"; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-20 provider anthropic alone -> native"; request = { model = null; provider = "anthropic"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = null; tier = null; native = true; warning = null; auto = false; reason = null; }; }; }
    { name = "res-21 anthropic + opus -> forced native"; request = { model = "opus"; provider = "anthropic"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = "opus"; tier = "opus"; native = true; warning = null; auto = false; reason = null; }; }; }
    { name = "res-22 anthropic + claude-* -> native"; request = { model = "claude-opus-9"; provider = "anthropic"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = "claude-opus-9"; tier = null; native = true; warning = null; auto = false; reason = null; }; }; }
    { name = "res-23 anthropic + foreign id -> warning passthrough"; request = { model = "glm-5.4"; provider = "anthropic"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = "glm-5.4"; tier = null; native = true; warning = "shmulcode: model 'glm-5.4' is not a known anthropic model — passing it through unverified"; auto = false; reason = null; }; }; }
    { name = "res-24 zai + opus tier"; request = { model = "opus"; provider = "zai"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "opus"; tier = "opus"; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-25 zai + sonnet tier"; request = { model = "sonnet"; provider = "zai"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "sonnet"; tier = "sonnet"; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-26 zai + haiku tier"; request = { model = "haiku"; provider = "zai"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "haiku"; tier = "haiku"; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-27 zai + default -> 64 missing tier"; request = { model = "default"; provider = "zai"; }; expect = { ok = false; code = 64; message_contains = [ "zai" "default" ]; }; }
    { name = "res-28 zai + best -> 64 non-slot alias"; request = { model = "best"; provider = "zai"; }; expect = { ok = false; code = 64; message_contains = [ "zai" "best" ]; }; }
    { name = "res-29 zai + own catalog id"; request = { model = "glm-5.4"; provider = "zai"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "glm-5.4"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-30 zai + own glob id"; request = { model = "glm-9.9"; provider = "zai"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "glm-9.9"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-31 zai + other provider's id -> MODEL-07 warning"; request = { model = "mimo-v2.6-pro"; provider = "zai"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "mimo-v2.6-pro"; tier = null; native = false; warning = "shmulcode: model 'mimo-v2.6-pro' is not in the zai catalog — passing it through unverified"; auto = false; reason = null; }; }; }
    { name = "res-32 zai + claude-* -> warning passthrough"; request = { model = "claude-opus-9"; provider = "zai"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "claude-opus-9"; tier = null; native = false; warning = "shmulcode: 'claude-opus-9' is not a zai model — passing it through unverified"; auto = false; reason = null; }; }; }
    { name = "res-33 deepseek + sonnet tier"; request = { model = "sonnet"; provider = "deepseek"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "deepseek"; model = "sonnet"; tier = "sonnet"; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-34 deepseek + haiku tier"; request = { model = "haiku"; provider = "deepseek"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "deepseek"; model = "haiku"; tier = "haiku"; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-35 unknown provider -> 64"; request = { model = null; provider = "bogus"; }; expect = { ok = false; code = 64; message_contains = [ "bogus" "anthropic" "zai" ]; }; }
    # WR-02 fix, deliberate update: the auto marker carries the explicit
    # --provider id (schema v1 unchanged); provider validation runs before the
    # auto branch, so an unknown provider 64s even with --model auto.
    # Phase 17: auto is a decision record
    { name = "res-36 auto decision (fail-open)"; request = { model = "auto"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = null; tier = null; native = true; warning = null; auto = true; reason = "auto: anthropic ok"; }; }; }
    { name = "res-37 auto + provider restricts chain"; request = { model = "auto"; provider = "zai"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "glm-5.4"; tier = "opus"; native = false; warning = null; auto = true; reason = "auto: zai ok"; }; }; }
    { name = "res-38 empty request -> passthrough record"; request = { model = null; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = null; model = null; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "res-39 auto + unknown provider -> 64"; request = { model = "auto"; provider = "bogus"; }; expect = { ok = false; code = 64; message_contains = [ "bogus" "anthropic" "zai" ]; }; }
    { name = "res-40 auto + native provider"; request = { model = "auto"; provider = "anthropic"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = null; tier = null; native = true; warning = null; auto = true; reason = "auto: anthropic ok"; }; }; }
    # WR-03: CR/LF in a request value never splits the one-line message or
    # warning (the harness also asserts no CR/LF in every case's lines); the
    # record keeps the value as typed.
    { name = "res-41 newline in unknown model -> 65 one line"; request = { model = "a\nb"; provider = null; }; expect = { ok = false; code = 65; message_contains = [ "'a b'" ]; }; }
    { name = "res-42 newline in provider -> 64 one line"; request = { model = null; provider = "bo\ngus"; }; expect = { ok = false; code = 64; message_contains = [ "'bo gus'" ]; }; }
    { name = "res-43 CR in model warning stays one line"; request = { model = "x\ry"; provider = "zai"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "zai"; model = "x\ry"; tier = null; native = false; warning = "shmulcode: model 'x y' is not in the zai catalog — passing it through unverified"; auto = false; reason = null; }; }; }
    # IN-06: a bare prefix is not a native claude-* id
    { name = "res-44 bare claude- -> 65"; request = { model = "claude-"; provider = null; }; expect = { ok = false; code = 65; message_contains = [ "'claude-'" ]; }; }
    { name = "res-45 bare claude- under anthropic warns"; request = { model = "claude-"; provider = "anthropic"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "anthropic"; model = "claude-"; tier = null; native = true; warning = "shmulcode: model 'claude-' is not a known anthropic model — passing it through unverified"; auto = false; reason = null; }; }; }
  ];

  # Synthetic two-provider overlap: proves exit 66 without touching real data
  # (checks-registry.nix synthetic-collider precedent). POST-normalization
  # registry shape (what lib/providers.nix emits). keyVar/authVar canaries are
  # included ON PURPOSE: lib/provider-table.nix must DROP them, and the check
  # proves it.
  syntheticRegistry = {
    anthropic = {
      description = "synthetic native provider";
      command = "anthropic"; keyVar = "SYN-CANARY"; authVar = "SYN-CANARY";
      globs = [ ]; native = { aliases = [ "default" "best" "fable" "sonnet" "opus" "haiku" "opusplan" ]; prefix = "claude-"; oneM = true; };
      catalog = [ ];
      baseUrl = null;
      models = { default = null; opus = null; sonnet = null; haiku = null; subagent = null; };
      settings = { }; usage = null;
    };
    alpha = {
      description = "synthetic alpha provider";
      command = "alphacode"; keyVar = "ALPHA_KEY"; authVar = "ANTHROPIC_API_KEY";
      globs = [ "shared-*" ]; native = null;
      catalog = [ { id = "shared-model"; oneM = false; } { id = "alpha-pro"; oneM = false; } ];
      baseUrl = "https://alpha.example/api";
      models = { default = "shared-model"; opus = "alpha-pro"; sonnet = null; haiku = null; subagent = null; };
      settings = { }; usage = null;
    };
    beta = {
      description = "synthetic beta provider";
      command = "betacode"; keyVar = "BETA_KEY"; authVar = "ANTHROPIC_API_KEY";
      globs = [ "shared-*" "beta-*" ]; native = null;
      catalog = [ { id = "shared-model"; oneM = true; } ];
      baseUrl = "https://beta.example/api";
      models = { default = "shared-model[1m]"; opus = "shared-model[1m]"; sonnet = null; haiku = null; subagent = null; };
      settings = { }; usage = null;
    };
  };

  synthetic = [
    { name = "syn-01 ambiguous catalog id -> 66"; request = { model = "shared-model"; provider = null; }; expect = { ok = false; code = 66; message_contains = [ "alpha" "beta" "ambiguous" ]; }; }
    { name = "syn-02 ambiguous glob -> 66"; request = { model = "shared-9.9"; provider = null; }; expect = { ok = false; code = 66; message_contains = [ "alpha" "beta" ]; }; }
    { name = "syn-03 single glob owner"; request = { model = "beta-1"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "beta"; model = "beta-1"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "syn-04 single catalog owner"; request = { model = "alpha-pro"; provider = null; }; expect = { ok = true; record = { v = 1; ok = true; provider = "alpha"; model = "alpha-pro"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "syn-05 --provider alpha resolves ambiguity"; request = { model = "shared-model"; provider = "alpha"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "alpha"; model = "shared-model"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "syn-06 --provider beta resolves ambiguity"; request = { model = "shared-model"; provider = "beta"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "beta"; model = "shared-model"; tier = null; native = false; warning = null; auto = false; reason = null; }; }; }
    { name = "syn-07 provider beta alone -> default with [1m]"; request = { model = null; provider = "beta"; }; expect = { ok = true; record = { v = 1; ok = true; provider = "beta"; model = "shared-model[1m]"; tier = "default"; native = false; warning = null; auto = false; reason = null; }; }; }
  ];
}
