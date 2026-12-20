# services.iwd as providers.services units
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.iwd;
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.iwd = {
      description = "wireless service";

      # its state, the bus it is driven over, the logger, and the firewall where there is one
      requires = [
        "tmpfiles-setup"
      ]
      ++ config.providers.services.lib.present [
        "dbus"
        "syslogd"
        "nftables"
      ];

      # iwd runs resolvconf by name when it has one
      path = lib.optional config.programs.resolvconf.enable config.programs.resolvconf.package;

      # its own /etc: a settings change builds a new projection, whose path
      # in the command counts as a change and restarts the daemon
      type.service.etc = cfg.etcProjection;

      type.service.command = "${cfg.package}/libexec/iwd${lib.optionalString cfg.debug " -d"}";
    };

    providers.services.tmpfiles.rules = [
      {
        path = "/var/lib/iwd";
        type.directory.mode = "0700";
      }
    ];
  };
}
