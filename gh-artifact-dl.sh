#!/usr/bin/env bash
# gh-artifact-dl.sh -- makepkg DLAGENT for token-authenticated GitHub downloads.
#
# Bettbox's "-test" tags publish no GitHub release; the only place the build
# exists is the GitHub Actions artifact of the run that pushed the tag.
# Artifacts are served from https://api.github.com/... which rejects anonymous
# requests, so a token is required.  This wrapper supplies one and otherwise
# behaves exactly like the curl DLAGENT it replaces.
#
# PKGBUILD wires it up as:
#     DLAGENTS=("https::${startdir}/gh-artifact-dl.sh -o %o" ...)
#
# makepkg then invokes, with cwd=$SRCDEST:
#     gh-artifact-dl.sh -o <file>.part <url>
#
# It can also be used standalone:
#     ./gh-artifact-dl.sh token            # print the resolved token
#     ./gh-artifact-dl.sh -o out.deb URL   # download

set -euo pipefail

_self_dir=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
_token_file_default="${_self_dir}/.github-token"

usage() {
	printf 'usage: %s token\n       %s [-o OUT] URL\n' "${0##*/}" "${0##*/}" >&2
}

# Print the GitHub token, or nothing when none is configured.
# Lookup order: $BETTBOX_GH_TOKEN -> $BETTBOX_GH_TOKEN_FILE -> ./.github-token
read_token() {
	local token='' file
	if [[ -n ${BETTBOX_GH_TOKEN:-} ]]; then
		token=$BETTBOX_GH_TOKEN
	else
		file=${BETTBOX_GH_TOKEN_FILE:-$_token_file_default}
		if [[ -r $file ]]; then
			token=$(<"$file")
		fi
	fi
	# A token file usually ends with a newline; strip all surrounding space.
	token=${token//[$'\r\n\t ']/}
	printf '%s' "$token"
}

if [[ ${1-} == token ]]; then
	read_token
	printf '\n'
	exit 0
fi

out=''
while (( $# )); do
	case $1 in
		-o|--output)
			out=${2:?missing argument for -o}
			shift 2
			;;
		-h|--help)
			usage
			exit 0
			;;
		--)
			shift
			break
			;;
		-*)
			printf 'gh-artifact-dl: unknown option: %s\n' "$1" >&2
			usage
			exit 1
			;;
		*)
			break
			;;
	esac
done

if (( $# != 1 )); then
	printf 'gh-artifact-dl: expected exactly one URL\n' >&2
	usage
	exit 1
fi
url=$1

curl_args=(-fL --retry 3 --retry-delay 3 --progress-bar)
[[ -n $out ]] && curl_args+=(-o "$out")

# Only ever hand the token to GitHub itself; any other host is fetched bare.
host=${url#*://}
host=${host%%/*}
host=${host%%:*}
case $host in
	api.github.com)
		token=$(read_token)
		if [[ -z $token ]]; then
			printf 'gh-artifact-dl: %s requires a token.\n' "$url" >&2
			printf 'gh-artifact-dl: create %s (see README.md), or export %s.\n' \
				"$_token_file_default" 'BETTBOX_GH_TOKEN' >&2
			exit 1
		fi
		curl_args+=(
			-H "Authorization: Bearer $token"
			-H 'Accept: application/vnd.github+json'
			-H 'X-GitHub-Api-Version: 2022-11-28'
		)
		;;
esac

exec curl "${curl_args[@]}" -- "$url"