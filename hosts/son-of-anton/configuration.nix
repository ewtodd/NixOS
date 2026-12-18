{ ... }:
let
  personalKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDlbs+h9OqZMIAC6b3i4tUcXC4PidfBFEQNdwrLS8g9G ethan-desktop-ework"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOF2AcBcmt8acbIs5DwedIDZ0C02uKkMti5HJ1Mul/DH ethan-desktop-eplay"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPvp7uwfajl11rFuFbS9TaWGVQ1de5vaaKATv7z76nsi ethan-laptop-ework"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC4aIpszmO9PkX2gIoyAoJbOTgodqCrSw54W9IgmKINA ethan-laptop-eplay"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINoytDv0UZeMmWFoYaGQkLpTdOmo7iefXmZmgxM4FxVb soa-ricky@e-desktop"
  ];
in
{
  imports = [
    ./environment.nix
    ./extra-packages.nix
    ./hardware-configuration.nix
  ];

  systemOptions = {
    graphics.amd.enable = true;
    deviceType.server.enable = true;
    services.rgbLoad = {
      enable = true;
      backend = "framework";
    };
    services.ssh.enable = true;
    services.deploy.enable = true;
    services.binaryCache.consume = true;
    services.nodeExporter.enable = true;
    services.scheduledReboot.enable = true;
    services.scheduledReboot.calendar = "Sun *-*-* 05:00:00";
    # Cold storage on anton's tank (retired model weights): copy back to /scratch to serve from them.
    services.nfs.client.mounts."/cold" = "10.0.0.3:/tank/son-of-anton";
    services.unholy = {
      enable = true;
      lanExpose = true;
      managers = [ "son-of-anton" ];
      # Card 1 (layers 23-44, the head, the drafter) draws 50-75% more than card 0, so it goes to the
      # better-cooled R9700, the ASRock Creator. Since 2026-11-09 it sits on the switch's second port (cc:00.0,
      # HIP device 1) and the Gigabyte on the first (c7:00.0); the Gigabyte had every card-1 fault (bit 44 of
      # an address cleared: 10-20, 10-24, 11-07) and runs a 20 C hotspot gap vs 14 at equal power. If the
      # cards move between ports, this order has to follow the ASRock.
      devices = "0,1,2";
      # The persistent prefix stores, one per instance (150 GB and 30 days each by default): the SATA RAID 0, not
      # the NVMe (/scratch).
      snapshotDir = "/work/unholy-snapshots";
      # Hy4 flash (Tencent, 2026-11): the FP8 release's dense weights, its Engram pack beside it
      # (/scratch/models/hy4-flash-engram). Routed experts (2026-12-02): the release's FP8 for the hot ones on the
      # cards, NVFP4 from AngelSlim's SPARK-4Bit GGUF for the cold ones on the iGPU (--apu-experts-gguf; decode
      # mean 47.6 tok/s vs 37.9 all-FP8 and 52.2 all-NVFP4, accuracy between the two); --expert-cache 32: the
      # cards' FP8 copies follow the conversations served (every expert in NVFP4 on the iGPU; decode steps 4-9%
      # shorter). 5 drafts per step from the checkpoint's DFly2 drafter; images (vision tower on the iGPU).
      instances.hy4 = {
        model = "/scratch/models/hy4-flash-fp8";
        servedModelName = "hy4-flash";
        port = 8270;
        kvTokens = 1048576;
        maxModelLen = 1048576;
        maxNumSeqs = 8;
        maxBatchTokens = 2048;
        specDrafts = 5;
        prefixSnapshots = 64;
        # --routing-log: the experts each run picks, kept beside its prefix store; half of the next start's
        # placement of hot experts on the cards (the other half the package's profile).
        extraFlags = [
          "--apu-experts-gguf /scratch/models/hy4-flash-angelslim/Hy4-flash-SPARK-4Bit.gguf"
          "--expert-cache 32"
          "--routing-log /work/unholy-snapshots/hy4/routing-log.txt"
        ];
      };
      # NemoChonk Nano (mistralai/NemoChonk-Nano-95B-A7B-Preview, 2026-12): the release's MXFP4 experts and bf16
      # weights (59.8 GB), its Pixtral vision encoder (3.3 GB; images) and a 1M-token pool on the iGPU alone, 79.3 GB
      # of GTT with these flags (2026-12-18), beside Radiance's Qwen 4 on the R9700s in llm-mode mistral. Up to 3
      # drafts per step from its MTP layer.
      instances.nemochonk = {
        model = "/scratch/models/nemochonk-nano-95b-a7b-preview";
        servedModelName = "nemochonk-nano";
        port = 8280;
        devices = "2";
        kvTokens = 1048576;
        maxModelLen = 1048576;
        maxNumSeqs = 8;
        maxBatchTokens = 4096;
        specDrafts = 3;
        prefixSnapshots = 32;
      };
    };
    services.radiance = {
      enable = true;
      lanExpose = true;
      instances = {
        # Qwen 4 35B-A3B (StillDeadcode/qwen4-35b-a3b-iq8r-rtn): rotated int8 trunk and experts, RadixArk's DFlash2
        # drafter merged in, vision. In llm-mode dual it runs beside gufo's DeepSeek-V4.1-Flash, which streams its
        # experts through most of the RAM (in mistral beside unholy's NemoChonk Nano, 75 GB of it), so it pins
        # little: the 19 GiB PLE n-gram table is read from the container, the token embedding stays on the cards
        # and the checkpoints go to /work. One 1M-token bf16 sequence (11.2 GiB of K/V a card) leaves the experts
        # 14.0 of their 15.3 GiB a card; the host pool holds the rest, which would otherwise be read from the NVMe
        # as needed.
        qwen4 = {
          model = "/scratch/models/rad/qwen4-35b-a3b-iq8r-df2/qwen4-35b-a3b-iq8r-df2.rad";
          servedModelName = "qwen4-35b-a3b";
          port = 8100;
          settings = {
            max-model-len = 1048576;
            max-num-seqs = 8;
            kv-cache-dtype = "bf16";
            ngram-placement = "disk";
            host-pool-mib = 3072;
            embedding-placement = "vram";
            checkpoint-slots = 64;
            checkpoint-dir = "/work/radiance-checkpoints/qwen4";
          };
          # Workaround, keep until upstream fixes it: in 2.6.0, hc_read_g_down_kernel<8, r4dchain, 2048>
          # GPU-faults on card 0 in long sessions (three times on 2026-12-07, reading its injw argument
          # with bit 44 cleared). "0" keeps libr4d off its G/S decode forms at n = 2048, so that kernel
          # never launches and the plain hc_read pair runs instead (libr4d/r4d_hc_bf16.hip, hcg_on).
          extraEnv.RADIANCE_HC_G = "0";
        };
        # Gemma 4 31B-it with its refusals removed by Heretic's ARA, int8 trunk (keptn/gemma4-31b-heretic-ara-i8g).
        # The full 262144 context needs max-num-seqs 2.
        heretic = {
          model = "/scratch/models/rad/gemma4-31b-heretic-ara-i8g/gemma4-31b-heretic-ara-i8g.rad";
          servedModelName = "gemma4-31b-heretic";
          port = 8110;
          settings = {
            max-num-seqs = 8;
            max-model-len = 65536;
            kv-cache-dtype = "fp8";
            num-speculative-tokens = 3;
            max-num-batched-tokens = 2048;
            vision-tower-placement = "ram";
            temp = 1.0;
            top-p = 0.95;
            top-k = 64;
          };
        };
        # Qwen-Image 2.1 Turbo (StillDeadcode/radiance-qwen-image-2.1-turbo-iq8r): OpenAI's images API,
        # /v1/images/generations and /v1/images/edits.
        image = {
          model = "/scratch/models/rad/qwen-image-2.1-turbo-iq8r/qwen-image-2.1-turbo-iq8r.rad";
          servedModelName = "qwen-image-2.1-turbo";
          port = 8120;
          settings.tp-wire = "wht6";
        };
      };
    };
    services.gufoStrix = {
      enable = true;
      lanExpose = true;
      model = "/scratch/models/gufo/qwen4-35b-a3b/UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf";
      speculative = "dflash2";
      dflashModel = "/scratch/models/gufo/qwen4-35b-a3b/Qwen4-35B-A3B-DFlash2-Q4_K_M.gguf";
      mmproj = "/scratch/models/gufo/qwen4-35b-a3b/mmproj-BF16.gguf";
      sessions = 4;
      context = 1048576;
      yarn = false;
      diskCacheDir = "/scratch/gufo-cache";
      diskCacheBytes = 64 * 1024 * 1024 * 1024;
      logProgress = true;
      deepseek = {
        enable = true;
        model = "/scratch/models/dsv41-flash-1214/UD-IQ2_XXS/DeepSeek-V4.1-Flash-1214-UD-IQ2_XXS-00001-of-00006.gguf";
        # Lucebox's, gufo's recommended drafter: same acceptance as Unsloth's Q8_0, 2.7 GiB smaller.
        dsparkModel = "/scratch/models/dsv41-flash-1214/DeepSeek-V4.1-Flash-1214-DSpark-draft-Q2K-Q4K.gguf";
        mmproj = "/scratch/models/dsv41-flash-1214/mmproj-BF16.gguf";
        # Eight sessions with an 86 GiB cache and the automatic prompt cache (half the free RAM, 9.5 GB) left
        # 2.7 GiB free (2026-12-07), and Radiance, which pins its host pool and wants 4 GiB free, would not start.
        # Two sessions, a 4 GiB prompt cache and an 80 GiB expert cache (~55% of the 146 GiB, most used first)
        # leave it ~12 GiB.
        sessions = 2;
        cacheRamBytes = 4 * 1024 * 1024 * 1024;
        expertCacheBytes = 80 * 1024 * 1024 * 1024;
      };
    };
    services.llmMode = {
      enable = true;
      modes = {
        dual = [
          "radiance-qwen4.service"
          "gufo-deepseek.service"
        ];
        mistral = [
          "radiance-qwen4.service"
          "unholy-nemochonk.service"
        ];
        heretic = [
          "radiance-heretic.service"
          "gufo-qwen4.service"
        ];
        image = [
          "radiance-image.service"
          "gufo-qwen4.service"
        ];
      };
      default = "dual";
      managers = [ "son-of-anton" ];
    };
    security.harden.enable = true;
  };

  nixpkgs.config.rocmTargets = [
    "gfx1151"
    "gfx1201"
  ];
  users.groups.llama-cache = { };

  users.users.son-of-anton = {
    isNormalUser = true;
    description = "son-of-anton";
    extraGroups = [
      "nixconfig"
      "networkmanager"
      "wheel"
      "video"
      "render"
      "llama-cache"
    ];
    openssh.authorizedKeys.keys = personalKeys;
  };

  systemd.tmpfiles.rules = [
    "d /scratch 0775 son-of-anton users - -"
  ];

  time.timeZone = "America/Chicago";
  networking.hostName = "son-of-anton";
  system.stateVersion = "25.11";
}
