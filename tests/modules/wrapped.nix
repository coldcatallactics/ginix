# wrapped services keep their configuration out of /etc and rebuild their commands when
# the configuration changes
#
# The provider matrix checks that a module's units fit the contract; this checks the other
# half of the wrapper conversion, which is easy to lose when a module is edited: the unit
# must point at a wrapper whose path depends on the generated configuration, and the old
# service-specific /etc entry must stay gone. A comparison of two evaluations is enough - no
# daemon has to run for the wrapper path to change, and the path is what the switch engine
# fingerprints.
{
  lib,
  pkgs,
  testLib,
  evalPkgs,
}:
let
  cases = {
    avahi = {
      unit = "avahi-daemon";
      base = {
        services.avahi.enable = true;
      };
      changed = {
        services.avahi.settings.server.use-ipv6 = false;
      };
      forbiddenEtc = "avahi/avahi-daemon.conf";
    };

    bluetooth = {
      unit = "bluetooth";
      base = {
        services.bluetooth.enable = true;
      };
      changed = {
        services.bluetooth.settings.General.ControllerMode = "le";
      };
      forbiddenEtc = "bluetooth/main.conf";
    };

    docker = {
      unit = "docker";
      base = {
        services.docker.enable = true;
      };
      changed = {
        services.docker.settings.live-restore = true;
      };
      forbiddenEtc = "docker/daemon.json";
    };

    forgejo-runner = {
      unit = "forgejo-runner";
      base = {
        services.forgejo-runner.enable = true;
      };
      changed = {
        services.forgejo-runner.settings.runner.capacity = 2;
      };
      forbiddenEtc = "forgejo-runner/config.yml";
    };

    lemurs = {
      unit = "tty-tty7";
      base = {
        services.lemurs.enable = true;
      };
      changed = {
        services.lemurs.settings.extra = "changed";
      };
      forbiddenEtc = "lemurs/config.toml";
    };

    mariadb = {
      unit = "mariadb";
      base = {
        services.mariadb.enable = true;
      };
      changed = {
        services.mariadb.settings.mysqld.max_connections = 42;
      };
      forbiddenEtc = "my.cnf";
    };

    openssh = {
      unit = "sshd";
      base = {
        services.openssh.enable = true;
      };
      changed = {
        services.openssh.settings.PasswordAuthentication = false;
      };
      forbiddenEtc = "ssh/sshd_config";
    };

    postgresql = {
      unit = "postgresql";
      base = {
        services.postgresql = {
          enable = true;
          package = evalPkgs.postgresql;
        };
      };
      changed = {
        services.postgresql.settings.max_connections = 42;
      };
      forbiddenEtc = "postgresql";
    };

    upower = {
      unit = "upower";
      base = {
        services.upower.enable = true;
      };
      changed = {
        services.upower.settings.UPower.PercentageLow = "10.0";
      };
      forbiddenEtc = "UPower/UPower.conf";
    };

    vector = {
      unit = "vector";
      base = {
        services.vector.enable = true;
      };
      changed = {
        services.vector.settings.extra = "changed";
      };
      forbiddenEtc = "vector/vector.toml";
    };

    vnstat = {
      unit = "vnstat";
      base = {
        services.vnstat.enable = true;
      };
      changed = {
        services.vnstat.settings.Interface = "eth0";
      };
      forbiddenEtc = "vnstat.conf";
    };
  };

  evaluate =
    spec: extra:
    (testLib.evalNode "machine" (
      lib.recursiveUpdate (lib.recursiveUpdate {
        providers.services.backend = "finit";
        services.getty.enable = true;
        services.mdevd.enable = true;
      } spec.base) extra
    )).config;

  discard = value: builtins.unsafeDiscardStringContext (toString value);

  commandOf =
    config: unit:
    let
      u = config.providers.services.units.${unit};
    in
    u.type.service.command or u.type.oneshot.command or "";

  etcHas =
    config: path:
    lib.any (name: name == path || lib.hasPrefix "${path}/" name) (
      lib.attrNames config.environment.etc
    );

  failures = lib.concatLists (
    lib.mapAttrsToList (
      name: spec:
      let
        before = evaluate spec { };
        after = evaluate spec spec.changed;

        oldCommand = discard (commandOf before spec.unit);
        newCommand = discard (commandOf after spec.unit);
        oldConfig = discard (
          lib.getAttrFromPath [
            "services"
            name
            "configFile"
          ] before
        );
        newConfig = discard (
          lib.getAttrFromPath [
            "services"
            name
            "configFile"
          ] after
        );
      in
      lib.optional (
        oldCommand == newCommand
      ) "${name}: changing settings did not change the unit command (${newCommand})"
      ++ lib.optional (
        oldConfig == newConfig
      ) "${name}: changing settings did not change the generated config path (${newConfig})"
      ++ lib.optional (etcHas before spec.forbiddenEtc) "${name}: still writes ${spec.forbiddenEtc} to environment.etc"
    ) cases
  );
in
pkgs.runCommand "check-wrapped-services" { } (
  if failures == [ ] then
    "touch $out"
  else
    ''
      echo "wrapped services do not behave as expected:" >&2
      ${lib.concatMapStringsSep "\n" (m: "echo ${lib.escapeShellArg m} >&2") failures}
      exit 1
    ''
)
