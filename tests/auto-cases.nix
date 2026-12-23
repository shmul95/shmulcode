# tests/auto-cases.nix — Phase 17 auto-choice fixtures (tests as data).
# Fixtures are the proof, the live cache is not (CONTEXT specifics). Imported by
# modules/checks-auto.nix only. Expected reason/warning strings are hand-derived
# from the resolver grammar, never copied from its output. Legacy-key aliasing
# (claude/zcode -> anthropic/zai) is helper-level and covered in the check's
# process cases, not here.
let
  now = 1800000000;
  win = name: pct: { inherit name pct; resets_at = null; };
  winR = name: pct: r: { inherit name pct; resets_at = r; };
  # fetched_at one minute before `now`: fresh, so the WR-01 age bound (null
  # resets_at + fetched_at older than the window) does not apply by default.
  windows = ws: { kind = "windows"; windows = ws; fetched_at = "2027-01-15T07:59:00Z"; error = null; };
  windowsAt = f: ws: (windows ws) // { fetched_at = f; };
  balance = usd: cny: { kind = "balance"; inherit usd cny; fetched_at = "2026-12-23T10:00:00Z"; error = null; };
  allCred = [ "anthropic" "zai" "deepseek" ];
  req = usage: { model = "auto"; provider = null; auto = { inherit usage now; configured = allCred; }; };
  reqP = p: usage: (req usage) // { provider = p; };
  reqC = conf: usage: { model = "auto"; provider = null; auto = { inherit usage now; configured = conf; }; };
  mk = provider: model: tier: native: warning: reason:
    { v = 1; ok = true; auto = true; inherit provider model tier native warning reason; };
  anth = mk "anthropic" null null true;
  zai = mk "zai" "glm-5.4" "opus" false;
  ds = mk "deepseek" "deepseek-flash[1m]" "default" false;
  allOverWarn = id: "shmulcode: auto: every provider in the chain is over its threshold — using ${id}";
  okc = name: table: request: record: { inherit name table request; expect = { ok = true; inherit record; }; };
  errc = name: table: request: code: contains: { inherit name table request; expect = { ok = false; inherit code; message_contains = contains; }; };
  zUnder = windows [ (win "5h" 10) ];
  a7 = pct: { anthropic = windows [ (win "7d" pct) ]; zai = zUnder; };
  zaiOk7 = "auto: anthropic over (7d 97% >= 95%); zai ok";
  dsOnly = b: (reqP "deepseek" { deepseek = b; });
  dsOver = ds (allOverWarn "deepseek") "auto: deepseek over (balance exhausted); none under threshold, using deepseek";
  dsOk = ds null "auto: deepseek ok";
  anthOk = anth null "auto: anthropic ok";
in
{
  tables = {
    real = { registry = "real"; auto = null; };
    real-bare = { registry = "real"; dropAuto = true; };
    real-badauto = { registry = "real"; auto = { chain = "x"; thresholds = [ 1 ]; }; };
    real-custom = { registry = "real"; auto = { chain = [ "deepseek" "zai" ]; thresholds = { "5h" = 50; }; }; };
    real-nonative = { registry = "real"; auto = { chain = [ "zai" "deepseek" ]; thresholds = { "5h" = 90; "7d" = 95; }; }; };
    real-nlkey = { registry = "real"; auto = { chain = [ "anthropic" "zai" ]; thresholds = { "7d\nX" = 95; }; }; };
    real-30d = { registry = "real"; auto = { chain = [ "anthropic" "zai" ]; thresholds = { "30d" = 90; }; }; };
    synth-default = { registry = "synth"; auto = null; };
    synth-ab = { registry = "synth"; auto = { chain = [ "alpha" "beta" ]; thresholds = { "5h" = 90; }; }; };
    synth-empty = { registry = "synth"; auto = { chain = [ "zai" ]; thresholds = { "5h" = 90; }; }; };
    synth-notier = { registry = "synth-notier"; auto = { chain = [ "gamma" ]; thresholds = { "5h" = 90; }; }; };
  };

  cases = [
    # ---- SC1 (AUTO-01) ----
    (okc "a01 all under -> anthropic" "real" (req { anthropic = windows [ (win "5h" 40) (win "7d" 50) ]; zai = windows [ (win "5h" 10) ]; }) anthOk)
    (okc "a02 5h exactly 90 is over -> zai" "real" (req { anthropic = windows [ (win "5h" 90) ]; zai = zUnder; }) (zai null "auto: anthropic over (5h 90% >= 90%); zai ok"))
    (okc "a03 7d exactly 95 is over -> zai" "real" (req (a7 95)) (zai null "auto: anthropic over (7d 95% >= 95%); zai ok"))
    (okc "a04 89.9 and 94.9 are under -> anthropic" "real" (req { anthropic = windows [ (win "5h" 89.9) (win "7d" 94.9) ]; }) anthOk)
    (okc "a05 zai 7d capped -> deepseek" "real" (req { anthropic = windows [ (win "7d" 97) ]; zai = windows [ (win "7d" 97) ]; }) (ds null "auto: anthropic over (7d 97% >= 95%); zai over (7d 97% >= 95%); deepseek ok"))
    (okc "a06 97.6 displays floored" "real" (req (a7 97.6)) (zai null zaiOk7))
    (okc "a07 5h over, zai 5h over too -> deepseek" "real" (req { anthropic = windows [ (win "5h" 91) ]; zai = windows [ (win "5h" 99) ]; }) (ds null "auto: anthropic over (5h 91% >= 90%); zai over (5h 99% >= 90%); deepseek ok"))

    # ---- SC2 (AUTO-03) ----
    (okc "a08 no request.auto at all -> anthropic" "real" { model = "auto"; provider = null; } anthOk)
    (okc "a09 usage {} now null configured all" "real" { model = "auto"; provider = null; auto = { usage = { }; now = null; configured = allCred; }; } anthOk)
    (okc "a10 past resets_at epoch counts 0%" "real" (req { anthropic = windows [ (winR "7d" 99 (now - 60)) ]; }) anthOk)
    (okc "a11 future resets_at stays over" "real" (req { anthropic = windows [ (winR "7d" 99 (now + 3600)) ]; zai = zUnder; }) (zai null "auto: anthropic over (7d 99% >= 95%); zai ok"))
    (okc "a12 resets_at equal to now counts 0%" "real" (req { anthropic = windows [ (winR "7d" 99 now) ]; }) anthOk)
    (okc "a13 ISO resets_at in the past counts 0%" "real" (req { anthropic = windows [ (winR "7d" 99 "2020-01-01T00:00:00Z") ]; }) anthOk)
    (okc "a14 ISO resets_at in the future stays over" "real" (req { anthropic = windows [ (winR "7d" 99 "2099-01-01T00:00:00Z") ]; zai = zUnder; }) (zai null "auto: anthropic over (7d 99% >= 95%); zai ok"))
    (okc "a15 unparseable resets_at -> pct as is (over)" "real" (req { anthropic = windows [ (winR "7d" 99 "soon") ]; zai = zUnder; }) (zai null "auto: anthropic over (7d 99% >= 95%); zai ok"))
    (okc "a16 now null with past resets_at -> pct as is (over)" "real" ((req { anthropic = windows [ (winR "7d" 99 (now - 60)) ]; zai = zUnder; }) // { auto = { usage = { anthropic = windows [ (winR "7d" 99 (now - 60)) ]; zai = zUnder; }; now = null; configured = allCred; }; }) (zai null "auto: anthropic over (7d 99% >= 95%); zai ok"))
    (okc "a17 missing anthropic entry -> OK" "real" (req { zai = windows [ (win "7d" 99) ]; }) anthOk)
    (okc "a18 error-only entry -> OK" "real" (req { anthropic = { error = "curl failed"; }; }) anthOk)
    (okc "a19 error with retained windows still uses them" "real" (req { anthropic = { kind = "windows"; error = "curl failed"; windows = [ (win "7d" 99) ]; }; zai = zUnder; }) (zai null "auto: anthropic over (7d 99% >= 95%); zai ok"))
    (okc "a20 windows is a string" "real" (req { anthropic = { kind = "windows"; windows = "x"; }; }) anthOk)
    (okc "a21 pct is a string -> ignored" "real" (req { anthropic = windows [ (win "7d" "99") ]; }) anthOk)
    (okc "a22 entry is a number" "real" (req { anthropic = 5; }) anthOk)
    (okc "a23 usage is an array" "real" ((req { }) // { auto = { usage = [ 1 ]; inherit now; configured = allCred; }; }) anthOk)
    (okc "a24 unknown kind" "real" (req { anthropic = { kind = "mystery"; windows = [ (win "7d" 99) ]; }; }) anthOk)
    (okc "a25 window name without threshold ignored" "real" (req { anthropic = windows [ (win "30d" 99) ]; }) anthOk)
    (okc "a26 non-object window members" "real" (req { anthropic = windows [ 1 null "x" (win "7d" 99) ]; zai = zUnder; }) (zai null "auto: anthropic over (7d 99% >= 95%); zai ok"))
    (okc "a27 configured not an array -> everyone configured" "real" ((req (a7 97)) // { auto = { usage = a7 97; inherit now; configured = "zz"; }; }) (zai null zaiOk7))
    (okc "a28 now is a string -> treated as null" "real" ((req { anthropic = windows [ (win "7d" 10) ]; }) // { auto = { usage = { anthropic = windows [ (win "7d" 10) ]; }; now = "x"; configured = allCred; }; }) anthOk)
    (okc "a29 table thresholds/chain malformed (real-badauto) -> built-in defaults" "real-badauto" (req (a7 97)) (zai null zaiOk7))
    (okc "a30 older table without auto (real-bare)" "real-bare" (req (a7 97)) (zai null zaiOk7))

    # ---- WR-01: null resets_at ages out after one window length since fetched_at ----
    (okc "w01 5h null resets, fetched 5h+1s ago -> 0%" "real" (req { anthropic = windowsAt "2027-01-15T02:59:59Z" [ (win "5h" 99) ]; }) anthOk)
    (okc "w02 5h null resets, fetched exactly 5h ago stays over" "real" (req { anthropic = windowsAt (now - 18000) [ (win "5h" 99) ]; zai = zUnder; }) (zai null "auto: anthropic over (5h 99% >= 90%); zai ok"))
    (okc "w03 7d null resets, fetched 7d+1s ago -> 0%" "real" (req { anthropic = windowsAt "2027-01-08T07:59:59Z" [ (win "7d" 99) ]; }) anthOk)
    (okc "w04 7d null resets, fetched exactly 7d ago stays over" "real" (req { anthropic = windowsAt "2027-01-08T08:00:00Z" [ (win "7d" 99) ]; zai = zUnder; }) (zai null "auto: anthropic over (7d 99% >= 95%); zai ok"))
    (okc "w05 7d null resets, 6d old stays over" "real" (req { anthropic = windowsAt (now - 518400) [ (win "7d" 99) ]; zai = zUnder; }) (zai null "auto: anthropic over (7d 99% >= 95%); zai ok"))
    (okc "w06 stale fetched_at but now null stays over" "real" ((req { }) // { auto = { usage = { anthropic = windowsAt "2020-01-01T00:00:00Z" [ (win "7d" 99) ]; zai = zUnder; }; now = null; configured = allCred; }; }) (zai null "auto: anthropic over (7d 99% >= 95%); zai ok"))
    (okc "w07 no fetched_at stays over" "real" (req { anthropic = { kind = "windows"; windows = [ (win "7d" 99) ]; }; zai = zUnder; }) (zai null "auto: anthropic over (7d 99% >= 95%); zai ok"))
    (okc "w08 unknown window length is never aged" "real-30d" (req { anthropic = windowsAt "2020-01-01T00:00:00Z" [ (win "30d" 99) ]; zai = zUnder; }) (zai null "auto: anthropic over (30d 99% >= 90%); zai ok"))
    (okc "w09 future resets_at wins over stale fetched_at" "real" (req { anthropic = windowsAt "2020-01-01T00:00:00Z" [ (winR "7d" 99 (now + 3600)) ]; zai = zUnder; }) (zai null "auto: anthropic over (7d 99% >= 95%); zai ok"))

    # ---- Balance (DeepSeek, D-07) ----
    (okc "b01 usd positive" "real" (dsOnly (balance "12.50" null)) dsOk)
    (okc "b02 usd zero" "real" (dsOnly (balance "0.00" null)) dsOver)
    (okc "b03 both negative" "real" (dsOnly (balance "-1" "-2")) dsOver)
    (okc "b04 unparseable usd" "real" (dsOnly (balance "abc" null)) dsOk)
    (okc "b05 usd zero but cny positive" "real" (dsOnly (balance "0" "5")) dsOk)
    (okc "b06 both null" "real" (dsOnly (balance null null)) dsOk)
    (okc "b07 NaN is not exhausted" "real" (dsOnly (balance "NaN" null)) dsOk)
    (okc "b08 1e999 is not exhausted" "real" (dsOnly (balance "1e999" null)) dsOk)
    (okc "b09 numeric zero amount" "real" (dsOnly { kind = "balance"; usd = 0; cny = null; }) dsOver)

    # ---- SC3 (AUTO-04) ----
    (okc "c01 zai not configured -> skipped" "real" (reqC [ "anthropic" "deepseek" ] (a7 97)) (ds null "auto: anthropic over (7d 97% >= 95%); zai no credentials; deepseek ok"))
    (okc "c02 configured [] -> anthropic still usable" "real" (reqC [ ] { anthropic = windows [ (win "7d" 10) ]; }) anthOk)
    (okc "c03 all over -> last credentialed + notice" "real" (req { anthropic = windows [ (win "5h" 95) ]; zai = windows [ (win "7d" 99) ]; deepseek = balance "0" null; }) (ds (allOverWarn "deepseek") "auto: anthropic over (5h 95% >= 90%); zai over (7d 99% >= 95%); deepseek over (balance exhausted); none under threshold, using deepseek"))
    (okc "c04 all over, deepseek not configured -> zai" "real" (reqC [ "anthropic" "zai" ] { anthropic = windows [ (win "7d" 97) ]; zai = windows [ (win "7d" 98) ]; }) (zai (allOverWarn "zai") "auto: anthropic over (7d 97% >= 95%); zai over (7d 98% >= 95%); deepseek no credentials; none under threshold, using zai"))
    (okc "c05 nothing credentialed -> last chain entry, no warning" "real-nonative" (reqC [ ] { }) (ds null "auto: zai no credentials; deepseek no credentials; no credentialed provider, using deepseek"))
    (okc "c06 real-nonative with configured absent -> fail-open, zai ok" "real-nonative" { model = "auto"; provider = null; auto = { usage = { }; inherit now; }; } (zai null "auto: zai ok"))

    # ---- --provider P (D-13) ----
    (okc "p01 P under" "real" (reqP "zai" { zai = zUnder; }) (zai null "auto: zai ok"))
    (okc "p02 P over" "real" (reqP "zai" { zai = windows [ (win "7d" 97) ]; }) (zai (allOverWarn "zai") "auto: zai over (7d 97% >= 95%); none under threshold, using zai"))
    (errc "p03 unknown P -> 64" "real" (reqP "bogus" { }) 64 [ "bogus" "anthropic" ])
    (okc "p04 anthropic over restricted chain" "real" (reqP "anthropic" { anthropic = windows [ (win "7d" 97) ]; }) (anth (allOverWarn "anthropic") "auto: anthropic over (7d 97% >= 95%); none under threshold, using anthropic"))
    (okc "p05 P not configured" "real" ((reqP "zai" { }) // { auto = { usage = { }; inherit now; configured = [ ]; }; }) (zai null "auto: zai no credentials; no credentialed provider, using zai"))
    (okc "p06 P outside the table chain still honored" "real-custom" ((reqP "xiaomi" { }) // { auto = { usage = { }; inherit now; configured = allCred ++ [ "xiaomi" ]; }; }) (mk "xiaomi" "mimo-v2.6-pro" "default" false null "auto: xiaomi ok"))

    # ---- Custom / synthetic (D-18, D-22) ----
    (okc "t01 custom chain order and thresholds" "real-custom" (req { deepseek = balance "9" null; zai = windows [ (win "5h" 40) ]; }) dsOk)
    (okc "t02 custom: deepseek exhausted, zai 5h 40 under 50 -> zai" "real-custom" (req { deepseek = balance "0" null; zai = windows [ (win "5h" 40) ]; }) (zai null "auto: deepseek over (balance exhausted); zai ok"))
    (okc "t03 custom: zai 5h exactly 50 is over; 7d ignored" "real-custom" (req { deepseek = balance "0" null; zai = windows [ (win "5h" 50) (win "7d" 99) ]; }) (zai (allOverWarn "zai") "auto: deepseek over (balance exhausted); zai over (5h 50% >= 50%); none under threshold, using zai"))
    (okc "t04 synthetic default chain keeps only present ids" "synth-default" (req { }) anthOk)
    (okc "t05 synthetic alpha under -> alpha default tier" "synth-ab" (reqC [ "alpha" "beta" ] { }) (mk "alpha" "shared-model" "default" false null "auto: alpha ok"))
    (okc "t06 synthetic alpha over -> beta keeps [1m]" "synth-ab" (reqC [ "alpha" "beta" ] { alpha = windows [ (win "5h" 95) ]; }) (mk "beta" "shared-model[1m]" "default" false null "auto: alpha over (5h 95% >= 90%); beta ok"))
    (okc "t07 empty effective chain -> plain native + notice" "synth-empty" (req { }) (anth "shmulcode: auto: no usable provider in the chain — using plain claude" "auto: no usable provider in the chain"))
    (okc "t08 provider without default/opus tier -> model null" "synth-notier" (reqC [ "gamma" ] { }) (mk "gamma" null null false null "auto: gamma ok"))
    (okc "t09 newline in a table threshold key stays one line" "real-nlkey" (req { anthropic = windows [ (win "7d\nX" 99) ]; zai = zUnder; }) (zai null "auto: anthropic over (7d X 99% >= 95%); zai ok"))
    (okc "t10 non-auto request ignores request.auto" "real" { model = "glm-5.4"; provider = null; auto = { usage = { }; inherit now; configured = [ ]; }; } { v = 1; ok = true; provider = "zai"; model = "glm-5.4"; tier = null; native = false; warning = null; auto = false; reason = null; })
  ];
}
