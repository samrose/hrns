# Python: .python-version, .tool-versions, then `requires-python` in pyproject.toml.
#
# The shell gets the interpreter only. The project's own tool (uv, poetry, pip)
# installs the libraries.
#
# Extension point: add analysis tools (for example `import-linter`) to
# `extras` below. Build them with `sel.package.pkgs`, the selected interpreter.
{
  root,
  pkgs,
  lib,
  tc,
  ...
}:
let
  tv = tc.toolVersions root;
  pv = tc.read root ".python-version";
  pyproject = tc.read root "pyproject.toml";
  toml = if pyproject == null then { } else builtins.fromTOML pyproject;
  requires = (toml.project or { }).requires-python or ((((toml.tool or { }).poetry or { }).dependencies or { }).python or null);

  sel = tc.select {
    tool = "python";
    sources = [
      (tc.pinFrom "python" ".python-version" (if pv == null then null else tc.firstWord pv))
      (tc.pinFrom "python" ".tool-versions" (tv.python or null))
      (tc.rangeFrom "pyproject.toml (requires-python)" requires)
    ];
    available = tc.availableFrom pkgs "python3[0-9]+";
    granularity = 2;
  };

  extras = [ ];
in
{
  claims = [ "python" ];
  packages = if sel == null then [ ] else [ sel.package ] ++ extras;
  tools = if sel == null then [ ] else [ (tc.toolEntry "python" sel) ];
}
