{
  lib,
  python3Packages,
}:

let
  pyproject = lib.importTOML ./pyproject.toml;
in
python3Packages.buildPythonApplication {
  pname = pyproject.project.name;
  version = pyproject.project.version;
  pyproject = true;

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./LICENSE
      ./README.md
      ./examples/demo.v
      ./pyproject.toml
      ./src
      ./tests
    ];
  };

  # The wheel already includes coqtail_lib via the package root.
  postPatch = ''
    substituteInPlace pyproject.toml \
      --replace-fail '[tool.hatch.build.targets.wheel.force-include]' "" \
      --replace-fail '"src/coqtail_mcp/coqtail_lib" = "coqtail_mcp/coqtail_lib"' ""
  '';

  build-system = [ python3Packages.hatchling ];
  dependencies = [ (python3Packages.mcp_1 or python3Packages.mcp) ];
  nativeCheckInputs = [ python3Packages.pytestCheckHook ];
  pythonImportsCheck = [
    "coqtail_mcp"
    "coqtail_mcp.server"
  ];

  meta = {
    description = "MCP server for Rocq/Coq proof-assistant sessions using Coqtail";
    homepage = "https://github.com/park-sunho/Coqtail-mcp";
    license = lib.licenses.mit;
    mainProgram = "coqtail-mcp";
    platforms = lib.platforms.unix;
  };
}
