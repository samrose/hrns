# Shared functions for the toolchain detectors.
#
# A detector reads version files from the project root and selects a package.
# All functions here are pure: they read only paths below `root`.
{ lib }:
let
  inherit (builtins)
    match
    elemAt
    head
    filter
    length
    compareVersions
    pathExists
    readFile
    isList
    split
    ;
in
rec {
  # ---- Files ---------------------------------------------------------------

  # Text of `root/rel`, or null if the file is not there.
  # A flake sees only git-tracked files, so an untracked file gives null.
  read = root: rel: let p = root + "/${rel}"; in if pathExists p then readFile p else null;

  exists = root: rel: pathExists (root + "/${rel}");

  lines = text: map lib.trim (lib.splitString "\n" text);

  # First line that matches the regular expression `re`. Gives the match groups, or null.
  findLine = re: text: lib.findFirst (m: m != null) null (map (match re) (lines text));

  # First line that is not empty and not a comment.
  firstWord =
    text:
    let
      ls = filter (l: l != "" && !(lib.hasPrefix "#" l)) (lines text);
    in
    if ls == [ ] then "" else head (lib.splitString " " (head ls));

  # `.tool-versions` (asdf and mise format): "name version [more versions]".
  # Gives { name = "first version"; }.
  toolVersions =
    root:
    let
      text = read root ".tool-versions";
      words = l: filter (w: w != "") (lib.splitString " " (lib.replaceStrings [ "\t" ] [ " " ] (head (lib.splitString "#" l))));
      entry = l: let w = words l; in if length w >= 2 then [ (lib.nameValuePair (head w) (elemAt w 1)) ] else [ ];
    in
    if text == null then { } else lib.listToAttrs (lib.concatMap entry (lines text));

  # ---- Versions ------------------------------------------------------------

  # The dotted numbers at the start of a version string, or null.
  # "v1.18.6-otp-27" gives "1.18.6". "lts/iron" gives null.
  numeric =
    s:
    let
      m = match "v?([0-9]+(\\.[0-9]+)*)([^0-9.].*)?" (lib.trim s);
    in
    if m == null then null else head m;

  isNumeric = s: match "[0-9]+(\\.[0-9]+)*" s != null;

  comps = v: map lib.toIntBase10 (lib.splitString "." v);

  prefix = n: v: lib.concatStringsSep "." (lib.take n (lib.splitString "." v));

  # True if the two versions are equal in all the components that both have.
  # "22" and "22.11.0" agree. "22" and "24.1" do not.
  compatible =
    a: b:
    let
      ca = comps a;
      cb = comps b;
      n = lib.min (length ca) (length cb);
    in
    lib.take n ca == lib.take n cb;

  # ---- Ranges --------------------------------------------------------------
  # One small parser for the range syntax of npm (engines), PEP 440
  # (requires-python), Mix (elixir:) and Cargo (rust-version).

  # Gives a list of alternatives. Each alternative is a list of { op; ver; }.
  parseRange =
    text:
    let
      norm = lib.replaceStrings [ " or " " and " "," ] [ "||" " " " " ] text;
      stripWild = v: head (match "([0-9]+(\\.[0-9]+)*).*" v);
      comparators =
        alt:
        map
          (m: {
            op = if elemAt m 0 == null then "=" else elemAt m 0;
            ver = stripWild (elemAt m 1);
          })
          (filter isList (split "(>=|<=|~>|~=|==|!=|\\^|~|>|<|=)?[[:space:]]*v?([0-9]+(\\.([0-9]+|[xX*]))*)" alt));
    in
    filter (a: a != [ ]) (map comparators (lib.splitString "||" norm));

  satisfies1 =
    v:
    { op, ver }:
    let
      c = compareVersions v ver;
      n = comps ver;
      below = l: compareVersions v (lib.concatMapStringsSep "." toString (lib.init l ++ [ (lib.last l + 1) ])) < 0;
    in
    if op == ">=" then
      c >= 0
    else if op == ">" then
      c > 0
    else if op == "<" then
      c < 0
    else if op == "<=" then
      c <= 0 || compatible v ver
    else if op == "!=" then
      !(compatible v ver)
    else if op == "~>" || op == "~=" then
      c >= 0 && (length n < 2 || below (lib.init n))
    else if op == "^" then
      c >= 0 && below (if head n > 0 || length n < 2 then [ (head n) ] else lib.take 2 n)
    else if op == "~" then
      c >= 0 && below (lib.take 2 n)
    else
      compatible v ver;

  satisfies = v: text: let alts = parseRange text; in alts == [ ] || lib.any (alt: lib.all (satisfies1 v) alt) alts;

  # ---- Available packages ----------------------------------------------------

  # All attributes of `set` whose name matches `regex` and that are packages
  # with a plain numeric version. Removed attributes (they throw) and
  # pre-releases are not included.
  availableFrom =
    set: regex:
    lib.concatMap (
      n:
      if match regex n == null then
        [ ]
      else
        let
          r = builtins.tryEval (
            let
              p = set.${n};
            in
            if lib.isDerivation p && isNumeric p.version then p else null
          );
        in
        if r.success && r.value != null then
          [
            {
              attr = n;
              version = r.value.version;
              package = r.value;
            }
          ]
        else
          [ ]
    ) (builtins.attrNames set);

  # ---- Errors ----------------------------------------------------------------

  sortVersions = vs: lib.sort (a: b: compareVersions a b < 0) (lib.unique vs);

  fail =
    {
      tool,
      headline,
      file,
      required,
      available,
      update,
    }:
    let
      vs = sortVersions (map (a: a.version) available);
      shown = if length vs > 12 then lib.take 3 vs ++ [ "..." ] ++ lib.sublist (length vs - 8) 8 vs else vs;
      req = numeric required;
      newer = vs != [ ] && req != null && compareVersions req (lib.last vs) > 0 && !(compatible req (lib.last vs));
      older = vs != [ ] && req != null && compareVersions req (head vs) < 0 && !(compatible req (head vs));
      correction =
        if older then
          "this ${update} revision does not have a version that old. Increase the version in ${file}, or pin the `${update}` flake input to an older revision."
        else if newer || vs == [ ] then
          "run `nix flake update ${update}`, commit flake.lock, and enter the shell again."
        else
          "run `nix flake update ${update}`. If the version is still not available, change the version in ${file} to an available version."
        ;
    in
    throw ''

      toolchain error (${tool}): ${headline}
        file:       ${file}
        required:   ${required}
        available:  ${if vs == [ ] then "(none)" else lib.concatStringsSep ", " shown} (from the pinned ${update})
        correction: ${correction}
    '';

  conflict =
    {
      tool,
      a,
      b,
    }:
    throw ''

      toolchain error (${tool}): two version files disagree.
        file 1:     ${a.file} requires ${a.value}
        file 2:     ${b.file} requires ${b.value}
        correction: make the two files agree. The shell does not select one of them for you.
    '';

  # ---- Selection -------------------------------------------------------------

  # Select one package for one tool.
  #
  # sources:     list of { file; kind; value; }. Null entries are ignored.
  #              kind "pin":   value is a version ("1.26", "1.26.3").
  #              kind "range": value is a range (">=3.11", "~> 1.15").
  # available:   list of { version; package; } (see availableFrom).
  # granularity: the number of version components that identify one package
  #              line in `available` (Go 2: "1.26". Node.js 1: "22").
  # exact:       false: the package line must agree, and the available version
  #                     must not be older than the pin.
  #              true:  the available version must agree with every component
  #                     of the pin (used where all patch versions are available).
  # update:      the flake input that supplies `available`.
  #
  # Result: { package; required; selected; source; }
  select =
    {
      tool,
      sources,
      available,
      granularity,
      exact ? false,
      update ? "nixpkgs",
    }:
    let
      srcs = filter (s: s != null) sources;
      pins = filter (s: s.kind == "pin") srcs;
      ranges = filter (s: s.kind == "range") srcs;
      asc = lib.sort (a: b: compareVersions a.version b.version < 0) available;

      # 1. Pins must agree with each other.
      pinConflicts = lib.concatMap (a: lib.concatMap (b: if a.file < b.file && !(compatible a.value b.value) then [ { inherit a b; } ] else [ ]) pins) pins;

      # 2. The most specific pin is the requirement.
      pin = lib.foldl' (best: s: if length (comps s.value) > length (comps best.value) then s else best) (head pins) pins;

      failWith = headline: src: fail {
        inherit tool headline update available;
        inherit (src) file;
        required = src.value;
      };

      fromPin =
        let
          tooShort = length (comps pin.value) < granularity;
          line = filter (a: if exact then compatible a.version pin.value else prefix granularity a.version == prefix granularity pin.value) asc;
          found = lib.last line;
          badRange = lib.findFirst (r: !(satisfies found.version r.value)) null ranges;
        in
        if tooShort then
          throw ''

            toolchain error (${tool}): the version is not specific enough.
              file:       ${pin.file}
              required:   ${pin.value}
              correction: write at least ${toString granularity} version components in ${pin.file} (for example ${if asc == [ ] then "1.2" else prefix granularity (lib.last asc).version}).
          ''
        else if line == [ ] then
          failWith "${pin.file} requires ${tool} ${pin.value}, but the pinned ${update} does not have ${tool} ${if exact then pin.value else prefix granularity pin.value}." pin
        else if compareVersions found.version pin.value < 0 then
          failWith "${pin.file} requires ${tool} ${pin.value}, but the pinned ${update} has the older version ${found.version}." pin
        else if badRange != null then
          conflict {
            inherit tool;
            a = pin;
            b = badRange;
          }
        else
          {
            inherit (found) package;
            required = pin.value;
            selected = found.version;
            source = pin.file;
          };

      # 3. Only ranges: the oldest available version that all ranges accept.
      fromRanges =
        let
          ok = filter (a: lib.all (r: satisfies a.version r.value) ranges) asc;
          found = head ok;
          each = map (r: filter (a: satisfies a.version r.value) asc) ranges;
          r0 = head ranges;
          r1 = elemAt ranges 1;
        in
        if ok != [ ] then
          {
            inherit (found) package;
            required = lib.concatMapStringsSep " and " (r: r.value) ranges;
            selected = found.version;
            source = lib.concatMapStringsSep ", " (r: r.file) ranges;
          }
        else if length ranges > 1 && lib.all (l: l != [ ]) each then
          conflict {
            inherit tool;
            a = r0;
            b = r1;
          }
        else
          failWith "${r0.file} requires ${tool} ${r0.value}, but the pinned ${update} has no version in that range." (lib.findFirst (r: filter (a: satisfies a.version r.value) asc == [ ]) r0 ranges);
    in
    if srcs == [ ] then
      null
    else if pinConflicts != [ ] then
      conflict {
        inherit tool;
        inherit (head pinConflicts) a b;
      }
    else if pins != [ ] then
      fromPin
    else
      fromRanges;

  # Make a source entry. Gives null if `value` is null.
  pinFrom =
    tool: file: raw:
    if raw == null then
      null
    else
      let
        v = numeric raw;
      in
      if v == null then
        throw ''

          toolchain error (${tool}): cannot read a version number.
            file:       ${file}
            required:   ${raw}
            correction: write a version number in ${file} (aliases such as "latest", "system" or "lts/*" cannot be resolved without a download).
        ''
      else
        {
          inherit file;
          kind = "pin";
          value = v;
        };

  rangeFrom =
    file: raw:
    if raw == null then
      null
    else
      {
        inherit file;
        kind = "range";
        value = raw;
      };

  # Result of a detector that found nothing.
  none = {
    packages = [ ];
    tools = [ ];
  };

  toolEntry = name: sel: {
    inherit name;
    inherit (sel) required selected source;
  };
}
