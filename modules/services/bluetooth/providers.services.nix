# how services.bluetooth runs, as providers.services units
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
  cfg = config.services.bluetooth;

  # bluetoothd reads the config named by `--configfile`; baking the generated file into the
  # wrapper removes the /etc/bluetooth/main.conf dependency.
  wrappedPackage = wrapPackage {
    inherit (cfg) package;
    wrappers."libexec/bluetooth/bluetoothd".args = [
      "--configfile=${toString cfg.configFile}"
    ];
  };
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.bluetooth = {
      description = "bluetooth service";

      # the bus, which is how it is reached, and the logger
      requires = [
        "tmpfiles-setup"
      ]
      ++ config.providers.services.lib.present [
        "syslogd"
        "dbus"
      ];

      type.service.command =
        "${wrappedPackage}/libexec/bluetooth/bluetoothd" + lib.optionalString cfg.debug " -d";
    };
  };
}
