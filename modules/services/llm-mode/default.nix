{
  config,
  lib,
  pkgs,
  ...
}:

# Which model set owns a host's GPUs. On son-of-anton: an unholy instance, a mode of its own name (`hy4.1`: Hy4.1
# flash on both R9700s + the iGPU), or a mode of services.llmMode.modes, a Radiance instance on the R9700s beside
# a gufo server on the iGPU (`dual`, `heretic`, `image`) or an unholy instance on the iGPU alone (`mistral`;
# such an instance has no mode of its own). On fiona: an eklow instance, a mode of its own name
# (one today, `qwen4`: Qwen 4 35B-A3B on the A770M). The model
# services do not start on their own; `llm-mode-boot` starts the last selected mode (or the default, also when a
# redeploy has removed or renamed the recorded one) and
# `llm-mode <mode>` switches at run time, no redeploy. `llm-mode pause` stops them all and keeps the
# selection until `llm-mode resume` or a reboot. The unholy instances and the units of `modes` they share no mode
# with also conflict in systemd, as the eklow instances do with each other, so starting one by hand stops the
# others.
let
  cfg = config.systemOptions.services.llmMode;
  svc = config.systemOptions.services;

  hasUnholy = svc.unholy.enable;
  hasEklow = svc.eklow.enable;
  # eklow's own module (inputs.eklow) declares the instances; modules/services/eklow sets them.
  eklowInstances = config.services.eklow.instances;

  pairedUnits = lib.unique (lib.concatLists (lib.attrValues cfg.modes));
  unholyUnit = name: "unholy-${name}.service";
  unholyModes = lib.optionalAttrs hasUnholy (
    lib.mapAttrs (name: _: [ (unholyUnit name) ]) (
      lib.filterAttrs (name: _: !lib.elem (unholyUnit name) pairedUnits) svc.unholy.instances
    )
  );
  # The units that share a mode of `modes` with `unit` (itself included when it is in one).
  partnersOf =
    unit: lib.unique (lib.concatLists (lib.filter (lib.elem unit) (lib.attrValues cfg.modes)));
  eklowModes = lib.optionalAttrs hasEklow (
    lib.mapAttrs (name: _: [ "eklow-${name}.service" ]) eklowInstances
  );
  modes = unholyModes // cfg.modes // eklowModes;
  allUnits = lib.unique (lib.concatLists (lib.attrValues modes));
  stateFile = "/var/lib/llm-mode/mode";
  pausedFile = "/run/llm-mode/paused";

  # unit -> port of every model server this module may start, for `llm-mode status`.
  ports =
    lib.optionalAttrs hasUnholy (
      lib.mapAttrs' (
        name: inst: lib.nameValuePair "unholy-${name}.service" inst.port
      ) svc.unholy.instances
    )
    // lib.optionalAttrs svc.radiance.enable (
      lib.mapAttrs' (
        name: inst: lib.nameValuePair "radiance-${name}.service" inst.port
      ) svc.radiance.instances
    )
    // lib.optionalAttrs svc.gufoStrix.enable (
      {
        "gufo-qwen4.service" = svc.gufoStrix.port;
      }
      // lib.optionalAttrs svc.gufoStrix.deepseek.enable {
        "gufo-deepseek.service" = svc.gufoStrix.deepseek.port;
      }
    )
    // lib.optionalAttrs hasEklow (
      lib.mapAttrs' (name: inst: lib.nameValuePair "eklow-${name}.service" inst.port) eklowInstances
    );
  endpoints = map (unit: {
    inherit unit;
    port = ports.${unit};
  }) (lib.filter (u: ports ? ${u}) allUnits);

  # How long a switch takes until the new mode answers, for the CLI's message.
  loadTimes = lib.concatStringsSep ", " (
    lib.optional hasUnholy "unholy ~1-2 min"
    ++ lib.optional (cfg.modes != { }) "radiance/gufo ~2-5 min"
    ++ lib.optional hasEklow "eklow ~15-30 s"
  );

  # Runs as root from llm-mode@MODE.service: stop the other mode's units, start this one's (without
  # blocking on their load), remember the choice for the next boot. MODE `pause` stops every unit and
  # leaves the remembered mode alone.
  switch = pkgs.writeShellScript "llm-mode-switch" ''
    set -eu
    mode=$1
    case "$mode" in
    ${lib.concatStrings (
      lib.mapAttrsToList (m: units: ''
        ${m}) want="${lib.concatStringsSep " " units}" ;;
      '') modes
    )}
      pause) want="" ;;
      *) echo "llm-mode: unknown mode '$mode' (${lib.concatStringsSep ", " (lib.attrNames modes)})" >&2; exit 2 ;;
    esac
    stop=""
    for u in ${lib.concatStringsSep " " allUnits}; do
      case " $want " in *" $u "*) ;; *) stop="$stop $u" ;; esac
    done
    # The other side must be gone before this one allocates its GPUs.
    [ -n "$stop" ] && ${pkgs.systemd}/bin/systemctl stop $stop
    if [ "$mode" = pause ]; then
      mkdir -p ${dirOf pausedFile}
      touch ${pausedFile}
      echo "llm-mode: paused"
      exit 0
    fi
    rm -f ${pausedFile}
    ${pkgs.systemd}/bin/systemctl start --no-block $want
    mkdir -p /var/lib/llm-mode
    echo "$mode" > ${stateFile}
    echo "llm-mode: $mode ($want)"
  '';

  cli = pkgs.writeShellScriptBin "llm-mode" ''
    set -u
    PATH=${
      lib.makeBinPath [
        pkgs.systemd
        pkgs.curl
        pkgs.jq
        pkgs.coreutils
      ]
    }
    status() {
      paused=""
      [ -e ${pausedFile} ] && paused=" (paused)"
      echo "mode: $(cat ${stateFile} 2>/dev/null || echo "${cfg.default} (default)")$paused"
      ${lib.concatMapStrings (e: ''
        st=$(systemctl is-active ${e.unit} 2>/dev/null)
        models=$(curl -fsS --max-time 3 http://127.0.0.1:${toString e.port}/v1/models 2>/dev/null | jq -r '[.data[].id] | join(",")' 2>/dev/null)
        printf '  %-20s %-10s :%-5s %s\n' ${e.unit} "$st" ${toString e.port} "''${models:-(not serving)}"
      '') endpoints}
    }
    cmd=''${1:-status}
    [ "$cmd" = resume ] && cmd=$(cat ${stateFile} 2>/dev/null || echo ${cfg.default})
    case "$cmd" in
      status) status ;;
      pause)
        systemctl start llm-mode@pause.service || exit $?
        echo "paused: the GPUs are free until llm-mode resume (or a reboot)"
        status ;;
      ${lib.concatStringsSep "|" (lib.attrNames modes)})
        systemctl start "llm-mode@$cmd.service" || exit $?
        echo "switched to $cmd; models load in the background (${loadTimes})"
        status ;;
      *) echo "usage: llm-mode ${lib.concatStringsSep "|" (lib.attrNames modes)}|pause|resume|status" >&2; exit 2 ;;
    esac
  '';

  # Bash completion, generated from `modes` so it can't drift from the case arm
  # above; installed through the system profile so interactive bash lazy-loads it
  # from its $XDG_DATA_DIRS/bash-completion/completions.
  completion = pkgs.runCommand "llm-mode-completions" { } ''
    mkdir -p "$out/share/bash-completion/completions"
    cat > "$out/share/bash-completion/completions/llm-mode" <<'EOF'
    _llm_mode() {
      local cur=''${COMP_WORDS[COMP_CWORD]}
      ((COMP_CWORD == 1)) || return 0
      COMPREPLY=($(compgen -W "${lib.concatStringsSep " " (lib.attrNames modes)} pause resume status" -- "$cur"))
    }
    complete -F _llm_mode llm-mode
    EOF
  '';
in
{
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = modes != { };
        message = "services.llmMode switches between model sets (unholy instances, services.llmMode.modes, eklow instances): define at least one.";
      }
      {
        assertion =
          let
            names = lib.attrNames unholyModes ++ lib.attrNames cfg.modes ++ lib.attrNames eklowModes;
          in
          lib.allUnique names
          && lib.all (
            n:
            !lib.elem n [
              "pause"
              "resume"
              "status"
            ]
          ) names;
        message = "services.llmMode: a mode name (an unholy or eklow instance's, or a key of modes) is used twice, or is pause, resume or status.";
      }
      {
        assertion = lib.all (u: config.systemd.services ? ${lib.removeSuffix ".service" u}) pairedUnits;
        message = "services.llmMode.modes names a unit no service defines: ${
          lib.concatStringsSep ", " (
            lib.filter (u: !(config.systemd.services ? ${lib.removeSuffix ".service" u})) pairedUnits
          )
        }.";
      }
      {
        assertion = modes ? ${cfg.default};
        message = "services.llmMode.default '${cfg.default}' is not a mode (${lib.concatStringsSep ", " (lib.attrNames modes)}).";
      }
    ];

    environment.systemPackages = [
      cli
      completion
    ];

    # The mode decides what runs; none of the model services starts on its own.
    systemd.services = lib.mkMerge [
      (lib.genAttrs (map (lib.removeSuffix ".service") allUnits) (_: {
        wantedBy = lib.mkForce [ ];
      }))
      (lib.optionalAttrs (hasUnholy && pairedUnits != [ ]) (
        lib.mapAttrs' (
          name: _:
          lib.nameValuePair "unholy-${name}" {
            conflicts = lib.subtractLists (partnersOf (unholyUnit name)) pairedUnits;
          }
        ) svc.unholy.instances
      ))
      {
        "llm-mode@" = {
          description = "Switch ${config.networking.hostName}'s GPUs to the %i model set";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${switch} %i";
          };
        };

        llm-mode-boot = {
          description = "Start the last selected LLM mode";
          after = [ "network.target" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = pkgs.writeShellScript "llm-mode-boot" ''
              mode=$(cat ${stateFile} 2>/dev/null || true)
              # A mode recorded before a redeploy removed or renamed it (or none): the default.
              case "$mode" in
                ${lib.concatStringsSep "|" (lib.attrNames modes)}) ;;
                *) mode=${cfg.default} ;;
              esac
              exec ${switch} "$mode"
            '';
          };
        };
      }
    ];

    # Managers switch modes and stop/start the model services without sudo.
    security.polkit.extraConfig = lib.mkIf (cfg.managers != [ ]) ''
      polkit.addRule(function (action, subject) {
        if (action.id == "org.freedesktop.systemd1.manage-units" &&
            ${builtins.toJSON cfg.managers}.indexOf(subject.user) >= 0) {
          var unit = action.lookup("unit");
          if (${builtins.toJSON allUnits}.indexOf(unit) >= 0 ||
              ${
                builtins.toJSON (map (m: "llm-mode@${m}.service") (lib.attrNames modes ++ [ "pause" ]))
              }.indexOf(unit) >= 0) {
            return polkit.Result.YES;
          }
        }
      });
    '';
  };
}
