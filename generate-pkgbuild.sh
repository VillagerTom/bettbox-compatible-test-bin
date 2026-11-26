#!/usr/bin/env bash
# generate-pkgbuild.sh -- resolve a Bettbox CI tag into a pinned Arch source URL
# and render PKGBUILD from PKGBUILD.in.
#
#   ./generate-pkgbuild.sh                            # newest -test tag, render PKGBUILD
#   ./generate-pkgbuild.sh --dry-run                  # report only, do not write PKGBUILD
#   ./generate-pkgbuild.sh -t v1.19.5-test            # explicit tag
#   ./generate-pkgbuild.sh -t v1.19.5-test --run 681  # pin a specific CI run
#   ./generate-pkgbuild.sh -t v1.19.5-test -l         # list candidate runs
#
# Why this exists: upstream pushes *rolling* "-test" tags (the same
# "v1.19.4-test" tag has been pushed many times) and those builds deliberately
# publish no GitHub release.  A tag therefore maps to many CI runs; we take the
# newest successful one and pin its artifact id, which is immutable.
#
# Re-running a workflow does NOT mint a new run_number: GitHub keeps run_id and
# run_number fixed and only advances run_attempt.  The re-run re-uploads the
# artifacts under fresh ids, so the bytes can differ even though the run number
# did not -- hence run_attempt also has to be tracked.
#
# The resolved values map onto PKGBUILD.in as:
#   tag           -> v<version>-test
#   run_number    -> part of pkgver, as "<version>test<run_number>"
#   run_attempt   -> pkgrel
#   artifact id   -> _artifact_id, which builds the source URL
#   sha256        -> sha256sums_x86_64
#
# PKGBUILD is generated, not edited: the script renders PKGBUILD.in into it by
# default; --dry-run only reports.  Both PKGBUILD and .SRCINFO are untracked
# (see .gitignore).

set -euo pipefail

# --- functions ------------------------------------------------------------
# Kept in one block directly after `set`, ahead of the constants: shellcheck
# resolves call sites in source order and otherwise emits SC2218 for every
# later use.

die() {
	printf 'generate-pkgbuild: %s\n' "$*" >&2
	exit 1
}

usage() {
	cat <<-EOF
		usage: ${0##*/} [-t TAG] [-r RUN] [-a NAME] [-l] [--dry-run] [-h]

		  -t, --tag TAG      upstream CI tag to resolve
		                     (default: newest v<version>-test tag)
		  -r, --run RUN      specific Actions run_number (default: newest success)
		  -a, --artifact NAME  artifact to pin; '{ver}' expands to the version
		                     (default: Bettbox-{ver}-linux-amd64-compatible-standard.deb
		                     since v1.19.9, ...-compatible.deb on older version lines)
		  -l, --list         list the successful runs for TAG and exit
		      --dry-run      report the resolved values without writing
		                     ./PKGBUILD (default: render it from ./PKGBUILD.in,
		                     filling in pkgver/pkgrel/_artifact_id/sha256sums_x86_64)
		  -h, --help         show this help
	EOF
}

# Authenticated GitHub API call; $token is set during the main flow below.
# Callers pass curl options first and the URL last (e.g. `api -o file "$url"`);
# every URL used here is built internally, so none can be mistaken for a flag.
api() {
	curl -fsSL \
		-H "Authorization: Bearer $token" \
		-H 'Accept: application/vnd.github+json' \
		-H "X-GitHub-Api-Version: $_api_version" \
		"$@"
}

# Aligned "  key   value" line for the report.
row() {
	printf '  %-17s %s\n' "$1" "$2"
}

# --- constants and paths -------------------------------------------------

_gh_owner='appshubcc'
_gh_repo='Bettbox'
_api='https://api.github.com'
_api_version='2022-11-28'

# Artifact to track; {ver} expands to the upstream version with "-test" stripped.
#
# Upstream's variant naming flipped with v1.19.9-pre1: the unsuffixed build
# became the reduced-kernel "lite" build (introduced in v1.19.8 as "-lite") and
# the full build moved to a "-standard" suffix.  This package follows the full
# build, so the template is picked from the version below; pass -a explicitly
# when pinning a version line older than the flip.
_artifact_tpl_standard='Bettbox-{ver}-linux-amd64-compatible-standard.deb'
_artifact_tpl_lite='Bettbox-{ver}-linux-amd64-compatible.deb'

_self_dir=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
_template="${_self_dir}/PKGBUILD.in"
_pkgbuild="${_self_dir}/PKGBUILD"
_dl="$_self_dir/gh-artifact-dl.sh"

# --- argument parsing ----------------------------------------------------

tag=''
run_number=''
artifact=''
dry_run=0
list=0

while (( $# )); do
	case $1 in
		-t | --tag)
			tag=${2:?missing value for $1}
			shift 2
			;;
		-r | --run)
			run_number=${2:?missing value for $1}
			shift 2
			;;
		-a | --artifact)
			artifact=${2:?missing value for $1}
			shift 2
			;;
		--dry-run)
			dry_run=1
			shift
			;;
		-l | --list)
			list=1
			shift
			;;
		-h | --help)
			usage
			exit 0
			;;
		*) die "unknown argument: $1 (try --help)" ;;
	esac
done

# --- preconditions -------------------------------------------------------

[[ -x $_dl ]] || die "$_dl not found or not executable"
[[ -f $_template ]] || die "$_template not found"

token=$("$_dl" token)
[[ -n $token ]] || die "no GitHub token; create ./.github-token or set \$BETTBOX_GH_TOKEN"

# --- tag and artifact name ----------------------------------------------

if [[ -z $tag ]]; then
	# Tag names are the only place a new upstream version shows up: the
	# "-test" tags publish no release, and deriving the tag from the current
	# pkgver would keep us on the old version line forever.  Version-sort the
	# names instead of trusting API order, because re-pushing an older rolling
	# tag moves it to the top of the tag list.
	tags_json=$(api "$_api/repos/$_gh_owner/$_gh_repo/tags?per_page=100") \
		|| die "cannot list tags of $_gh_owner/$_gh_repo"
	tag=$(jq -r '.[].name
		| select(test("^v[0-9]+(\\.[0-9]+)+-test$"))' <<<"$tags_json" \
		| sort -V | tail -n1)
	[[ -n $tag ]] || die "no v<version>-test tag found; pass -t <tag>"
fi
tag=${tag#v}
tag="v$tag"

ver=${tag#v}
ver=${ver%-test}
[[ $ver =~ ^[0-9]+(\.[0-9]+)*$ ]] || die "cannot derive a version from tag '$tag'"
if [[ $tag != *-test* ]]; then
	printf 'generate-pkgbuild: warning: %s is not a *-test* tag\n' "$tag" >&2
fi

# v1.19.9-pre1 swapped the two variants: from there on the unsuffixed
# compatible .deb is the "lite" build and the full one is "-standard" (see
# README.md).  Version-sort against the flip point; 1.19.9 itself already
# carries the new name, hence the non-strict comparison.
if [[ $(printf '%s\n%s\n' "$ver" 1.19.9 | sort -V | head -n1) == 1.19.9 ]]; then
	_artifact_tpl=$_artifact_tpl_standard
else
	_artifact_tpl=$_artifact_tpl_lite
fi

name=${artifact:-$_artifact_tpl}
name=${name//\{ver\}/$ver}

# --- pick the CI run -----------------------------------------------------

command -v jq >/dev/null || die "jq is required"

runs_json=$(api "$_api/repos/$_gh_owner/$_gh_repo/actions/runs?branch=$tag&per_page=100") \
	|| die "cannot list runs for $tag"

successful=$(jq -r --arg tag "$tag" '
	[ .workflow_runs[]
	  | select(.head_branch == $tag)
	  | select(.status == "completed" and .conclusion == "success") ]
	| sort_by(.run_number) | reverse
	| .[] | "\(.run_number)\t\(.run_attempt)\t\(.id)\t\(.created_at)"' <<<"$runs_json")

[[ -n $successful ]] \
	|| die "no successful CI run found for $tag (tag pushed but build missing or failed?)"

if (( list )); then
	printf 'successful runs for %s (newest first):\n' "$tag"
	while IFS=$'\t' read -r rn ra rid rcreated; do
		printf '  run_number=%-6s attempt=%-3s run_id=%-13s %s\n' "$rn" "$ra" "$rid" "$rcreated"
	done <<<"$successful"
	exit 0
fi

if [[ -z $run_number ]]; then
	run_number=${successful%%$'\t'*}
elif ! grep -q "^${run_number}$(printf '\t')" <<<"$successful"; then
	die "run $run_number is not a successful run of $tag"
fi

# run_id and run_attempt are per-run, and GitHub keeps both fixed across
# re-runs -- only run_attempt advances.  A re-run re-uploads the artifacts under
# new ids, so the attempt is what makes a given run's bytes unique.
run_id=$(awk -F'\t' -v n="$run_number" '$1 == n { print $3; exit }' <<<"$successful")
[[ -n $run_id ]] || die "cannot determine run id for run_number $run_number"
run_attempt=$(awk -F'\t' -v n="$run_number" '$1 == n { print $2; exit }' <<<"$successful")
created=$(awk -F'\t' -v n="$run_number" '$1 == n { print $4; exit }' <<<"$successful")

# The run number lives in pkgver, so a re-run of an *older* run would produce a
# version that sorts below what is already pinned.  Say so rather than silently
# downgrade the package.  PKGBUILD may not exist yet (it is generated), in
# which case there is nothing pinned to compare against.
pinned_run=''
if [[ -f $_pkgbuild ]]; then
	pinned_run=$(sed -nE 's/^pkgver=.*test([0-9]+)$/\1/p' "$_pkgbuild" | head -n1)
fi
if [[ -n $pinned_run && $run_number -lt $pinned_run ]]; then
	printf 'generate-pkgbuild: warning: resolved run %s is older than the pinned run %s;\n' \
		"$run_number" "$pinned_run" >&2
	printf 'generate-pkgbuild: warning: pkgver would go backwards, so pacman will not upgrade.\n' >&2
fi

# --- locate the artifact -------------------------------------------------

arts_json=$(api "$_api/repos/$_gh_owner/$_gh_repo/actions/runs/$run_id/artifacts?per_page=100") \
	|| die "cannot list artifacts of run $run_id"

match=$(jq -r --arg n "$name" '
	first(.artifacts[] | select(.name == $n)) // empty
	| if .expired then "EXPIRED\t\(.id)\t\(.size_in_bytes)"
	  else "OK\t\(.id)\t\(.size_in_bytes)" end' <<<"$arts_json")

if [[ -z $match ]]; then
	die "artifact '$name' not found in run $run_id (available: $(jq -r '[.artifacts[].name] | join(", ")' <<<"$arts_json"))"
fi

state=${match%%$'\t'*}
rest=${match#*$'\t'}
artifact_id=${rest%%$'\t'*}
size=${rest##*$'\t'}
[[ $state == OK ]] || die "artifact '$name' ($artifact_id) has expired; pick a newer tag or run"

url="$_api/repos/$_gh_owner/$_gh_repo/actions/artifacts/$artifact_id/zip"

# --- digest --------------------------------------------------------------

tmpdir=$(mktemp -d)
rendered=''
trap 'rm -rf -- "$tmpdir"; [[ -z $rendered ]] || rm -f -- "$rendered"' EXIT
api -o "$tmpdir/payload" "$url" || die "download failed: $url"

kind=$(file -b --mime-type -- "$tmpdir/payload")
[[ $kind == application/vnd.debian.binary-package ]] \
	|| die "payload is not a Debian package (mime: $kind): $url"

payload_desc=$(file -b -- "$tmpdir/payload")
sha256=$(sha256sum -- "$tmpdir/payload")
sha256=${sha256%% *}

# --- report --------------------------------------------------------------

# The CI run is part of pkgver because a different run (or a re-run of the same
# run) publishes genuinely different bytes.  pkgrel stays free for a rebuild of
# unchanged bytes against a packaging-only change.
pkgver="${ver}test${run_number}"
pkgrel=$run_attempt

printf '\n'
row tag "$tag"
row run_number "$run_number (-> pkgver)"
row run_attempt "$run_attempt (-> pkgrel)"
row run_id "$run_id"
row created "$created"
row artifact "$name"
row artifact_id "$artifact_id"
row size "$size bytes"
row payload "$payload_desc"
printf '\n'
printf '  pkgver=%s\n' "$pkgver"
printf '  pkgrel=%s\n' "$pkgrel"
printf '  _artifact_id=%s\n' "$artifact_id"
printf "  sha256sums_x86_64=('%s')\n" "$sha256"
printf '\n'
printf '  source_x86_64=(\n'
printf '      "bettbox-compatible-test-%s-x86_64.deb::%s"\n' "$pkgver" "$url"
printf '  )\n\n'

if (( dry_run )); then
	printf 'Dry run: not writing %s; rerun without --dry-run to render it from %s\n' \
		"${_pkgbuild##*/}" "${_template##*/}"
	exit 0
fi

# --- render --------------------------------------------------------------

# Render into a temp file next to the target, so an interrupted run never
# leaves a half-written PKGBUILD behind.
rendered=$(mktemp -- "$_self_dir/.PKGBUILD.XXXXXX")
sed \
	-e "s|@PKGVER@|$pkgver|g" \
	-e "s|@PKGREL@|$pkgrel|g" \
	-e "s|@ARTIFACT_ID@|$artifact_id|g" \
	-e "s|@SHA256_X86_64@|$sha256|g" \
	-- "$_template" >"$rendered"

# A typo in a placeholder name would otherwise survive into the build, so fail
# on anything still shaped like one.
if leftover=$(grep -oE '@[A-Z0-9_]+@' -- "$rendered" | sort -u) && [[ -n $leftover ]]; then
	printf 'generate-pkgbuild: unrendered placeholder(s) in %s: %s\n' \
		"${_template##*/}" "${leftover//$'\n'/ }" >&2
	exit 1
fi

bash -n -- "$rendered" || die "rendered ${_pkgbuild##*/} is not valid shell"

chmod 644 -- "$rendered"
mv -- "$rendered" "$_pkgbuild"
rendered=''

# A silently missed pattern would leave the PKGBUILD pointing at a stale
# build, so confirm every substitution landed before reporting success.
rc=0
verify() {
	grep -qE "^$1" -- "$_pkgbuild" || {
		printf 'generate-pkgbuild: rendered value missing: %s\n' "$1" >&2
		rc=1
	}
}
verify "pkgver=$pkgver\$"
verify "pkgrel=$pkgrel\$"
verify "_artifact_id=$artifact_id\$"
verify "sha256sums_x86_64=\\('$sha256'\\)"
(( rc == 0 )) || exit 1

printf 'rendered %s from %s\n' "${_pkgbuild##*/}" "${_template##*/}"
printf 'regenerate metadata with:  makepkg --printsrcinfo > .SRCINFO\n'