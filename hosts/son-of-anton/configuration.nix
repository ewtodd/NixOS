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
      # The SATA RAID 0, not the NVMe (/scratch).
      snapshotDir = "/work/unholy-snapshots";
      instances.ds4 = {
        model = "/scratch/dsv4-ve";
        servedModelName = "dsv4-flash";
        port = 8200;
        kvTokens = 1572864;
        maxModelLen = 786432;
        maxNumSeqs = 8;
        specDrafts = 5;
        prefixSnapshots = 64;
        diskSnapshots = 1024;
      };
      instances.glm = {
        model = "/scratch/models/glm53-flash-exl3-4.05bpw";
        servedModelName = "glm5.3-flash";
        # Not 8300: unholy's development servers (tools/box) use it.
        port = 8250;
        kvTokens = 1048576;
        maxModelLen = 786432;
        maxNumSeqs = 8;
        maxBatchTokens = 3072;
        specDrafts = 1;
        prefixSnapshots = 64;
        diskSnapshots = 256;
      };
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
        diskSnapshots = 256;
        # --routing-log: the experts each run picks, kept beside its disk snapshots; half of the next start's
        # placement of hot experts on the cards (the other half the package's profile).
        extraFlags = [
          "--apu-experts-gguf /scratch/models/hy4-flash-angelslim/Hy4-flash-SPARK-4Bit.gguf"
          "--expert-cache 32"
          "--routing-log /work/unholy-snapshots/hy4/routing-log.txt"
        ];
      };
    };
    services.radiance = {
      enable = true;
      lanExpose = true;
      model = "/scratch/models/rad/swift15-27b-fp8-df2.rad";
      servedModelName = "qwen3.8-27b";
      maxModelLen = 352256;
      ropeScaling = "yarn:1.34375";
      maxNumSeqs = 8;
      kvCacheDtype = "bf16";
      prefixCacheMib = 0;
      # Host RAM is for the APU engine: the embedding table stays in VRAM and only
      # 8 snapshots (1.2 GiB) are pinned; what they evict spills to /work. Not 0:
      # the disk tier only takes RAM's evictions, so 0 slots means no prefix hits.
      extraFlags = [ "--embedding-placement vram" ];
      checkpointSlots = 8;
      checkpointDir = "/work/radiance-checkpoints";
      diskCheckpoints = 64;
      # Flags from Radiance's deploy/compose files for each container.
      variants = {
        # Gemma 4 31B-it with its refusals removed by Heretic's ARA, int8 trunk (keptn/gemma4-31b-heretic-ara-i8g).
        # The full 262144 context needs --max-num-seqs 2.
        heretic = {
          model = "/scratch/models/rad/gemma4-31b-heretic-ara-i8g/gemma4-31b-heretic-ara-i8g.rad";
          servedModelName = "gemma4-31b-heretic";
          port = 8110;
          extraFlags = [
            "--max-num-seqs 8"
            "--max-model-len 65536"
            "--kv-cache-dtype fp8"
            "--num-speculative-tokens 3"
            "--max-num-batched-tokens 2048"
            "--vision-tower-placement ram"
            "--temp 1.0"
            "--top-p 0.95"
            "--top-k 64"
          ];
        };
        # Qwen-Image 2.1 Turbo (StillDeadcode/radiance-qwen-image-2.1-turbo-fp8): OpenAI's images API,
        # /v1/images/generations and /v1/images/edits.
        image = {
          model = "/scratch/models/rad/qwen-image-2.1-turbo-fp8/qwen-image-2.1-turbo-fp8.rad";
          servedModelName = "qwen-image-2.1-turbo";
          port = 8120;
          extraFlags = [ "--tp-wire wht6" ];
        };
      };
    };
    services.gufoStrix = {
      enable = true;
      lanExpose = true;
      model = "/scratch/models/gufo/swift15-flash-next/Swift-1.5-Qwen3.8-Flash-Next-UD-Q4_K_XL-layout.gguf";
      mtpModel = "/scratch/models/gufo/qwen3.8-flash-next/mtp-Qwen3.8-Flash-Next-shared-Q8_0.gguf";
      draftTokens = 5;
      mmproj = "/scratch/models/gufo/swift15-flash-next/mmproj-Swift-1.5-Qwen3.8-Flash-Next-BF16.gguf";
      sessions = 2;
      context = 262144;
      yarn = false;
      diskCacheDir = "/scratch/gufo-cache";
      diskCacheBytes = 64 * 1024 * 1024 * 1024;
      logProgress = true;
      deepseek = {
        enable = true;
        # Shard 6 is Unsloth's engram/ IQ4_NL table stamped as shard 6 of 6 (their set_split.py), not the
        # Q5_K table the build ships with: the extension's maintainer measures UD-IQ2_XXS with IQ4_NL, and
        # Engram precision moved no score.
        model = "/scratch/models/dsv41-flash-1017/UD-IQ2_XXS/DeepSeek-V4.1-Flash-1017-UD-IQ2_XXS-00001-of-00006.gguf";
        # Lucebox's, the extension's recommended drafter: same acceptance as Unsloth's Q8_0, 2.7 GiB smaller.
        dsparkModel = "/scratch/models/dsv41-flash-1017/DeepSeek-V4.1-Flash-1017-DSpark-draft-Q2K-Q4K.gguf";
        mmproj = "/scratch/models/dsv41-flash-1017/mmproj-BF16.gguf";
        # Estimated 3-5 GiB of RAM left free beside Radiance, which pins no host RAM since 4cbf5058.
        # Without a cap the cache leaves 2 GiB. 92 GiB holds about 63% of the 146 GiB of experts, most used first.
        expertCacheBytes = 92 * 1024 * 1024 * 1024;
      };
    };
    services.llmMode = {
      enable = true;
      default = "ds4";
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
