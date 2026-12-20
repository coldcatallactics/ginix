# converted services run - from a store-path flag or a projected /etc - and
# none of their configuration is landed in the global /etc any more
#
# Two classes, one assertion each: flag-based daemons (bluetooth, dnsmasq,
# vnstat) read their generated config by store path; fixed-path daemons
# (avahi, udisks2, upower, elogind, sshguard, acpid, syslogd) read theirs
# from a projection bind-mounted over /etc by etc-exec. What they share is
# the absence: no farm entries for any of them.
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
  name = "modules.etc-projection-${backend}";

  nodes.machine =
    { config, ... }:
    {
      imports = [ (import ./base.nix { inherit backend; }) ];

      time.timeZone = "UTC";

      services = {
        dbus.enable = true;
        avahi.enable = true;
        udisks2.enable = true;
        upower.enable = true;
        elogind.enable = true;
        bluetooth.enable = true;
        dnsmasq.enable = true;
        vnstat = {
          enable = true;
          settings.Interface = "lo";
        };
        sshguard = {
          enable = true;
          settings.FILES = [ "/var/log/auth.log" ];
        };
        acpid = {
          enable = true;
          handlers.power = {
            event = "button/power.*";
            action = "true";
          };
        };
      };

      providers.services.units.booted = coreLib.bootedUnit config.providers.services.units;

      # sshguard tails this file; nothing writes it in a test machine
      providers.services.tmpfiles.rules = [
        {
          path = "/var/log/auth.log";
          type.file = { };
        }
      ];
    };

  testScript = ''
    machine.start()
    machine.wait_until_succeeds("test -e ${coreLib.bootedMarker}", timeout=120)

    with subtest("the global /etc has none of the converted entries"):
        for path in [
            "avahi/avahi-daemon.conf",
            "udisks2/udisks2.conf",
            "UPower/UPower.conf",
            "elogind/logind.conf.d/00-nixos.conf",
            "elogind/sleep.conf.d/00-nixos.conf",
            "sshguard.conf",
            "acpi/events/power",
            "syslog.conf",
            "syslog.d/nixos.conf",
            "bluetooth/main.conf",
            "dnsmasq.conf",
            "vnstat.conf",
            "zoneinfo",
        ]:
            machine.fail(f"test -e /etc/{path}")

        # the timezone still applies, through the store-path TZDIR and localtime
        machine.succeed("test -e /etc/localtime")

    with subtest("projected daemons run in their own mount namespace, config in place"):
        for name, path in [
            ("avahi-daemon", "avahi/avahi-daemon.conf"),
            ("udisksd", "udisks2/udisks2.conf"),
            ("upowerd", "UPower/UPower.conf"),
            ("elogind", "elogind/logind.conf.d/00-nixos.conf"),
            ("sshguard", "sshguard.conf"),
            ("acpid", "acpi/events/power"),
            ("syslogd", "syslog.conf"),
        ]:
            machine.wait_until_succeeds(f"pgrep -x {name}", timeout=60)
            machine.succeed(
                f"pid=$(pgrep -x {name} | head -n 1); test -n $pid"
                f" && test -e /proc/$pid/root/etc/{path}"
                " && test $(readlink /proc/$pid/ns/mnt) != $(readlink /proc/1/ns/mnt)"
            )

    with subtest("flag-based daemons run on their store-path configs"):
        for name in ["bluetoothd", "dnsmasq", "vnstatd"]:
            machine.wait_until_succeeds(f"pgrep -x {name}", timeout=60)

    machine.shutdown()
  '';
}
