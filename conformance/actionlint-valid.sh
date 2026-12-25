#!/bin/sh
# actionlint-valid.sh — validate every shipped GitHub Actions workflow as a real GHA *document*,
# not merely as a set of npm steps. Catches the class where a workflow is structurally INVALID and
# fails at startup on a real push with no jobs scheduled — e.g. calling hashFiles() in a job-level
# `if:` (hashFiles is only available in STEP contexts). That defect shipped in 7 profile pipelines
# and only surfaced the first time a workflow actually ran on GitHub Actions (the dogfood root cause).
#
# Scope: document VALIDITY only. `-shellcheck=` disables actionlint's shell-style linting (the kit
# already owns shell quality via conformance/shellcheck.sh) — so this check stays focused and needs
# no shellcheck on the runner. Scans every .github/workflows/*.yml|*.yaml (the kit's own) plus every
# profiles/*/ci.yml (the GitHub reference pipelines). NOT the GitLab profile (actionlint is GitHub-
# Actions-only). Tool acquisition mirrors the H4b checksum-pinned pattern (download + sha256 verify,
# never curl|sh); honors $ACTIONLINT_BIN (test seam / pre-installed) and an on-PATH actionlint.
#   sh conformance/actionlint-valid.sh [--selftest]
#   ACTIONLINT_ROOT=<dir>  scan a tree other than .   ·  ACTIONLINT_BIN=<path>  use a specific binary
# Exit: 0 = all workflows are valid GHA documents · 1 = an invalid workflow · 2 = usage/setup error.
# POSIX sh; dash-clean.
set -eu

AL_VER=1.7.7

# Pinned per-platform asset + sha256 (from the published actionlint_<ver>_checksums.txt). Fail-closed.
al_asset_sha() {
  _p="$(uname -s)/$(uname -m)"
  case "$_p" in
    Linux/x86_64)              echo "actionlint_${AL_VER}_linux_amd64.tar.gz 023070a287cd8cccd71515fedc843f1985bf96c436b7effaecce67290e7e0757" ;;
    Linux/aarch64|Linux/arm64) echo "actionlint_${AL_VER}_linux_arm64.tar.gz 401942f9c24ed71e4fe71b76c7d638f66d8633575c4016efd2977ce7c28317d0" ;;
    Darwin/arm64)              echo "actionlint_${AL_VER}_darwin_arm64.tar.gz 2693315b9093aeacb4ebd91a993fea54fc215057bf0da2659056b4bc033873db" ;;
    Darwin/x86_64)             echo "actionlint_${AL_VER}_darwin_amd64.tar.gz 28e5de5a05fc558474f638323d736d822fff183d2d492f0aecb2b73cc44584f5" ;;
    *)                         echo "" ;;
  esac
}

# verify_sha <file> <sha256>: 0 = match · 1 = mismatch · 2 = no checksum tool available.
verify_sha() {
  if command -v sha256sum >/dev/null 2>&1; then
    printf '%s  %s\n' "$2" "$1" | sha256sum -c - >/dev/null 2>&1
  elif command -v shasum >/dev/null 2>&1; then
    printf '%s  %s\n' "$2" "$1" | shasum -a 256 -c - >/dev/null 2>&1
  else
    return 2
  fi
}

# resolve_actionlint: echo a usable actionlint path on stdout (diagnostics to stderr). Order:
# $ACTIONLINT_BIN → on-PATH actionlint → checksum-pinned download into a per-version/platform cache.
resolve_actionlint() {
  if [ -n "${ACTIONLINT_BIN:-}" ]; then printf '%s' "$ACTIONLINT_BIN"; return 0; fi
  if command -v actionlint >/dev/null 2>&1; then command -v actionlint; return 0; fi
  # shellcheck disable=SC2046  # al_asset_sha intentionally echoes two space-split fields (asset + sha)
  set -- $(al_asset_sha)
  _asset="${1:-}"; _sha="${2:-}"
  if [ -z "$_asset" ]; then
    echo "actionlint-valid: unsupported platform $(uname -s)/$(uname -m) — set ACTIONLINT_BIN to a v$AL_VER actionlint" >&2; return 2
  fi
  _cache="${TMPDIR:-/tmp}/sparkwright-actionlint/$AL_VER/$(uname -s)-$(uname -m)"
  _bin="$_cache/actionlint"
  if [ -x "$_bin" ]; then printf '%s' "$_bin"; return 0; fi
  mkdir -p "$_cache"
  _tgz="$_cache/$_asset"
  _url="https://github.com/rhysd/actionlint/releases/download/v$AL_VER/$_asset"
  if ! curl -sSfL --retry 3 --retry-delay 5 "$_url" -o "$_tgz"; then echo "actionlint-valid: download failed: $_url" >&2; return 2; fi
  _v=0; verify_sha "$_tgz" "$_sha" || _v=$?
  if [ "$_v" -eq 2 ]; then echo "actionlint-valid: no sha256sum/shasum on PATH — cannot verify the download" >&2; return 2; fi
  if [ "$_v" -ne 0 ]; then echo "actionlint-valid: CHECKSUM MISMATCH for $_asset — refusing to run" >&2; return 2; fi
  if ! tar -xzf "$_tgz" -C "$_cache" actionlint; then echo "actionlint-valid: extract failed for $_asset" >&2; return 2; fi
  [ -x "$_bin" ] || chmod +x "$_bin" 2>/dev/null || true
  printf '%s' "$_bin"
}

if [ "${1:-}" = "--selftest" ]; then
  # AV-RETRY (network-free): the download passes the retry flags, and a persistent failure is rc 2 + "download failed", never a pass.
  # One subshell, so resolve_actionlint's `set --` and this cell's env changes stay inside. TMPDIR is a fresh dir made BEFORE PATH is
  # narrowed (no cache can be found); PATH is a stub dir plus /usr/bin:/bin; the stub curl records its arguments on one line and exits 22.
  _avd=$(mktemp -d); mkdir -p "$_avd/bin" "$_avd/tmp"
  cat > "$_avd/bin/curl" <<'STUBCURL'
#!/bin/sh
printf '%s\n' "$*" > "$AV_ARGS"
exit 22
STUBCURL
  cat > "$_avd/bin/uname" <<'STUBUNAME'
#!/bin/sh
case "${1:-}" in
  -s) echo Linux ;;
  *) echo x86_64 ;;
esac
STUBUNAME
  chmod +x "$_avd/bin/curl" "$_avd/bin/uname"
  if ! (
    TMPDIR="$_avd/tmp"; export TMPDIR
    unset ACTIONLINT_BIN
    PATH="$_avd/bin:/usr/bin:/bin"; export PATH
    AV_ARGS="$_avd/curl-args"; export AV_ARGS
    rm -f "$AV_ARGS"
    if _o=$(resolve_actionlint 2>&1); then _rc=0; else _rc=$?; fi
    if [ "$_rc" -ne 2 ]; then echo "FAIL: selftest AV-RETRY — a failed download was not rc 2 (rc $_rc): $_o"; exit 1; fi
    case $_o in
      *"download failed"*) ;;
      *) echo "FAIL: selftest AV-RETRY — the output lacks 'download failed': $_o"; exit 1 ;;
    esac
    _a=$(cat "$AV_ARGS" 2>/dev/null || true)
    case " $_a " in
      *" --retry 3 "*) ;;
      *) echo "FAIL: selftest AV-RETRY — curl was not passed --retry 3: $_a"; exit 1 ;;
    esac
    case " $_a " in
      *" --retry-delay 5 "*) ;;
      *) echo "FAIL: selftest AV-RETRY — curl was not passed --retry-delay 5: $_a"; exit 1 ;;
    esac
    echo "PASS: selftest — the download passes --retry 3 --retry-delay 5 and a persistent failure is rc 2"
  ); then rm -rf "$_avd"; exit 1; fi
  rm -rf "$_avd"
  _b=$(resolve_actionlint) || { echo "FAIL: selftest could not acquire actionlint"; exit 1; }
  _d=$(mktemp -d); mkdir -p "$_d/.github/workflows"
  # bad fixture: hashFiles() in a JOB-level if (the exact G1a defect class) → must be rejected.
  cat > "$_d/bad.yml" <<'YML'
name: bad
on: push
jobs:
  a:
    if: github.ref == 'refs/heads/main' && hashFiles('Dockerfile') != ''
    runs-on: ubuntu-latest
    steps:
      - run: echo hi
YML
  # good fixture: same gate expressed legally (step-context hashFiles) → must pass.
  cat > "$_d/good.yml" <<'YML'
name: good
on: push
jobs:
  a:
    runs-on: ubuntu-latest
    steps:
      - if: ${{ hashFiles('Dockerfile') != '' }}
        run: echo hi
YML
  _sf=0
  if "$_b" -no-color -shellcheck= "$_d/bad.yml" >/dev/null 2>&1; then echo "FAIL: selftest — invalid (hashFiles-in-job-if) workflow NOT caught"; _sf=1; else echo "PASS: selftest — invalid workflow caught"; fi
  if "$_b" -no-color -shellcheck= "$_d/good.yml" >/dev/null 2>&1; then echo "PASS: selftest — valid workflow passes"; else echo "FAIL: selftest — valid workflow wrongly failed"; _sf=1; fi
  [ "$_sf" -eq 0 ] && { echo "OK: actionlint-valid selftest"; exit 0; } || { echo "FAIL: actionlint-valid selftest"; exit 1; }
fi

case "${1:-}" in
  "") : ;;
  *) echo "usage: actionlint-valid.sh [--selftest]" >&2; exit 2 ;;
esac

ROOT="${ACTIONLINT_ROOT:-.}"
BIN=$(resolve_actionlint) || exit 2

targets=""
for w in "$ROOT"/.github/workflows/*.yml "$ROOT"/.github/workflows/*.yaml; do
  [ -f "$w" ] && targets="$targets $w"
done
for p in "$ROOT"/profiles/*/ci.yml; do
  [ -f "$p" ] && targets="$targets $p"
done
# CP-9: the §13 ratification gate ships as its own workflow (it alone re-runs on pull_request_review),
# so the reference pipeline is now TWO documents. RATIFY-PARITY: the gate is stack-neutral and lives at
# the SINGLE top-level source profiles/ratification.yml (installed for every stack). This profile
# workflow the adopter installs verbatim must be validated here — otherwise the file carrying a
# `checks: write` token ships unlinted.
[ -f "$ROOT/profiles/ratification.yml" ] && targets="$targets $ROOT/profiles/ratification.yml"
# B6: the board/loop gates ship as their own single stack-neutral source too — validate it here for
# the same reason (it carries checks:write in several jobs and must not ship unlinted).
[ -f "$ROOT/profiles/adopter-gates.yml" ] && targets="$targets $ROOT/profiles/adopter-gates.yml"
[ -f "$ROOT/profiles/adopter-tracker-gates.yml" ] && targets="$targets $ROOT/profiles/adopter-tracker-gates.yml"
# SWAS-1084 PR 5b: the identity-owner gate (pull_request + pull_request_review) is an adopter-installed workflow, so it is validated here too.
[ -f "$ROOT/profiles/adopter-identity-owner.yml" ] && targets="$targets $ROOT/profiles/adopter-identity-owner.yml"
if [ -z "$targets" ]; then echo "actionlint-valid: no workflows found under $ROOT" >&2; exit 2; fi

echo "actionlint-valid: validating shipped GHA documents (actionlint v$AL_VER, document-validity only)"
fail=0
for t in $targets; do
  if "$BIN" -no-color -shellcheck= "$t"; then
    echo "PASS: $t"
  else
    echo "FAIL: $t is not a valid GitHub Actions document"; fail=1
  fi
done
if [ "$fail" -eq 0 ]; then
  echo "OK: every shipped workflow is a valid GHA document"
  exit 0
else
  echo "FAIL: an invalid workflow document (see above) — it would fail at startup on a real push"
  exit 1
fi
