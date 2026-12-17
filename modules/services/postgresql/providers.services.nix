# how services.postgresql runs, as providers.services units
#
# Separated from the module's own options and configuration so that what this module asks of
# the service contract is in one place, the same way a module implementing a `providers.*`
# contract keeps its implementation in a file named for it.
{
  config,
  pkgs,
  lib,
  wrapPackage,
  ...
}:
let
  cfg = config.services.postgresql;

  # postgres takes the configuration file on the command line; the generated file names the
  # hba and ident files under /nix/store as well, so none of the three needs /etc.
  wrappedPackage = wrapPackage {
    inherit (cfg) package;
    wrappers."bin/postgres".args = [
      "--config-file=${toString cfg.configFile}"
    ];
  };
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.postgresql-initdb = lib.mkIf cfg.initdb.enable {
      description = "create the postgresql cluster";

      inherit (cfg) user group;
      # the data directory, which is on a mounted filesystem
      requires = [ "tmpfiles-setup" ];

      type.oneshot.command = pkgs.writeShellScript "postgresql-initdb.sh" ''
        if [ ! -f "${cfg.dataDir}/PG_VERSION" ]; then
          ${lib.getExe' cfg.package "initdb"} ${lib.escapeShellArgs cfg.initdb.extraArgs} ${cfg.dataDir}
        fi
      '';
    };

    providers.services.units.postgresql = {
      description = "postgresql database service";

      inherit (cfg) user group;

      # the cluster, its directories, the logger, and the firewall where there is one
      requires = [
        "tmpfiles-setup"
      ]
      ++ lib.optional cfg.initdb.enable "postgresql-initdb"
      ++ config.providers.services.lib.present [
        "syslogd"
        "nftables"
      ];

      # `kill = 120` was finit's; a database is the case the option was written for. A
      # checkpoint on shutdown can take minutes on a large cluster, and being killed part way
      # through one is how a cluster comes back needing recovery.
      type.service.stopTimeout = 120;

      type.service = {
        command = "${lib.getExe' wrappedPackage "postgres"} " + lib.escapeShellArgs cfg.extraArgs;

        # No `reload`: SIGHUP rereads the config path captured in the running process's argv,
        # which is the old wrapper's store path. Restarting picks up the new config files.
      };

      path = [ cfg.package ];
    };

    providers.services.tmpfiles.rules = [
      {
        path = "/run/postgresql";
        type.directory = { inherit (cfg) user group; };
      }
    ]
    ++ lib.optionals (cfg.dataDir == "/var/lib/postgresql/${cfg.package.psqlSchema}") (
      map
        (path: {
          inherit path;
          type.directory = {
            mode = "0750";
            inherit (cfg) user group;
          };
        })
        [
          "/var/lib/postgresql"
          "/var/lib/postgresql/${cfg.package.psqlSchema}"
        ]
    );
  };
}
