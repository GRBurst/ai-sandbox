# The pure merge and credential-activation resolvers of the four env/credential
# layers (profileDefaults < packDefaults.<pack> < harness/service < variant):
# override-without-union lists, tombstone attrsets, the x11 DISPLAY rule, the denied
# sources of the credentials and the `activate` coupling. No home-manager evaluation
# happens here; the check checks/module/profile-laws.nix drives it with synthetic layers.
{lib}: let
  # The value a layer gives a field. A missing field reads exactly like an
  # explicit null, and an absent layer reads all-null.
  layerField = layer: name:
    if layer == null
    then null
    else layer.${name} or null;

  # The attrset a layer gives a field: {} when the layer or the field is absent,
  # so missing attrset fields read like an empty override.
  layerAttrs = layer: name:
    if layer == null
    then {}
    else layer.${name} or {};

  # The last non-null layer value, or null when every layer is null.
  resolveOverride = xs:
    builtins.foldl' (acc: x:
      if x == null
      then acc
      else x)
    null
    xs;

  # Null iff every layer is null; otherwise lib.unique of the last
  # non-null list, in first-occurrence order. An explicit [] wins over any
  # lower list and is never unioned with it.
  resolveListOverride = xs: let
    value = resolveOverride xs;
  in
    if value == null
    then null
    else lib.unique value;

  # Left-to-right // over the layer stack, then null entries stripped: a
  # key is present iff its last defining layer gives a non-null value. Entries
  # are replaced whole, never merged field by field.
  mergeTombstoneAttrs = ls:
    lib.filterAttrs
    (_: v: v != null)
    (builtins.foldl' (acc: layer: acc // layer) {} ls);

  # The variables nono reads a secret of these credentials from: NAME of each `env://NAME`
  # in credentialKey and anywhere in extraConfig (`auth.client_secret`, ...), in the value
  # builtins.toJSON emits. nono takes such a NAME only; anything else, a `*` above all,
  # must not become a deny pattern. Two more read nono's own environment: the AWS signer
  # behind aws_auth, and Bitwarden's `bw`, whose session opens the vault. (nono strips the
  # variables of 1Password's `op` itself.)
  envSources = customCredentials: let
    strings = v:
      if builtins.isString v
      then [v]
      else if builtins.isList v
      then lib.concatMap strings v
      else if builtins.isAttrs v
      then lib.concatMap strings (lib.attrValues v)
      else [];
    emitted = v: builtins.fromJSON (builtins.unsafeDiscardStringContext (builtins.toJSON v));
    sourcesOf = s: let
      m = builtins.match "env://([A-Za-z0-9_]+)" s;
    in
      if m != null
      then m
      else lib.optional (lib.hasPrefix "bw://" s) "BW_SESSION";
    # What the default credential chain of nono (0.80.0 and 0.84.0) reads a secret from: the keys, and for
    # a container the token and the two URIs, each of which can be enough to fetch the keys.
    awsVars = ["AWS_ACCESS_KEY_ID" "AWS_SECRET_ACCESS_KEY" "SECRET_ACCESS_KEY" "AWS_SESSION_TOKEN" "AWS_CONTAINER_AUTHORIZATION_TOKEN" "AWS_CONTAINER_CREDENTIALS_RELATIVE_URI" "AWS_CONTAINER_CREDENTIALS_FULL_URI"];
  in
    lib.concatMap (c: let
      extra = emitted (c.extraConfig or {});
    in
      lib.concatMap sourcesOf (strings (c.credentialKey or null) ++ strings extra)
      ++ lib.optionals (extra.aws_auth or null != null) awsVars)
    (lib.attrValues customCredentials);

  # The three-state network.credentials and the `activate` coupling.
  resolveCredentials = {
    credentials,
    customCredentials ? {},
  }: let
    activeCustom =
      lib.sort lib.lessThan
      (lib.attrNames (lib.filterAttrs (_: v: v.activate or false) customCredentials));
  in {
    value =
      if credentials == null
      then
        if activeCustom == []
        then null
        else activeCustom
      # An explicit [] is the clear: it stays [] and activates nothing even when a
      # custom credential asks to activate, so a caller that ignores `errors` still
      # fails closed (the V2 error says what the configuration asked for).
      else if credentials == []
      then []
      else lib.unique (credentials ++ activeCustom);
    errors =
      if credentials == [] && activeCustom != []
      then [
        "V2: network.credentials is [] while custom credentials activate: ${lib.concatStringsSep ", " activeCustom}"
      ]
      else [];
  };
in {
  inherit resolveOverride resolveListOverride mergeTombstoneAttrs resolveCredentials;

  # The single pass over the four layers: every list and boolean field is
  # replaced by the highest layer that defines it, every attrset field is a
  # tombstone map, and credentials couple with the resolved customCredentials.
  resolveLayerEnvCreds = {
    defaults,
    pack ? {},
    spec ? {},
    variant ? null,
    cacheVars ? {},
    x11 ? false,
  }: let
    # One list field over the four layers: replace, never union.
    list4 = name:
      resolveListOverride [
        (layerField defaults name)
        (layerField pack name)
        (layerField spec name)
        (layerField variant name)
      ];

    # One nullable field over the four layers: the highest non-null value, or
    # null when every layer is null (`credentials` keeps that null, `caseInsensitiveVars`
    # maps it to false).
    nullable4 = name:
      resolveOverride [
        (layerField defaults name)
        (layerField pack name)
        (layerField spec name)
        (layerField variant name)
      ];

    # One attrset field over the four layers as tombstone maps.
    attrs4 = name:
      mergeTombstoneAttrs [
        (layerAttrs defaults name)
        (layerAttrs pack name)
        (layerAttrs spec name)
        (layerAttrs variant name)
      ];

    # After list resolution, DISPLAY is removed exactly when x11 is set on a
    # variant that brings no denyVars of its own -- a variant-less stack keeps it,
    # whatever x11 is; an explicit variant denyVars is emitted verbatim (after
    # lib.unique), whatever x11 is.
    denyVars = let
      resolved = list4 "denyVars";
    in
      if resolved == null
      then []
      else if x11 && variant != null && (variant.denyVars or null) == null
      then lib.remove "DISPLAY" resolved
      else resolved;

    customCredentials = attrs4 "customCredentials";

    # The resolved credentials couple with the resolved customCredentials.
    creds = resolveCredentials {
      credentials = nullable4 "credentials";
      inherit customCredentials;
    };
  in {
    allowVars = let
      resolved = list4 "allowVars";
    in
      if resolved == null
      then []
      else resolved;
    # nono hands the sandbox every variable that is not denied, also the one it reads a
    # secret from. So the sources are no layer's choice: they join whatever list resolved,
    # an explicit [] too. A phantom of the same name still arrives, nono sets it later.
    denyVars = lib.unique (denyVars ++ envSources customCredentials);
    caseInsensitiveVars = let
      resolved = nullable4 "caseInsensitiveVars";
    in
      if resolved == null
      then false
      else resolved;
    # setVars has a fifth, bottom layer: the harness cache vars.
    setVars = mergeTombstoneAttrs [
      cacheVars
      (layerAttrs defaults "setVars")
      (layerAttrs pack "setVars")
      (layerAttrs spec "setVars")
      (layerAttrs variant "setVars")
    ];
    credentials = creds.value;
    inherit (creds) errors;
    # The egress domains are list fields like the others: replaced, deduplicated,
    # null when no layer defines them.
    allowDomain = list4 "allowDomain";
    denyDomain = list4 "denyDomain";
    inherit customCredentials;
    credentialProviders = attrs4 "credentialProviders";
    credentialRoutes = attrs4 "credentialRoutes";
  };
}
