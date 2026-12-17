# emerge for Debian

Installing one program on Debian can upgrade a good part of the system.
apt takes the newest version of the package you asked for, and when that
version wants a newer library than you have, the library comes too -- a
newer libc, a newer systemd, a newer graphics stack -- even where an older
release of the same program would have run on what is installed. Some of
those upgrades want a reboot; some replace the desktop you are sitting at
while it runs. A configuration file you have edited and a
package has changed either stops the install to ask keep-or-replace, or,
told not to ask, is left beside yours as `.dpkg-dist` for a merge nobody
gets round to. A Python program that is not in the archive cannot be
installed at all: Debian refuses `pip install` into the system, rightly,
since pip would overwrite what Debian's own programs import. And a small
machine that carries dpkg but not apt has no dependency resolver at all.

apt-emerge is one Python file, with nothing but the standard library, that
gives Debian and Ubuntu Gentoo's `emerge` command line and an answer to each
of those. Underneath it is real Debian tooling -- apt and dpkg and their
indexes. Nothing is emulated and no state of its own is invented:
`@selected` really is apt's set of manually installed packages.

How it differs from what you would otherwise use:

- **apt-get, aptitude and nala** take the newest version of what you ask
  for and upgrade whatever it requires. apt-get's `--no-upgrade` only
  concerns the packages named on the command line, never what they pull
  in. `emerge --no-dep-upgrade` searches instead: it keeps every installed
  package exactly where it is, and for the target and each missing
  dependency takes the newest version whose whole subtree allows that,
  stepping back through older versions until one fits. When nothing fits it names the installed package that
  forms the wall, and `--with` lets that one package move.
- **dpkg's conffile prompt** asks keep-or-replace in the middle of an
  install, one file at a time, with no common ancestor to merge from.
  `emerge --dispatch-conf` parks every update, archives each package's
  as-shipped configuration at install time, and later does a real three-way
  merge of your edits against the new version. Untouched files,
  comment-only differences and clean merges apply by themselves; only real
  conflicts reach you. For a file parked before apt-emerge was installed it
  recovers the old shipped version from the apt cache, a repository or
  snapshot.debian.org, verified against your archive keys.
- **needrestart** tells you after an upgrade what is still running old
  code, and offers to restart services. apt-emerge lists the services,
  programs and desktop parts and what restarts each, and restarts nothing;
  it also tells you before, in the plan, which upgrades touch the code your
  running X or Wayland session has loaded -- and tells a Debian rebuild apart
  from a new upstream version, and both from a package that restarts the
  display manager and so ends the session.
- **dpkg alone**, on a machine without apt, installs a `.deb` you already
  have and resolves nothing. apt-emerge's dpkg backend reads your sources,
  fetches signed indexes and checks them with `gpgv` or `sqv`, resolves dependencies
  itself, verifies each download's SHA256 and keeps a real world file --
  still one file you can `scp` onto the box.
- **pip** is refused by Debian's Python (PEP 668), and **pipx** or a
  virtual environment installs beside the system where dpkg cannot see
  it. `emerge -b pypi-requests` builds each project and its dependencies
  from PyPI's source releases into real Debian packages named `pypi-*`,
  checked against PyPI's SHA256, installed into a tree of their own
  beside the archive's `python3-*` packages and never over them. Where
  both carry a module, a plain `python3` keeps importing Debian's, so
  Debian's programs run with what Debian tested; the `pypi-` packages'
  own commands, in `/usr/lib/pypi/bin`, run with what they were built
  against. `-u @world` upgrades them, `--depclean` removes what nothing
  needs, and a build tool Debian's archive is too old for is built from
  PyPI first.
- **cargo install** puts a Rust program in `~/.cargo/bin`, out of dpkg's
  sight and out of every upgrade. `emerge -b cargo-fd-find` builds the
  newest release Debian's own `rustc` can compile -- an older one where
  the newest needs a newer compiler -- from crates.io's checksummed
  source with the lock file it was published with, as a `cargo-*`
  package whose programs go to `/usr/lib/cargo/bin`; `-u @world`
  rebuilds it when a newer buildable release appears.
- **npm install --global** writes into `/usr/local` or a home directory,
  again where dpkg cannot see it and nothing upgrades it. `emerge -b
  npm-prettier` installs the newest release that Debian's own `nodejs`
  meets the `engines` of, from the registry's sha512-checked tarball, as
  an `npm-*` package holding its dependencies inside it; its commands go
  to `/usr/lib/npm/bin`, the archive's `node-*` libraries are never
  touched, and `-u @world` moves it when a newer release appears.
- **gem install** writes into `/var/lib/gems` beside Debian's own Ruby
  libraries, or into a home directory, and the two mix on every
  `require`. `emerge -b gem-rubocop` installs the newest release
  Debian's own `ruby` meets the `required_ruby_version` of, from
  RubyGems' sha256-checked `.gem`, as a `gem-*` package that is its
  own gem home, dependencies and compiled extensions inside it and
  their C libraries' `-dev` packages fetched for the build; its
  commands go to `/usr/lib/gem/bin`, the archive's `ruby-*` libraries
  are never touched, and `-u @world` moves it when a newer release
  appears.
- **Portage** is Gentoo's. This is its vocabulary -- `-av`, `-uD @world`,
  `--depclean`, `-C`, sets, Portage-style output -- on a Debian system, with
  Debian's packages and Debian's own state.

![emerge -pv -b pypi-requests cargo-ripgrep npm-prettier gem-rubocop
listing a pypi-, cargo-, npm- and gem- package to build, with requests'
four dependencies, in Portage's colours](doc/screenshot/registry-build.svg)

```console
$ emerge -pv sl
Calculating dependencies... done!

These are the packages that would be merged, in order:

[ebuild  N    ] sl-5.02-1+b1::Debian 12.9 KiB

Total: 1 packages (0 upgrades, 1 new), Size of downloads: 0.0 MiB
```

## Install

Build a package and install it the normal way:

```sh
make deb
sudo apt install ./build/deb/apt-emerge_*_all.deb
```

That gives you `emerge`, the `dispatch-conf` and `etc-update` aliases,
`emerge(1)`, and Tab completion of options and package names in bash. Building needs `debhelper` and `dpkg-dev`; the package itself
depends on nothing but `python3` (3.7 or newer).

Sibling projects here give an [fmake](../fmake) line beside their `make`
one. **This one has nothing for fmake to do**, and the absence is the
answer rather than an omission: fmake builds C, C++, assembly and Rust,
and there is not a line of any of them here. Run in this tree it says so
and stops --

    !!! no C, C++, assembly or Rust source files found here

-- which is the correct answer. `make deb` packages a Python program, and
`make` is the whole interface to this project.

Or skip packaging entirely, because there is nothing to build:

```sh
sudo install -m 755 emerge /usr/local/sbin/emerge
```

The single-file constraint exists so an embedded box can be fixed with one
`scp` and a text editor — the packaging is a convenience on top of that, never
a requirement.

**That path gives you no man page**, which is the trade for having no install
step to run. Nothing is lost from the option list: `emerge --help` and
`emerge(1)` are held to each other in both directions by a test, so neither
documents an option the other omits — the page adds the explanation, not the
coverage. Copy it across too if you want it:

```sh
sudo install -m 644 emerge.1 /usr/local/share/man/man1/emerge.1
```

Other targets: `make check` runs everything, `make check-unit` runs the fast
half, `make style` is the indentation gate, and `make install` takes the
usual `DESTDIR` and `prefix`.

## What it does

**`man emerge` is the reference** — every option with its own entry, plus the
sets, the environment variables and the files it touches. `emerge --help` is
the same list in short form, and is what you have on a box you only copied
the script to. What follows here is the tour, not the reference.

Ordinary operations map onto the Portage verbs you already know:

| | |
|---|---|
| `emerge -av <pkg>` | install, after showing the plan and asking |
| `emerge -uD @world` | full system upgrade (`apt-get dist-upgrade`) |
| `emerge -C <pkg>` | unmerge |
| `emerge -C --purge <pkg>` | unmerge, and delete its configuration files |
| `emerge --eclean` | remove downloads no source offers any more |
| `emerge --deselect <pkg>` | stop counting it as one you asked for, without unmerging |
| `emerge --resume` | finish a merge that failed or was interrupted |
| `emerge --depclean` | remove packages nothing depends on |
| `emerge --depclean foo` | remove `foo`, but only if nothing installed needs it |
| `emerge -n foo` | keep `foo`, already installed as a dependency, as one you asked for |
| `emerge cmake::trixie-backports` | install from another release your sources name |
| `emerge -uD --exclude 'linux-*' @world` | upgrade, leaving those alone this once |
| `emerge --info` | the versions and settings to put in a bug report |
| `emerge -s <regex>` | search |
| `emerge --sync` | refresh the package indexes |
| `emerge -b <pkg>` | build from the Debian source package and install it |

Sets work as expected: `@world` is `@selected` plus `@system`, where
`@system` is Debian's Essential and `Priority: required` packages.

Beyond translation, a few things it adds:

**`--no-dep-upgrade`** installs a package without *upgrading* anything
already on the system. It is not a pin — it searches, taking the newest
version of each not-yet-installed dependency whose whole subtree leaves
installed packages alone, and stepping back through older versions when one
does not fit. When nothing fits it says exactly which installed package
formed the wall, and `--with pkg` permits that one to move while everything
else stays put. Useful for installing a leaf without dragging up libc, the
kernel, or your graphics stack.

**Config-file merging.** Debian already parks updated conffiles as
`.dpkg-dist` / `.ucf-dist`, the same idea as Portage's `._cfg0000_`. What
was missing is the review step, so `emerge --dispatch-conf` archives each
package's as-shipped config at install time and uses it as the common
ancestor for a real 3-way merge of your edits against the new version.
Files you never touched, comment-only differences and conflict-free merges
apply automatically; only genuine conflicts are put to you. Also reachable
as `etc-update`, or by symlinking the script to either name.

For a file parked before `emerge` was ever installed there is no archived
ancestor, so it goes looking for one: the version each file was shipped
with is named in `/var/log/dpkg.log`, and the package comes from the local
apt cache, from an enabled repository, or from `snapshot.debian.org` —
verified against the same keyrings your own sources pin, so a recovered
file is trusted no further than the archive keys reach. Set
`recover-ancestor = no` in `/etc/emerge/dispatch-conf.conf` to keep a
review off the network. Where no ancestor can be had the merge is still
offered, marked up two-way rather than resolved, so the choice is never
just keep-everything or take-everything.

**It tells you when an upgrade touches your running desktop.** The set is
derived from the live session — the processes that *are* your session and
the code they have loaded — rather than a hardcoded list:

```console
[ebuild  U    ] libgl1-mesa-dri-25.0.7-2+deb13u1::Debian [25.0.7-2] (session rebuild) 45.2 KiB
[ebuild  U    ] libglx-mesa0-25.0.7-2+deb13u1::Debian [25.0.7-2] (session rebuild) 140.0 KiB
```

A running program keeps the files it started with, so neither a Debian
rebuild, marked `(session rebuild)`, nor a new upstream version, marked
`(session)`, closes anything; after the second you are told to log out soon.
A package whose own script restarts the display manager, as `slim`'s does, is
marked `(ends session)`: that one closes everything you have open.

**It passes on what the maintainers wanted you to know.** Debian packages
carry notes on changes that may need you to act -- an option gone, a default
turned round -- in `NEWS.Debian`, which apt shows only with `apt-listchanges`
installed. A merge ends with the entries newer than the version you had.

**It looks whether there is room first.** Downloads, the growth under `/usr`
and a new kernel in `/boot` are added up per filesystem before anything
changes. A merge that would not fit stops there rather than half way; with
`--ask` you are told and decide.

**It says what an upgrade has not reached yet.** A process goes on with the
files it started with, so a fixed library protects nothing until what uses it
is restarted. After a merge, and in `emerge --info`:

```console
 * Still running the version from before an upgrade:
 *   services: exim4
 *     -> service <name> restart
 *   session: kicker, twin
 *     -> log out and in again
 *   reboot: dbus-daemon, kernel 6.12.130+deb13-amd64
 *     -> reboot when convenient
```

**Signature verification on the dpkg backend.** `--sync` checks the
archive's InRelease or Release signature with `gpgv` or `sqv`, honouring `signed-by`,
then checks each index against the hashes inside it. A failure is fatal;
being unable to check only warns, so unsigned local repositories keep
working.

## Two backends

The apt backend is used when `apt-get` is present: apt resolves, downloads,
verifies and installs, and this translates the experience.

The dpkg backend takes over when `apt-get` is absent — embedded systems that
carry only dpkg. It is self-contained, with its own sources parsing, index
sync, dependency resolver, `.deb` fetch and SHA256 check, and a real `world`
file. It carries a machine from one Debian release to the next, taking away
the packages the new ones replace as apt does, after showing them. Unlike
apt it installs what a package depends on and not what it recommends. It is
binary-only by design; a box big enough for `build-essential`
can afford real apt.

Force either with `--backend=apt|dpkg` or `EMERGE_BACKEND=`.

## Tests

```sh
make check          # or: python3 -m unittest test_emerge test_integration
```

`test_emerge.py` is unit-level. `test_integration.py` drives both backends
end to end against a throwaway root — real `.debs`, a real repository, real
installs — and needs no privileges, because dpkg is given `--root` and
apt's state is redirected. It skips itself where that is unavailable.

The parts that reimplement something are checked against a reference or an
oracle rather than against hand-written expectations, because a hand-written
case only encodes what its author believed:

- `vercmp` is Debian policy 5.6.12 in Python, so every pair — a fixed table
  and a seeded fuzz over generated versions — is run through
  `dpkg --compare-versions` and must agree.
- `merge3` is held to the four rules it documents, property-tested over tens
  of thousands of random inputs, and its clean merges are compared against
  real `diff3`. `merge2`, the two-way form used when no ancestor can be
  had, is held to the one invariant that matters: resolving every conflict
  to one side reproduces that side exactly, so nothing is dropped and
  nothing invented.
- The `--no-dep-upgrade` solver is checked against brute force on random
  package graphs small enough to enumerate: a plan may never move an
  installed package, it must satisfy every dependency it pulls in, and a
  wall may only be reported where exhaustive search agrees there is none.

## Status and limits

Developed and used against Debian 13 (trixie). Honest about what is not
covered:

- The dependency search is not a complete SAT solver. The first pass takes
  the first alternative of every `a | b`, as apt and dpkg do; only if that
  hits a wall does it search again branching on them, so a wall you are
  shown has survived that second pass. The search is bounded by a step
  budget, and exceeding it reports a solver limit rather than claiming no
  solution exists.
- The dpkg backend has been run on Debian's own arm64 and i386 systems with
  apt removed, the arm64 one under emulation with 512 MB of memory, and not
  yet on a physical machine that lacks `apt-get`. Reading one Debian release
  takes it about 180 MB.
- Session detection is verified on KDE Plasma with sddm and on Trinity with
  tdm; most other desktops' process names were read with them running on a
  virtual display, and the greeters' come from their packages. Process names are matched against
  `/proc/PID/comm`, which the kernel truncates to 15 characters, so a
  greeter whose binary name is longer has to be listed in its truncated
  spelling — a rule the tests enforce, after SDDM 0.21 renamed its greeter
  and went undetected.
- `--no-dep-upgrade` searches per target, so on a large set it runs many
  dependency simulations and can be slow.
- The dpkg backend is single-architecture. It keys packages by name, so where
  a foreign architecture has been added (`dpkg --add-architecture i386`) and
  a package is installed for both, it sees only one of them. It says so
  rather than working from half a view, and refuses an unmerge it cannot
  disambiguate — but use the apt backend on such a system. Resolving is
  unaffected there, since apt does it. Config merging is not a backend
  feature and *is* affected on both: recovering a shipped config file looks
  in the native architecture's index, so a package installed only for a
  foreign one gets a two-way review instead of an ancestor. It degrades
  rather than guessing — the ancestor is never taken from a same-named
  package of another architecture.
- `emerge -C` means slightly different things on the two backends, because
  the underlying tools do. `apt-get remove` takes everything depending on the
  target with it, so the apt backend shows you that whole list and asks;
  dpkg refuses to remove a package another installed one needs, so the dpkg
  backend tells you to name the dependents in the same command.

`project.md` carries the design notes, the reasoning behind the parts that
went through several revisions, and the mistakes worth not repeating.

## Author

Nabeel Sowan <nabeel@vibes.se>

## Licence

GPL-3.0-or-later — see [LICENSE](LICENSE).

Copyright (C) 2026 Nabeel Sowan <nabeel@vibes.se>

This program is free software: you can redistribute it and/or modify it
under the terms of the GNU General Public License as published by the Free
Software Foundation, either version 3 of the License, or (at your option)
any later version. It is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
