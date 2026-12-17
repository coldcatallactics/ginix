{
  lib,
  pkgs,
}:
# A package whose executables have fixed arguments and environment baked in.
#
# The point is not convenience for its own sake: a daemon which looks for its configuration
# at a path under /etc can usually be told to look elsewhere, and when it can, the somewhere
# else is a store path. Wrapping the package in a derivation around it lets the service use
# that path without a wrapper script of its own or a copy under /etc.
#
# The result mirrors the whole package tree - every path the package exposes is still
# reachable through the wrapper - and only the named executables are replaced. The wrapper
# `exec`s the original binary; it does not fork, so supervision, readiness and signals still
# see the process the package would have run.
#
# `wrappers` is keyed by the executable's path relative to the package, e.g.
# `"bin/foo"`. Each wrapper takes:
#
#   args  - arguments prepended to every invocation of that executable
#   env   - variables set in the environment of the executed process
#
# Only use this where the program actually honours the arguments or environment it is given.
# A program which still reads a hardcoded /etc path through a library or helper is not fixed
# by wrapping its entry point; that is residual and belongs elsewhere.
#
# The wrapper `execv`s the original executable, setting argv[0] to that original path, so a
# program which locates its helper files through `$0` finds the original tree, not the
# wrapper tree. The wrapper also gives up setuid/capability bits: do not wrap a setuid or
# capability binary with this helper; use a package rebuild or a capability-aware wrapper.
# `package` is expected to be a directory output containing all executable paths named in
# `wrappers`; a multi-output package whose binary lives in another output, and a single-file
# derivation output, are not supported by the tree mirror here.
{
  package,
  name ? "${lib.getName package}-wrapped",
  wrappers ? { },
}:
let
  parsedName = lib.parseDrvName package.name;
  wrapperFlags =
    spec:
    lib.concatMap (arg: [
      "--add-flag"
      (toString arg)
    ]) (spec.args or [ ])
    ++ lib.concatMap (entry: [
      "--set"
      entry.name
      (toString entry.value)
    ]) (lib.mapAttrsToList (name: value: { inherit name value; }) (spec.env or { }));

  wrapperCommands = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      path: spec:
      # The tree is a set of symlinks after lndir, so the replacement has to remove the
      # link before writing the wrapper binary at the same name.
      ''
        rm -f "$out"/${lib.escapeShellArg path}
        makeBinaryWrapper ${lib.escapeShellArg "${package}/${path}"} "$out"/${lib.escapeShellArg path} ${lib.escapeShellArgs (wrapperFlags spec)}
      '') wrappers
  );
in
pkgs.runCommand name
  {
    # Keep the derivation's identity as the wrapped package. `lib.getExe` falls back to the
    # package name when meta.mainProgram is absent, and losing pname made it look for
    # `bin/<name>-wrapped` instead of the original main program.
    pname = package.pname or parsedName.name;
    version = package.version or parsedName.version;

    # The wrapper derivation has one output even when the wrapped package has more. Keeping
    # the original `outputsToInstall` makes buildEnv look for e.g. a `man` output that does
    # not exist here.
    meta = (package.meta or { }) // {
      outputsToInstall = [ "out" ];
    };

    nativeBuildInputs = [
      pkgs.lndir
      pkgs.makeBinaryWrapper
    ];

    passthru = (package.passthru or { }) // {
      unwrapped = package;
    };
  }
  ''
    mkdir -p $out
    ${lib.getExe' pkgs.lndir "lndir"} -silent ${package} $out
    ${wrapperCommands}
  ''
