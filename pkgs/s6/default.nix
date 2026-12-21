# s6 with patches, and the s6 tools rebuilt against it: libs6 runs the s6-ftrigrd it was built
# with. s6-rc also carries s6-rc-update fixes.
{
  s6,
  s6-rc,
  s6-linux-init,
}:
let
  s6' = s6.overrideAttrs (o: {
    patches = (o.patches or [ ]) ++ [ ./s6-ftrigrd-stale-entries.patch ];
  });
  s6-rc' = (s6-rc.override { s6 = s6'; }).overrideAttrs (o: {
    patches = (o.patches or [ ]) ++ [
      ./s6-rc-update-no-restart-on-new-dependency.patch
      ./s6-rc-update-pipe-topology-change.patch
    ];
  });
in
{
  s6 = s6';
  s6-rc = s6-rc';
  s6-linux-init = s6-linux-init.override { s6 = s6'; };
}
