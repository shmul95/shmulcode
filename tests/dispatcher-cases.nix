# Fixtures (data) for checks.dispatcher-passthrough (CORE-01, D-02, D-34).
# Each passthrough case is run directly against the recording stub and through
# the dispatcher under every env variant; argv, environment, stdin and exit code
# must be byte-identical and the dispatcher's stderr empty.
{
  passthrough = [
    { name = "none"; argv = [ ]; stdin = ""; rc = 0; }
    { name = "hello-world"; argv = [ "hello" "world" ]; stdin = ""; rc = 0; }
    { name = "print"; argv = [ "-p" "summarize this" ]; stdin = ""; rc = 0; }
    { name = "model-opus"; argv = [ "--model" "opus" ]; stdin = ""; rc = 0; }
    { name = "model-claude-prefix"; argv = [ "--model" "claude-x-1" ]; stdin = ""; rc = 0; }
    { name = "model-eq-1m"; argv = [ "--model=sonnet[1m]" "-p" "x" ]; stdin = ""; rc = 0; }
    { name = "mcp-list"; argv = [ "mcp" "list" ]; stdin = ""; rc = 0; }
    { name = "mcp-add-model"; argv = [ "--verbose" "mcp" "add" "x" "--" "cmd" "--model" "y" ]; stdin = ""; rc = 0; }
    { name = "dashdash"; argv = [ "--" ]; stdin = ""; rc = 0; }
    { name = "dashdash-model"; argv = [ "--" "--model" "foo" ]; stdin = ""; rc = 0; }
    { name = "odd-tokens"; argv = [ "" " " "--modelx" "$HOME" "*" "a b" ]; stdin = ""; rc = 0; }
    { name = "stdin"; argv = [ "-p" ]; stdin = "payload-line\nsecond"; rc = 0; }
    { name = "rc3"; argv = [ "hello" ]; stdin = ""; rc = 3; }
  ];

  # Resolver/usage errors: exit code, exactly one stderr line, nothing exec'd.
  errors = [
    { name = "model-no-value"; argv = [ "--model" ]; code = 64; }
    { name = "provider-unknown"; argv = [ "--provider" "nope" ]; code = 64; }
    { name = "model-unknown"; argv = [ "--model" "nosuchmodel" ]; code = 65; }
  ];
}
