#!/usr/bin/env bash
set -euo pipefail

case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) target=darwin-arm64; native_target=darwin-arm64 ;;
  Darwin-x86_64) target=darwin-x64; native_target=darwin-x64-baseline ;;
  *) printf 'Local fork deployment requires macOS.\n' >&2; exit 1 ;;
esac

install_root=${OMP_FORK_INSTALL_DIR:-"$HOME/.local/lib/omp-fork"}
if [[ "$install_root" != /* ]]; then
  printf 'OMP_FORK_INSTALL_DIR must be an absolute path.\n' >&2
  exit 1
fi
manifest="$install_root/manager.json"
installed="$install_root/bin/omp"
bin_dir="$HOME/.local/bin"
launcher="$bin_dir/omp"

if [[ ( -e "$manifest" || -L "$manifest" ) && ! -f "$manifest" ]]; then
  printf 'Expected a regular file at %s.\n' "$manifest" >&2
  exit 1
fi
if [[ -e "$installed" || -L "$installed" ]]; then
  if [[ ! -f "$manifest" || ! -f "$installed" ]]; then
    printf 'Refusing to replace %s: not an existing managed executable.\n' "$installed" >&2
    exit 1
  fi
fi

repo=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
binary="$repo/packages/coding-agent/dist/omp-$target"
(
  cd "$repo"
  if [[ ! -d node_modules ]]; then
    bun install
  fi
  if [[ ! -f "packages/natives/native/index.js" || ! -f "packages/natives/native/pi_natives.$native_target.node" ]]; then
    bun run build:native
  fi
  CROSS_TARGET="$target" bun --cwd=packages/coding-agent run build
)

# Keep the smoke test out of the checkout and the live user's config and daemons.
runtime=$(mktemp -d /tmp/omp-fork-smoke.XXXXXXXX)
trap 'rm -rf -- "$runtime"' EXIT
mkdir -p "$runtime/home" "$runtime/run"
(
  cd "$runtime"
  env -u PI_CODING_AGENT_DIR -u PI_PROFILE HOME="$runtime/home" \
    XDG_CONFIG_HOME="$runtime/config" XDG_DATA_HOME="$runtime/data" \
    XDG_CACHE_HOME="$runtime/cache" XDG_RUNTIME_DIR="$runtime/run" \
    "$binary" --smoke-test
)

mkdir -p -- "$install_root/bin"
if [[ ! -f "$manifest" ]]; then
  printf '%s\n' '{"manager":"deploy-local-fork","name":"the local fork deployment script (scripts/deploy-local-fork.sh)"}' \
    > "$runtime/manager.json"
  /usr/bin/install -m 644 -- "$runtime/manager.json" "$manifest"
fi

# macOS install replaces the executable atomically; the PATH symlink stays put.
/usr/bin/install -m 755 -- "$binary" "$installed"
version=$("$installed" --version)
printf 'Deployed %s to %s\n' "$version" "$installed"

if [[ ! -e "$launcher" && ! -L "$launcher" ]]; then
  mkdir -p -- "$bin_dir"
  ln -sh -- "$installed" "$launcher"
  printf 'Linked %s to %s\n' "$launcher" "$installed"
elif [[ ! "$launcher" -ef "$installed" ]]; then
  printf 'Left existing %s unchanged. Run the fork directly at %s.\n' "$launcher" "$installed" >&2
  exit 0
fi

active=$(type -P omp || :)
if [[ ! "$active" -ef "$installed" ]]; then
  printf 'Put %s first on PATH to run the fork as omp.\n' "$bin_dir" >&2
fi
