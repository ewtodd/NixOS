{
  lib,
  osConfig,
  inputs,
  ...
}:
let
  # TUI-only on the laptops (v's and e's): package + config + the maitred key,
  # no gateway service and no messaging platforms. e-workstation is left out
  # because its son-of-anton instances (modules/services/son-of-anton) already
  # write each account's config.toml and prune keys they do not declare.
  enable =
    (osConfig.systemOptions.owner.v.enable || osConfig.systemOptions.owner.e.enable)
    && osConfig.systemOptions.deviceType.laptop.enable;

  # Laptops are off-LAN, so both routes go through the Caddy front on nu
  # to maitred; /v1 bypasses anubis and is key-protected by maitred.
  gatewayBase = "https://llm.ethanwtodd.com/v1";
  gatewayKeyEnv = "MAITRED_KEY_SOA";
  gatewayModels = {
    # DeepSeek-V4.1-Flash (llm-mode dual): thinking off, low, high (its default) or max.
    "gufo/deepseek-v4.1-flash" = {
      reasoning_effort = "high";
      reasoning_efforts = [
        "none"
        "low"
        "high"
        "max"
      ];
    };
  };
in
{
  imports = [ inputs.son-of-anton.homeManagerModules.default ];

  config = lib.mkIf enable {
    services.son-of-anton = {
      enable = true;
      installPackage = true;
      # Activation merges this into $SON_OF_ANTON_HOME/.env, tolerating the
      # file being absent; no gateway needs the key exported system-wide.
      environmentFiles = [ "/run/agenix/maitred-keys" ];
      settings = {
        model = {
          # maitred's routed id: the strongest model being served.
          default = "auto";
          provider = "custom";
          reasoning_effort = "high";
        };
        custom_providers.custom = {
          base_url = gatewayBase;
          key_env = gatewayKeyEnv;
          # /model lists maitred's live catalog (auto included); models is per-model metadata only.
          discover_models = true;
          models = gatewayModels;
        };
        auxiliary = {
          title_generation = {
            base_url = gatewayBase;
            key_env = gatewayKeyEnv;
            # Full id: the bare name is ambiguous in maitred (little-titles-json serves the
            # same upstream model), so it 404s.
            model = "llama/little-titles";
            provider = "custom";
            prompt_style = "chat";
          };
          compaction = {
            base_url = gatewayBase;
            key_env = gatewayKeyEnv;
            # For an auxiliary task "auto" is the session's own model, so compaction never
            # waits on a mode that is not loaded.
            model = "auto";
            provider = "custom";
            reasoning_effort = "none";
            timeout = 300;
          };
        };
      };
    };
  };
}
