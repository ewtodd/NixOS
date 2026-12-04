{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

# eklow (github.com/ewtodd/eklow, ~/Software/eklow) on the Arc A770M: one engine serving fiona's chat model, Qwen 4
# 35B-A3B (`qwen4`, eklow-qwen4.service, an `llm-mode` of its name in modules/services/llm-mode), on the port maitred's
# eklow upstream names (8081), and beside it EmbeddingGemma 2 (embed's port, 8082) and Qwen3-Reranker (8085). Thinking
# Machines' Inkling 2 Mini was fiona's model from 2026-11-25 until the owner stopped it for Qwen 4's port on 2026-12-03;
# NVIDIA's Nemotron-3.5-Bolt-E4B before it, from 2026-11-10; Sage-A1.5 (Qwen3.6-35B-A3B) before that, until 2026-11-11.
# The service is eklow's own NixOS module; this sets the models, the house's window and exposure.
let
  cfg = config.systemOptions.services.eklow;
  eklowPkgs = inputs.eklow.packages.${pkgs.stdenv.hostPlatform.system};
in
{
  imports = [ inputs.eklow.nixosModules.default ];

  config = lib.mkIf cfg.enable {
    services.eklow = {
      enable = true;
      host = if cfg.lanExpose then "0.0.0.0" else "127.0.0.1";
      # eklow built on its own nixpkgs (intel-llvm 7.1.1), the toolchain its checks ran on: built with the fleet's
      # (7.2.0, 2026-11-02) it ran 6-9% slower and found 0.8 GiB less card memory free after loading.
      package = eklowPkgs.default;
      # Image inputs to /v1/embeddings.
      embedMmproj = pkgs.fetchurl {
        name = "mmproj-embeddinggemma-2-Q8_0.gguf";
        url = "https://huggingface.co/ggml-org/embeddinggemma-2-GGUF/resolve/58faf90940886df2d62be555c8765d00dac362c5/mmproj-embeddinggemma-2-Q8_0.gguf";
        sha256 = "c4a8a52691ecef40618438928bdf9e68379b854e24166f292592353db0aab64f";
      };

      instances.qwen4 = {
        # Unsloth's UD-Q4_K_M (eklow nix/models.nix: both shards; the second is the n-gram embedding table, read from the
        # NVMe as needed), the file fiona's sandboxed replay scored 109 of 126 on llama.cpp at its default effort, high
        # (Inkling 110, Qwen3.8-27B 122; xhigh 102). Through eklow with images and the MTP draft on: 44 of 48 on the replay's
        # first set, no failed request (eklow DECISIONS 2026-12-04, "the functional sign-off"). The experts the card has no
        # room for run on fiona's CPU, chosen by the routing profile of real conversations the package ships.
        model = "${eklowPkgs.qwen4-35b-a3b}/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf";
        # Its vision tower (F16), for image_url parts: images of up to 1,024 tokens, larger ones resized down.
        mmproj = eklowPkgs.qwen4-35b-a3b-mmproj;
        # Its own MTP head as a lossless draft, one token a verify (~1.9 tokens a verify on house replies, decode ~1.4-1.5x;
        # eklow DECISIONS 2026-12-04, "Qwen 4 Q6"); a request sends "speculative": false to decode plain.
        mtp = 1;
        alias = "qwen4-35b-a3b";
        expertProfile = "${eklowPkgs.default}/share/eklow/qwen4-35b-a3b-experts.json";
        port = 8081;
        slots = 2;
        # Its sparse attention keeps the K/V in host memory (int8 keys, fp16 values: 4.7 GB pinned at 300,000 positions),
        # with the blocks it picks cached on the card. The two slots, up to 262,144 positions each, share the pool: when a
        # conversation needs room, snapshots and idle slots give theirs up first, then another request still in its prompt
        # waits, and failing that the other request ends with "length".
        kvPool = 300000;
      };

      # No end-of-turn checker (vega's System One, until 2026-11-24): unused, and its 1.2 GiB on the card would hold
      # several hundred of Qwen 4's experts. Its policy stays in secrets/.
      reranker.model = eklowPkgs.qwen3-reranker;

      # Bolt's disk prefix cache (eklow DECISIONS 2026-11-22): Qwen 4 keeps none (its DeltaNet states and K/V are rewound
      # from snapshots in host memory), and eklow-server refuses the flag for it. Bolt's pages stay in
      # /var/lib/private/eklow-bolt until deleted.
      prefixCache = {
        enable = false;
        keyFile = config.age.secrets.eklow-prefix-cache-key.path;
      };
    };

    # The cache's pages are chats, so its key is kept encrypted (secrets/agenix-rules.nix).
    age.secrets =
      lib.genAttrs
        [
          "eklow-prefix-cache-key"
        ]
        (name: {
          file = ../../../secrets + "/${name}.age";
          mode = "0400";
        });

    systemOptions.firewall.allowFrom =
      let
        eklow = config.services.eklow;
      in
      lib.mkIf cfg.lanExpose (
        lib.genAttrs (map toString (
          lib.mapAttrsToList (_: inst: inst.port) eklow.instances
          ++ lib.optional (eklow.embedModel != null) eklow.embedPort
          ++ lib.optional (eklow.checker.reader != null) eklow.checker.port
          ++ lib.optional (eklow.reranker.model != null) eklow.reranker.port
        )) (_: config.systemOptions.llmServerClients)
      );
  };
}
