{
  description = "Coqtail MCP server for Rocq/Coq proof-assistant sessions";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { nixpkgs, ... }:
    let
      forAllSystems =
        function:
        nixpkgs.lib.genAttrs nixpkgs.lib.systems.flakeExposed (
          system: function nixpkgs.legacyPackages.${system}
        );
      packageFor = pkgs: pkgs.callPackage ./package.nix { };
    in
    {
      overlays.default = final: prev: {
        coqtail-mcp = packageFor final;
      };

      packages = forAllSystems (
        pkgs:
        let
          coqtail-mcp = packageFor pkgs;
        in
        {
          inherit coqtail-mcp;
          default = coqtail-mcp;
        }
      );

      devShells = forAllSystems (
        pkgs:
        let
          rocqPackages = pkgs.rocqPackages_9_2;
        in
        {
          default = pkgs.mkShell {
            packages = [
              (pkgs.python3.withPackages (ps: [
                ps.hatchling
                ps.mcp_1
                ps.pytest
              ]))
              rocqPackages.coq
              rocqPackages.stdlib
            ];
          };
        }
      );
    };
}
