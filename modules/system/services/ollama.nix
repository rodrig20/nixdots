# Ollama local LLM server.
{ config, pkgs, lib, ... }:

let
  cfg = config.systemSettings.ollama;

  # Vulkan + iGPU offload only makes sense with an Intel iGPU present.
  # Anything else ("other") gets the stock build with no forced backend,
  # so a CPU-only or dGPU host never gets pointless Vulkan/IGPU flags.
  isIntelIGpu = config.hardware.pc.gpuVendor == "igpu_intel";

  # ollama-vulkan 0.40.25/0.40.26 fails to build: llama.cpp's ggml-vulkan
  # FetchContent tries to download shaderc from GitHub inside the Nix sandbox,
  # so Hydra has no binary cached and source builds fail everywhere. Flip back
  # to true once https://github.com/NixOS/nixpkgs/pull/606755 lands in our pin.
  vulkanEnabled = false;
  useVulkan = vulkanEnabled && isIntelIGpu;
in
{
  options.systemSettings.ollama.enable = lib.mkEnableOption "Ollama local LLM server";

  config = lib.mkIf cfg.enable {
    services.ollama = {
      enable = true;

      # Static user: DynamicUser cannot move the bind-mounted StateDirectory.
      user = "ollama";
      group = "ollama";

      # Vulkan backend only on Intel iGPU (SYCL/oneAPI not packaged yet),
      # stock build elsewhere.
      package =
        if useVulkan then
          pkgs.ollama-vulkan
        else
          pkgs.ollama;

      host = "127.0.0.1";
      port = 11434;
      environmentVariables = {
        OLLAMA_KEEP_ALIVE = "30m";
        # Default context window (num_ctx) for all models
        OLLAMA_CONTEXT_LENGTH = "102400";
      }
      // lib.optionalAttrs useVulkan {
        OLLAMA_VULKAN = "1";
        OLLAMA_IGPU_ENABLE = "1";
      };
    };

    # Upstream sets DynamicUser even with User=/Group=, force it off.
    systemd.services.ollama.serviceConfig.DynamicUser = lib.mkForce false;

    # Include the parent: impermanence creates it root-owned on fresh installs.
    systemd.services.ollama.serviceConfig.StateDirectory = lib.mkForce [
      "ollama"
      "ollama/models"
    ];

    # Impermanence: pulled models (multi-GB) would otherwise be re-downloaded
    # on every boot.
    environment.persistence.${config.systemSettings.impermanence.persistentStoragePath} =
      lib.mkIf config.systemSettings.impermanence.enable {
        directories = [ "/var/lib/ollama" ];
      };
  };
}
