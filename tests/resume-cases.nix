# Fixtures (data) for the resume guard checks (RES-01..03).
# Ids are fixed v4-shaped uuids; no case holds a real session.
rec {
  u1 = "11111111-1111-4111-8111-111111111111";
  u2 = "22222222-2222-4222-8222-222222222222";

  # Ids used by the process check (dispatcher-resume).
  uDs = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
  uZai = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";
  uX = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee";
  uA = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  uB = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";

  # shmulcode_session_analyze: argv -> "mode|target|explicit|fork|noinject".
  analyze = [
    { argv = [ ]; want = "new|||0|0"; }
    { argv = [ "-p" "hi" ]; want = "new|||0|0"; }
    { argv = [ "-c" ]; want = "continue|||0|0"; }
    { argv = [ "--continue" ]; want = "continue|||0|0"; }
    { argv = [ "-r" u1 ]; want = "resume|${u1}||0|0"; }
    { argv = [ "--resume" u1 "-p" "x" ]; want = "resume|${u1}||0|0"; }
    { argv = [ "-r" ]; want = "resume|||0|0"; }
    { argv = [ "-r" "my-session-name" ]; want = "resume|||0|0"; }
    { argv = [ "-r" "-p" "x" ]; want = "resume|||0|0"; }
    { argv = [ "--resume=${u1}" ]; want = "resume|${u1}||0|0"; }
    { argv = [ "-c" "--fork-session" ]; want = "continue|||1|0"; }
    { argv = [ "--session-id" u2 ]; want = "new||${u2}|0|0"; }
    { argv = [ "--session-id=${u2}" ]; want = "new||${u2}|0|0"; }
    { argv = [ "--session-id" "not-a-uuid" ]; want = "new|||0|1"; }
    { argv = [ "-r" u1 "--fork-session" "--session-id" u2 ]; want = "resume|${u1}|${u2}|1|0"; }
    { argv = [ "--from-pr" "5" ]; want = "new|||0|1"; }
    { argv = [ "--teleport" ]; want = "new|||0|1"; }
    { argv = [ "--cloud" ]; want = "new|||0|1"; }
    { argv = [ "--bg" ]; want = "new|||0|1"; }
    { argv = [ "--background" ]; want = "new|||0|1"; }
    { argv = [ "-w" ]; want = "new|||0|1"; }
    { argv = [ "--worktree" "feature" ]; want = "new|||0|1"; }
    { argv = [ "--remote-control" ]; want = "new|||0|1"; }
    { argv = [ "-p" "hi" "--" "-c" "--session-id" u2 ]; want = "new|||0|0"; }
    { argv = [ "--" "-r" u1 ]; want = "new|||0|0"; }
    # WR-01: bundled/attached short flags and option arity (args.sh inventory).
    { argv = [ "-cp" "hi" ]; want = "continue|||0|0"; }
    { argv = [ "-pc" ]; want = "continue|||0|0"; }
    { argv = [ "-r${u1}" ]; want = "resume|${u1}||0|0"; }
    { argv = [ "-cr" u1 ]; want = "resume|${u1}||0|0"; }
    { argv = [ "-wfeat" ]; want = "new|||0|1"; }
    { argv = [ "-x" ]; want = "new|||0|1"; }
    { argv = [ "-cx" ]; want = "continue|||0|1"; }
    { argv = [ "--append-system-prompt" "-c" ]; want = "new|||0|0"; }
    { argv = [ "-n" "-c" ]; want = "new|||0|0"; }
    { argv = [ "--debug" "api" "-c" ]; want = "continue|||0|0"; }
    { argv = [ "--add-dir" "a" "b" "-c" ]; want = "continue|||0|0"; }
  ];

  # cwd -> slug (every non-[A-Za-z0-9] char becomes "-").
  slugs = [
    { cwd = "/tmp/a b_c.d"; slug = "-tmp-a-b-c-d"; }
    { cwd = "/"; slug = "-"; }
    { cwd = "/home/u/Repos/x-y"; slug = "-home-u-Repos-x-y"; }
  ];
}
