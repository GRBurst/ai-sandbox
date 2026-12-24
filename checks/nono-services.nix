# The table of nono's built-in credential services (modules/home-manager/nono-services.nix)
# is what the pinned nono ships: the same names, each with the origin of its upstream. nono
# compiles crates/nono-cli/data/network-policy.json into its binary as it is, so the check
# reads that file from the source of the package and first makes sure that the binary holds
# it. A nono update that changes a service, or how nono ships the list, fails here.
{
  pkgs,
  lib,
}: let
  table = import ../modules/home-manager/nono-services.nix;
in
  pkgs.runCommand "nono-services" {
    nativeBuildInputs = [pkgs.jq pkgs.perl];
    table = builtins.toJSON table;
  } ''
    policy=${pkgs.nono.src}/crates/nono-cli/data/network-policy.json
    perl -0777 -e '
      my ($text, $binary) = map { open my $f, "<:raw", $_ or die "nono-services: $_: $!\n"; scalar <$f> } @ARGV;
      length $text && index($binary, $text) >= 0
        or die "nono-services: the binary of nono does not hold its network-policy.json as it is: find out how it ships the built-in services now\n";
    ' "$policy" ${lib.getExe' pkgs.nono "nono"}
    # An upstream that is no plain origin and path is an error, not a missing entry.
    jq -Se '.credentials | map_values(.upstream | (capture("^(?<origin>https?://[^/@?#]+)(/[^?#]*)?$") // error("no origin in \(.)")).origin) | if . == {} then error("no built-in service") else . end' "$policy" >shipped.json
    jq -S . <<<"$table" >table.json
    diff -u --label modules/home-manager/nono-services.nix --label "nono ${pkgs.nono.version}" table.json shipped.json >&2 || {
      echo "nono-services: the table is not what nono ${pkgs.nono.version} ships: check what the change means for rule V16, then bring the table in line" >&2
      exit 1
    }
    touch $out
  ''
