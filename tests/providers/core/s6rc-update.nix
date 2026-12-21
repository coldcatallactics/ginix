# s6-rc-update must not restart a running unit that gains a dependency.
# Runs s6-rc-update directly: a switch brings everything up afterwards, which hides what the update did.
# No unit uses producer-for yet, so the pipe patch is not tested here.
{
  pkgs,
  lib,
  testLib,
  ...
}:
let
  coreLib = import ./lib.nix { inherit pkgs lib; };

  s6Pkgs = pkgs.callPackage ../../../pkgs/s6 { };
  patched = s6Pkgs.s6-rc;

  inherit (import ../../../modules/init/s6-rc/database.nix { inherit pkgs lib; }) databaseFor;
  shutdownLib = import ../../../modules/providers/services/shutdown.nix { inherit pkgs lib; };

  base = {
    imports = [
      (import ./base.nix {
        backend = "s6-rc";
        inherit coreLib;
      })
    ];

    providers.services.units = {
      alpha = {
        type.service.command = coreLib.daemon "alpha";
        requires = [ "tmpfiles-setup" ];
      };

      beta = {
        type.service.command = coreLib.daemon "beta";
        requires = [
          "tmpfiles-setup"
          "alpha"
        ];
      };
    };
  };

  next = {
    imports = [ base ];

    providers.services.units = {
      beta.requires = lib.mkForce [
        "tmpfiles-setup"
        "alpha"
        "newcomer"
      ];

      newcomer = {
        type.service.command = coreLib.daemon "newcomer";
        requires = [ "tmpfiles-setup" ];
      };
    };
  };

  # must match the backend's system database
  nextServices = (testLib.evalNode "machine" next).config.providers.services;
  nextDatabase =
    databaseFor "system" (shutdownLib.bootSideOf nextServices.units)
      nextServices.log.commands;
in
{
  name = "providers.s6rc-update";

  nodes.machine =
    { ... }:
    {
      imports = [ base ];

      environment.systemPackages = [
        patched
        s6Pkgs.s6
      ];
    };

  testScript = ''
    ${coreLib.prelude}

    machine.start()
    # boot's live lock is held until here
    wait_booted()

    with subtest("the first generation is up"):
        machine.wait_until_succeeds("pgrep -f '[h]armonix-daemon-alpha'", timeout=60)
        machine.wait_until_succeeds("pgrep -f '[h]armonix-daemon-beta'", timeout=60)
        alpha_before = pid_of("alpha")
        beta_before = pid_of("beta")
        assert pid_of("newcomer") is None, "newcomer is running before the update"

    with subtest("migrating the live directory onto a database where beta gained a dependency"):
        out = machine.succeed(
            "set -o pipefail; ${patched}/bin/s6-rc-update -v2 -t 30000 -l /run/s6-rc ${nextDatabase}/db 2>&1 | tee /dev/console"
        )
        print(out)

    with subtest("neither service was restarted by the update"):
        # stock restarts beta and starts newcomer
        for _ in range(10):
            assert pid_of("alpha") == alpha_before, "alpha was restarted by the update"
            assert pid_of("beta") == beta_before, (
                f"beta was restarted by the update: {beta_before} -> {pid_of('beta')}"
            )
            assert pid_of("newcomer") is None, "newcomer was started by the update itself"
            machine.sleep(0.2)

    with subtest("the new dependency can still be brought up against the new database"):
        machine.wait_until_succeeds("s6-rc -l /run/s6-rc -u change newcomer", timeout=60)
        machine.wait_until_succeeds("pgrep -f '[h]armonix-daemon-newcomer'", timeout=60)

    machine.shutdown()
  '';
}
