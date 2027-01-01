# C/C++ project flake with clang, cmake, gdb, lldb, clangd, clang-format
{
  description = "C/C++ project flake";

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
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              # Compiler toolchain
              clang
              clang-tools
              cmake
              make
              pkg-config
              # Language server
              clangd
              # Formatter
              clang-format
              # Debugging
              gdb
              lldb
              # Static analysis
              cppcheck
              # Optional: sanitizers
              # llvmPackages_18.libcxxabi
              # Build systems alternatives
              # meson
              # ninja
              # bear (for compile_commands.json)
              bear
              # Optional: Conan package manager
              # conan
            ];
            # Environment
            CC = "clang";
            CXX = "clang++";
            CMAKE_EXPORT_COMPILE_COMMANDS = "ON";
            shellHook = ''
              # Enable clangd bash completion
              source <(clangd --completion-script-bash 2>/dev/null) 2>/dev/null || true
              # Generate compile_commands.json on configure
              export CMAKE_EXPORT_COMPILE_COMMANDS=ON
            '';
          };

          # Alternative: GCC toolchain
          gcc = pkgs.mkShell {
            packages = with pkgs; [
              gcc
              gnumake
              cmake
              pkg-config
              clangd
              clang-format
              gdb
              lldb
              cppcheck
              bear
            ];
            CC = "gcc";
            CXX = "g++";
            CMAKE_EXPORT_COMPILE_COMMANDS = "ON";
          };
        });

      packages = forAllSystems (system: {
        default = pkgsFor system.runCommand "dummy" {} "echo 'Add your package here'";
      });
    };
}