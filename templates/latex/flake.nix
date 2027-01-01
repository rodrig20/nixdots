# LaTeX project flake with texlive, latexmk, latexindent, chktex, lsp
{
  description = "LaTeX project flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs, ... }@inputs:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = f: builtins.listToAttrs (builtins.map (system: {
        name = system;
        value = f system;
      }) systems);
      pkgsFor = system: nixpkgs.legacyPackages.${system};
    in
    {
      devShells = forAllSystems (system:
        let
          pkgs = pkgsFor system;
          # Full texlive or minimal scheme
          texlive = pkgs.texlive.combine {
            inherit (pkgs.texlive) scheme-full;
            # Or use scheme-medium for smaller install:
            # inherit (pkgs.texlive) scheme-medium;
          };
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              texlive
              # Build tool
              latexmk
              # Formatter
              latexindent
              # Linter
              chktex
              # Language server (texlab)
              texlab
              # Optional: bibliography tools
              biber
              # Optional: PDF viewer
              # okular
              # zathura
              # Optional: spell checking
              aspell
              aspellDicts.en
              aspellDicts.pt
              # Optional: git diff for latex
              git-latexdiff
            ];
            # Environment
            TEXMFHOME = "./texmf";
            LATEXMK = "latexmk -pdf -interaction=nonstopmode -file-line-error -synctex=1";
            shellHook = ''
              # Enable texlab bash completion
              source <(texlab --completion-script-bash 2>/dev/null) 2>/dev/null || true
              # Alias for quick build
              alias llmk='latexmk -pdf -interaction=nonstopmode -file-line-error -synctex=1'
              alias llmkc='latexmk -c'
              alias llmkC='latexmk -C'
            '';
          };

          # Minimal scheme (faster, smaller)
          minimal = pkgs.mkShell {
            packages = with pkgs; [
              (texlive.combine { inherit (pkgs.texlive) scheme-small; })
              latexmk
              latexindent
              chktex
              texlab
              biber
            ];
            TEXMFHOME = "./texmf";
            shellHook = ''
              alias llmk='latexmk -pdf -interaction=nonstopmode -file-line-error -synctex=1'
            '';
          };
        });

      packages = forAllSystems (system: {
        default = pkgsFor system.runCommand "dummy" {} "echo 'Add your package here'";
      });
    };
}