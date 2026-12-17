# services.openssh, on every implementation: a session opens
#
# The evaluation matrix says this module's units are coherent on all four inits. It cannot say
# whether sshd serves, and sshd is a good place to ask, because getting it wrong is quiet:
#
#   - `ssh-keygen` is a separate unit, and sshd requires it. Started in the wrong order, sshd
#     generates nothing, offers a host identity it then changes, and the first client to come
#     back sees a changed-key warning.
#   - readiness here is `waitFor.path` on /run/sshd.pid and not `waitFor.pidfile`, because `-D`
#     is sshd being told not to fork. Declared as a pidfile, dinit waits for a fork that never
#     comes and fails the unit on its start timeout.
#   - a login needs PAM, /etc/shadow, the setuid wrappers and the login program - a chain which
#     crosses most of early boot, and which no assertion about the unit graph touches.
#
# So the test logs in. Over the loopback rather than from a second node: what is being tested is
# the daemon and the session it opens, not the network, and a second VM per implementation is
# four more machines to boot for no more coverage.
{
  pkgs,
  lib,
  backend,
  ...
}:
let
  coreLib = import ../providers/core/lib.nix { inherit pkgs lib; };

  # a key pair baked into the image, so the test never needs a password or an interactive
  # prompt. Generated at build time and therefore fixed - which is fine for a machine that
  # exists for ninety seconds and is thrown away.
  keys =
    pkgs.runCommand "ssh-test-key"
      {
        nativeBuildInputs = [ pkgs.openssh ];
      }
      ''
        mkdir -p $out
        ssh-keygen -t ed25519 -N "" -C finix-test -f $out/id_ed25519
        cp $out/id_ed25519.pub $out/authorized_keys
      '';
in
{
  name = "modules.openssh-${backend}";

  nodes.machine =
    { lib, config, ... }:
    {
      imports = [ (import ./base.nix { inherit backend; }) ];

      services.openssh = {
        enable = true;
      };

      # The second generation differs only in sshd's configuration, so a switch has to
      # restart sshd with the new wrapper path.
      specialisation.changed = {
        services.openssh.settings.PasswordAuthentication = lib.mkForce false;
      };

      # The test network has no default route, so network-online would wait forever and the
      # switch below would run while other units were still starting.
      providers.services.units.network-online.enable = false;

      # Wait for the rest of the boot to settle before switching.
      providers.services.units.booted = coreLib.bootedUnit config.providers.services.units;
    };

  testScript = ''
    machine.start()
    machine.wait_until_succeeds("test -e /etc/passwd", timeout=240)

    with subtest("the host keys are generated before anything serves with them"):
        # the keygen unit is a oneshot sshd requires, so by the time sshd is up this is true or
        # the ordering did not hold
        machine.wait_until_succeeds("test -s /var/lib/sshd/ssh_host_ed25519_key", timeout=120)

    with subtest("the daemon runs from its wrapped config, not /etc"):
        machine.fail("test -e /etc/ssh/sshd_config")
        machine.wait_until_succeeds("test -e /run/sshd.pid", timeout=120)
        machine.wait_until_succeeds("${lib.getExe' pkgs.netcat "nc"} -z 127.0.0.1 22", timeout=120)

    with subtest("a session opens, and runs as the user who logged in"):
        # both halves are copied out of the store rather than named there. sshd applies its
        # strict-mode check to the whole path of an authorized_keys file, and /nix/store is
        # mode 1775 - group-writable - so a key file inside it is refused and the client falls
        # back to asking for a password.
        machine.succeed("install -d -m 700 /root/.ssh")
        machine.succeed("install -m 600 ${keys}/authorized_keys /root/.ssh/authorized_keys")
        machine.succeed("install -m 600 ${keys}/id_ed25519 /root/.ssh/id_ed25519")

        # `-n` matters as much as the key does. The driver feeds commands to a shell reading
        # /dev/hvc0, and ssh without it reads that same stdin - so the session works, closes,
        # and the driver waits forever for output from a channel ssh has eaten.
        #
        # BatchMode so that a rejected key fails here rather than waiting out sshd's login
        # grace period on a prompt nothing will ever answer.
        who = machine.succeed(
            "ssh -n -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
            " -o BatchMode=yes -o ConnectTimeout=10"
            " -i /root/.ssh/id_ed25519 root@127.0.0.1 id -un"
        ).strip()
        assert who == "root", f"the session belongs to {who}"

    with subtest("the daemon survives it"):
        # sshd forking a session per connection is normal; sshd going away with the session is
        # not, and would leave the pid file behind to hide it
        machine.succeed("kill -0 $(cat /run/sshd.pid)")

    with subtest("a changed configuration restarts sshd on the new wrapper"):
        machine.wait_until_succeeds("test -e ${coreLib.bootedMarker}", timeout=120)
        pid_before = machine.succeed("cat /run/sshd.pid").strip()
        cmdline_before = machine.succeed(f"tr '\\0' ' ' < /proc/{pid_before}/cmdline").strip()
        before_conf = cmdline_before.split()[cmdline_before.split().index("-f") + 1]

        out = machine.succeed(
            "/run/current-system/specialisation/changed/bin/switch-to-configuration test 2>&1"
        )
        print(out)

        machine.wait_until_succeeds(
            f"test \"$(cat /run/sshd.pid 2>/dev/null)\" != {pid_before}", timeout=60
        )
        pid_after = machine.succeed("cat /run/sshd.pid").strip()
        cmdline_after = machine.succeed(f"tr '\\0' ' ' < /proc/{pid_after}/cmdline").strip()
        after_conf = cmdline_after.split()[cmdline_after.split().index("-f") + 1]

        assert after_conf != before_conf, f"sshd kept the old config: {cmdline_after}"
        machine.succeed(f"grep -q '^PasswordAuthentication yes$' {before_conf}")
        machine.succeed(f"grep -q '^PasswordAuthentication no$' {after_conf}")

        # the restarted daemon serves on the new configuration
        machine.wait_until_succeeds("${lib.getExe' pkgs.netcat "nc"} -z 127.0.0.1 22", timeout=120)
        who_after = machine.succeed(
            "ssh -n -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
            " -o BatchMode=yes -o ConnectTimeout=10"
            " -i /root/.ssh/id_ed25519 root@127.0.0.1 id -un"
        ).strip()
        assert who_after == "root", f"the session after the switch belongs to {who_after}"

    machine.shutdown()
  '';
}
