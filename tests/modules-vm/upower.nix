# upower reads its configuration from the store, and D-Bus activates the wrapped daemon
#
# upowerd looks for its configuration at a fixed path under /etc unless
# UPOWER_CONF_FILE_NAME says otherwise, and its D-Bus activation file names the package's
# daemon directly. Both have to be rewritten together: installing an unrewritten package
# beside the rewritten one leaves D-Bus finding the original service file first.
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
  name = "modules.upower-${backend}";

  nodes.machine =
    { config, ... }:
    {
      imports = [ (import ./base.nix { inherit backend; }) ];

      services.upower.enable = true;

      # The test network has no default route; network-online would hold the boot open
      # forever, so s6-rc would still be starting when the test tries to power off.
      providers.services.units.network-online.enable = false;
      providers.services.units.booted = coreLib.bootedUnit config.providers.services.units;
    };

  testScript = ''
    machine.start()
    machine.wait_until_succeeds("test -e ${coreLib.bootedMarker}", timeout=240)
    machine.wait_until_succeeds("test -e /etc/passwd", timeout=240)

    with subtest("upowerd reads its configuration from the wrapper, not /etc"):
        machine.fail("test -e /etc/UPower")
        machine.wait_until_succeeds("pgrep -x upowerd", timeout=120)
        env = machine.succeed(
            "tr '\\0' '\\n' < /proc/$(pgrep -x upowerd)/environ"
            " | grep '^UPOWER_CONF_FILE_NAME=/nix/store/'"
        ).strip()
        assert env.startswith("UPOWER_CONF_FILE_NAME=/nix/store/"), env
        assert env.endswith("-UPower.conf"), env

    with subtest("the D-Bus activation file D-Bus scans first runs the wrapper"):
        # Walk the service directories in the order system.conf gives them, which is the
        # order dbus-daemon itself uses. Every UPower service file found must be the
        # rewritten one; in particular the one system-path contributes must not name the
        # original package.
        execs = machine.succeed(
            """
            for dir in $(tr '<' '\\n' < /etc/dbus-1/system.conf \
                | awk -F'>' '/^servicedir>/ { print $2 }'); do
              file="$dir/org.freedesktop.UPower.service"
              if [ -e "$file" ]; then
                awk -F= '$1 == "Exec" { print $2 }' "$file"
              fi
            done
            """
        ).strip().splitlines()
        assert execs, "no D-Bus service file for UPower was found"
        assert all("-upower-wrapped/" in line for line in execs), execs

    machine.shutdown()
  '';
}
