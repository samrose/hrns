# Node.js: .nvmrc, .node-version, .tool-versions, then `engines.node` in package.json.
#
# nixpkgs has one package for each Node.js major version (nodejs_22). The
# detector selects by major version. It fails if nixpkgs is older than the
# required version.
#
# Extension point: add analysis tools (for example `dependency-cruiser`) to
# `extras` below.
{
  root,
  pkgs,
  lib,
  tc,
  ...
}:
let
  tv = tc.toolVersions root;
  word = f: let t = tc.read root f; in if t == null then null else tc.firstWord t;
  pkgJson = tc.read root "package.json";
  engines = if pkgJson == null then null else ((builtins.fromJSON pkgJson).engines or { }).node or null;

  sel = tc.select {
    tool = "nodejs";
    sources = [
      (tc.pinFrom "nodejs" ".nvmrc" (word ".nvmrc"))
      (tc.pinFrom "nodejs" ".node-version" (word ".node-version"))
      (tc.pinFrom "nodejs" ".tool-versions" (tv.nodejs or tv.node or null))
      (tc.rangeFrom "package.json (engines.node)" engines)
    ];
    available = tc.availableFrom pkgs "nodejs_[0-9]+";
    granularity = 1;
  };

  extras = [ ];
in
{
  claims = [
    "nodejs"
    "node"
  ];
  packages = if sel == null then [ ] else [ sel.package ] ++ extras;
  tools = if sel == null then [ ] else [ (tc.toolEntry "nodejs" sel) ];
}
