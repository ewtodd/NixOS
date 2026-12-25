{
  lib,
  pkgs,
  config,
  inputs,
  ...
}:
let
  # maitred and SearXNG on the AI front host (mu).
  aiFront = config.systemOptions.aiFrontAddress;
  personalKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDlbs+h9OqZMIAC6b3i4tUcXC4PidfBFEQNdwrLS8g9G ethan-desktop-ework"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOF2AcBcmt8acbIs5DwedIDZ0C02uKkMti5HJ1Mul/DH ethan-desktop-eplay"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPvp7uwfajl11rFuFbS9TaWGVQ1de5vaaKATv7z76nsi ethan-laptop-ework"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC4aIpszmO9PkX2gIoyAoJbOTgodqCrSw54W9IgmKINA ethan-laptop-eplay"
  ];
  md2pdf = pkgs.writeShellApplication {
    name = "md2pdf";
    runtimeInputs = [
      pkgs.pandoc
      pkgs.typst
    ];
    text = ''
      if [ $# -lt 1 ]; then
        echo "usage: md2pdf <input.md> [output.pdf]" >&2
        exit 2
      fi
      out="''${2:-''${1%.*}.pdf}"
      TYPST_FONT_PATHS=${pkgs.dejavu_fonts}/share/fonts \
        pandoc "$1" -o "$out" \
          --pdf-engine=typst \
          -V mainfont="DejaVu Sans"
      echo "$out"
    '';
  };

  projectAgents = {
    ricky = "soa-ricky";
    markets = "soa-markets";
  };

  soaPhysicsPython = inputs.son-of-anton.packages.${pkgs.stdenv.hostPlatform.system}.physics-runtime;

  # Mirrors niri's eOutputs (home-manager/desktopEnvironment/niri/settings/desktop.nix),
  # shifted right by 1080 so the leftmost x is 0. The greeter matches outputs by
  # connector or EDID make/model/serial; the rotated F22 has no serial, so its
  # make/model also matches the F22 on DP-2 and it needs its connector, which
  # changes between boots. Synced output settings are off for the same reason:
  # Sync records connector names from whichever boot ran it.
  greeterOutputsTemplate = (pkgs.formats.toml { }).generate "greeter.toml" {
    output = {
      use_synced_settings = false;
      layout = "@vertical@:0,0; Sceptre Tech Inc Sceptre O34:1080,0; Sceptre Tech Inc Sceptre F22 0x01010101:4520,0";
      transforms = "@vertical@:270";
    };
  };
  # Writes greeterOutputsTemplate to the greeter's greeter.toml with @vertical@
  # replaced by the rotated F22's current connector. If that monitor is not
  # connected within 5 s, it writes the template unchanged; the greeter skips
  # entries that match no output, and the other two still apply.
  greeterOutputsWriter = pkgs.writeShellScript "noctalia-greeter-outputs" ''
    PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.gnugrep
        pkgs.gnused
      ]
    }
    vertical=""
    for _ in $(seq 10); do
      for edid in /sys/class/drm/card*-*/edid; do
        dir=''${edid%/edid}
        [ "$(cat "$dir/status")" = connected ] || continue
        grep -qa 'Sceptre F22' "$edid" || continue
        # EDID bytes 12-15: the numeric serial, set only on the DP-2 F22.
        [ "$(od -An -tx1 -j12 -N4 "$edid" | tr -d ' \n')" = 00000000 ] || continue
        name=''${dir##*/}
        vertical=''${name#card*-}
      done
      [ -n "$vertical" ] && break
      sleep 0.5
    done

    target=/var/lib/noctalia-greeter/greeter.toml
    if [ -n "$vertical" ]; then
      sed "s/@vertical@/$vertical/g" ${greeterOutputsTemplate} > "$target.tmp"
    else
      echo "rotated Sceptre F22 not connected; greeter.toml leaves it unplaced" >&2
      cp ${greeterOutputsTemplate} "$target.tmp"
    fi
    chmod 0644 "$target.tmp"
    mv -f "$target.tmp" "$target"
  '';
in
{
  imports = [
    ./extra-packages.nix
    ./hardware-configuration.nix
    ./environment.nix
    ./encrypted-volumes.nix
  ];

  systemOptions = {
    graphics.nvidia.enable = true;
    hardware.openRGB.enable = true;
    services.rgbLoad = {
      enable = true;
      backend = "openrgb";
      # The board and the GPU; drop to 1 when the GPU goes.
      expectedDevices = 2;
      # The GPU's lighting cannot be seen from outside the case.
      excludeDevices = [ "GeForce" ];
      # Only has to cover each header's chain; colours for LEDs past its end go nowhere.
      zoneSizes = {
        ARGB_V2_1 = 100;
        ARGB_V2_2 = 100;
        ARGB_V2_3 = 100;
      };
    };
    hardware.suzyqable.enable = true;
    hardware.xbox.enable = true;
    deviceType.desktop.enable = true;
    services.ssh.enable = true;
    services.binaryCache.serve = true;
    services.suspend-then-hibernate.enable = true;
    services.scheduledReboot = {
      enable = true;
      action = "poweroff";
      calendar = "Sun *-*-* 05:00:00";
    };
    services.wakeable.enable = true;
    services.nodeExporter.enable = true;
    services.wireview-monitor.enable = true;
    services.wireview-safety.enable = true;
    services.flakeBump = {
      enable = true;
      user = "e-play";
      calendar = "Sat *-*-* 01:00:00";
      reviewHome = "/home/e-play/.son-of-anton";
    };
    security.harden.enable = true;
    owner.e.enable = true;
    # The son-of-anton read-only web views (settings.webui.listen, one port per
    # instance); nu's Caddy reverse-proxies them and is the only allowed source.
    firewall.allowFrom = {
      "8781" = [ "10.0.0.7" ];
      "8782" = [ "10.0.0.7" ];
      "8783" = [ "10.0.0.7" ];
      "8784" = [ "10.0.0.7" ];
      "8785" = [ "10.0.0.7" ];
      "8786" = [ "10.0.0.7" ];
    };
    services.backup.client = {
      enable = true;
      # ssh:// form: the shorthand cannot carry a port, and sshd here runs on 2222.
      repo = "ssh://borg@10.0.0.3:2222/tank/backups/e-workstation";
      passphraseFile = config.age.secrets.borg-passphrase.path;
      # /games excluded on purpose: 1.2 TiB of re-downloadable Steam content.
      paths = [
        "/home/e-play"
        "/home/e-work"
        "/labdata"
        "/var/lib"
        "/etc/nixos"
      ];
      # Boot-unlocked LUKS, always present; the guard stays because archiving
      # an empty mountpoint records the tree as deleted and ages out history.
      requiresMounts = [
        "/home/e-play"
        "/home/e-work"
        "/labdata"
      ];
      exclude = [
        "/home/*/.cache"
        "/home/*/.local/share/Trash"
        "/home/*/.local/share/Steam/steamapps/shadercache"
        "/home/*/.nv/ComputeCache"
        "/var/lib/systemd/coredump"
        # NFS from anton's tank, the same pool this repo lives on; its own
        # zfs snapshots cover it, and the SSD holds the originals.
        "/home/e-play/BIRDING"
        # Symlinks into /labdata stay links, so their trees are captured once
        # via the /labdata path, not twice.
      ];
    };
    services.nfs.client.mounts."/home/e-play/BIRDING" = "10.0.0.3:/tank/photos/BIRDING";
    services.son-of-anton = {
      enable = true;
      environmentFiles = [
        config.age.secrets.son-of-anton-env.path
        config.age.secrets.maitred-keys.path
      ];
      environment = {
        SIGNAL_HTTP_URL = "http://10.0.0.2:7583";
        SEARXNG_URL = "http://${aiFront}:8888/search";
        WEB_EXTRACT_URL = "http://${aiFront}:8890";
        SIGNAL_REACTIONS = "false";
      };
      # libnotify, nixfmt, deadnix and nix are module defaults now
      # (son-of-anton nixosModules.defaultExtras, 2026-11-06); extraPackages
      # stays for per-instance additions.
      instances = {
        work = {
          user = "e-work";
          son-of-antonHome = "/home/e-work/.son-of-anton";
          workingDirectory = "/home/e-work";
          protectedPaths = [ "/home/e-work/.ssh/deploy-sockets" ];
          environmentFiles = [ config.age.secrets.son-of-anton-work-env.path ];
          settings.gateway.single_user = true;
          settings.physics = {
            data_dirs = [ "/labdata/ANSG/YAP-Final" ];
            workspace_root = "/home/e-work/workspace-soa/runs";
          };
          settings.git = {
            author_name = "son-of-anton-bot";
            author_email = "307402699+son-of-anton-bot@users.noreply.github.com";
          };
          settings.webui = {
            listen = "0.0.0.0:8781";
            url = "https://soa.ethanwtodd.com/work/";
          };
        };
        play = {
          user = "e-play";
          son-of-antonHome = "/home/e-play/.son-of-anton";
          workingDirectory = "/home/e-play";
          protectedPaths = [ "/home/e-play/.ssh/deploy-sockets" ];
          environmentFiles = [ config.age.secrets.son-of-anton-play-env.path ];
          # Standing memory rules, encrypted (secrets/son-of-anton-play-rules.age).
          memoryRulesFile = config.age.secrets.son-of-anton-play-rules.path;
          settings.gateway.single_user = true;
          # The household folder house keeps too: fiona's file tools reach it beside her notes (son-of-anton 1e3b702d).
          settings.gateway.shared_folders = [ "/srv/household" ];
          settings.git = {
            author_name = "son-of-anton-bot";
            author_email = "307402699+son-of-anton-bot@users.noreply.github.com";
          };
          settings.webui = {
            listen = "0.0.0.0:8782";
            url = "https://soa.ethanwtodd.com/play/";
          };
        };

        house = {
          user = "soa-house";
          createUser = true;
          managedAccount = false;
          stateDir = "/var/lib/soa-house";
          son-of-antonHome = "/var/lib/soa-house/.son-of-anton";
          workingDirectory = "/srv/household";
          environmentFiles = [ config.age.secrets.son-of-anton-house-env.path ];
          # Standing memory rules, encrypted (secrets/son-of-anton-house-rules.age).
          memoryRulesFile = config.age.secrets.son-of-anton-house-rules.path;
          viewerGroup = "soa-viewers";
          extraPackages = [
            md2pdf
            pkgs.pandoc
            pkgs.typst
          ];
          settings.gateway = {
            group_sessions_per_user = false;
            # fiona's file tools, and her Signal jobs' (the workout ones read workouts/), reach the household
            # folder beside her notes; play shares it (son-of-anton 1e3b702d).
            shared_folders = [ "/srv/household" ];
          };
          settings.webui = {
            listen = "0.0.0.0:8783";
            url = "https://soa.ethanwtodd.com/house/";
          };
        };

        ricky = {
          user = "soa-ricky";
          createUser = true;
          managedAccount = false;
          stateDir = "/var/lib/soa-ricky";
          son-of-antonHome = "/var/lib/soa-ricky/.son-of-anton";
          workingDirectory = "/srv/ricky";
          environmentFiles = [ config.age.secrets.son-of-anton-ricky-env.path ];
          viewerGroup = "soa-viewers";
          git.github = config.age.secrets.soa-ricky-github-key.path;
          # Standing memory rules, encrypted (secrets/son-of-anton-ricky-rules.age).
          memoryRulesFile = config.age.secrets.son-of-anton-ricky-rules.path;
          settings.platforms.signal = {
            require_mention = true;
            read_unmentioned = true;
          };
          settings.gateway = {
            group_sessions_per_user = false;
          };
          # fiona's chat is always on (eklow); project work waits for the evening (son-of-anton's GPU).
          settings.relay.agent_hours = [
            20
            7
          ];
          settings.webui = {
            listen = "0.0.0.0:8784";
            url = "https://soa.ethanwtodd.com/ricky/";
          };
        };

        markets = {
          user = "soa-markets";
          createUser = true;
          managedAccount = false;
          stateDir = "/var/lib/soa-markets";
          son-of-antonHome = "/var/lib/soa-markets/.son-of-anton";
          workingDirectory = "/srv/markets";
          environmentFiles = [ config.age.secrets.son-of-anton-markets-env.path ];
          viewerGroup = "soa-viewers";
          settings.platforms.signal = {
            require_mention = true;
            read_unmentioned = true;
          };
          settings.gateway = {
            group_sessions_per_user = false;
          };
          # fiona's chat is always on (eklow); project work waits for the evening (son-of-anton's GPU).
          settings.relay.agent_hours = [
            20
            7
          ];
          settings.webui = {
            listen = "0.0.0.0:8785";
            url = "https://soa.ethanwtodd.com/markets/";
          };
        };

        parents = {
          user = "soa-parents";
          createUser = true;
          managedAccount = false;
          stateDir = "/var/lib/soa-parents";
          son-of-antonHome = "/var/lib/soa-parents/.son-of-anton";
          workingDirectory = "/srv/parents";
          environmentFiles = [ config.age.secrets.son-of-anton-parents-env.path ];
          viewerGroup = "soa-viewers";
          settings.platforms.signal = {
            require_mention = true;
            read_unmentioned = true;
          };
          settings.gateway.group_sessions_per_user = false;
          settings.webui = {
            listen = "0.0.0.0:8786";
            url = "https://soa.ethanwtodd.com/parents/";
          };
        };
      };

      settings = {
        # Every chat is fiona: whatever eklow serves (maitred router.extra), son-of-anton's auto when eklow is down.
        gateway.model = "fiona";
        # Models fiona may not hand an agent (relay send's model): eklow is reached only through fiona's own
        # route and auto (which falls back to eklow) is not for agents.
        # She is offered what maitred reports as serving, less these.
        relay.hidden_models = [
          "fiona"
          "auto"
          "eklow/"
        ];
        # An agent fiona starts without naming a model, or with "default", runs on maitred's "agents" route:
        # son-of-anton's servers only, never eklow. On 2026-11-07 an agent on "auto" moved to eklow while GLM's
        # (since retired) server was down for 36 s and stayed there for hours; two long conversations on fiona's card cost every
        # turn of hers ~100 s of re-prefill. The send fails clearly when no son-of-anton model is up.
        relay.default_model = "agents";
        model = {
          # maitred's routed id: the strongest model son-of-anton is serving, kept per conversation where its
          # context is cached. "high" is each model's normal thinking.
          default = "auto";
          reasoning_effort = "high";
          provider = "custom";
          # Every model on the maitred backend is vision-capable, so attach
          # user images natively (image_url parts on the turn) instead of
          # pre-running vision_analyze and handing the model a lossy text
          # summary. auto image_input_mode reads this key.
          supports_vision = true;
        };
        # generate_image through maitred: pictures only in llm-mode image, else maitred's not-loaded error names it.
        images.model = "radiance/qwen-image-2.1-turbo";
        cron = {
          model_drift_guard = false;
          # maitred's routed id: jobs run on whichever son-of-anton mode is up, instead of failing when a
          # pinned model's mode is not loaded. Jobs with their own model pin keep it.
          model = "auto";
          model_provider = "custom";
        };
        # Sub-agents run whichever son-of-anton mode is up (maitred's "agents" route), never on fiona's eklow.
        delegation.model = "agents";
        # Old model names a stored session or job may still pin: soa-d rewrites them at start and resolves them.
        models.renamed = {
          # llm-modes ds4, glm and qwen were retired on 2026-12-07: DeepSeek-V4-Flash's pins follow its successor,
          # the 27B's the Qwen on the same cards, GLM's maitred's pick.
          "unholy/dsv4-flash" = "gufo/deepseek-v4.1-flash";
          "radiance/qwen3.8-27b" = "radiance/qwen4-35b-a3b";
          "unholy/glm5.3-flash" = "auto";
          "unholy/glm53" = "auto";
          # Sage left eklow on 2026-11-11, Bolt on 2026-11-24 and Inkling on 2026-12-03; a chat or job /model pinned to any
          # of them follows fiona's model.
          "eklow/sage-a1.5" = "eklow/qwen4-35b-a3b";
          "eklow/nemotron-3.5-bolt-e4b" = "eklow/qwen4-35b-a3b";
          "eklow/inkling-2-mini" = "eklow/qwen4-35b-a3b";
        };
        security.sensitive_path_exceptions = [ "/etc/nixos/" ];
        memory.rag = {
          enabled = true;
          base_url = "http://${aiFront}:4002/v1";
          model = "embed/embeddinggemma-2";
          api_key_env = "MAITRED_KEY_SOA";
          top_k = 5;
          # The cosine floor for the reranker's candidates, not lowered for it: EmbeddingGemma 2 scored relevant
          # facts 0.67-0.83 and unrelated ones up to 0.72 (2026-11-10), so 0.65 kept every relevant fact with ~1
          # unrelated one a query, where 0.6 let in ~5 and slowed every turn's reranking to match. Unrelated
          # messages (best match <= 0.6) skip the reranker.
          min_score = 0.65;
          # Recall runs before every turn: at most 8 candidates, and cosine order after 2 s. eklow's reranker on fiona
          # takes ~100 ms for 8 (2026-11-11; ~140 ms a candidate on the Iris Xe before).
          rerank_model = "rerank/qwen3-reranker-0.6b";
          rerank_candidates = 8;
          rerank_timeout_seconds = 2;
          # The reranker's score is its "yes" probability: relevant facts reached by an indirect question scored as
          # low as 0.015, unrelated ones 0.002 or under (2026-11-10). son-of-anton 71b51d03's default of 0.5 dropped
          # 9 of 17 relevant facts; b6b5ad65 makes 0.01 the default.
          rerank_min_score = 0.01;
        };
        # No end-of-turn checker since 2026-11-24 (the owner's decision): eklow on fiona stopped serving vega's System
        # One, whose card memory now holds the chat model's experts. Its fitted policy stays in secrets/eklow-checker-*.age.
        custom_providers.custom = {
          base_url = "http://${aiFront}:4002/v1";
          key_env = "MAITRED_KEY_SOA";
          # /model lists maitred's live /v1/models catalog (context windows and effort
          # vocabularies come from the same response); the models below are per-model
          # metadata only and no longer pin the picker.
          discover_models = true;
          models = {
            # The description is what fiona reads when she picks an agent's model (relay send's model).
            "auto".description =
              "maitred picks the strongest son-of-anton model serving (in dual mode Radiance's Qwen 4, then DeepSeek-V4.1-Flash while Radiance's slots are busy; in mistral mode NemoChonk Nano in DeepSeek's place); it can fall back to eklow if son-of-anton goes down";
            # Hy4.1 flash: no thinking (none) or high.
            "unholy/hy4.1-flash" = {
              reasoning_effort = "high";
              reasoning_efforts = [
                "none"
                "high"
              ];
            };
            # llm-mode dual: DeepSeek-V4.1-Flash on gufo, thinking off, low, high (its default) or max.
            "gufo/deepseek-v4.1-flash" = {
              reasoning_effort = "high";
              reasoning_efforts = [
                "none"
                "low"
                "high"
                "max"
              ];
            };
            # llm-mode mistral: NemoChonk Nano on unholy (the iGPU), low, high (its default) or max; no thinking-off.
            "unholy/nemochonk-nano" = {
              reasoning_effort = "high";
              reasoning_efforts = [
                "low"
                "high"
                "max"
              ];
            };
            # llm-mode dual: Qwen 4 35B-A3B on Radiance's R9700 pair, the same levels as eklow's below.
            "radiance/qwen4-35b-a3b" = {
              reasoning_effort = "high";
              reasoning_efforts = [
                "none"
                "low"
                "high"
                "xhigh"
              ];
            };
            # gufo on the Strix Halo iGPU: Qwen 4 35B-A3B, the same levels as eklow's below.
            "gufo/qwen4-35b-a3b" = {
              reasoning_effort = "high";
              reasoning_efforts = [
                "none"
                "low"
                "high"
                "xhigh"
              ];
            };
            # eklow on fiona's A770M: Qwen 4 35B-A3B, thinking off, low, high (its default) or xhigh (its template's
            # levels; maitred maps minimal, medium and max onto them); images too.
            "eklow/qwen4-35b-a3b" = {
              reasoning_effort = "high";
              reasoning_efforts = [
                "none"
                "low"
                "high"
                "xhigh"
              ];
              prefill_only = true;
            };
            "deepseek/deepseek-flash" = {
              reasoning_effort = "max";
              reasoning_efforts = [
                "low"
                "high"
                "max"
              ];
            };
          };
        };
        # The physics mode (son-of-anton problem run): an agent and a manager, both on auto, with model
        # code run in this runtime under bubblewrap. Limits are the defaults (8 work sessions, 400k tokens a
        # session, 3M a run, 8 hours); an instance that runs problems also sets data_dirs and workspace_root.
        physics = {
          model = "auto";
          python = "${soaPhysicsPython}/bin/python3";
        };
        web.backend = "searxng";
        mcp_servers.maitred = {
          url = "http://${aiFront}:4002/mcp";
          headers.Authorization = "Bearer \${MAITRED_KEY_SOA}";
          enabled = true;
        };
        auxiliary = {
          title_generation = {
            provider = "custom";
            model = "llama/little-titles";
            base_url = "http://${aiFront}:4002/v1";
            key_env = "MAITRED_KEY_SOA";
            prompt_style = "chat";
          };
          compaction = {
            provider = "custom";
            # For an auxiliary task son-of-anton reads "auto" as the session's own model, which is maitred's
            # "auto" unless the session is pinned: the strongest serving model whose window fits the whole
            # conversation.
            model = "auto";
            base_url = "http://${aiFront}:4002/v1";
            key_env = "MAITRED_KEY_SOA";
            reasoning_effort = "none"; # extraction, not reasoning
            timeout = 300; # local model over a large prompt; 120s default is tight
          };
        };

        platforms.signal = {
          typing_indicator = true;
          gateway_restart_notification = false;
        };
        terminal.home_mode = "cwd";
      };
    };
  };
  systemd.services = lib.mkMerge [
    (lib.mapAttrs' (
      name: user:
      lib.nameValuePair "son-of-anton-${name}" {
        environment = {
          GIT_AUTHOR_NAME = "son-of-anton (${name})";
          GIT_COMMITTER_NAME = "son-of-anton (${name})";
          GIT_AUTHOR_EMAIL = "${user}@e-workstation.invalid";
          GIT_COMMITTER_EMAIL = "${user}@e-workstation.invalid";
          NIX_SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
        };
      }
    ) projectAgents)
    {
      noctalia-greeter-outputs = {
        description = "Write the noctalia greeter's display layout for the current connectors";
        wantedBy = [ "graphical.target" ];
        before = [ "greetd.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = greeterOutputsWriter;
        };
      };
    }
  ];

  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  nix.settings = {
    substituters = [
      "https://cache.nixos-cuda.org"
      "https://cache.numtide.com"
    ];
    trusted-public-keys = [
      "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
      "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
    ];
    keep-going = true;
    keep-outputs = true;
    log-lines = 200;
  };

  users.users.e-play = {
    isNormalUser = true;
    uid = 1003;
    description = "ethan-play";
    extraGroups = [
      "nixconfig"
      "networkmanager"
      "wheel"
      "dialout"
      "video"
      "lp"
      "son-of-anton"
      "soa-viewers"
      "i2c"
    ];
    openssh.authorizedKeys.keys = personalKeys;
  };

  users.users.e-work = {
    isNormalUser = true;
    uid = 1001;
    description = "ethan-work";
    extraGroups = [
      "nixconfig"
      "networkmanager"
      "wheel"
      "dialout"
      "video"
      "lp"
      "son-of-anton"
      "i2c"
    ];
    openssh.authorizedKeys.keys = personalKeys;
  };

  systemOptions.services.wakeable = {
    wiredInterface = "enp14s0";
    initrdNicModule = "r8169";
    initrdAuthorizedKeys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEOzNCr4bzaMgmGGlYuFvkt7yRi8xgQ1kaSwxvJCiSMf bastion-initrd-unlock"
    ];
  };

  networking.networkmanager = {
    connectionConfig."ethernet.cloned-mac-address" = lib.mkForce "permanent";
    settings.main.no-auto-default = "*";
    ensureProfiles.profiles.wired = {
      connection = {
        id = "wired";
        type = "ethernet";
        interface-name = "enp16s0";
        autoconnect = true;
      };
      ethernet.cloned-mac-address = "permanent";
      ipv4.method = "auto";
      ipv6.method = "auto";
    };
  };

  # lifer's review app (e-play's user service) binds 127.0.0.1:8737 only, so no
  # firewall opening is needed.
  # lifer's home-manager module runs `pkgs.lifer`; home-manager uses the
  # system pkgs (useGlobalPkgs), so provide it here.
  nixpkgs.overlays = [
    (_: _: { lifer = inputs.lifer.packages.${pkgs.stdenv.hostPlatform.system}.default; })
  ];

  # The deploy masters' socket directories (home-manager shell deployHost) exist
  # from early boot, so the agents' protectedPaths entries never find them
  # missing and get skipped.
  systemd.tmpfiles.rules = [
    "d /home/e-work/.ssh/deploy-sockets 0700 e-work users -"
    "d /home/e-play/.ssh/deploy-sockets 0700 e-play users -"
  ];

  time.timeZone = "America/Chicago";
  networking.hostName = "e-workstation";
  system.stateVersion = "24.11";

}
