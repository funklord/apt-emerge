# bash completion for emerge: options, sets and package names.
#
# Installed as /usr/share/bash-completion/completions/emerge, which loads it
# at the first Tab after `emerge`. Package names come from apt's cache, or
# from dpkg alone for what acts on installed packages and where there is no
# apt. A test holds the options to those `emerge --help` lists.

_emerge_installed() {
	dpkg-query -W -f '${db:Status-Status} ${Package}\n' "$1*" 2>/dev/null |
		sed -n 's/^installed //p'
}

_emerge() {
	local cur=${COMP_WORDS[COMP_CWORD]} word installed=
	local options='--ask --backend= --backtrack= --buildpkg --buildpkgonly
		--changelog --color= --config --deep --depclean
		--deselect --dispatch-conf --eclean --exclude
		--fetchonly --help --ignore-default-opts --info --jobs= --keep-going
		--list-sets --no-dep-upgrade --no-install-recommends --no-verify
		--noreplace --oneshot --onlydeps --pretend --purge --resume --search
		--searchdesc --sync --tree --unmerge --update --verbose --version
		--with'
	COMPREPLY=()
	case $cur in
	-*)
		mapfile -t COMPREPLY < <(compgen -W "$options" -- "$cur")
		[[ ${COMPREPLY[0]-} == *= ]] && compopt -o nospace
		return
		;;
	@*)
		mapfile -t COMPREPLY < <(compgen -W '@world @selected @system' -- "$cur")
		return
		;;
	./* | /* | ../* | ~*)
		# a .deb on disk, or a directory on the way to one
		compopt -o filenames
		mapfile -t COMPREPLY < <(compgen -d -- "$cur"
			compgen -f -X '!*.deb' -- "$cur")
		return
		;;
	esac
	for word in "${COMP_WORDS[@]:1:COMP_CWORD-1}"; do
		case $word in
		--unmerge | --depclean | --deselect | --config) installed=1 ;;
		--*) ;;
		-*[CcW]*) installed=1 ;;
		esac
	done
	# 69,000 names are no help, and a moment's wait: ask for a letter first.
	[[ $cur ]] || return
	if [[ $installed ]] || ! type -P apt-cache >/dev/null; then
		mapfile -t COMPREPLY < <(_emerge_installed "$cur")
	else
		mapfile -t COMPREPLY < <(apt-cache --no-generate pkgnames "$cur" \
			2>/dev/null)
	fi
}

complete -F _emerge emerge
