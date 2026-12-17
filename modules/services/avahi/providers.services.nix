# how services.avahi runs, as providers.services units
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
  cfg = config.services.avahi;

  # avahi-daemon reads /etc/avahi/avahi-daemon.conf only when no file is named, and the
  # command line has `-f`/`--file` exactly for this.
  wrappedPackage = wrapPackage {
    inherit (cfg) package;
    wrappers."bin/avahi-daemon".args = [
      "--file=${toString cfg.configFile}"
    ];
  };
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.avahi-daemon = {
      description = "avahi daemon service";

      # the bus, the logger, and the firewall where there is one; and the hostname, which is
      # what it announces
      requires = [
        "tmpfiles-setup"
        "set-hostname"
      ]
      ++ config.providers.services.lib.present [
        "dbus"
        "syslogd"
        "nftables"
      ];

      type.service = {
        # A changed config changes the wrapper path, so the daemon is restarted. avahi-daemon
        # -r/SIGHUP only reloads static services; it does not reread avahi-daemon.conf.
        command = lib.escapeShellArgs ([ (lib.getExe' wrappedPackage "avahi-daemon") ] ++ cfg.extraArgs);
      };
    };
  };
}
