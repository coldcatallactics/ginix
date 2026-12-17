# how services.vector runs, as providers.services units
#
# Separated from the module's own options and configuration so that what this module asks of
# the service contract is in one place, the same way a module implementing a `providers.*`
# contract keeps its implementation in a file named for it.
{
  config,
  lib,
  wrapPackage,
  ...
}:
let
  cfg = config.services.vector;

  # vector takes `--config-toml` instead of reading /etc/vector/vector.toml when given one.
  wrappedPackage = wrapPackage {
    inherit (cfg) package;
    wrappers."bin/vector".args = [
      "--config-toml"
      (toString cfg.configFile)
    ];
  };
in
{
  config = lib.mkIf cfg.enable {
    providers.services.units.vector = {
      inherit (cfg) user group;

      description = "observability data pipeline";

      requires = [
        "tmpfiles-setup"
      ]
      ++ config.providers.services.lib.present [
        "syslogd"
      ];

      type.service = {
        command = lib.getExe wrappedPackage;
      };

      environment = lib.optionalAttrs cfg.debug {
        VECTOR_LOG = "debug";
      };
    };

    providers.services.tmpfiles.rules = lib.optional (cfg.dataDir == "/var/lib/vector") {
      path = cfg.dataDir;
      type.directory = {
        mode = "0700";
        inherit (cfg) user group;
      };
    };
  };
}
