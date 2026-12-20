# how services.avahi runs, as providers.services units
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.avahi;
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
        # its own /etc: the daemon reads its configuration only from the
        # fixed path. No reload: a reread would see the old projection, so
        # a configuration change restarts the unit (the projection path is
        # in the command), losing published records until they re-announce
        etc = cfg.etcProjection;

        command = lib.escapeShellArgs ([ (lib.getExe' cfg.package "avahi-daemon") ] ++ cfg.extraArgs);
      };
    };
  };
}
