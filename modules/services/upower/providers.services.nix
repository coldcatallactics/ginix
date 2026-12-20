# services.upower as providers.services units.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.upower;
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.upower = {
      description = "daemon for power management";

      # the bus it is reached over, and the logger
      requires = [
        "tmpfiles-setup"
      ]
      ++ config.providers.services.lib.present [
        "syslogd"
        "dbus"
        "polkit"
      ];

      type.service = {
        # its own /etc: upowerd reads its configuration only from the fixed path
        etc = cfg.etcProjection;

        command = "${cfg.package}/libexec/upowerd";
      };
    };
  };
}
