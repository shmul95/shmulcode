# dispatch/resolve.jq — the pure model/provider resolver (Phase 16).
#
# CONTRACT (record schema v1 — shared by Phase 18 `shmulcode resolve --json`
# and the Phase 19 dispatcher; do not change one without the other):
#   ok:  {"v":1,"ok":true,"provider":<id|null>,"model":<id|null>,
#         "tier":<slot|null>,"native":<bool>,"warning":<line|null>,"auto":<bool>,
#         "reason":<line|null>}   (reason: null unless auto; one line, no secrets/paths)
#   err: {"v":1,"ok":false,"code":64|65|66,"message":"<exactly one actionable line>"}
# Frozen codes (docs/EXIT-CODES.md): 64 usage, 65 unknown model, 66 ambiguous
# model. The resolver NEVER emits 78 — credentials stay in the launcher engine
# (Phase 19). "--model auto" is a real decision (Phase 17): walk the chain
# (table.auto.chain, or [P] under --provider P), skip providers without
# credentials, pick the first under its thresholds; all over -> the last
# credentialed one + a warning line; none credentialed -> the last chain entry.
# Auto inputs ride in request.auto =
#   {usage:<normalized cache object>, now:<epoch seconds>,
#    configured:[<provider ids with credentials>]}
# (all optional; absent = fail-open, everything under threshold and configured).
#
# WR-02 fix (record change, schema v1 unchanged): --provider is validated
# BEFORE the auto branch (unknown provider -> 64 even with --model auto), and
# the auto marker record carries the explicit --provider id (provider: <id>,
# native set accordingly) so the Phase 17 auto chain can honor it. The first
# cut emitted provider: null for every auto marker, erasing the request.
#
# Invocation — the ONLY inputs (pure means pure: no env, no $ENV, no input,
# no inputs, no debug, no filesystem beyond this file argument, no processes):
#   jq -n -c -f resolve.jq --slurpfile table provider-table.json \
#       --argjson request '{"model":<string|null>,"provider":<string|null>,"auto":<object|absent>}'
#
# Table input: lib/provider-table.nix output, shape version 2.

# ---- native semantics: exact jq mirror of lib/collisions.nix ----
def stripOneM: sub("\\[1m\\]$"; "");

# WR-03: argv tokens may carry CR/LF; every request value interpolated into a
# message or warning is flattened so the frozen "exactly one stderr line"
# contract holds for hostile input too. Record fields (model/provider) keep
# the value as typed — only the human-readable lines are sanitized.
def oneline: gsub("[\\r\\n]+"; " ");

# Escape every regex metacharacter (mirror of lib.escapeRegex usage), then
# turn a glob into an ANCHORED matcher (mirror of collisions.globToRegex +
# builtins.match). "glm-*" matches "glm-9.9" but not "GLM-5.4".
def esc: split("")
  | map(if test("[\\\\^$.|?*+()\\[\\]{}]") then "\\" + . else . end)
  | join("");
def globToRegex: split("*") | map(esc) | join(".*");
def globHit($globs; $id):
  ($id | stripOneM) as $b
  | [ $globs[]? as $g | select($b | test("^(?:" + ($g | globToRegex) + ")$")) ]
  | length > 0;

def okr($p; $m; $tier; $nat; $warn; $reason):
  { v: 1, ok: true, provider: $p, model: $m, tier: $tier,
    native: $nat, warning: $warn, auto: false, reason: $reason };
def ok($p; $m; $tier; $nat; $warn): okr($p; $m; $tier; $nat; $warn; null);
def err($c; $msg): { v: 1, ok: false, code: $c, message: $msg };

# ---- Phase 17: auto choice (pure; total over any JSON the cache can hold) ----
# Inputs ride in request.auto = { usage, now, configured } (D-02); chain and
# thresholds come from table.auto with built-in fallbacks (D-03). No max age
# (D-08): an old reading is still a valid lower bound until resets_at.
# Exception (review WR-01): a window with NO usable resets_at would stay over
# forever, so it counts as 0 once the entry's fetched_at is older than the
# window's own length (a full window has elapsed since the reading).
def autoChain: ["anthropic", "zai", "deepseek"];
def autoThresholds: { "5h": 90, "7d": 95 };
def windowSecs: { "5h": 18000, "7d": 604800 };

# Finite number or null (D-24).
def finite: if type == "number" and (isnan | not) and (isinfinite | not) then . else null end;
def amount: if type == "string" then ((try tonumber catch null) | finite)
            else finite end;
def pct: if type == "number" then finite else null end;
def stamp: if type == "number" then finite
           elif type == "string" then (try fromdateiso8601 catch null)
           else null end;

# verdict($entry; $thresholds; $at) -> { over: bool, why: string|null }  (D-07)
def verdict($e; $th; $at):
  if ($e | type) != "object" then { over: false, why: null }
  elif $e.kind == "windows" then
    ($e.fetched_at | stamp) as $f
    | ( (if ($e.windows | type) == "array" then $e.windows else [] end)
      | map(select(type == "object" and (.name | type) == "string"))
      | map( . as $w
             | ($th[$w.name]? | amount) as $t
             | ($w.pct | pct) as $p
             | select($t != null and $p != null)
             | (($w.resets_at | stamp) as $r
                | (if $r != null and $at != null and $r <= $at then 0 else $p end)
                | if $r == null and $f != null and $at != null
                     and (windowSecs[$w.name] // null) != null
                     and ($at - $f) > windowSecs[$w.name]
                  then 0 else . end) as $eff
             | select($eff >= $t)
             | "\($w.name | oneline) \($eff | floor)% >= \($t | floor)%" )
    ) as $over
    | if ($over | length) > 0 then { over: true, why: $over[0] } else { over: false, why: null } end
  elif $e.kind == "balance" then
    ([$e.usd, $e.cny] | map(amount | select(. != null))) as $v
    | if ($v | length) > 0 and ($v | all(. <= 0))
      then { over: true, why: "balance exhausted" } else { over: false, why: null } end
  else { over: false, why: null } end;

# MODEL-05 default pick, shared by rule 5 and auto (D-12): the default tier,
# else opus; null when the provider has neither.
def defaultPick($tab; $p):
  ($tab.providers[$p].tiers // {}) as $t
  | if ($t.default // null) != null then
      { model: ($t.default.id + (if $t.default.oneM then "[1m]" else "" end)), tier: "default" }
    elif ($t.opus // null) != null then
      { model: ($t.opus.id + (if $t.opus.oneM then "[1m]" else "" end)), tier: "opus" }
    else null end;

# The chosen provider's record (D-12): native -> plain claude (model null,
# native true); else its default/opus tier; neither tier -> model null, tier
# null (D-26: auto never fails).
def autoRecord($tab; $id; $warn; $reason):
  (if $id == $tab.native.provider then
     okr($id; null; null; true; $warn; $reason)
   else
     (defaultPick($tab; $id)) as $d
     | if $d == null then okr($id; null; null; false; $warn; $reason)
       else okr($id; $d.model; $d.tier; false; $warn; $reason) end
   end) | .auto = true;

def autoLine($w): "auto: " + ($w | map("\(.id) \(.txt)") | join("; "));

def autoChoose($tab; $prov; $req):
  ($req | if type == "object" then . else {} end) as $a
  | ($a.usage | if type == "object" then . else {} end) as $usage
  | ($a.now | finite) as $at
  | ($a.configured | if type == "array" then map(select(type == "string")) else null end) as $conf
  | ($tab.auto | if type == "object" then . else {} end) as $cfg
  | ($cfg.thresholds | if type == "object" then . else autoThresholds end) as $th
  | ( (if $prov != null then [$prov]
       else ($cfg.chain | if type == "array" then . else autoChain end) end)
      | map(select(type == "string") | . as $i | select($tab.providers | has($i))) ) as $chain
  | if ($chain | length) == 0 then
      # D-25: nothing usable in the chain -> plain native with a notice.
      okr($tab.native.provider; null; null; true;
          "shmulcode: auto: no usable provider in the chain — using plain claude";
          "auto: no usable provider in the chain") | .auto = true
    else
      ( $chain | map( . as $id
          | if $id != $tab.native.provider and $conf != null and ($conf | index($id)) == null
            then { id: $id, st: "skip", txt: "no credentials" }
            else verdict($usage[$id]; $th; $at) as $v
                 | if $v.over then { id: $id, st: "over", txt: "over (\($v.why))" }
                   else { id: $id, st: "ok", txt: "ok" } end
            end ) ) as $walk
      | ($walk | map(.st == "ok") | index(true)) as $win
      | ($walk | map(select(.st != "skip"))) as $cred
      | if $win != null then
          autoRecord($tab; $walk[$win].id; null; autoLine($walk[0:$win + 1]) | oneline)
        elif ($cred | length) > 0 then
          # D-10: every credentialed provider is over -> the last one + notice.
          ($cred | last | .id) as $last
          | autoRecord($tab; $last;
              "shmulcode: auto: every provider in the chain is over its threshold — using \($last | oneline)";
              (autoLine($walk) + "; none under threshold, using \($last)") | oneline)
        else
          # D-11: nobody credentialed -> last chain entry; the launcher engine
          # fails with its precise exit 78 (the resolver never emits 78, never 66).
          ($walk | last | .id) as $last
          | autoRecord($tab; $last; null;
              (autoLine($walk) + "; no credentialed provider, using \($last)") | oneline)
        end
    end;

$table[0] as $tab
| ($request.model // null) as $model
| ($request.provider // null) as $prov
| $tab.native as $nat
| ($tab.providers | to_entries | map(.key) | sort) as $known
| ($model != null and (($model | stripOneM) as $b | ($nat.aliases | index($b)) != null)) as $isAlias
# IN-06: a native id needs at least one char after the prefix — a bare
# "claude-" is not a model id. (lib/collisions.nix stays conservative and
# still rejects any foreign id starting with the prefix.)
| ($model != null and (($model | stripOneM)
    | startswith($nat.prefix) and length > ($nat.prefix | length))) as $isClaudeId
| (if $model == null then null
   else (["default","opus","sonnet","haiku"] | map(select(. == ($model | stripOneM))) | .[0])
   end) as $slot
| (if $model == null then []
   else [ $tab.providers | to_entries[]
        | select(((.value.catalog // []) | map(.id) | index($model | stripOneM)) != null)
        | .key ]
   end) as $catHits
| (if $model == null then []
   else [ $tab.providers | to_entries[]
        | select(globHit(.value.globs // []; $model))
        | .key ]
   end) as $globHits
| (($catHits + $globHits) | unique | sort) as $hits
| if $model == null and $prov == null then
    ok(null; null; null; false; null)
  elif $prov != null and ($known | index($prov)) == null then
    err(64; "shmulcode: unknown provider '\($prov | oneline)' — known providers: \($known | join(", "))")
  elif $model == "auto" then
    autoChoose($tab; $prov; ($request.auto // null))
  elif $prov == $nat.provider then
    if $model == null then ok($prov; null; null; true; null)
    elif $isAlias then ok($prov; $model; $slot; true; null)
    elif $isClaudeId then ok($prov; $model; null; true; null)
    else ok($prov; $model; null; true;
            "shmulcode: model '\($model | oneline)' is not a known \($prov | oneline) model — passing it through unverified")
    end
  elif $prov != null then
    if $model == null then
      defaultPick($tab; $prov) as $d
      | if $d != null then ok($prov; $d.model; $d.tier; false; null)
        else
          err(64; "shmulcode: provider '\($prov | oneline)' has neither a default nor an opus model configured")
        end
    elif $isAlias then
      $tab.providers[$prov].tiers as $t
      | ($model | stripOneM) as $a
      | if $slot != null and $t[$a] != null then
          ok($prov; $model; $a; false; null)
        else
          err(64; "shmulcode: provider '\($prov | oneline)' has no '\($a | oneline)' tier configured")
        end
    elif $isClaudeId then
      ok($prov; $model; null; false;
         "shmulcode: '\($model | oneline)' is not a \($prov | oneline) model — passing it through unverified")
    elif ($hits | index($prov)) != null then
      ok($prov; $model; null; false; null)
    else
      ok($prov; $model; null; false;
         "shmulcode: model '\($model | oneline)' is not in the \($prov | oneline) catalog — passing it through unverified")
    end
  elif $isAlias or $isClaudeId then
    ok($nat.provider; $model; $slot; true; null)
  elif ($hits | length) == 1 then
    ok($hits[0]; $model; null; false; null)
  elif ($hits | length) >= 2 then
    err(66; "shmulcode: ambiguous model '\($model | oneline)': offered by providers: \($hits | join(", ")) — pick one with --provider <id>")
  else
    err(65; "shmulcode: unknown model '\($model | oneline)' — no provider offers it and no --provider was given")
  end
