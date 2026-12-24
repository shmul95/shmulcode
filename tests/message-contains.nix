# Shared jq predicate for fixture `message_contains` assertions (SC8).
# The old form `select(... | contains(.))` compared a message with itself
# and could never fail. msg_has_all binds each needle first.
# jqDef holds no single quotes, so it can sit in bash single-quoted jq programs.
let
  jqDef = ''def msg_has_all($msg; $needles): [$needles[] | . as $n | select(($msg // "") | contains($n))] | length == ($needles | length);'';
in
{
  inherit jqDef;

  # Pins the predicate itself; no `fail` function on purpose (checks-auto.nix
  # runs inside a function).
  selfTest = ''
    jq -en '${jqDef} msg_has_all("abc"; ["zzz"]) | not' >/dev/null \
      || { echo "FAIL: SC8 self-test: absent needle accepted" >&2; exit 1; }
    jq -en '${jqDef} msg_has_all("abc"; ["b"])' >/dev/null \
      || { echo "FAIL: SC8 self-test: present needle rejected" >&2; exit 1; }
    jq -en '${jqDef} msg_has_all("abc"; ["b","zzz"]) | not' >/dev/null \
      || { echo "FAIL: SC8 self-test: partial match accepted" >&2; exit 1; }
    jq -en '${jqDef} (msg_has_all(null; ["x"]) | not) and msg_has_all(null; [])' >/dev/null \
      || { echo "FAIL: SC8 self-test: null message handling" >&2; exit 1; }
  '';
}
