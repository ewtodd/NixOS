{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  cfg = config.systemOptions.services.gufoStrix;

  # Upstream's package as is: the toolchain gufo qualifies (GCC 15.3, ROCm
  # 7.2.3) with its patched ROCr, which keeps queue memory resident during
  # host memory compaction on Strix Halo.
  gufo = inputs.gufo.packages.${pkgs.stdenv.hostPlatform.system}.default;

  nativeContext = 1048576;

  releasePagePool = pkgs.writeShellScript "gufo-release-page-pool" ''
    ${pkgs.coreutils}/bin/sync
    echo 3 > /proc/sys/vm/drop_caches
    ${pkgs.gnugrep}/bin/grep -E "^(MemAvailable|GPUReclaim)" /proc/meminfo
  '';

  deepseek = cfg.deepseek;

  # The arguments every server here starts with; s holds port, sessions, model, context and alias.
  baseArgs = s: [
    "--host ${if cfg.lanExpose then "0.0.0.0" else "127.0.0.1"}"
    "--port ${toString s.port}"
    "--sessions ${toString s.sessions}"
    "llm"
    "--model ${s.model}"
    "--context ${toString s.context}"
    "--served-model-name ${s.alias}"
  ];

  deepseekArgs =
    baseArgs deepseek
    ++ [
      "--speculative dspark"
      "--dspark-model ${deepseek.dsparkModel}"
      "--stream-experts"
      "--expert-cache-bytes ${toString deepseek.expertCacheBytes}"
    ]
    ++ lib.optionals (deepseek.mmproj != null) [ "--mmproj ${deepseek.mmproj}" ]
    ++ lib.optionals (deepseek.cacheRamBytes != null) [
      "--cache-ram-bytes ${toString deepseek.cacheRamBytes}"
    ]
    ++ lib.optionals cfg.logProgress [ "--log-progress" ]
    ++ deepseek.extraFlags;

  serverArgs =
    baseArgs cfg
    ++ lib.optionals (cfg.context > nativeContext) [ "--enable-yarn" ]
    ++ lib.optionals (cfg.think != null) [ "--think ${cfg.think}" ]
    ++ lib.optionals (cfg.speculative != null) [ "--speculative ${cfg.speculative}" ]
    ++ lib.optionals (cfg.speculative == "dflash2") [ "--dflash-model ${cfg.dflashModel}" ]
    ++ lib.optionals (cfg.mmproj != null) [ "--mmproj ${cfg.mmproj}" ]
    ++ lib.optionals (cfg.diskCacheDir != null) (
      [ "--cache-disk ${cfg.diskCacheDir}" ]
      ++ lib.optionals (cfg.diskCacheBytes != null) [
        "--cache-disk-bytes ${toString cfg.diskCacheBytes}"
      ]
    )
    ++ lib.optionals (cfg.cacheRamBytes != null) [
      "--cache-ram-bytes ${toString cfg.cacheRamBytes}"
    ]
    ++ lib.optionals cfg.logProgress [ "--log-progress" ]
    ++ lib.optionals (cfg.logLevel != null) [ "--log-level ${cfg.logLevel}" ]
    ++ cfg.extraFlags;

  # A systemd service for gufo serve on the iGPU, from its description and its arguments.
  mkUnit = description: args: {
    inherit description;
    after = [ "network.target" ];
    wantedBy = [ "multi-user.target" ];

    environment = {
      HIP_VISIBLE_DEVICES = cfg.devices;
    }
    // cfg.extraEnv;

    serviceConfig = {
      Type = "simple";
      ExecStart = "${gufo}/bin/gufo serve ${lib.concatStringsSep " " args}";
      # Release the page pool as root ("+") so gufo's RAM budget sees what is really free.
      ExecStartPre = lib.optionals cfg.releaseGpuPagePool [ "+${releasePagePool}" ];
      Restart = "on-failure";
      RestartSec = 10;
      TimeoutStartSec = "30min";
      User = cfg.user;
      SupplementaryGroups = [
        "video"
        "render"
        "llama-cache"
      ];
      LimitMEMLOCK = "infinity";
    };
  };
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.yarn == null || cfg.yarn == (cfg.context > nativeContext);
        message = ''
          services.gufoStrix.yarn = ${toString cfg.yarn} contradicts
          context = ${toString cfg.context} (YaRN is active exactly above the
          native ${toString nativeContext} tokens).
        '';
      }
      {
        assertion = cfg.speculative != "dflash2" || cfg.dflashModel != null;
        message = "services.gufoStrix.speculative = \"dflash2\" needs services.gufoStrix.dflashModel.";
      }
    ];

    systemOptions.firewall.allowFrom = lib.mkIf cfg.lanExpose (
      lib.genAttrs (map toString ([ cfg.port ] ++ lib.optional deepseek.enable deepseek.port)) (
        _: config.systemOptions.llmServerClients
      )
    );

    # serve auto-creates a missing cache directory, but InitializeDirectory
    # refuses one it does not own (st_uid == geteuid, then chmod 0700),
    # so the rule is a convenience, not a requirement; setgid keeps the
    # group shared with the other llama services.
    systemd.tmpfiles.rules = lib.optionals (cfg.diskCacheDir != null) [
      "d ${cfg.diskCacheDir} 2770 ${cfg.user} llama-cache - -"
    ];

    systemd.services = {
      gufo-qwen4 = mkUnit "gufo Strix Halo inference server (${cfg.alias})" serverArgs;
    }
    // lib.optionalAttrs deepseek.enable {
      gufo-deepseek = mkUnit "gufo DeepSeek-V4.1-Flash server (${deepseek.alias})" deepseekArgs // {
        conflicts = [ "gufo-qwen4.service" ];
      };
    };
  };
}
