# converted services run - from a store-path flag or a projected /etc - and
# none of their configuration is landed in the global /etc any more
#
# Three classes, one assertion each: flag-based daemons (bluetooth, dnsmasq,
# vnstat) read their generated config by store path; fixed-path daemons
# (avahi, udisks2, upower, elogind, sshguard, acpid, syslogd) read theirs
# from a projection bind-mounted over /etc by etc-exec; and oneshot/shutdown
# units (mount/swap from the generated fstab by store path, resolvconf,
# ifupdown-ng and tlp from projections) bring the machine up and take it
# down with no resolvconf.conf in the farm and no fstab either - except on
# finit, whose PID 1 reads /etc/fstab itself. tlp.conf and network/* are
# linked in for the CLI tools that read them by fixed path (tlp-stat,
# ifquery/ifup), at the same generated files the units project.
# What they share is the absence: no farm entries for any of them.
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

      programs.resolvconf.enable = true;
      services.tlp.enable = true;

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
            "resolvconf.conf",
        ]:
            machine.fail(f"test -e /etc/{path}")

        # the timezone still applies, through the store-path TZDIR and localtime
        machine.succeed("test -e /etc/localtime")

        # finit (PID 1) reads /etc/fstab itself before any unit runs, so there
        # the generated fstab is landed for PID 1 alone; everywhere else -
        # where mount/swap/fstrim name the store file - it stays out
        if "${backend}" != "finit":
            machine.fail("test -e /etc/fstab")
        else:
            machine.succeed("test -e /etc/fstab")

        # tlp.conf and network/* are linked in for the tools that read them by
        # fixed path; they are symlinks to the same generated files the units
        # read from their projections, and the tools work against them
        for path in ["tlp.conf", "network/interfaces", "network/ifupdown-ng.conf"]:
            machine.succeed(f"test -L /etc/{path} && test -e /etc/{path}")
        machine.succeed("tlp-stat >/dev/null")
        machine.succeed("ifquery eth0 >/dev/null")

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

    with subtest("tlp's suspend/resume hooks carry their projection"):
        # hooks are inlined shell lines in elogind's system-sleep script, which
        # elogind's projection copies in; the actions name etc-exec and the tlp
        # projection explicitly rather than reading a global tlp.conf
        machine.succeed(
            "pid=$(pgrep -x elogind | head -n 1); test -n $pid"
            " && grep -q '/tlp suspend' /proc/$pid/root/etc/elogind/system-sleep/hooks"
            " && grep -q '/tlp resume' /proc/$pid/root/etc/elogind/system-sleep/hooks"
        )

    with subtest("flag-based daemons run on their store-path configs"):
        for name in ["bluetoothd", "dnsmasq", "vnstatd"]:
            machine.wait_until_succeeds(f"pgrep -x {name}", timeout=60)

    machine.shutdown()
  '';
}
