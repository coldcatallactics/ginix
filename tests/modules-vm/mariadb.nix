# mariadb serves with its configuration only in the store
#
# The daemon, bootstrap helper and client tools are wrapped around a generated my.cnf. The
# daemon must read that file alone; clients must still add it before the user's ~/.my.cnf,
# which is what they did when the generated configuration was /etc/my.cnf.
{
  lib,
  pkgs,
  backend,
  ...
}:
let
  coreLib = import ../providers/core/lib.nix { inherit pkgs lib; };
in
{
  name = "modules.mariadb-${backend}";

  nodes.machine =
    { config, ... }:
    {
      imports = [ (import ./base.nix { inherit backend; }) ];

      services.mariadb.enable = true;
      services.mariadb.settings.client.user = "from-generated";

      # The test network has no default route; network-online would hold the boot open
      # forever, so s6-rc would still be starting when the test tries to power off.
      providers.services.units.network-online.enable = false;
      providers.services.units.booted = coreLib.bootedUnit config.providers.services.units;
    };

  testScript = ''
    machine.start()
    machine.wait_until_succeeds("test -e ${coreLib.bootedMarker}", timeout=240)
    machine.wait_until_succeeds("test -e /etc/passwd", timeout=240)

    with subtest("mariadb serves without a configuration file in /etc"):
        machine.fail("test -e /etc/my.cnf")
        machine.wait_until_succeeds("test -S /run/mysqld/mysqld.sock", timeout=180)
        machine.wait_until_succeeds(
            "mariadb --protocol=socket -uroot -e 'select 1'", timeout=60
        )

    with subtest("clients still read ~/.my.cnf while the daemon does not"):
        machine.succeed("mkdir -p /tmp/home")
        machine.succeed("printf '[client]\\nuser=from-home\\n' > /tmp/home/.my.cnf")

        client = machine.succeed("HOME=/tmp/home mariadb --print-defaults")
        assert "--user=from-generated" in client, client
        assert "--user=from-home" in client, client

        server = machine.succeed("HOME=/tmp/home mariadbd --print-defaults")
        assert "--datadir=/var/lib/mariadb" in server, server
        assert "--user=from-home" not in server, server

    machine.shutdown()
  '';
}
