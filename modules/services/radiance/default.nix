{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  cfg = config.systemOptions.services.radiance;
  yaml = pkgs.formats.yaml { };

  # Built from source by radiance-nix against the TheRock ROCm 10.1 SDK unholy pins (the flake input follows
  # it), so both engines share one SDK in the store.
  radiance = inputs.radiance-nix.lib.${pkgs.stdenv.hostPlatform.system}.mkRadiance { inherit pkgs; };

  host = if cfg.lanExpose then "0.0.0.0" else "127.0.0.1";

  # Takes an instance; returns its radiance.yaml, serving the one model under its servedModelName.
  configFile =
    name: inst:
    yaml.generate "radiance-${name}.yaml" (
      {
        server = {
          inherit host;
          inherit (inst) port;
        };
        models.${inst.servedModelName} = {
          tp = 2;
        }
        // inst.settings
        // {
          inherit (inst) model;
        };
      }
      // lib.optionalAttrs (inst.memory != { }) { inherit (inst) memory; }
    );

  checkpointDir = inst: inst.settings."checkpoint-dir" or null;

  units = lib.mapAttrsToList (name: _: "radiance-${name}.service") cfg.instances;
in
{
  config = lib.mkIf cfg.enable {
    systemOptions.firewall.allowFrom = lib.mkIf cfg.lanExpose (
      lib.genAttrs (lib.mapAttrsToList (_: inst: toString inst.port) cfg.instances) (
        _: config.systemOptions.llmServerClients
      )
    );

    # The checkpoint files live on /work (the SATA array); the service user owns their directories.
    systemd.tmpfiles.rules = lib.concatLists (
      lib.mapAttrsToList (
        _: inst:
        lib.optional (checkpointDir inst != null) "d ${checkpointDir inst} 0750 ${cfg.user} users - -"
      ) cfg.instances
    );

    systemd.services = lib.mapAttrs' (
      name: inst:
      lib.nameValuePair "radiance-${name}" {
        description = "Radiance inference server (${inst.servedModelName})";
        after = [ "network.target" ];
        wantedBy = [ "multi-user.target" ];
        conflicts = lib.remove "radiance-${name}.service" units;
        unitConfig = lib.mkIf (checkpointDir inst != null) {
          RequiresMountsFor = [ (checkpointDir inst) ];
        };

        environment = {
          # ROCr's mask, not HIP's: Radiance's backend initializes HSA, which opens every GPU agent HIP_VISIBLE_DEVICES
          # leaves visible to it (a context on the iGPU beside gufo); HIP's ordinals then count only these.
          ROCR_VISIBLE_DEVICES = cfg.devices;
          # What Radiance's container image sets: the HIP runtime's defaults cap one allocation, and the
          # heap, below what the placement plan hands out (docs/DOCKER.md).
          GPU_MAX_ALLOC_PERCENT = "100";
          GPU_MAX_HEAP_SIZE = "100";
        }
        // inst.extraEnv;

        serviceConfig = {
          Type = "simple";
          ExecStart = "${radiance}/bin/radiance --config ${configFile name inst}";
          # A GPU fault ends the process; come back up. A stop (systemctl stop, a Conflicts= from the
          # other mode) is not a failure and stays stopped.
          Restart = "always";
          RestartSec = 5;
          TimeoutStartSec = "15min";
          # SIGTERM finishes the step in flight and releases the cards.
          TimeoutStopSec = 60;
          User = cfg.user;
          SupplementaryGroups = [
            "video"
            "render"
          ];
          # Pinned host memory (the n-gram, embedding and checkpoint tiers and the load window).
          LimitMEMLOCK = "infinity";
        };
      }
    ) cfg.instances;
  };
}
