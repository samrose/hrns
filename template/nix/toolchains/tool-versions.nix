# Generic `.tool-versions` (asdf and mise format).
#
# Handles each name that no other detector claims and that nixpkgs has.
# A name that nixpkgs does not have is reported as "not managed" in the shell
# banner. It is not an error, because nixpkgs cannot supply it.
#
# `known` maps a tool name to the nixpkgs packages for it. A name that is not
# in `known` is looked up directly as `pkgs.<name>`.
{
  root,
  pkgs,
  lib,
  tc,
  claimed,
  ...
}:
let
  tv = tc.toolVersions root;

  # set + regex: one nixpkgs attribute for each version line.
  # attr:        nixpkgs has only one version of this tool.
  known = {
    java = {
      regex = "jdk[0-9]+";
      granularity = 1;
    };
    ruby = {
      regex = "ruby_[0-9]+_[0-9]+";
      granularity = 2;
    };
    zig = {
      regex = "zig_0_[0-9]+";
      granularity = 2;
    };
    postgres = {
      regex = "postgresql_[0-9]+";
      granularity = 1;
    };
    lua = {
      regex = "lua5_[0-9]+";
      granularity = 2;
    };
    php = {
      regex = "php8[0-9]";
      granularity = 2;
    };
    helm.attr = "kubernetes-helm";
    kubectl.attr = "kubectl";
    opentofu.attr = "opentofu";
    deno.attr = "deno";
    bun.attr = "bun";
    just.attr = "just";
    gleam.attr = "gleam";
  };

  names = lib.filter (n: !(lib.elem n claimed)) (builtins.attrNames tv);

  availableFor =
    name:
    let
      k = known.${name} or { attr = name; };
    in
    if k ? regex then tc.availableFrom pkgs k.regex else tc.availableFrom pkgs ("(" + lib.escapeRegex k.attr + ")");

  # asdf java versions have a distribution prefix: "temurin-21.0.2+13.0.LTS".
  rawVersion = name: if name == "java" then lib.last (lib.splitString "-" (builtins.head (lib.splitString "+" tv.${name}))) else tv.${name};

  managed = lib.filter (n: availableFor n != [ ]) names;

  selections = map (
    name:
    {
      inherit name;
      sel = tc.select {
        tool = name;
        sources = [ (tc.pinFrom name ".tool-versions" (rawVersion name)) ];
        available = availableFor name;
        granularity = (known.${name} or { }).granularity or 2;
      };
    }
  ) managed;
in
{
  claims = [ ];
  packages = map (s: s.sel.package) selections;
  tools = map (s: tc.toolEntry s.name s.sel) selections;
  unmanaged = map (n: {
    name = n;
    version = tv.${n};
  }) (lib.filter (n: !(lib.elem n managed)) names);
}
