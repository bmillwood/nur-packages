{ lib
, stdenv
, fetchFromGitHub
, nodejs_24
, pnpm_11
, pnpmConfigHook
, fetchPnpmDeps
, buildGoModule
}:

let
  version = "1.139.1"; # renovate: datasource=github-tags depName=bluesky-social/social-app
  src = fetchFromGitHub {
    owner = "bluesky-social";
    repo = "social-app";
    tag = version;
    hash = "sha256-xgGwacUpajukRgVk6SYipnGdVR1bISl68xxJ2auPVjg=";
  };
  nodejs_pin = nodejs_24;
  # pinning per https://nixos.org/manual/nixpkgs/unstable/#javascript-pnpm
  pnpm = pnpm_11;
  static = stdenv.mkDerivation {
    pname = "bsky-app-static";
    inherit version src;

    nativeBuildInputs = [
      nodejs_pin
      pnpm
      pnpmConfigHook
    ];

    pnpmDeps = fetchPnpmDeps {
      pname = "bsky-app-static";
      inherit version src;
      inherit pnpm;
      fetcherVersion = 4;
      hash = "sha256-/TBS33E+MBOwAsPTMtf2gOnMg4nUwjaIRgGNYrh+usk=";
    };

    # to avoid JavaScript heap exhaustion issues, matching
    # https://github.com/bluesky-social/social-app/blob/485405a086bbe700bbfb84c9a8669608617d0105/.github/workflows/pull-request-commit.yml#L25
    env.NODE_OPTIONS = "--max-old-space-size=4096";

    # pnpm downloads a node binary that matches the version specified in the
    # package.json. I tried using that instead of system node, but I can't
    # autoPatchElf it inside fetchPnpmDeps (that's a fixed-output derivation so
    # can't depend on other store paths), but I also want it to have a real
    # store path by the time I patchShebangs in this derivation to point at it.
    # it turned out to be easier just to use system node, but let's at least
    # check the major version is correct
    preConfigure = ''
      expected=v$(cut -d. -f1 .nvmrc)
      actual=$(${nodejs_pin}/bin/node --version | cut -d. -f1)
      if [ "$expected" != "$actual" ]
      then
        echo "node --version ($actual) doesn't match .nvmrc ($expected) from ${src} (${src.rev})" >&2
        exit 1
      fi
    '';

    # With Expo's experimental tree shaking (which, I think, keeps every
    # module's AST around for whole-graph analysis), Metro's main process
    # holds 3.5GB+ of live heap for 1.139.1. On a ~4GB machine that swaps until GC is so slow that V8 gives
    # up ("Ineffective mark-compacts near heap limit"), even under the 4GB
    # cap. Without it the main process peaks at ~1.1GB and the build takes
    # ~10min instead of failing, for +11% gzipped JS on initial load.
    postPatch = ''
      substituteInPlace package.json --replace-fail \
        'EXPO_UNSTABLE_METRO_OPTIMIZE_GRAPH=1 EXPO_UNSTABLE_TREE_SHAKING=1 ' ""
    '';

    # see above: rm the downloaded binary because pnpm will put
    # node_modules/.bin on our PATH when running scripts, and it doesn't work
    # (having not been autoPatchElf'd)
    buildPhase = ''
      rm -f node_modules/.bin/node

      # postinstall is skipped by pnpmConfigHook (--ignore-scripts)
      pnpm lexicons:generate

      pnpm intl:build
      pnpm build-web
    '';

    installPhase = ''
      cp -r bskyweb $out/
    '';
  };
  server = buildGoModule {
    pname = "bskyweb";
    inherit version;
    src = static;
    vendorHash = "sha256-vqv3ueaDAvlGfSXsnQH2p4cY3qMZKpqqfeE97jEJ9qY=";
  };
in
server
