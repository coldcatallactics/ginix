# postgresql serves from store-resident configuration
#
# The server, its hba and ident files, and the generated postgresql.conf are all in the
# store and named on the wrapper's command line. Starting a cluster and accepting a local
# peer-authenticated connection shows all three were found without /etc/postgresql.
{
  pkgs,
  lib,
  backend,
  ...
}:
let
  coreLib = import ../providers/core/lib.nix { inherit pkgs lib; };
in
{
  name = "modules.postgresql-${backend}";

  nodes.machine =
    { config, ... }:
    {
      imports = [ (import ./base.nix { inherit backend; }) ];

      services.postgresql = {
        enable = true;
        package = pkgs.postgresql;
      };

      # The test network has no default route; network-online would hold the boot open
      # forever, so s6-rc would still be starting when the test tries to power off.
      providers.services.units.network-online.enable = false;
      providers.services.units.booted = coreLib.bootedUnit config.providers.services.units;
    };

  testScript = ''
    machine.start()
    machine.wait_until_succeeds("test -e ${coreLib.bootedMarker}", timeout=240)
    machine.wait_until_succeeds("test -e /etc/passwd", timeout=240)

    with subtest("postgresql runs without configuration files in /etc"):
        machine.fail("test -e /etc/postgresql")
        machine.wait_until_succeeds(
            "test -S /run/postgresql/.s.PGSQL.5432", timeout=180
        )

    with subtest("the store pg_hba.conf and pg_ident.conf permit a local connection"):
        out = machine.succeed(
            "su postgres -s /bin/sh -c "
            "'psql -h /run/postgresql -U postgres -d postgres -tAc \"select 1\"'"
        ).strip()
        assert out == "1", out

    machine.shutdown()
  '';
}
