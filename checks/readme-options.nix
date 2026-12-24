# The README's option table and the option tree cannot drift: every leaf
# option under `programs.aiSandbox` is named in the first cell of a row of
# the `## Options` table, and every name there is a leaf option. Names are
# backticked and relative to `programs.aiSandbox`; one row may name several.
#
# Leaves, to any depth: an internal option is dropped; a `submodule` option
# stands for its fields (`<option>.<field>`); a `nullOr` wraps the same path;
# an `attrsOf`/`lazyAttrsOf` whose entry nests sub-options stands for the fields of
# one entry (`<option>.<name>.<field>`), and a `listOf` whose item nests sub-options
# for the fields of one item (`<option>.*.<field>`); any other option is a leaf,
# unless its type is another wrapper that exposes sub-options (`functionTo (submodule
# ...)`, `coercedTo`, ...): that is an error, not a silent leaf. A type that hides its
# sub-options (`either str (submodule ...)`) cannot be told from a plain one and stays
# a leaf, as an `attrsOf anything` (an `extraConfig`) does. The sub-options are taken at
# the option's own location, as the manual does: there a submodule's `_module.args` is internal.
{
  pkgs,
  lib,
  self,
  options,
}: let
  # Leaf names below `prefix` of an option tree (an attrset of options and nested sets).
  leaves = prefix: tree:
    lib.concatLists (lib.mapAttrsToList (
        n: v: let
          p = prefix ++ [n];
        in
          if lib.isOption v
          then optionLeaves p v
          else if lib.isAttrs v
          then leaves p v
          else []
      )
      tree);
  isSubmodule = t: t.name == "submodule";
  # Does this type nest sub-options, directly or through a nesting typeLeaves
  # follows? Such a type stands for its sub-options' paths, not for itself.
  hasSubOptions = t:
    if isSubmodule t
    then true
    else if t.name == "nullOr"
    then hasSubOptions t.nestedTypes.elemType
    else if lib.elem t.name ["attrsOf" "lazyAttrsOf"]
    then hasSubOptions t.nestedTypes.elemType
    else if t.name == "listOf"
    then hasSubOptions t.nestedTypes.elemType
    else lib.attrNames (t.getSubOptions []) != [];
  # The leaf paths of one option: a submodule stands for its fields; a nullOr wraps
  # the same path; an attrsOf/lazyAttrsOf of a sub-option-nesting entry stands for one
  # entry's fields (`<name>`); a listOf of a sub-option-nesting item stands for one
  # item's fields (`*`); anything without sub-options is a leaf. A type nesting
  # sub-options in a way this does not follow throws, rather than becoming a silent
  # leaf.
  typeLeaves = p: loc: t:
    if isSubmodule t
    then leaves p (t.getSubOptions loc)
    else if t.name == "nullOr"
    then typeLeaves p loc t.nestedTypes.elemType
    else if lib.elem t.name ["attrsOf" "lazyAttrsOf"] && hasSubOptions t.nestedTypes.elemType
    then typeLeaves (p ++ ["<name>"]) (loc ++ ["<name>"]) t.nestedTypes.elemType
    else if t.name == "listOf" && hasSubOptions t.nestedTypes.elemType
    then typeLeaves (p ++ ["*"]) (loc ++ ["*"]) t.nestedTypes.elemType
    else if lib.attrNames (t.getSubOptions loc) != []
    then throw "readme-options: ${lib.concatStringsSep "." p} has type ${t.description} with sub-options this check does not follow; handle that nesting in checks/readme-options.nix"
    else [(lib.concatStringsSep "." p)];
  optionLeaves = p: o:
    if o.internal or false
    then []
    else typeLeaves p o.loc o.type;
  want = leaves [] options.programs.aiSandbox;

  lines = lib.splitString "\n" (builtins.readFile "${self}/README.md");
  # the lines from `## Options` up to the next level-2 heading
  from = lib.drop (lib.lists.findFirstIndex (l: l == "## Options") (lib.length lines) lines + 1) lines;
  section = lib.take (lib.lists.findFirstIndex (lib.hasPrefix "## ") (lib.length from) from) from;
  rows = lib.filter (lib.hasPrefix "| ") section;
  firstCell = row: lib.elemAt (lib.splitString "|" row) 1;
  # the odd pieces of a split on "`" are the backticked names
  ticked = s: let
    parts = lib.splitString "`" s;
  in
    map (i: lib.elemAt parts i) (lib.filter (i: lib.mod i 2 == 1) (lib.range 0 (lib.length parts - 1)));
  named = lib.concatMap (r: ticked (firstCell r)) rows;

  missing = lib.subtractLists named want;
  unknown = lib.subtractLists want named;
  problems =
    lib.optional (section == []) "README.md has no `## Options` section"
    ++ lib.optional (missing != []) "options missing from the README table: ${toString missing}"
    ++ lib.optional (unknown != []) "README table names that are no leaf option: ${toString unknown}";
in
  pkgs.runCommand "readme-options" {} (
    if problems == []
    then "touch $out"
    else "printf '%s\\n' ${lib.escapeShellArg "readme-options: ${lib.concatStringsSep "; " problems}"} >&2; exit 1"
  )
