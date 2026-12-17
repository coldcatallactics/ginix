# how services.docker runs, as providers.services units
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
  cfg = config.services.docker;

  # dockerd takes the daemon configuration file on its command line; baking it into the
  # wrapper means there is no /etc/docker/daemon.json to carry or keep in step.
  wrappedPackage = wrapPackage {
    inherit (cfg) package;
    wrappers."bin/dockerd".args = [
      "--config-file=${toString cfg.configFile}"
    ];
  };
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.docker = {
      description = "docker daemon";

      # `hook/net/up` was a finit hook condition, which nothing else has; `network-online` is
      # the portable unit meaning the same. The logger, and the firewall where there is one,
      # since docker writes rules of its own into it.
      requires = [
        "tmpfiles-setup"
        "network-online"
      ]
      ++ config.providers.services.lib.present [
        "syslogd"
        "nftables"
      ];

      # dockerd runs modprobe and the configured extra packages by name
      path = [ pkgs.kmod ] ++ cfg.extraPackages;

      type.service = {
        command = "${lib.getExe' wrappedPackage "dockerd"} ${lib.escapeShellArgs cfg.extraArgs}";

        # No `reload`: SIGHUP would keep the old wrapper's daemon.json path in argv, and many
        # daemon.json fields require a restart anyway. The changing wrapper path restarts it.

        # dockerd speaks sd_notify; where the implementation cannot observe it, the daemon is
        # taken as ready once spawned
        readiness = [
          "notify"
          "fork"
        ];
      };
    };
  };
}
