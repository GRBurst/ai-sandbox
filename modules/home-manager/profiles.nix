# The nono profile files: the profile arguments of every harness and service, their variants
# (the GPU twins are the `gpu` preset of variants.nix), the files under
# `xdg.configFile."nono/profiles"`, and the reclaim of the files nono rewrites in place.
# The profile body itself is the pure emitter ./profile.nix.
{
  config,
  lib,
  ...
}: let
  scfg = config.programs.aiSandbox;
  editorEnabled = scfg.enable && scfg.editor.enable;
  sharedSkillsDir = scfg.sharedSkillsDir;

  # ~/.local/share/nvf is deliberately absent: mnw is declarative and nothing
  # writes there. Add it only if a real failure names it.
  #
  # Profiles are emitted as `.text = builtins.toJSON ...` on purpose:
  # the checks parse them with builtins.fromJSON, which needs a
  # literal string. Switching the emitter to pkgs.formats.json would make them
  # `.source` -- a derivation path -- and every profile assertion would then
  # require import-from-derivation.
  # The emitter is pure (./profile.nix); what the host decides is passed in:
  # the zsh paths to deny, the mediation switch, and the editor grants with the darkman
  # mode file (read-only, single file; silently falls back to light).
  emitProfile = import ./profile.nix {inherit lib;};

  # The four-layer env/credential resolution (profile-merge.nix) and the fail-closed
  # validation of the resolved state (profile-validate.nix, rules V1 and V3-V16; V2
  # comes from the resolver). One pass per emitted profile, bound in `emitted` below;
  # the raw layer fields are read by envCredNames.
  profileMerge = import ./profile-merge.nix {inherit lib;};
  profileValidate = import ./profile-validate.nix {inherit lib;};
  envCredNames = (import ./credential-options.nix {inherit lib;}).envCredNames;

  # The packs ai-sandbox re-bases (./bases.nix): a profile of such a pack extends the base,
  # the pack's profile without its grants on the harness's own config. The pack stays the
  # profile's identity (packDefaults, the pin, the required pull).
  bases = import ./bases.nix {inherit lib;};
  extendsOf = pack: bases.${pack}.name or pack;

  mkProfile = args:
    emitProfile ({
        mediation = scfg.unixMediation.enable;
        editor =
          if editorEnabled
          then {inherit (scfg.editor) appName readFile;}
          else null;
      }
      // args
      // (let
        d = scfg.profileDefaults;
      in {
        # the emitter's `pack` is the single `extends` entry
        pack = extendsOf args.pack;
        deny = d.deny ++ (args.deny or []);
        allow = (args.allow or []) ++ d.allow;
        read = (args.read or []) ++ d.read;
        readFile = (args.readFile or []) ++ d.readFile;
      }));

  # NO `interactive` key here, deliberately. nono carried one until 0.77.x, but
  # only as `deprecated: true` -- "Parsed for backward compatibility but
  # ignored. Supervised mode preserves TTY by default." -- so for every version
  # this repo has ever pinned it changed nothing. 0.78.0 dropped the compat
  # parse, and because nono rejects unknown profile fields the dead key stopped
  # being a no-op and became `Profile parse error: unknown field 'interactive'`,
  # i.e. exit 1 before the agent starts. There is no successor key; the
  # behaviour it named is now unconditional.

  # The persistent per-CLI cache root. Two spellings are unavoidable: activation
  # needs an absolute path, and the profile needs the $XDG_CACHE_HOME form
  # because nono expands that at profile-resolution time. Both derive from
  # xdg.cacheHome / $XDG_CACHE_HOME so they cannot drift, and
  # the checks assert they denote the same directory.
  #
  # Granted read+write for every CLI rather than patched for pi: the packs are
  # unpinned, so relying on the default profile's group:system_write_linux --
  # which is WRITE-ONLY -- for half the capability leaves it hostage to
  # upstream. That was a real bug: jiti
  # transpiled each pi extension, wrote the .mjs, then was denied reading it
  # back, and every extension failed to load with EACCES on its own cache file.
  sandboxCacheDir = command: "$XDG_CACHE_HOME/${command}";

  # TMPDIR used to double as a cache root, which is what blocked moving it into
  # RAM. Two consumers wrote *persistent* state there:
  #
  #   jiti -> {TMPDIR}/jiti                (fsCache, env JITI_FS_CACHE)
  #   node -> {TMPDIR}/node-compile-cache  (env NODE_COMPILE_CACHE)
  #
  # One home counted 36 orphaned .mjs and 403
  # orphaned node-compile-cache entries under the old ~/.cache/pi/tmp. Left
  # alone, a tmpfs TMPDIR would make pi re-transpile every extension and every
  # harness rebuild its V8 compile cache once per session.
  #
  # In the PROFILE, not the alias: both are read only inside the sandbox, the
  # same reason XDG_RUNTIME_DIR lives there. nono expands $XDG_CACHE_HOME in
  # set_vars values, and neither key is reserved -- only PATH and NONO_* are.
  sandboxCacheVars = command: {
    JITI_FS_CACHE = "${sandboxCacheDir command}/jiti";
    NODE_COMPILE_CACHE = "${sandboxCacheDir command}/node-compile-cache";
  };

  # The profile arguments of a harness, from its options (./harnesses.nix); the
  # shared skills dir is added for the harnesses that scan it and whose pack does not grant it.
  # The env/credential fields (setVars, denyVars and the other eight) are not carried
  # here: `emitted` resolves them in one pass over the raw layers below.
  harnessSpec = h: {
    inherit (h) pack include exclude allow allowFile readFile deny unixSocketSubtreeBind;
    read = h.read ++ lib.optional h.readsSharedSkills sharedSkillsDir;
  };

  # The enabled services (./services.nix): their profile is named after the service and may
  # bind exactly the backend port.
  services = lib.filterAttrs (_: s: s.enable) scfg.services;
  serviceSpecs = lib.mapAttrs (_: s: harnessSpec s.profile // {listenPorts = [s.backendPort];}) services;

  # The harnesses and the services.
  sandboxSpecs = lib.mapAttrs (_: harnessSpec) scfg.harnesses // serviceSpecs;

  # Aliased CLIs and unaliased services share the profile emitter, the cache
  # dirs and the reclaim step; only the alias generation is keyed on
  # `programs.aiSandbox.harnessProfiles` alone.
  allSandboxProfiles = scfg.harnessProfiles // lib.mapAttrs (n: _: n) services;

  managedCommands =
    lib.filter (c: allSandboxProfiles ? ${c}) (lib.attrNames sandboxSpecs);

  # The registry packs of the enabled harnesses and services, each once; the activation checks them.
  requiredPacks = lib.unique (map (c: sandboxSpecs.${c}.pack) managedCommands);

  # The bases of those packs: emitted while a profile of their pack is.
  used = lib.filterAttrs (p: _: lib.elem p requiredPacks) bases;
  usedBases = lib.attrValues used;
  baseProfiles = lib.mapAttrs' (pack: b: lib.nameValuePair b.name pack) used;

  baseProfileName = command: allSandboxProfiles.${command};

  # The raw ten env/credential fields of every harness and of every enabled service's
  # profile -- the layers the resolver reads, before any pack or variant is applied.
  # Same keys as sandboxSpecs; envCredOf reads it strictly, so a drift throws instead of
  # emitting a profile without its own layer.
  rawEnvCreds =
    lib.mapAttrs (_: s: lib.getAttrs envCredNames s) scfg.harnesses
    // lib.mapAttrs (_: s: lib.getAttrs envCredNames s.profile) services;

  # One pass of the four-layer resolution for one emitted profile: profileDefaults,
  # the pack, the raw harness/service layer, the variant (when there is one) and the
  # cache vars at the bottom, with the x11 DISPLAY rule for variants. `errors` is the
  # resolver's V2; it never reaches the emitter, only the assertions below.
  envCredOf = command: variant: x11: let
    pack = scfg.packDefaults.${sandboxSpecs.${command}.pack} or {};
  in
    profileMerge.resolveLayerEnvCreds {
      defaults = scfg.profileDefaults;
      inherit pack;
      spec = rawEnvCreds.${command};
      inherit variant x11;
      cacheVars = sandboxCacheVars command;
    };

  # The TMPDIR grant, the cache grant and the cache-var pins are added here
  # rather than in each spec so they cannot be forgotten for a CLI added later,
  # and so the GPU twins inherit them.
  #
  # `$TMPDIR` rather than a literal path: nono expands it from the inherited
  # environment, so the grant follows whatever the alias exported -- ambient or
  # fallback -- and there is no second hardcoded path to drift. Safe only
  # because the alias builder (./aliases.nix) appends a per-command leaf to the
  # TMPDIR it exports; that leaf is what makes the grant safe for any ambient value.
  baseProfileArgs = command: let
    spec = sandboxSpecs.${command};
    # Per-pack defaults reach every profile of the pack -- CLI, service, GPU twin.
    pack = scfg.packDefaults.${spec.pack} or {};
  in
    spec
    // {
      name = baseProfileName command;
      allow = (spec.allow or []) ++ (pack.allow or []) ++ ["$TMPDIR" (sandboxCacheDir command)];
      allowFile = (spec.allowFile or []) ++ (pack.allowFile or []);
      read = (spec.read or []) ++ (pack.read or []);
      readFile = (spec.readFile or []) ++ (pack.readFile or []);
      deny = (spec.deny or []) ++ (pack.deny or []);
      unixSocketSubtreeBind = (spec.unixSocketSubtreeBind or []) ++ (pack.unixSocketSubtreeBind or []);
    };

  # A variant is its harness's profile plus a delta; with `allowGpu` and `x11` it is the GPU twin.
  # The profile extends the same single pack as its harness (a suffix, not a separate lineage),
  # so the isolation boundary is unchanged and only the delta differs.
  #
  # The GPU delta, and nothing else. /run/opengl-driver, /nix/store, /sys and
  # /dev/dri are deliberately absent: on NixOS /run/opengl-driver is a symlink
  # into /nix/store (already granted via group:nix_runtime), /sys comes from
  # group:linux_sysfs_read, and the render nodes come from --allow-gpu itself.
  #
  # /dev/input and /dev/snd are refused outright. The first is unconditional
  # global keylogging; the second is audio, not GPU.
  variantProfileArgs = entry: let
    base = baseProfileArgs entry.command;
    v = entry.spec;
  in
    base
    // {
      name = entry.profile;
      allowGpu = v.allowGpu;
      # XShm and dmabuf hand buffers between the client and the X server
      # through POSIX shared memory.
      allow = (base.allow or []) ++ v.allow ++ lib.optional v.x11 "/dev/shm";
      allowFile = (base.allowFile or []) ++ v.allowFile;
      # libudev enumerates DRM devices through /run/udev; without it Vulkan and
      # EGL loaders fall back to no device at all.
      read = (base.read or []) ++ v.read ++ lib.optional v.allowGpu "/run/udev";
      # The X11 magic cookie. read_file, never a write grant: a writable
      # cookie would let the sandboxed agent authorise further clients.
      readFile = (base.readFile or []) ++ v.readFile ++ lib.optional v.x11 "$HOME/.Xauthority";
      deny = (base.deny or []) ++ v.deny;
      unixSocketSubtreeBind = (base.unixSocketSubtreeBind or []) ++ v.unixSocketSubtreeBind;
    }
    // lib.optionalAttrs v.x11 {
      # Under mediation: connect to the X server's socket. (The DISPLAY rule lives
      # in the resolver: a variant with x11 and no denyVars of its own loses
      # DISPLAY from the inherited list.)
      unixSocketDirs = ["/tmp/.X11-unix"];
    };

  # One profile per (harness, suffix): variants sharing both share the profile (the first wins).
  variantEntries =
    lib.attrValues
    (lib.listToAttrs (map (e: lib.nameValuePair e.profile e) (lib.attrValues scfg.internal.variants)));

  allProfileNames =
    lib.attrValues allSandboxProfiles
    ++ map (e: e.profile) variantEntries;

  nonoProfileTargets =
    map (n: "${config.xdg.configHome}/nono/profiles/${n}.json")
    (allProfileNames ++ lib.attrNames baseProfiles);

  # The `nono run` flags of every generated alias that runs a profile (./aliases.nix); variants
  # that share a profile may differ in them. None for a service, whose units have fixed
  # flags, and none without nono.
  aliasFlags = profile:
    lib.optionals scfg.nono.enable (lib.concatMap (a: scfg.nonoArgs ++ a.args) (lib.filter (a: a.profile == profile) (
      map (p: {
        profile = p;
        args = [];
      }) (lib.attrValues scfg.harnessProfiles)
      ++ map (e: {
        inherit (e) profile;
        args = e.spec.nonoArgs;
      }) (lib.attrValues scfg.internal.variants)
    )));

  # Every harness, service and variant profile, once: its grants and its resolved
  # env/credential state. The files and the assertions both read this list, so the
  # validated state is the emitted one.
  emitted =
    map (c: {
      args = baseProfileArgs c;
      env = envCredOf c null false;
    })
    managedCommands
    # A variant resolves the raw layers plus its own, never the harness's resolved state:
    # a tombstone then deletes an inherited key instead of the resolved value surviving it.
    ++ map (e: {
      args = variantProfileArgs e;
      env = envCredOf e.command (lib.getAttrs envCredNames e.spec) e.spec.x11;
    })
    variantEntries;

  # One emitted profile's failing assertions: the resolver's errors (V2, prefixed here)
  # and the validator's (V1 and V3-V16, already fully prefixed), each naming the profile
  # and its rule. A valid configuration adds none.
  profileAssertions = name: env:
    (map (e: {
        assertion = false;
        message = "ai-sandbox (${name}): ${e}";
      })
      env.errors)
    ++ map (e: {
      assertion = false;
      message = e;
    }) (profileValidate.validateEnvCreds {
      profileName = name;
      setVars = env.setVars;
      credentials = env.credentials;
      customCredentials = env.customCredentials;
      credentialProviders = env.credentialProviders;
      credentialRoutes = env.credentialRoutes;
      nonoArgs = aliasFlags name;
    });
in {
  options.programs.aiSandbox.internal = {
    managedCommands = lib.mkOption {
      type = with lib.types; listOf str;
      internal = true;
      readOnly = true;
      description = "The commands that get a profile file and a private cache dir (harnesses and services).";
    };
    requiredPacks = lib.mkOption {
      type = with lib.types; listOf str;
      internal = true;
      readOnly = true;
      description = "The registry pack of every managed command (harnesses and services), each once.";
    };
    profileNames = lib.mkOption {
      type = with lib.types; listOf str;
      internal = true;
      readOnly = true;
      description = "Every emitted nono profile name: harnesses, services and variants (not the bases).";
    };
    baseProfiles = lib.mkOption {
      type = with lib.types; attrsOf str;
      internal = true;
      readOnly = true;
      description = "The emitted ai-sandbox bases (./bases.nix), each mapped to the registry pack it re-bases.";
    };
    baseDirs = lib.mkOption {
      type = with lib.types; listOf str;
      internal = true;
      readOnly = true;
      description = "The directories the emitted bases grant and need to exist (`$HOME/...`).";
    };
  };

  config = lib.mkMerge [
    {
      programs.aiSandbox.internal = {
        inherit managedCommands requiredPacks baseProfiles;
        profileNames = allProfileNames;
        baseDirs = lib.concatMap (b: b.dirs) usedBases;
      };
    }

    (lib.mkIf scfg.enable {
      # One failing assertion per rule violation of one emitted profile.
      assertions = lib.concatMap (p: profileAssertions p.args.name p.env) emitted;

      # Bodies come from sandboxSpecs above; this only decides which files exist.
      xdg.configFile = let
        mkEntry = args: {
          name = "nono/profiles/${args.name}.json";
          value.text = builtins.toJSON (mkProfile args);
        };
      in
        lib.listToAttrs
        # The resolver's `errors` go to the assertions, never to the emitter.
        (map (p: mkEntry (p.args // lib.removeAttrs p.env ["errors"])) emitted
          ++ map (b: {
            name = "nono/profiles/${b.name}.json";
            value.text = builtins.toJSON b.profile;
          })
          usedBases);

      # nono rewrites these in place through its save-profile path -- the
      # serialize-roundtrip it leaves behind is a regular file, which aborts
      # the next switch on HM's clobber check. Discarding nono's version is
      # intended: the Nix source is the owner, and warnEcho makes
      # the discard visible rather than silent.
      home.activation.nonoProfileReclaim = lib.hm.dag.entryBefore ["checkLinkTargets"] ''
        for f in ${lib.escapeShellArgs nonoProfileTargets}; do
          if [ -e "$f" ] && [ ! -L "$f" ]; then
            warnEcho "nono rewrote $f; restoring the Home Manager profile"
            run rm -f "$f"
          fi
        done
      '';
    })
  ];
}
