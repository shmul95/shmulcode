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
# (Phase 19). "auto" passes through unresolved; Phase 17 extends the ladder.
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
#       --argjson request '{"model":<string|null>,"provider":<string|null>}'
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
    { v: 1, ok: true, provider: $prov, model: "auto", tier: null,
      native: ($prov == $nat.provider), warning: null, auto: true, reason: null }
  elif $prov == $nat.provider then
    if $model == null then ok($prov; null; null; true; null)
    elif $isAlias then ok($prov; $model; $slot; true; null)
    elif $isClaudeId then ok($prov; $model; null; true; null)
    else ok($prov; $model; null; true;
            "shmulcode: model '\($model | oneline)' is not a known \($prov | oneline) model — passing it through unverified")
    end
  elif $prov != null then
    if $model == null then
      $tab.providers[$prov].tiers as $t
      | if $t.default != null then
          ok($prov; $t.default.id + (if $t.default.oneM then "[1m]" else "" end); "default"; false; null)
        elif $t.opus != null then
          ok($prov; $t.opus.id + (if $t.opus.oneM then "[1m]" else "" end); "opus"; false; null)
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
