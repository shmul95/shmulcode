# lib/providers.nix — collects providers/*.nix into one attrset.
#
# Dendritic: the directory IS the registry. Each file is a plain attrset (see
# providers/README.md). Defaults are filled here so consumers never test for
# missing fields.
{ lib }:
let
  dir = ../providers;
  files = lib.filterAttrs
    (n: t: t == "regular" && lib.hasSuffix ".nix" n)
    (builtins.readDir dir);
  normCat = e:
    if builtins.isString e
    then { id = lib.removeSuffix "[1m]" e; oneM = lib.hasSuffix "[1m]" e; }
    else { oneM = false; } // e;
  load = file:
    let
      p = import (dir + "/${file}");
      id = lib.removeSuffix ".nix" file;
    in {
      command = p.command or id;
      keyVar = p.keyVar or (p.authVar or "ANTHROPIC_API_KEY");
      globs = p.globs or [ ];
      native = p.native or null;
      catalog = map normCat (p.catalog or [ ]);
      description = p.description or "";
      baseUrl = p.baseUrl or null;
      authVar = p.authVar or "ANTHROPIC_API_KEY";
      models = { default = null; opus = null; sonnet = null; haiku = null; subagent = null; }
        // (p.models or { });
      settings = p.settings or { };
      usage = p.usage or null;
    };
in
lib.mapAttrs' (file: _: lib.nameValuePair (lib.removeSuffix ".nix" file) (load file)) files
