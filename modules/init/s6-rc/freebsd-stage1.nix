# a BSD stage 1 for s6-rc, standing in for s6-linux-init
#
# s6-linux-init is Linux-only glue: it mounts a tmpfs on /run, unpacks a
# generated run-image holding a scan directory, starts s6-svscan on it,
# then runs rc.init. None of that needs Linux APIs - s6-svscan itself is
# the PID 1 that supervises and reaps, which is all the kernel asks for.
# So on FreeBSD the same shape is a shell script instead of a generated
# tree: mount /run, seed the one service s6 needs before the database
# exists (the shutdown reader), fork the database initialisation off
# beside the scanner, and exec s6-svscan. There is no catch-all logger:
# s6-linux-init wires one through a fifo plus a console holder fd,
# which is exactly the generated-tree machinery being replaced here -
# instead a unit's output goes where s6-svscan's does, the console,
# which is where the catch-all forwarded it in any case.
#
# The database initialisation waits for the scanner's control fifo for
# the same reason the user scope does: s6-rc-init populates the scan
# directory and needs live supervisors to talk to, so it cannot run
# before s6-svscan. Forking it first and exec'ing the scanner is the
# whole trick, and it is the one s6-linux-init performs internally.
#
# Shutdown is the same shape as s6-linux-init-shutdownd's: a supervised
# reader on a fifo. A writer (bin/reboot and friends, which the
# contract's shutdownCommands name) drops one word in; the reader runs
# the shutdown script - bring the set down through s6-rc, then the
# contract's shutdown units - syncs, and hands off to the base system's
# reboot/halt. There is no shutdownd daemon to keep in step with a
# generated fifo protocol, because the reader is this file's own script
# and the protocol is one word.
#
# What this does not do, deliberately: fsck, mounting the root
# filesystem's other partitions, loading kernel modules, setting the
# hostname. On Linux those are likewise not s6-linux-init's - they are
# units (see providers.services' mounts) or the boot loader's. On
# FreeBSD they are the rc.d early-boot scripts' work, and they arrive
# here as ordinary oneshot units the machine declares, in dependency
# order. The one piece of it that is stage 1's own is /run itself:
# s6-rc's live directory and the scan directory live there, and the
# database's fingerprints are seeded into it before anything starts.
{
  pkgs,
  lib,
  database,
  fingerprintDir ? null,
  live,
  scanDir,
  runFingerprints,
  shutdownScript ? null,
  s6rc,
}:
let
  s6 = pkgs.s6;
  coreutils = pkgs.coreutils;

  fifo = "/run/s6-shutdownd.fifo";

  # the way down, as one script: everything the database knows about,
  # brought down in dependency order, then the shutdown units, then a
  # sync. The final reboot/halt is the reader's, once this finishes -
  # split so a failure here is not mistaken for a completed shutdown.
  rcShutdown = pkgs.writeShellScript "s6-freebsd-rc.shutdown" ''
    exec >/dev/console 2>&1
    ${lib.getExe' s6rc "s6-rc"} -l ${live} -v2 -bDa change || :
    ${lib.optionalString (shutdownScript != null) shutdownScript}
    ${lib.getExe' coreutils "sync"}
  '';

  shutdownd = pkgs.writeShellScript "s6-freebsd-shutdownd" ''
    while :; do
      while read -r cmd; do
        case "$cmd" in
          reboot)
            ${rcShutdown}
            exec ${lib.getExe' pkgs.freebsd.reboot "reboot"} -q
            ;;
          poweroff)
            ${rcShutdown}
            exec ${lib.getExe' pkgs.freebsd.reboot "halt"} -p -q
            ;;
          halt)
            ${rcShutdown}
            exec ${lib.getExe' pkgs.freebsd.reboot "halt"} -q
            ;;
        esac
      done < ${fifo}
    done
  '';

  shutdownCommand =
    verb:
    pkgs.writeShellScript "s6-freebsd-${verb}" ''
      printf '%s\n' ${verb} > ${fifo}
    '';

  stage1 = pkgs.writeShellScript "s6-freebsd-stage1" ''
    export PATH=${
      lib.makeBinPath [
        coreutils
        s6
        s6rc
      ]
    }:/sbin:/bin:/usr/sbin:/usr/bin

    # /run is the live directory's home and does not exist as a
    # filesystem until something mounts it. Mount only when nothing is
    # mounted there yet: a second tmpfs stacks on top and hides what
    # activation already put in the first one, current-system included.
    ${lib.getExe' coreutils "mkdir"} -p /run
    if ! ${lib.getExe' pkgs.freebsd.mount "mount"} | ${lib.getExe' pkgs.gnugrep "grep"} -q ' on /run '; then
      ${lib.getExe' pkgs.freebsd.mount "mount"} -t tmpfs tmpfs /run
    fi

    ${lib.getExe' coreutils "mkdir"} -p ${scanDir} ${runFingerprints}

    ${lib.optionalString (fingerprintDir != null) ''
      ${lib.getExe' coreutils "cp"} -a ${fingerprintDir}/. ${runFingerprints}/
    ''}

    ${lib.getExe' coreutils "rm"} -f ${fifo}
    ${lib.getExe' coreutils "mkfifo"} ${fifo}

    # the one service that must exist before the database does.
    # s6-rc-init populates the scan directory from the database without
    # clearing it, so this survives beside the units it installs.
    ${lib.getExe' coreutils "mkdir"} -p ${scanDir}/shutdownd
    ${lib.getExe' coreutils "ln"} -sf ${shutdownd} ${scanDir}/shutdownd/run

    (
      while [ ! -p ${scanDir}/.s6-svscan/control ]; do
        ${lib.getExe' coreutils "sleep"} 0.05
      done

      ${lib.getExe' s6rc "s6-rc-init"} -c ${database}/db -l ${live} ${scanDir}
      ${lib.getExe' s6rc "s6-rc"} -l ${live} -v2 -up change everything
    ) &

    exec >/dev/console 2>&1
    exec ${lib.getExe' s6 "s6-svscan"} ${scanDir}
  '';
in
pkgs.runCommand "s6-freebsd-stage1" { } ''
  mkdir -p $out/bin
  ln -s ${stage1} $out/bin/init
  ln -s ${shutdownCommand "reboot"} $out/bin/reboot
  ln -s ${shutdownCommand "poweroff"} $out/bin/poweroff
  ln -s ${shutdownCommand "halt"} $out/bin/halt
  ln -s ${rcShutdown} $out/bin/rc.shutdown
''
