# how services.vnstat runs, as providers.services units
#
# Separated from the module's own options and configuration so that what this module asks of
# the service contract is in one place, the same way a module implementing a `providers.*`
# contract keeps its implementation in a file named for it.
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.services.vnstat;
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.vnstat = {
      inherit (cfg) user group;

      description = "vnStat network traffic monitor";
      requires = [ "tmpfiles-setup" ] ++ config.providers.services.lib.present [ "syslogd" ];

      type.service = {
        # vnstatd takes `--config`, so the generated file never needs /etc. A changed
        # configuration changes the wrapper path, which restarts the daemon; SIGHUP would
        # reread the old path captured in its argv.
        command = "${lib.getExe' cfg.wrappedPackage "vnstatd"} ${lib.escapeShellArgs cfg.extraArgs}";
      };
    };

    providers.services.tmpfiles.rules = lib.optionals (cfg.settings.DatabaseDir == "/var/lib/vnstat") [
      {
        path = cfg.settings.DatabaseDir;
        type.directory = {
          mode = "0750";
          inherit (cfg) user group;
        };
      }
    ];
  };
}
