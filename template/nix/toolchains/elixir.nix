# Elixir and Erlang/OTP: .tool-versions first, then mix.exs (`elixir:` range).
#
# An Elixir version such as "1.18.6-otp-27" also states the OTP major version.
# Elixir is taken from the package set of the selected Erlang, so that the two
# always fit together.
#
# Extension point: add analysis tools (for example a pinned `credo` escript)
# to `extras` below. Build them with `beamPkgs`, which uses the selected OTP.
{
  root,
  pkgs,
  lib,
  tc,
  ...
}:
let
  tv = tc.toolVersions root;
  mix = tc.read root "mix.exs";
  mixRange = if mix == null then null else tc.findLine ".*elixir:[[:space:]]*\"([^\"]+)\".*" mix;

  elixirRaw = tv.elixir or null;
  otpSuffix = if elixirRaw == null then null else builtins.match ".*-otp-([0-9]+)" elixirRaw;

  matched = elixirRaw != null || tv ? erlang || mix != null;

  erlangSources = [
    (tc.pinFrom "erlang" ".tool-versions (erlang line)" (tv.erlang or null))
    (if otpSuffix == null then null else tc.pinFrom "erlang" ".tool-versions (elixir line, -otp suffix)" (builtins.head otpSuffix))
  ];
  erlangSel = tc.select {
    tool = "erlang";
    sources = erlangSources;
    available = tc.availableFrom pkgs.beam.interpreters "erlang_[0-9]+";
    granularity = 1;
  };

  # No file states an Erlang version: use the Erlang that nixpkgs pairs with Elixir.
  erlangAttr = if erlangSel == null then "erlang" else "erlang_${tc.prefix 1 erlangSel.selected}";
  beamPkgs = pkgs.beam.packages.${erlangAttr};
  erlang = if erlangSel == null then beamPkgs.erlang else erlangSel.package;

  elixirSel = tc.select {
    tool = "elixir";
    sources = [
      (tc.pinFrom "elixir" ".tool-versions (elixir line)" elixirRaw)
      (if mixRange == null then null else tc.rangeFrom "mix.exs" (builtins.head mixRange))
    ];
    available = tc.availableFrom beamPkgs "elixir_1_[0-9]+";
    granularity = 2;
  };

  extras = [ ];
in
{
  claims = [
    "elixir"
    "erlang"
  ];
  packages = if !matched then [ ] else lib.optional (elixirSel != null) elixirSel.package ++ [ erlang ] ++ extras;
  tools =
    if !matched then
      [ ]
    else
      lib.optional (elixirSel != null) (tc.toolEntry "elixir" elixirSel)
      ++ [
        (
          if erlangSel != null then
            tc.toolEntry "erlang" erlangSel
          else
            {
              name = "erlang";
              required = "any";
              selected = erlang.version;
              source = "nixpkgs default";
              note = "no file states an Erlang version, so this is the nixpkgs default for Elixir";
            }
        )
      ];
}
