# emerge-for-debian — project notes

A Gentoo Portage–flavoured package manager for Debian/Ubuntu, implemented as a
single stdlib-only Python 3 script. It speaks emerge's CLI dialect and paints
Portage-style output, but drives real Debian tooling underneath.

The shipped artifact is one file, `emerge`. Everything else is development
scaffolding or packaging; only `emerge`, its man page, its bash completion
and the docs are installed.

| file | |
|---|---|
| `emerge` | the whole program; the only code that ships |
| `emerge.1` | man page, hand-written, cross-checked against `--help` |
| `emerge.bash` | bash completion: options, sets, package names; installed by the package, and nothing needs it |
| `test_emerge.py` | unit tests |
| `test_integration.py` | end-to-end against throwaway roots, real tools |
| `Makefile` | `check`, `style`, `install`, `deb`, `clean`; owns the install list |
| `debian/` | native package; `debian/rules` defers to the Makefile |
| `README.md` | user-facing front page |
| `code-style.md` | copy of the global style source, plus this project's own |
| `tool/style_gate.py` | the shared indentation gate, copied verbatim |
| `tool/hooks/commit-msg` | the shared commit-msg hook; `make hooks` installs it |
| `tool/screenshot.py` | `make screenshots`: real `emerge -p` runs under a pty, rendered as SVG |
| `doc/screenshot/` | the README's picture, committed; replaced when the output changes |
| `.style-gate.toml` | the gate's scope here, see `code-style.md` |
| `LICENSE` | GPL-3, verbatim from `/usr/share/common-licenses/GPL-3` |
| `.github/workflows/tests.yml` | CI: interpreters, Debian, package, style, stdlib-only |
| `project.md` | this file |

No line counts here on purpose — every one written down has gone stale,
twice within a single session. `wc -l` is right there.

Both test files load `emerge` **by path** rather than importing it, so the
single-file rule survives having tests at all.

**Licensed GPL-3.0-or-later** (owner's decision). Each source file carries
the standard notice plus an SPDX tag — that per-file notice, not `LICENSE`,
is what makes the "or later" grant effective. `AUTHOR`, `COPYRIGHT`,
`LICENCE` and `VERSION` are module constants driving `emerge -V`; the notice
at the top of the file is a comment and cannot share them, so a test reads
the header back and fails if the two drift apart.

Originally developed and tested chat-side without system access. It has since
been run against a real Debian 13 (trixie) desktop with `trixie-updates` and
`trixie-security` pockets, a live KDE Plasma Wayland session on sddm, and
`gpgv` present — which is what the remaining tasks had been waiting for.

---

## What it is / core intent

- One command, `emerge`, that behaves like Gentoo's for the operations people
  actually use: install, remove, search, world upgrade, depclean, config-file
  merging, and source builds.
- **Two backends, auto-selected:**
  - **apt backend** — used when `apt-get` is present. Thin: apt resolves,
    downloads, verifies, installs; the script translates the experience into
    Portage-speak.
  - **dpkg backend** — used when `apt-get` is absent (embedded boxes with only
    dpkg). Self-contained: implements sources parsing, index sync, a native
    dependency resolver, `.deb` fetch+SHA256, install via dpkg, and a real
    `world` file.
  - Force with `--backend=apt|dpkg` or `EMERGE_BACKEND=`.
- **Zero dependencies** beyond the Python 3 stdlib. This is a hard constraint —
  the dpkg backend targets embedded systems where you `scp` one file and run it.
  Do not add pip/apt deps.
- Runs on real Debian (not just Ubuntu). Debian-specific version quirks
  (binNMU `+bN`, stable-update `+debNuN` suffixes) matter — see version compare.

**Code style lives in `code-style.md`**, not here: `snake_case`, tabs for
indentation with spaces for alignment, lowercase filenames — and, importantly,
**no autoformatter may be run on this tree**, because `black` and `ruff format`
rewrite tabs to spaces unconditionally and would silently revert the
conversion. Read that file before editing; do not work from memory of it.

**The oldest Python is 3.7** (2026-12-11), Debian 10's and Devuan 3's, which
two of the holder's machines still run and an embedded box may well. It took
five calls of 3.9 to put right; the `python 3.7` CI job, in a buster
container from archive.debian.org, keeps it so.

## Hard design rules (don't regress these)

1. **Single file, stdlib only.** The deploy story for apt-less boxes is one
   `scp`. If we ever split into a project dir (see "Open decisions"), the
   *shipped artifact* must still be a single amalgamated file.
2. **dpkg backend is binary-only.** Source builds (`-b`/`-B`) are apt-only by
   design: a box big enough for `build-essential` can afford real apt. The dpkg
   backend refuses `-b/-B` with a pointer to the host-build workflow.
3. **No persistent version pins, ever.** `--no-dep-upgrade` version selections
   are `pkg=version` arguments to a single `apt-get`/`dpkg` invocation — never
   `apt-mark hold`, `/etc/apt/preferences`, or `dpkg --set-selections`. A crash
   can therefore leave nothing pinned behind. This part is absolute.

   The rule used to end "the only `apt-mark` call anywhere is `showmanual`",
   which was too broad and was relaxed deliberately. `apt-mark auto|manual` is
   not a pin: it records *set membership*, and on the apt backend `@selected`
   **is** `apt-mark showmanual`, so writing that flag is the only way to
   express world membership at all. `apt-get install` already writes a manual
   mark on every install; `--oneshot` needs the symmetric call to undo it.
   Crash-safety is unaffected — an interrupted run leaves the package marked
   manual, i.e. in `@world`, which is the default outcome anyway.
   **Still forbidden: `apt-mark hold`/`unhold` and anything else that pins a
   version.**
4. **Respond in Portage's dialect.** Output format (`[ebuild N/U/R/D]`, `>>>
   Emerging`, the unmerge block, `--help` layout) mimics real emerge. New
   features should match that voice.

---

## File layout (single file, top to bottom)

The line numbers below are from a much older and much shorter version of the
file, and they have been wrong by a growing margin ever since. Treat the
*order* as the map and re-grep for anything specific — the sequence has not
changed, only the offsets. (This paragraph used to carry both figures and
they went stale twice, which is the same lesson the file table above states
as a rule: `wc -l` is right there.)

- **Imports + path constants** (~11–39): stdlib only; `lzma` is optional
  (minimal builds strip it — code falls back to `.gz`/plain). Paths:
  - `LIB_DIR=/var/lib/emerge-dpkg`, `TREE_DIR=$LIB_DIR/tree`,
    `WORLD=$LIB_DIR/world`
  - `DISTFILES=/var/cache/emerge-dpkg/distfiles`,
    `BINPKGS=/var/cache/emerge-dpkg/binpkgs` (PKGDIR for `-b/-B`),
    `PORTAGE_TMPDIR=/var/tmp/portage` (where `-b/-B` unpack and build)
  - `STATUS=/var/lib/dpkg/status`
  - config-merge paths defined later: `CONF_FILE=/etc/emerge/dispatch-conf.conf`
    (alt `/etc/dispatch-conf.conf`), `ARCHIVE_DIR=/var/lib/emerge/config-archive`,
    `UCF_CACHE=/var/lib/ucf/cache`
- **Colours + message helpers** (~83–104): `einfo/ewarn/eerror`, and `eblock()`
  which prefixes every line of a multi-line error with `!!!` (used for
  `NduWall`). `want_color()` decides once, into `USE_COLOR`: **`NO_COLOR`
  disables it if the variable is set and non-empty, whatever it contains**
  — so `NO_COLOR=0` disables colour, which is the convention working as
  specified rather than a bug. Reading the *value* is the mistake it exists
  to prevent, since every tool would then spell "off" differently and none
  would agree; an exported-but-empty variable counts as unset, which an
  `"NO_COLOR" in env` test would get wrong. Otherwise colour follows
  `sys.stdout.isatty()`.

  Both inputs are parameters rather than globals, so the decision is
  testable without patching `os` or `sys` — which the suite's own leak
  sentinel would then have to catch. The unit tests cover the rule; a
  separate test drives the real script through a `pty.openpty()` pair and
  reads the bytes back, because a helper nothing wires up is the shape of
  two bugs already shipped here. That one earns its place: breaking *only*
  the wiring (`USE_COLOR = sys.stdout.isatty()`, bypassing the function)
  fails it and nothing else.

  Reading those bytes has its own trap, worth knowing before writing
  another pty test: once every slave fd is closed, Linux answers `EIO` on
  the master rather than handing back what is still buffered. Drain it
  non-blocking with the slave still open.

  **Portage's own `NOCOLOR` is honoured too**, and it is the opposite kind
  of variable: read for its *value*, where `true`, `yes` or `1` (any case,
  surrounding space ignored) turn colour off and anything else leaves it
  alone. Those semantics come from the owner rather than from a
  measurement — there is no Portage here to check against, and guessing at
  them is how the `sddm-greeter` entry that matched nothing got written.

  **The two spellings disagree about the same string, and that is not a
  bug to tidy up.** `NO_COLOR=0` turns colour **off**; `NOCOLOR=0` leaves
  it **on**. One is a convention about a variable being set, the other is a
  setting, so neither can be implemented in terms of the other however much
  the names suggest it. `test_the_two_spellings_disagree_about_zero` pins
  both in one place precisely because the next reader will see a typo.
- **`run`/`capture`/`stream_lines`** (~110–138): `stream_lines` splits a binary
  pipe on both `\r` and `\n` to tame dpkg's pty carriage-return progress
  (fixes run-together/space-padded output). All real apt/dpkg installs go
  through it with `-o Dpkg::Use-Pty=0`.
- **Debian version comparison** (~140–189): `vercmp` implements policy 5.6.12
  (epoch, upstream, revision; `~` sorts before everything). `meets(v,op,want)`
  applies a constraint. This is native (not shelling to `dpkg --compare-versions`)
  for speed and for the apt-less case.
- **`_dep_ok`** (~191): is a dependency alternative already satisfied by an
  installed/chosen package or a Provides? `provides_of` is a **callable**
  (name -> list), not a dict — a past bug called `.get()` on it.
- **`ndu_solve` + `_DpkgIndex`** (~212–414): THE shared `--no-dep-upgrade`
  solver (see its own section below).
- **Version-suffix + session-critical** (~416–555):
  - `upstream_version`, `same_upstream` — detect "same upstream, only the
    Debian revision/binNMU/security suffix differs" (the `libgbm1 25.0.7-2 ->
    25.0.7-2+deb13u1` case).
  - Live session-critical detection (see its own section).
- **`NduWall` + blocker formatting** (~557–603): structured exception carrying
  the list of packages that would have to move, so the CLI can offer an escape
  hatch. `_format_movers` renders the labelled, per-package wall.
- **Control-file parsing** (~605–639): `parse_stanzas` (RFC822 stanzas),
  `parse_depends` (handles `a (>= 1) | b, c`, arch quals, build-profile `[...]`).
- **Shared display** (~641–721): `print_merge_list` (now flags `(session)`
  upgrades), `print_unmerge_list`, `ask_continue` (defaults Yes),
  `ask_yesno` (defaults No — used for risky confirmations).
- **`installed_state`/`is_protected`/`system_set`** (~723–743): parse dpkg
  status; `@system` = Essential + Priority:required.
- **`read_sources`/`fetch`** (~745–786): parse `/etc/apt/sources.list` +
  deb822 `.sources`; `fetch` handles http(s):// and file:// (bare paths too).
- **`class DpkgBackend`** (~788–1308): world file, `sync` (incl. USB flat-dir
  indexing via `dpkg-deb`), `_load_index` (lazy all-versions), the classic
  resolver `_resolve_inner`, `_resolve_no_upgrade` (calls `ndu_solve`),
  download+SHA256, `merge` (dpkg `--unpack`/`--configure`), unmerge, depclean
  (world-closure), search.
- **`class _AptIndex`** (~1310–1367): lazy `apt-cache show`-backed index for
  `ndu_solve` on the apt backend; discovers virtual providers via
  `apt-cache showpkg`.
- **`class AptBackend`** (~1369–1762): `sync`=`apt-get update`; `resolve` builds
  an `apt-get` action and parses `-s` simulation; `_resolve_no_upgrade` uses
  `ndu_solve` via `_AptIndex`, executes as `pkg=version` args; `merge` streams
  translated apt output; unmerge/depclean delegate to apt; source builds
  (`resolve_source`/`build`) — `apt-get source` + `dpkg-buildpackage`, products
  to PKGDIR, `+local1` changelog bump so `@world` won't clobber local builds.
- **Config-merge subsystem** (~1790–2190): dispatch-conf, and after it the
  ancestor recovery that feeds it (`dpkg.log` parsing, the three sources for
  a `.deb`, the snapshot chain). See its section.
- **`HELP`, `LONG_FLAGS`, `pick_backend`, `main`, `_finish_merge`**
  (~2195–end): arg parsing (Portage-style bundled short flags), action
  dispatch, `NduWall` handling with the interactive escape hatch, `argv[0]`
  dispatch so symlinking to `dispatch-conf`/`etc-update` works.

---

## Backends: mapping to Debian tools

apt backend uses: `apt-get` (install/remove/dist-upgrade/autoremove and
`-s -qq` simulation), `apt-cache` (search/policy/show/showsrc/madison/showpkg),
`apt-mark showmanual` (world = manual marks), `dpkg-query`. **aptitude is not
used at all.**

dpkg backend uses only: `dpkg`, `dpkg-deb`, `dpkg-query`, `tar`, `urllib`, and
its own everything-else.

**The dpkg backend is single-architecture, and now says so.** `installed_state()`
is keyed by package name, and after `dpkg --add-architecture i386` that is
ambiguous: `libfoo:amd64` and `libfoo:i386` are two installed packages
sharing one name, and the later stanza in the status file silently won. So
the resolver planned against a view of the machine with packages missing
from it, and `emerge -C libfoo` went all the way to dpkg, which refuses —
"ambiguous package name 'libfoo' with more than one installed instance",
verified against real dpkg with two hand-built `.debs`.

Keying by `name:architecture` throughout is the real fix and a real piece of
work: it reaches the resolver, the world file, depclean, and the index,
which `sync` fetches for `binary-<native>` only, so a foreign-arch package
has no index entry to be resolved against at all. The backend exists for
embedded boxes, which are single-architecture, and the apt backend — what
runs on any desktop that has i386 enabled — delegates to apt and is
unaffected. So the position is: **detect it and say so**, rather than
half-supporting it.

- `installed_state()` records every colliding name in `MULTIARCH_INSTANCES`
  as it parses, since it is a property of the file and the function is
  called from a dozen places.
- `resolve` warns once, after the progress line, naming the packages.
- `unmerge` refuses a name it cannot disambiguate and prints the command
  that works (`dpkg -r libfoo:amd64`), rather than letting dpkg produce the
  raw error after the plan has already been shown and confirmed.

**Settled 2026-08-07 (owner): detect and refuse, do not implement it.** The
rejected option was keying by `name:architecture` throughout, and it is
rejected on scope rather than on difficulty: it reaches the resolver, the
world file, depclean and the index, and `sync` fetches `binary-<native>`
only, so a foreign-arch package has no index entry to be resolved against
at all — which makes it a feature to build, not a refactor to apply. The
backend exists for embedded boxes, which are single-architecture; any
desktop with i386 enabled runs the apt backend, which delegates to apt and
is unaffected. Half-supporting it is the one answer nobody wanted.

### CLI surface (Portage dialect)

- `--sync` — apt: `apt-get update`; dpkg: fetch `Packages` indexes into
  `TREE_DIR` over http(s)/file. A `file://` flat entry pointing at a bare dir of
  `.deb`s gets an index generated on the fly (USB-stick repo).
- install atoms; `-a` ask, `-p` pretend, `-v` verbose, `-u` update, `-D` deep,
  `-1` oneshot (don't record in world), `-f` fetchonly.
- Sets: `@world` = `@selected` + `@system`. `@selected` = world file (dpkg) /
  `apt-mark showmanual` (apt). `@system` = Essential+required. `world`/`system`
  bare words accepted. On the dpkg backend `@selected` is really the world
  file **intersected with what is installed** — see the open question in the
  backlog; an entry that is not installed is skipped, and now says so.
- **Atoms are Debian names, and Portage spellings are met halfway.** A
  category is accepted and dropped (`app-misc/sl` is `sl`), because Debian
  has none. A leading version operator is refused with the spelling that
  works: apt's `sl=5.02-1+b1`, not Portage's `=sl-5.02-1+b1`. Position is
  what separates them — the same `=` is Debian's syntax when it follows the
  name and Portage's when it leads.

  All of this used to fall through to apt and come back in apt's words, and
  the worst of them was actively misleading: `emerge app-misc/sl` answered
  *"Unable to locate package app-misc"*, naming a package nobody had asked
  for. A tool whose premise is that emerge's command line works here should
  not answer in the vocabulary of the thing it is driving.

  Two things are deliberately *not* reinterpreted, because Debian already
  owns the syntax: `sl:i386` is a multiarch qualifier rather than a Portage
  slot, and anything path-shaped is a local `.deb` for apt to install.
  That second one is why category-stripping is guarded — `pool/sl.deb` has
  a category-shaped first component, and dropping it hands apt a file that
  is not there.
- `-C`/`--unmerge`, `--depclean`/`-c` (apt: `autoremove`; dpkg: world-closure).
  `--depclean foo` removes only `foo`, and only if `needed_by()` finds nothing
  staying that needs it; both backends share that answer. The names were
  ignored until 2026-12-10, so it ran the whole-system clean.
- `--deselect` — drop packages from `@selected` without unmerging them.
  apt: `apt-mark auto`; dpkg: edit the world file. Honours `-p`.
- `--info` — the block to paste into a bug report. Its rows were chosen from
  this program's own failures rather than from Portage's list, which is
  mostly compilers and USE flags: the backend in use, dpkg and apt versions,
  the architecture **and any foreign ones**, the locale, whether `gpgv` and
  `lzma` are present, how many source entries are enabled, what decides a
  config review (the archive's size, whether ancestor recovery is on, how
  many files are pending, whether `/var/log/dpkg.log` exists), and what the
  graphical session looks like from here. Every one has cost somebody a
  misdiagnosis in the notes below. `show_info` is the authority on the
  current list rather than this paragraph, which has already fallen a row
  behind once. Like `--version` and `--help` it answers and exits,
  constructing no backend and writing nothing.

  Reading `--backend=` in argv order was a wart the two of them shared:
  `emerge --info --backend=dpkg` reported the apt backend and
  `emerge --backend=dpkg --info` reported the dpkg one. The flag is scanned
  before the loop now, so the same command gives the same answer.
- `-n`/`--noreplace`, `-o`/`--onlydeps`, `--exclude`, `--keep-going`
  (2026-12-10). **`--exclude` is arguments to one apt run**, never a hold
  (hard rule 3): an installed package is named at its installed version, one
  that is not as `name-`, and `refuse_excluded()` then checks apt's plan,
  since asking a resolver is not proof. Without `-u` nothing is named,
  because `--reinstall` would reinstall it, and the check alone carries it.
  `--onlydeps` simulates twice: the second run names what the first would
  have brought in, less the targets.
- `--resume`/`-r` (2026-12-10) -- Portage's verb for a merge that failed or
  was interrupted, and the state apt refuses everything else in. It runs
  `dpkg --configure -a`, then on apt `install --fix-broken` as an ordinary
  merge: same plan, same consent to removals. Failures name it
  (`resume_hint()`) when `unfinished_packages()` finds anything.
- **A `-b` build follows the archive's source** (2026-12-10). `+local1` was
  chosen so `@world` would not replace a local build, and it also outranks
  `+deb13u1`: such a package never got a security update and nothing said so.
  `-u` on a set rebuilds it when the source moves
  (`resolve_source_upgrades()`), installing what dpkg calls a downgrade. A
  suffix sorting just above the source version (`+~local1`) was rejected: it
  sorts below a binNMU's `+b1` too, so the next `@world` would replace it.
  Where the archive's own version outranks the build, apt replaces it and the
  run says how to build it again.
- A path to a `.deb` installs on the dpkg backend too, its dependencies from
  the tree, and without a tree when the file needs none.
- `--purge` with `-C` or `--depclean`, and `--eclean`, also as `eclean`
  (2026-12-10). Neither is Portage's own: `-C` there leaves configuration
  behind, and eclean is gentoolkit's. They are here because the holder means
  emerge to replace typing apt, and these were what still needed it.
  `--eclean` names the files it takes and unlinks them under apt's own cache
  lock, so that what `-p` shows is what goes; a package built here is not a
  download, and the newest of each stays even with `--deep`.
- `-b`/`--buildpkg`, `-B`/`--buildpkgonly` (apt only).
- `--dispatch-conf` / `--etc-update` (config merging).
- `--no-dep-upgrade`, `--with pkg,pkg` (see below).
- `-pv` names who publishes each package, `snurra-0.28::debrepo`
  (2026-12-17), in Portage's place for the repository. It is the Release
  file's Label, which is what apt's simulation prints, and not the suite or
  the Origin: Debian's security updates have Debian's Origin and a Label of
  their own, and debrepo's suite is Devuan's codename, and
  the question, asked 145 times of `apt-cache policy` in twelve days of
  sessions here, is whose package this is. So what is shown is not always
  what `pkg::release` takes, which is a suite or codename, as apt's is.
- **Portage's option grammar** is brought to one spelling by `portage_args()`
  before `main()` reads it: `--ask n`, `--ask=n`, `-j4`, `--backtrack 30`,
  and `EMERGE_DEFAULT_OPTS` in front. What asks for something that already
  happens here (`-k`, `-g`) or that Debian has no notion of (`-N`,
  `--with-bdeps`) is accepted and ignored (`IGNORED_OPTS`); **an option that
  would change the result is never in that list**, it is implemented or
  refused. `-jN` is `parallel=N` for a source build.

---

## `--no-dep-upgrade` (the big/subtle feature)

**Goal:** install/upgrade a target without *upgrading* anything already
installed — to avoid dragging up libc/systemd/kernel (reboots) or the graphics
stack (session restart) just to get a leaf package. Not a pin: it *searches*.

**The rule (final, after several iterations — get this right):**
- A dependency that **is installed and satisfies** its constraint → kept at
  exactly the installed version. Never version-searched.
- A dependency that **is not installed** → take the newest version whose whole
  subtree upgrades nothing installed; step back through its own older versions
  as conflicts are found.
- A dependency that **is installed but cannot satisfy** a constraint → genuine
  wall. Report it.

So version searching only ever ranges over *not-installed* packages. Installed
ones are pinned-to-disk or they're blockers. (Earlier wrong versions: searched
all deps to newest; then searched `>= installed` even for installed packages.)

**Architecture:** one shared solver `ndu_solve(index, inst, iprov, worklist,
atoms, update, allow)` over an abstract index with `all_versions(name)` /
`has(name)` / `provides_of(name)`. Both backends feed it:
- dpkg: `_DpkgIndex` over the in-memory tree (needs all versions per package —
  `_load_index(all_versions=True)`, lazy, only when `--no-dep-upgrade` runs).
- apt: `_AptIndex`, lazy `apt-cache show` per package, then execute the chosen
  versions as `apt-get install pkg=version ...`.

**Escape hatch** (for same-upstream / lockstep walls like the deb13u1 case):
- When the only blocker is a `same_upstream` revision bump, the wall says so
  and names the forcing package + exact constraint.
- Session-critical movers are flagged (see next section).
- `--with pkg,pkg` permits named installed packages to move while everything
  else stays strict; under `-a` the wall is followed by a **default-No** prompt
  offering to allow just the listed movers and re-resolve. `NduWall.movers`
  carries the structured data driving both.

**The guarantee is enforced on apt's plan, not just the solver's.** On the apt
backend `resolve()` runs the solver, turns its choices into `pkg=version` pins,
and then *re-simulates through `apt-get -s`* — and it is apt's plan that gets
executed. Pinning the packages the solver chose does not stop apt from
upgrading installed ones it was never told about, so `_wall_from_merges()` is
applied to apt's simulation as well. Do not remove that second check: without
it the flag silently did nothing on lockstep stacks (see below).

**Virtual dependencies:** provider substitution triggers on "this name has no
versions of its own", NOT on `index.has()`. `has()` is *true* for a virtual
name precisely because something provides it, so testing it never fires and the
virtual name lands on the stack as if real. Also note `_AptIndex.provides_of()`
leaves an empty list behind as a "already probed" marker — `has()` must test
`bool(self._provides.get(name))`, not key presence.

**Search:** real backtracking, iterative with an explicit decision stack (an
`@world` closure is far deeper than Python's recursion limit, so recursion is
not an option). Each decision keeps the state that preceded it; exhausting one
package's versions resumes the previous decision at its next candidate. This
replaced a greedy solver that committed permanently to each choice and only
stepped the package in front of it — it reported false walls on any graph that
only resolves with an older version of an *earlier* dependency, and the
give-away was a wall naming a package with installed version `?` (i.e. one that
is not installed at all).

**Two passes, escalating on demand** (`ndu_search`). The first takes the
first alternative of every `a | b`, which is what apt and dpkg do and what
almost every graph wants. Only if that reports a wall or runs out of budget
does it run again with alternatives branched on as decisions of their own.
So the common case never pays for a search it did not need, and a wall the
user is shown has already survived an exhaustive pass.

- The retry is **skipped when the closure contained no real choice** — `a |
  b` where both resolve to the same package is not a decision, and retrying
  would only double the time before reporting the same wall. `ndu_solve`
  records this and tags the exception with `had_alternatives`.
- If the second pass fails too, the **first** failure is raised: it names the
  blocker the user can actually act on.
- `--backtrack=N` (Portage's spelling) multiplies the step budget for the
  retry; `--backtrack=0` disables it. Default 10.
- Budget exhaustion raises `NduIncomplete`, a `RuntimeError` subclass so old
  handlers still work, but distinguishable so the caller can try harder. Do
  **not** turn it into an `NduWall`: giving up early is not proof that no
  resolution exists.

**Still not complete:** this branches over versions and alternatives, which
covers the cases seen in practice, but it is not a SAT solver and makes no
completeness guarantee beyond the step budget.

**Two semantics worth knowing before editing:**
- A pinned (installed) package is represented by a synthetic stanza with no
  `Depends`, so it contributes nothing further to the closure. Deliberate: it
  is installed, so its deps are already satisfied, and walking them would make
  `@world` re-derive the entire installed tree.
- Consequently a constraint can only reach an installed package from a
  not-installed dependent, which `forces_installed_upgrade()` catches first.
  The `satisfies()` test on the pin in `candidates()` is a backstop — verified
  by instrumentation to fire zero times across the libsdl3-dev wall, the
  full-allow-set resolve and `@world`. Keep it, but don't expect a test to
  reach it.

**Perf:** faster than the greedy version it replaced, because each decision is
made once instead of being repeatedly rejected and restarted. On this box:
libsdl3-dev wall 4.6s (was 7.7s), `@world` 36s (was 47s).

Those two figures are **not reproducible any more, and not because anything
regressed** — see the section below. Re-measured 2026-08-05 on the same box,
now fully updated: `--no-dep-upgrade -p libsdl3-dev` is 7.9s and
`--no-dep-upgrade -p @world` is 23.8s. Neither is comparable to the number
above it: the first used to be a *wall* (stop at the first thing that cannot
move) and is now a full 33-package resolve, and the second has far less left
to consider on an up-to-date system. A timing tied to live system state
measures the state as much as the code.

### Validated against the live trixie tree (the libsdl3-dev case)

`libsdl3-dev` is not installed on trixie and pulls the Mesa stack from
`25.0.7-2` to `25.0.7-2+deb13u1` — 9 upgrades, 7 of them session-critical. This
reproduces the originally reported failure exactly, and running it turned up
three bugs, all now fixed and regression-tested:

1. **apt's extra upgrades went unchecked** (the serious one). The
   `no_dep_upgrade` branch of `AptBackend.resolve()` did not return; it fell
   through to the apt simulation, which rebuilt the merge list from apt's
   answer and overwrote the solver's. `--no-dep-upgrade --with libgbm1,
   mesa-libgallium libsdl3-dev` therefore produced *exactly* the no-flag plan:
   9 upgrades, none of them permitted, no warning.
2. **Virtual packages became inescapable walls.** `gir1.2-gio-2.0-dev` (a pure
   virtual provided by `gir1.2-glib-2.0-dev`) was reported as an installed
   package that had to move. It is not installed, so `--with` could never
   release it — the wall repeated forever.
3. **The suggested `--with` dropped earlier grants**, so following the hint
   bounced you back to the previous wall. `_with_arg()` now merges the
   accumulated allow-set in.

Current behaviour: the wall reports the whole Mesa block at once with the full
`--with` line, and converges in two steps. Lockstep stacks genuinely move
together — that is the archive's doing, not a solver defect.

**This scenario has since expired, and nothing failed when it did.** The box
was updated: Mesa is at `25.0.7-2+deb13u1` now, so there is nothing left to
drag up and `--no-dep-upgrade -p libsdl3-dev` resolves cleanly — 33 new
packages, no wall. Anyone re-running it to check this section would find the
feature apparently doing nothing, and conclude either that the section is
wrong or that the flag is broken.

That is how live-system evidence always expires: silently, because the
machine moved rather than the code. The three bugs above stay covered by
their own unit tests, and the *scenario* is now pinned by
`TestTheLockstepWall`, which rebuilds it from a synthetic index — two
packages installed at `25.0.7-2`, a target needing both at
`25.0.7-2+deb13u1`. It walks the wall the way a user does: wall, take the
suggested `--with`, wall again, take that line, resolve. Written the obvious
way first with a single mover, where the assertion about accumulating grants
**could not fail**, because with one mover there is no earlier grant to
drop; the mutation walked straight through it. Two movers is the smallest
version of this scenario that tests what it claims to.

---

## Session-critical detection (newest work)

**Purpose:** say which upgrades replace code the running X or Wayland session
is using, and which of those end the session.

**Almost none end it, measured 2026-12-11.** This section, the README and the
plan said an upgrade "may restart X/Wayland and close running apps". The
maintainer scripts of every display manager in trixie, of Trinity's tdm, the
X server, dbus, systemd and elogind were read: on upgrade, `slim` restarts
under systemd, `greetd` without it, `seatd` either way, and xdm, wdm and tdm
only where their options file says `restart-on-upgrade`. The rest reload or
do nothing, and no library or X server package restarts anything. So
`ends_session()` reads the installed postinst of a *running* display manager
and only that is told as "the session ends"; everything else says the session
goes on with the old files until logout.

**Mechanism (derived, not a hardcoded list):**
1. `_find_session_leaders()` — scan `/proc/*/comm` for names in
   `_SESSION_LEADER_COMMS` (Xorg/Xwayland, gnome-shell/kwin/sway/weston/
   plasmashell/mutter/... , gdm/sddm/lightdm/greetd/...). Returns
   `(pid, comm)` pairs, or **None** if `/proc` could not be scanned at all —
   "we cannot tell" is a different answer from "nothing is running".
2. `_proc_mapped_code(pid, comm)` — the session's *code*: `/proc/PID/exe` plus
   every mapping from `/proc/PID/maps` that carries the execute bit or is named
   `.so`. Data mappings (fonts, icon caches) are skipped.
3. `compute_session_critical_packages()` — one **batched** `dpkg-query -S` maps
   those paths → packages (batched is ~8x faster than per-file). Cached per
   process.
4. `is_session_critical(name)` — the live set, with the static
   `_SESSION_CRITICAL_EXACT`/`_PREFIX` sets as a **floor underneath it**
   whenever a session exists. No session and we could look → nothing is
   critical. Could not look (`_session_blind`) → static set only.

**Two permission traps this had to be fixed for** (both real, both found on the
trixie desktop — don't reintroduce them):
- **Collect the executable, not just libraries.** Matching only `.so` meant the
  packages shipping the running compositor, X server and display manager were
  never flagged: `kwin-wayland`, `xwayland`, `sddm`, `xserver-xorg-core` all
  came back false. `plasma-workspace` was flagged only by accident, because it
  happens to ship a library `plasmashell` maps.
- **Hardened leaders are opaque to non-root.** A setcap'd compositor runs with
  `dumpable=0`, so `/proc/PID/{maps,exe}` is root-only — as a normal user,
  `kwin_wayland`, `Xorg` and `sddm` (three of five leaders here) contribute
  nothing, and `emerge -p` is usually run unprivileged. When `exe` is
  unreadable the leader's `comm` is resolved on `PATH` instead, which still
  names the binary.

**After a merge, what still runs the old version** (2026-12-11, after the
holder asked how to update without a reboot and nothing could say what one
was needed for). `outdated_processes()` reads `/proc/*/maps` for executable
mappings marked `(deleted)` whose path exists: dpkg renames the new file over
the old. Processes in another pid namespace are left out, since a container's
paths are not ours. `restarts_due()` sorts them by what restarts each: a
service from its cgroup or, under sysvinit, from the init script naming the
executable; a user's program; the session; or a reboot, for init, dbus,
logind, getty, the display manager and a newer kernel. It restarts nothing:
the same scan is what a person needs to choose the moment.

**NEWS.Debian ends a merge too**, the entries newer than the version replaced
and once per text, from `/usr/share/doc`: Portage's elog. After the merge and
not before it, since the text is inside the packages; apt-listchanges opens
them from an apt hook, which the dpkg backend has no counterpart to.

**Measured cost:** ~120ms once on this desktop (dominated by the single
`dpkg-query -S`), ~2ms and empty on headless. Cached to 0ms after. Independent
of package count → cheap enough that it runs on **every** `-a/-p/-v` merge list,
not just `--no-dep-upgrade` walls: session-in-use upgrades get an inline
`(session)` marker + a summary warning.

**Verified on the target desktop:** all five leaders (`sddm`, `Xorg`,
`kwin_wayland`, `Xwayland`, `plasmashell`) are matched with no `comm`
truncation problems, so the 15-char audit is clean for KDE/sddm at least. The
greeter entries (`gdm-session-wor`, `lightdm-gtk-gre`) are from file lists.

**Trinity was missed until 2026-12-10.** Only `Xorg` matched on a Trinity
desktop, so a batch replacing the running `twin`, `ksmserver` and `tdm` was
listed with no marker at all. Their names were read from the live session:
all but `tdm` and `kdesktop` run inside `tdeinit`, and each sets its own
`comm`. An unlisted desktop fails silently: with an X server found, the
scan counts as having looked. So the list was filled from the archive the
next day: trixie's providers of x-window-manager, x-session-manager and
x-display-manager and its Wayland compositors, 45 of the names read from
/proc with the program running in a container under Xvfb or headless, the
rest from the packages' file lists. Not listed: clfswm, stumpwm and xmonad,
whose process name depends on the Lisp or on the user's own build.

**Remaining gaps:**
- The maintained thing is `_SESSION_LEADER_COMMS` (process names), much
  shorter/slower-changing than a library list. An exotic compositor not in it
  falls back to the static floor.
- Only sees *currently mapped* code; a lib the session `dlopen`s on demand
  (some driver plugins) may be missed at scan time.
- **The derived set is broad and will cry wolf.** 428 packages here, because
  anything `plasmashell`/`kwin` has mapped counts — including `libacl1`,
  `libaom3`, `ark`. Upgrading those will not close anyone's session, so
  `(session)` overstates the risk on a KDE box. Left as-is deliberately: the
  claim "in use by your graphical session" is literally true, and narrowing it
  means guessing which libraries a restart actually depends on. Worth
  revisiting if the warning proves noisy in practice.

---

## Config-file merging (dispatch-conf)

Debian already parks updated conffiles as `.dpkg-dist`/`.ucf-dist` (== Portage's
`._cfg0000_`). What was missing: a batched review tool, an archive of the
*previously shipped* version (the 3-way ancestor), and hunk-level merging.

- Every apt/dpkg install runs with `--force-confold --force-confdef` so nothing
  prompts mid-install; updates are parked.
- `archive_settled()` runs **after** install and archives the conffiles that
  are what dpkg recorded as shipped, by md5, to `ARCHIVE_DIR`. **Until
  2026-12-11 it took every file dpkg had not parked, and that lost edits.**
  dpkg parks nothing where the package did not change a file the user did, so
  after `emerge foo` at an unchanged conffile the archive held the user's
  copy as the original; at the next change the file was "unmodified locally"
  and the new version took its place. Reproduced on both backends. So an
  ancestor identical to the user's file is not believed beside a parked
  update either: neither dpkg nor ucf parks one beside an untouched file.
- `keep_originals()` runs **before** install: of every edited conffile with no
  ancestor the original is fetched, at the installed version, and taken only
  if its md5 is the recorded one. Measured on the holder's machines the same
  day: 20 edited files in 17 packages, the originals of 16 still to be had
  and 1 archived; after the next Devuan release none would be, as its archive
  is on no snapshot server and the sources then name the new release only.
  For Debian the snapshot lookup also asks stable and oldstable of that day. Parked files keep their older archive entry = the ancestor.
  `_retire()` promotes the parked copy to ancestor once resolved.
  **Timing is load-bearing** — a past bug archived the *incoming* .deb before
  install, making new==ancestor and silently discarding every update.
  One copy per file, overwritten, so the archive is bounded by the number of
  conffiles on the system (1,148 here) rather than growing per upgrade.
- **A file it cannot retire is skipped too**, for the same reason and with
  a sharper edge: `_accept` writes the merged file into `/etc` and *then*
  calls `_retire`, so a failure there ended the review with the change
  already applied, the parked copy still in place, every later file
  unreviewed and no summary of what had been decided. That is the shape a
  mergetool template with no placeholders once produced — the entry in the
  gotchas below — reached through a different door. Tolerating it is safe
  because both halves self-correct: a file left parked is offered again next
  run, where it now matches what is on disk and resolves without a question,
  and an unpromoted ancestor costs a 2-way review that dispatch-conf
  announces.
- **A file it cannot copy is skipped, not fatal.** The copy was unguarded, so
  one unreadable or unwritable conffile raised out of the whole pass — which
  runs after a *successful* install, and again from the failure path where
  its entire job is to record what landed and announce parked files before
  bailing out. An exception there replaces the error the user needed with a
  traceback and abandons every conffile after the failing one, each of which
  then has no ancestor. A full `/var` during an install is the ordinary way
  in. Losing one ancestor is cheap by comparison: dispatch-conf reviews that
  file 2-way and says so.
- `merge3()` — pure-Python diff3 (`difflib`), conflict markers
  current/as-shipped/new. `_significant()` strips comments+whitespace for the
  "wscomments-only" auto-apply.
- `dispatch_conf()` — auto-applies unmodified / wscomments-only / conflict-free
  3-way; interactive only for real conflicts (keep/replace/merged/$EDITOR/
  mergetool/skip/quit).
- Configurable via `/etc/emerge/dispatch-conf.conf` with Gentoo key names --
  `DEFAULT_CONF` is the list, and was already ahead of the copy that used to
  be here. `mergetool=` supports `{base}{mine}{theirs}{output}`;
  `merge=` takes dispatch-conf's positional `'%s' '%s' '%s'` and defaults to
  Portage's own `sdiff` line; `recover-ancestor=` turns off the fetch
  described below.
- Reachable as `--dispatch-conf`, `--etc-update`, or by symlinking the script.
- Scope: dpkg conffiles + ucf-managed files only. Files a maintainer script
  writes into `/etc` are NOT protected (would need pre/post snapshots).

### The review with no ancestor had no merge in it

Reported from a real review: a file with no archived ancestor announced
*"2-way review only"*, and pressing **5** answered *"no mergetool
configured"*. Both messages were true and the combination was a dead end.
What was left was keep-your-edits or take-the-update — dpkg's choice, the
one this whole subsystem exists to replace.

**The first fix was the wrong shape, and the owner said so.** It repaired
the external mergetool, which was genuinely broken three ways, and left
the real defect standing: **the built-in merge withdrew itself.** `merge3`
needs an ancestor, so with none there was no merged version, 3 and 4 were
not offered, and the only way left to combine two files was a tool the
user had to configure first. That is backwards. The built-in merge is
what this program offers in place of dpkg's whole-file choice;
`mergetool=` is for someone who prefers their own.

`merge2()` is the missing half, and it is not a lesser merge — it is the
same operation with one input fewer. Without an ancestor a change cannot
be *attributed* to a side, so every difference is a conflict rather than
something resolved silently; what it still does is share the runs the two
files have in common, so the reader is asked about the differences instead
of about the file. It is never auto-applied and cannot be: two files with
no differences are retired before the merge is reached, so `conflicts` is
always non-zero here.

Its invariant is property-tested rather than exampled, for the reason the
other three suites are: **resolving every conflict to the left reproduces
your file exactly, and to the right reproduces the new one exactly.**
Nothing dropped, nothing invented, whatever alignment difflib picks. A
hand-written expectation would encode what its author believed difflib
does, and be wrong in company with the code.

Writing it surfaced a **latent defect in `merge3`**: a config file's last
line need not end in a newline, and a marker appended after one that does
not was glued to it — `listen 80>>>>>>> new`. One corrupt line, in the one
place the reader has to look, and not removable by deleting marker lines.
Every fuzz case happens to end in a newline, which is why 80,000 random
triples never reached it. `_marker()` ends the content line instead,
adding a trailing newline the file did not have: the conventional and
recoverable of the two.

Three further defects, in the external tool, of which the third would have
made the other two fixes worthless:

- **`merge` now defaults to Portage's own line**, verbatim: `sdiff
  --suppress-common-lines --output='%s' '%s' '%s'`. It was an empty string,
  so the mergetool worked only for someone who had written a config file
  that nothing creates, and `--help` had been printing this exact line as an
  *example* the whole time. `sdiff` is from diffutils, which is
  `Essential: yes` — verified present in a bare `debian:trixie` image before
  anything is installed, which is what makes it a usable default where meld
  or kdiff3 would be a default that is absent by default. `mergetool=`
  still overrides it, so a configured tool is unaffected.
- **The menu names the tool and says when it is missing.** "launch
  mergetool" was printed identically whether one was configured, missing, or
  ready — the program knew the answer and made the user press the key to
  find out. Pressing it with an uninstalled tool is a shell exit of 127,
  which the result check reported as "did not produce a result": the
  symptom, with the cause hidden.
- **`run_mergetool` required exit 0, and sdiff returns 1.** It belongs to
  the diff family, whose convention is 0 = no differences, 1 = differences,
  2 = trouble — so a *successful* merge of two files that differ exits 1,
  and every file under review differs, that being why it is under review.
  The test is `< 2` now.

  Measured rather than read off the manual, because the safety of the
  looser test rests on what 2 actually covers: a completed merge is 1 with
  the file written; `q` at sdiff's prompt is 2 **and it empties the
  output**; EOF on stdin is 2; bad arguments are 2 with no file at all. A
  tool that returns 1 for something else — kdiff3 on cancel — is caught by
  the seed check, since a cancelled tool leaves the output as it found it.

The 2-way warning now says what the absent ancestor costs — every
difference becomes a conflict — rather than only that it is absent.

**Getting this in front of real sdiff took a pty, and the pipe version lied
in the safe direction.** Driving the review over a pipe has Python's
`input()` buffer the whole of stdin, so sdiff reads EOF, exits 2, and the
run reports "mergetool did not produce a result" — indistinguishable from
the bug being unfixed. Same trap as the colour test, and the same fix.

### Recovering the ancestor nobody archived

The archive is written by `archive_settled()` after an install emerge
performed, so a file parked by an upgrade that ran before emerge was
installed has no ancestor. `merge2` makes that survivable; `recover_
ancestors()` makes it unnecessary, because the ancestor is a specific,
nameable file — the conffile as shipped by the version installed *before*
the upgrade — and it can be fetched.

**Settled by the owner: fetch by default, through the full gpgv chain.**

**Where it comes from, cheapest first, and the ordering was measured
rather than assumed:**

- **The local apt cache: 25 of 789 upgrades, 3%.** apt keeps the `.deb`
  of the version it *installed*, not the one it replaced, so the obvious
  source is almost always empty. An earlier note here called this
  "possible but unreliable", which was too kind by an order of magnitude.
- **Still in an enabled repo: 15 of 100.** Common on stable, where a
  security update supersedes a version `main` still carries. `apt-get
  download` fetches it and apt verifies it against its own signed indexes,
  which is the same guarantee the next path builds by hand.
- **snapshot.debian.org: everything else,** and therefore the main path
  rather than a fallback. It keeps every version ever published.

**The chain is the machine's own, link by link.** `read_sources()` gives
the suites and the keyrings each source pins; the snapshot tree at a
timestamp is laid out exactly like the live archive, so `Verifier.release`
and `check_index` — the same code `--sync` uses — verify the Release
against those keys and the index against that Release. The `.deb` is then
checked against the SHA256 in that verified index. **Snapshot is trusted
for transport and nothing else**, which is the point: a hash served
alongside the file it describes vouches for nothing.

An ancestor that cannot be verified is not used, and refusing costs only a
2-way review. That is much the cheaper side of the trade, because a wrong
ancestor does not fail visibly — it silently decides which side of a merge
wins.

**The timestamp is when the old version was *installed*, not when it was
replaced**, and getting that backwards is how the first attempt failed:
at the moment of the upgrade the archive already holds the new version, so
the chain verified perfectly and reported that `bash=5.2.37-2+b8` was
never in trixie/main. `/var/log/dpkg.log` records both, rotations
included. It is local time with no zone, so it is converted through
`mktime`, which applies the offset in force *then* rather than today's.

Two parsing traps, both pinned by tests:

- **A reinstall is logged as `upgrade pkg 1.0 1.0`.** Counted as a version
  change it makes a package its own ancestor — and an ancestor identical
  to the new version discards the update silently, which is the same
  failure the archive-timing bug produced by another route.
- **Rotations are not in lexical order.** `dpkg.log.2.gz` is older than
  `dpkg.log.1`, which is older than `dpkg.log`.

**Verified against the live archive**, not only fixtures: `/etc/bash.bashrc`
and `/etc/nanorc` both recover their real shipped ancestors through the
signed chain, byte-identical to the files on disk, in about 3 seconds each
— dominated by the ~10 MB `Packages` index, which is the price of a real
chain and is why the result is archived rather than re-fetched. A file no
package owns (`/etc/sysctl.conf` here) is skipped rather than guessed at.

`AncestorRecoveryEndToEnd` covers all four links with real gpg and a real
`.deb`, and it exists in that shape because mutation testing found the
stubbed tests insufficient: bypassing `check_index` left every end-to-end
test passing. A tampered `.deb` and a tampered index both stop the run; an
untrusted signature recovers nothing and says why.

### Recovery is native-architecture, and that is a limitation

Both places a `.deb` is looked for are keyed by the native architecture:
the cache filename, and the `binary-<arch>` index on snapshot. A package
installed **only** for a foreign architecture is therefore not found, and
its config files get a 2-way review. That is the safe end of the failure
— no ancestor rather than somebody else's — but it is silent, so it is
written down here rather than left to be rediscovered.

**The ordinary multiarch case is unaffected, which is what makes this a
limitation rather than a bug**, and it was checked rather than assumed:

- A library installed for two architectures carries the same version in
  both. dpkg logs them as separate lines (`libfoo:amd64`, `libfoo:i386`)
  and the same-version rule in `package_histories` collapses them back
  into one history, so the ancestor comes out right.
- Where the two genuinely diverge, the log's last entry stops matching
  what dpkg reports and the agreement check in `_previous` refuses the
  answer. `installed_state()` is keyed by name alone, so which of the two
  it reports is not something to rely on — and here that does not matter,
  because either way the answer is "give up".
- `Architecture: all` is listed in every `binary-<arch>` index, so an
  arch-independent package — which is most of what carries interesting
  conffiles — is unaffected either way.

All four are pinned by tests, so a later attempt to "fix" this cannot
quietly start producing a *wrong* ancestor instead of none.

Keying the whole path by `name:architecture` is the same piece of work
the dpkg backend declined, for the same reason and recorded in its own
section: **detect and degrade rather than half-support.** Unlike there,
this one reaches the apt backend too, since `--dispatch-conf` is
backend-independent — a desktop with i386 enabled is exactly where it
would show up.

### Bounding it, for the network that does not answer

A refused connection fails at once; one whose packets are dropped does
not, and urllib's default leaves each request sitting for a minute. That
is *per request*, and recovery makes a lot of them: a verify tries
InRelease and then detached Release, for every source, for every package
— and since the timestamp is part of the snapshot URL, the `Verifier`'s
per-source cache does not span two packages. Left alone, an eight-file
review behind a black-holing firewall is over an hour of a command whose
actual job is reviewing config files.

Three bounds, and the third is what makes it bearable rather than merely
finite:

- **A shorter socket timeout** for recovery (`ANCESTOR_TIMEOUT`, 15s)
  than `--sync` keeps (60s). It is per socket *operation*, so a slow but
  moving download is unaffected and only a stalled connection trips it.
  The `Verifier` takes it as a constructor argument, because it makes the
  first request and therefore the one that hangs.
- **A ceiling on the whole pass** (`ANCESTOR_BUDGET`, 120s), since the
  timeout only ever bounds one request. `apt-get download` gets it too:
  apt's own `Acquire::http::Timeout` is 120s *and* it retries, which is
  tuned for a command someone asked to run rather than a lookup inside
  one.
- **Noticing the difference between a stall and a miss.** A 404 costs
  nothing and the next source is worth trying; a socket that accepts and
  never answers will do the same to every source and every package
  behind it. When a source's verify both fails *and* takes at least the
  timeout, the run stops asking. Detected by measuring rather than by
  exception type, because `socket.timeout` only became `TimeoutError` in
  3.10 and this runs on 3.9.

Measured against a listener that accepts connections and never replies,
eight files: **unbounded → 120.2s with the budget alone → 30.1s** with
the stall check, and it says why rather than going quiet. The working
path is unchanged — `/etc/nanorc` still recovers in about three seconds.

The budget is a parameter rather than an interval so a test can hand over
one already spent without patching the clock. `time` is the same module
object the test process uses, and the module sentinel has caught more
than one leaked patch of exactly that kind — including one added while
writing *these* tests, named by the sentinel rather than by review.

### The unit half does not run off a Debian box, and now it is measured

This file has said the unit suite is stdlib-only and that the integration
classes skip themselves "so the suite runs off a Debian box". Nobody had
run it off one. On `python:3-alpine` — musl, busybox, no dpkg, no GNU
diffutils — `python -m unittest test_emerge` reports **22 failures and
errors**, and it did so before this session as well as after.

Nineteen of them are dpkg-backend tests that reach for real dpkg
behaviour without a `HAVE_DPKG` guard; the rest are backend selection,
`--version`, and the pty colour test. **Pre-existing, out of scope here,
and raised rather than fixed in passing** — guarding twenty tests is its
own piece of work, and the claim above is the thing that was wrong rather
than the tests.

What *is* fixed is the four this session added, all with one cause: a
mergetool test that names a real program answers with the
not-installed check instead of the guard under test. `meld` skipped the
guard on any box without meld; changing it to `sdiff` moved the hole
rather than closing it. They use `sys.executable` now, which exists by
definition, and the menu test asserts the tool is *named* rather than
which suffix follows it, since the line legitimately reads
`(sdiff: not installed)` where it is not there.

Measured both ways: the failure set on Alpine is now byte-identical to
the pre-session tree's. That comparison is the only honest way to say
"this change did not make portability worse", and it is worth more than
either number on its own.

### A skip condition nobody had named

`AncestorRecoveryEndToEnd` guarded itself with `shutil.which("dpkg-deb")`
written inline at the class. Every other class in that file guards on a
named `HAVE_*` constant, and `TestEveryCapabilityIsPresent` enumerates
those constants so that a strict run *fails* naming what is missing —
which is the whole defence against a green run that quietly tested half
of what it claimed. An inline condition is outside that list, so a
machine without `dpkg-deb` would have skipped the entire recovery chain
and still reported OK under `EMERGE_TESTS_REQUIRE_ALL=1`.

Exactly the shape that cost eleven tests once already: gpgv installed in
CI, gpg not, and the signature suite never ran there at all. It is
`HAVE_DPKG_DEB` now, and in the list.

Verified rather than reasoned about, twice over: forcing the constant
false makes the strict run fail with `['dpkg-deb']`, and running the
integration suite *in the CI container with the CI package list and
`EMERGE_TESTS_REQUIRE_ALL=1`* shows the four recovery tests executing
rather than skipping.

**Packaging needed nothing.** Recovery adds `dpkg-deb`, `tar` and — via
the default mergetool — `sdiff`, and all three come from packages marked
`Essential: yes`. `gpgv` was already a `Suggests` and stays one, since
both features that use it degrade rather than fail. `make deb` builds,
and the installed binary answers `--info` with the new rows on a fresh
container.

### The archive was the fourth thing to need an atomic write

`_store_ancestor` used `shutil.copy2`, which writes straight over the
destination — the exact shape `write_atomic` exists to remove, and the
same failure the world file, the config file and the index each had in
turn. A torn ancestor is not an unreadable one: it parses perfectly with
lines missing, and every later 3-way merge is then made against a file the
package never shipped, which is a wrong merge rather than an error.

It was survivable while this ran only after a successful install.
Recovery sharpened it — the archive is now written during an interactive
command, immediately after a ten-megabyte download, and "Ctrl-C during a
long download" is the precise case the index was made atomic for.

`prepare` carries the mode across, because `os.replace` swaps in a new
inode and `copy2` preserved it: the ancestor of a conffile that is mode
600 must not come out world-readable. A test that already existed for
that caught the omission when it was mutated away, which is the check
doing its job a second time.

### `--info` said nothing about any of this

The rule for that block is that its rows come from this program's own
failures, and config merging's failures are all quiet ones: a review that
only ever offers a 2-way merge looks like a design choice rather than a
missing ancestor. The three things that decide it were invisible from
outside — an empty archive, `recover-ancestor=no`, and an absent
`/var/log/dpkg.log`. All three are rows now, with the pending count
beside them.

Measured before adding them, since `--info` is supposed to answer and
exit: no change, 0.4–0.5s either way, because the cost is dominated by
session detection rather than by walking `/etc`.

### The log is evidence about the log, not about the system

Recovery walks `dpkg.log` to conclude something about the machine, and
the two can disagree. Where they do, the entry before the
log's last one is the ancestor of nothing — and that failure is silent,
because a wrong ancestor does not error: it decides which side of a merge
wins.

So the log's own last entry must match the version dpkg currently
reports, and recovery gives up on that package when it does not. **A
missing ancestor is safe; a wrong one is not**, and only the first was
ever on offer here.

The disagreement is not hypothetical. `/var/log` on a volatile filesystem
keeps only what happened since boot, which is ordinary on exactly the
embedded boxes the dpkg backend exists for; a restored or rebuilt
`/var/lib/dpkg` brings a history the log never saw. A bare `debian:trixie`
image has **no `/var/log/dpkg.log` at all** — checked, and safe precisely
because it yields nothing rather than something plausible.

Not knowing is treated differently from disagreeing: an installed version
that cannot be determined does not veto the answer.

### The wiring from recovery to review had no test

Every test called `recover_ancestors` directly, so the path from what it
archives to what the review actually merges against was never walked.
That is the shape this file already names twice — a helper nothing wires
up — so it gets its own test: park a file, have recovery archive the
version both sides began from, and assert the review auto-merges
three-way rather than conflicting over the whole difference.

Mutation checked by making the review ignore `ancestor_for` entirely,
which the new test catches along with four older ones.

### What a self-audit of the recovery found

Asked "what else did you miss", and worth recording because the answer was
seven things and none of them was the part anybody was looking at:

- **`owners_of` did not chunk**, while its sibling `conffiles_of` does and
  carries a test for exactly that. A review naming more files than an
  argument list holds fails as a whole, not slowly.
- **A diverted file was parsed into a package name.** `dpkg-query -S`
  answers `diversion by util-linux-extra from: /sbin/mkfs.bfs` and names
  no owner, which the obvious split turns into a package called "diversion
  by util-linux-extra from" — and the reply carries the diverted-*to* path
  as well, which nobody asked about. Both are dropped now.
- **A size ceiling took the whole review down.** `fetch` and
  `decompress_bounded` raise `RuntimeError` for their own limits, which was
  not in the caught set, so any mirror serving an oversized index could
  abort a command whose job is reviewing config files. The guard now covers
  the limits and deliberately does *not* cover `check_index`, where a
  mismatch really is tampering and really should stop.
- **A Release that failed to verify was skipped in complete silence.** It
  stays non-fatal — an archive key rotated since the snapshot fails exactly
  as a forgery does, and an old ancestor must not be able to block the
  review — but silence was the wrong half of that trade.
- **The log was re-read per package.** 33,000 lines on this box, once for
  each package in the review: the same per-item mistake this file has paid
  for twice. One pass now.
- **Ancestors were fetched for files nobody would be asked about.** A
  frozen file and a byte-identical update are both resolved without one, so
  that was ten megabytes spent per file to answer a question that never
  gets put.
- **`_apt_downloaded_deb` had no test at all** — the middle of three
  sources, the same shape as `--fetchonly` before anyone looked.

Two of the fixes were themselves caught by their own tests rather than by
review, which is the part worth keeping:

- Batching the log lookup **bypassed the seam three end-to-end tests
  stubbed** (`previous_version`), and they reported it by recovering
  nothing. They stub `package_histories` now, which is what the code
  actually calls.
- The first `_apt_downloaded_deb` test patched `subprocess.run` and
  captured the "original" *after* patching, so cleanup restored the patch
  over itself and leaked it into everything that followed — 84 failures in
  files that had nothing to do with it. That is the exact hazard
  `TestRunMergetool`'s setUp documents, and the module sentinel named it in
  the run that caused it, which is the whole reason the sentinel exists.

**A conffile is bytes, and not necessarily UTF-8 ones.** `read_lines` and
`_write` pair `encoding="utf-8", errors="surrogateescape"` so a byte that
does not decode survives the round trip exactly. They used to read with
`errors="replace"` and write back whatever that produced, which broke two
things at once on ordinary input — an older `/etc` file with a latin-1
accent in a comment:

- **The byte was rewritten.** `0xe9` came back as U+FFFD's three bytes,
  silently, on the one path in the program that edits `/etc`. Nothing else
  in the run mentioned it and there is no way back from it.
- **Two different files compared equal.** `dispatch_conf` opens with
  `if mine == theirs: _retire(...)`, and `caf\xe9` and `caf\xff` both
  decode to the same replacement character — so a genuine update was
  treated as already applied and discarded. Same shape as the archive-timing
  bug above, reached by a different road.

Reading losslessly costs something, and it has to be paid on the way out:
a byte that is not valid UTF-8 lives in the string as a lone surrogate, and
`print()` cannot encode one — it raises `UnicodeEncodeError` unless stdout
happens to be in UTF-8 mode. Displaying the file is the first thing a review
does, so that would have been a crash on exactly the files that used to be
corrupted. `printable()` renders the original byte escaped (`caf\xe9`), and
`color_diff` is the only display path it has to cover. There is a test that
encodes the captured output rather than just capturing it, because a
`StringIO` holds surrogates quite happily and would pass either way.

**A conffile is quite often a symlink**, and `_write` used to destroy it.
`os.replace` swaps the *link* for a regular file, so an admin who points
`/etc/nginx/nginx.conf` at a git-managed tree lost two things silently: the
indirection, and the update itself — the merged text landed at the link's
name while the file it pointed at kept the old content, so their source of
truth went stale and their next edit of it changed nothing. `_write` now
resolves with `os.path.realpath` first.

That the function was already inconsistent is the tell worth remembering:
`os.stat` follows symlinks, so the mode and owner it takes such care to
preserve were the *target's* all along, and were being applied to the
regular file that had just replaced the link. Two lines apart, disagreeing
about which file they were operating on.

What it still does not preserve is a **hard link** — `os.replace` swaps in
a new inode, so a conffile with a second link to it will diverge. Left
alone deliberately: fixing it means writing in place and giving up the
atomic replace, which is a far worse trade for `/etc` than a broken hard
link.

The same read-then-write-back shape appears in `_bump_changelog`, which is
the likeliest file in a source tree to carry such a byte — it is full of
maintainer names — and it raised `UnicodeDecodeError` rather than
corrupting. Fixed with it.

Not a locale bug, though the locale hides it: without an explicit encoding
a file means whatever `LANG` said, and CPython's UTF-8 mode covers the C
locale — the one anybody would think to test — while leaving a latin-1
locale to decode as latin-1. Measured before assuming: under `LC_ALL=C`,
`LC_ALL=POSIX`, and even with `PYTHONCOERCECLOCALE=0`, Python 3.13 reports
`utf-8` and `utf8_mode: 1`.

---

## Repository signature verification (dpkg backend)

The backend always checked each `.deb`'s SHA256 against the index; nothing
vouched for the *index*, so the chain was anchored in attacker-suppliable
bytes. `--sync` now verifies the archive signature over Release, then checks
each downloaded index against the hashes inside that verified Release.

- **`gpgv` is the only new dependency** — one verify-only binary from gnupg,
  not apt, so an apt-less box can still have it. Stdlib-only still holds.
- **`dearmor()`** unwraps armoured `.asc` keyrings with `base64` from the
  stdlib. Necessary because gpgv reads *binary* keyrings only and Debian ships
  its archive keys armoured; shelling to `gpg(1)` to convert would pull in the
  exact dependency this backend exists to avoid.
- **Keys are merged into one keyring per source.** A Debian InRelease carries
  several signatures and gpgv fails the whole file if it cannot check even one,
  so passing keyrings one at a time does not work — this was measured, not
  assumed.
- **Trust follows apt's model**, not "any key in the store will do":
  `[signed-by=...]` on one-line entries and `Signed-By:` in deb822 stanzas both
  pin the keyring for that source (inline key material supported).
  `read_sources()` therefore returns **4-tuples** now — `(base, suite, comps,
  signed_by)`.
- InRelease preferred, falling back to detached `Release` + `Release.gpg`. The
  clearsigned payload is extracted with `clearsigned_payload()`, covering only
  the region gpgv verified. Getting that extraction wrong can only cause a hash
  mismatch, never a silent pass — it is fail-safe by construction.
- **Failure is fatal; inability to check is not.** No gpgv, no keys, or no
  Release at all (a USB-stick repo has none) warn and continue, so enabling
  this cannot break a working setup. `--no-verify` skips it.
- Release is fetched and verified *before* the progress line is opened, so
  warnings and failure reports don't land mid-line.

Verified against the live archive: real InRelease and detached Release both
verify; the extracted payload is byte-identical to the detached Release; a
tampered index, a forged InRelease, and a source pinned to the wrong keyring
are all refused.

### How much a repository may spend of yours

Verifying *what* the bytes say left open *how many* of them there could be.
`--sync` read an index with a plain `read()` and unpacked it with
`gzip`/`lzma.decompress`, both of which produce whatever the input asks for
— and it did that **before** the hash check, so the bytes had been vouched
for by nobody at the moment they were unpacked.

Measured rather than assumed: 400 MB of zeros compresses to **61 KB of
`.xz`**, a ratio of 6,859, and `lzma.decompress` on it took peak RSS from
108 MB to 828 MB. A mirror serving nine megabytes can therefore ask for
sixty gigabytes — of the backend whose entire reason for existing is boxes
that do not have it, over plain http, as root.

Three changes, and the order of the first is the point:

- **Hash first, unpack second.** Release records the hash of the file *as
  transferred*, so the check reads the same bytes either way; doing it first
  means a mirror cannot spend this process's memory on the strength of bytes
  that have not been vouched for. One behaviour change comes with it: an
  index that is listed in Release and does not match is now refused outright
  rather than being quietly skipped in favour of another compression format.
  That is the correct reading of "failure is fatal, inability to check is
  not" — a mismatch is a failure.
- **A ceiling on decompression** (`MAX_INDEX_BYTES`, 512 MB), applied in
  bounded steps, which is the only defence a repository with no Release gets
  — the USB-stick case, where there is nothing to verify against.
- **A ceiling on the download**, from the `Size` the index already states
  for each `.deb`. The SHA256 still decides correctness; this only stops a
  mirror choosing how much memory is spent before reaching it.

The bounded reader is **no less strict than the one-shot calls it
replaced**, which had to be checked rather than hoped for: a corrupted
payload, a corrupted gzip CRC trailer, a removed trailer and a genuine
truncation are all refused, and there is a test pinning each against
`gzip.decompress` as the reference. The trailer cases are the ones worth
having: a deflate stream can end cleanly while the CRC32 after it says the
bytes are wrong, and a decompressor that stops at the end of the stream
never looks.

That test also had to be fixed before it meant anything. The first version
truncated its fixture at a fixed 120 bytes, and this index compresses to 88
— so it truncated nothing and passed by reading a whole file.

## Crash-safety

- No persistent pins (see hard rule 3). Interrupted installs recover with the
  normal `dpkg --configure -a` / `apt-get -f install`.
- World file, config **and index** writes are atomic (temp + fsync +
  `os.replace`), and all three go through one `write_atomic()`. Getting
  there took two passes, and the second corrected the first.

  **The index was not atomic at all.** `sync()` opened the file and started
  filling it, so an interrupted `--sync` — the slow operation that talks to
  the network, and therefore the one people interrupt — left a **truncated**
  `Packages` behind. Truncated does not mean unreadable, which is the whole
  problem: cutting a 500-package index a third of the way through leaves 168
  packages that parse perfectly, so the resolver plans against part of the
  archive and reports "there are no packages to satisfy" for things that
  plainly exist.

  **Then the three copies were merged, and one of them turned out to be
  wrong too.** The world file's copy was missing the cleanup on failure, so
  an interrupted write left a `world.tmp` beside it — the sort of thing
  nobody looks for until the next crash. That is the argument for one
  writer rather than three: every step has to be right, and a drifted copy
  looks identical from the outside. `_write` keeps what is genuinely its
  own through a `prepare` hook (mode, owner and xattrs, which `os.replace`
  drops with the old inode) and its own `.emerge-tmp` suffix, because a bare
  `.tmp` beside somebody's config in `/etc` says nothing about whose it is.
- `--with` allow-set is per-invocation, never persisted.

**A merge outlives its terminal, and ^C waits for a safe point** (2026-12-11).
Reproduced on both backends with a slow postinst: closing the terminal, or
one ^C, killed emerge at once and left the package `iF`, half configured --
on apt because its output goes through our pipe, which went with us, and on
dpkg because the signal reaches dpkg itself. `outlive_reader()` now takes
SIGHUP, and a terminal that answers EIO, as it already took a closed pipe.
`uninterrupted()` runs apt and dpkg in a session of their own, where the
terminal's signals do not reach, and holds SIGINT and SIGTERM: apt-get is
passed SIGINT, which stops a download at once and dpkg after the packages in
hand, and our own dpkg loop stops between packages with what is unpacked
configured. Either way the exit is 130 and says what was not done. apt
itself exits 0 after such a stop, so the plan is compared with what is
installed. Rejected: `SIG_IGN`, which every daemon a postinst starts would
inherit. Source builds are still interrupted at once, being safe to kill.

**Two runs at once: the world file is locked now.** `merge`, `unmerge` and
`--deselect` are all read-modify-write against it, so two concurrent runs
each read it, each changed their copy and each wrote it back — one set of
changes lost, with nothing left to show it happened. Atomicity was never
the answer to that: `write_atomic` stops a *torn* file, and a lost update
is a different failure with the same cause.

`world_lock()` is an `flock` held across each of those three windows.
Three decisions in it are the point:

- **It coordinates emerge with emerge and says so by where it lives** —
  `world.lock`, beside the file it protects. It is emphatically *not*
  dpkg's frontend lock. The apt backend needs none of this because apt
  takes that one and the second run waits; the dpkg backend has no
  equivalent, and a lock that *looked* like dpkg's would be worse than
  none, reading as protection against a `dpkg -i` in another window that
  it cannot give.
- **`flock`, so the kernel drops it when the process dies.** No stale lock
  to clear, no pid file to disbelieve — which matters for a tool people
  interrupt.
- **The root check and the pretend check both come first.** Creating the
  lock file needs the same privileges as writing the world file, so
  locking before `need_root()` turns a clean refusal into a
  `PermissionError` traceback; and a `-p` run takes no lock at all,
  because the lock file would be litter of exactly the kind `-p` creating
  a world file already was. Both are pinned by tests.

Never nest it: `flock` is per open file description, so a second one in
the same process waits on the first forever. Seeding runs in the
constructor and finishes before any of the three callers.

**And the seed was the one world write that was not atomic**, which is
worth recording because the document above claimed otherwise for a while.
`_seed_world` had its own `open(WORLD, "w")` — the exact shape
`write_atomic` exists to remove — so an interrupted first run left a
truncated world file, and a truncated one parses perfectly with packages
missing from it. It goes through `_write_world` and the lock now, and if
another run seeded while it waited, it keeps that answer rather than
announcing a seed that did not happen.

What is still not protected is anything *outside* the world file: a
`--sync` racing a resolve is safe only because indexes are replaced
atomically, and concurrent dpkg operations remain dpkg's business.

---

## What needed a real box, and what only looked like it did

This began as a list of things deferred until hardware was available. Most
of them turned out not to need any, which is the lesson worth keeping:
**before deferring something as hardware-only, work out what the program
actually distinguishes.** "apt-less" is `shutil.which("apt-get")` returning
None. A conffile upgrade is two `.debs` and a throwaway root. Running as
root is a container. Three items came off this list that way, and one of
those found four live defects on the day it was tried.

What is left genuinely is the hardware: a box that really has no apt, and a
GNOME session. The record:

- ~~**Real multi-version repos.**~~ Done: validated against a live trixie
  mirror with `-updates`/`-security` pockets. The `libsdl3-dev` deb13u1 wall
  reproduces exactly, and doing so found three bugs (see that section).
- ~~**A graphical session.**~~ Done on KDE Plasma Wayland + sddm; found and
  fixed the two permission traps in session detection.
- **apt-less embedded box** — mostly closed, and not by finding hardware. See
  backlog item 7: `pick_backend` decides on `shutil.which("apt-get")`, so
  hiding it is the whole of "apt-less" from the program's side, and a local
  HTTP server covers sync over http. What is left is confidence rather than
  coverage: nobody has run it on a machine that genuinely lacks apt.

  **Config merging now has been run there**, which is narrower than the
  backend but is the part with a network fetch in it. In a `debian:trixie`
  container with `apt-get` moved aside after the install, the installed
  package's `--dispatch-conf` recovered `/etc/bash.bashrc`'s ancestor from
  snapshot.debian.org through the verified chain, 3-way auto-merged it,
  kept a local edit *and* took the update's change, left no conflict
  markers, and retired the parked file.

  Three of that harness's own checks were wrong before any of it meant
  anything, which is the more useful half of the record. `command -v
  apt-get` reported the file still present after it had been moved,
  because the shell answers from its hash table — the "apt-less" premise
  was unverified until `shutil.which` was asked instead. A comparison of
  the recovered ancestor against the on-disk file asserted something that
  needn't be true, since one is `+b8`'s and the other `+b9`'s. And a probe
  for a `Backend:` row found nothing because `--info` names the backend in
  its banner instead. **A harness lies in the same ways the program does**,
  and this one lied three times in one run.
- ~~**Config merging** against real package upgrades that ship conffile
  changes.~~ Done — and it did not need a real box after all, which is worth
  remembering before deferring something else as hardware-only. Two `.debs`
  built with a `DEBIAN/conffiles` entry, installed into a throwaway root with
  the exact flags `merge()` uses, is a real conffile upgrade in every respect
  dpkg cares about. `ConfigMergingEndToEnd` proves the assumption the whole
  feature rests on (`--force-confold` parks an edited conffile as
  `.dpkg-dist`, and silently replaces an untouched one) and then runs the
  round trip on top of it: archive, edit, upgrade, 3-way merge against the
  archived ancestor.
- **Anything requiring a real install** on *this* box. Everything validated so
  far has been read-only (`-p`) or written to a throwaway root. That is a
  deliberate limit, not a gap to close: the throwaway root exercises `merge`,
  `unmerge`, `dispatch_conf`'s inputs, signature verification and the
  conffile round trip against the real tools, and the remaining difference —
  running as root against live system state — is the one thing worth *not*
  testing on a machine somebody uses.

Handy synthetic-test pattern used so far: write a `Packages` stanza file into
`/var/lib/emerge-dpkg/tree/`, `dpkg -i` a hand-built `.deb` to simulate an
installed base, then run `--backend=dpkg -p ...`. For apt-path unit tests,
monkeypatch the module-global `capture` to return canned `apt-cache show`
output and call `ndu_solve` directly.

Always `python3 -m py_compile emerge` after edits.

## The test suite

`make check` runs everything, stdlib only — a few hundred unit tests and a
few dozen end-to-end ones. (No count here: the last one written down went
stale inside a single session.) The unit half is a few seconds. The
integration half is dominated by one test that drives a real `apt-get`, and
its wall time swings hard with system load — measured between 14s and 115s
for the same suite on the same machine, so treat a slow run as load rather
than a hang. `make check-unit` is the fast loop.

**Every integration class skips itself when the tool it drives is missing**,
which is what lets the suite run off a Debian box — and is also how a whole
capability goes untested while the run still reports `OK`, because a skip is
as green as a pass. `EMERGE_TESTS_REQUIRE_ALL=1` turns a missing capability
into one failure naming it, and the `debian` CI job sets it because that job
is the one meant to cover everything.

It found a real gap the moment it existed: **CI installed `gpgv` but not
`gpg`**, so the eleven tests covering the dpkg backend's entire trust anchor
had never run there once. They were written, they passed locally, and CI
reported green without executing any of them.

**Every module carries a `tearDownModule` sentinel** that fails the run if it
left `os`, `shutil` or `subprocess` patched. `load()` gives each test a fresh
copy of the *script*, but those modules are the same objects the test process
uses, so a missing cleanup corrupts whatever runs next — in another file,
with no clue where it came from. Several have happened, two of them while
writing the ancestor-recovery tests -- one taking out 84 tests in files
that had nothing to do with it. The sentinel names the culprit in the run
that caused it, and costs nothing. No running total here, because the one
that used to be here was wrong within a session of being written.

**`--fetchonly` had no coverage at all until it was looked for**, and
looking was misleading: the two test files mention `fetchonly` twenty-one
times between them and every one passes it as `False`. Grepping says the
flag is exercised; nothing ran it. Both backends are covered now, separately,
because they implement it differently — the dpkg one downloads and returns,
the apt one runs `apt-get -y -d` and exits with its status.

The apt half also shows why an assertion has to match the fixture: with a
`file://` repository apt uses the archive where it lies rather than copying
it into the cache ("Download complete and in download only mode"), so the
obvious check for a `.deb` under `Dir::Cache` fails for a reason that has
nothing to do with the flag. That test asserts the download-only invocation
instead, and says so.

`test_integration.py` is the end-to-end half: real `.debs` built with
`dpkg-deb`, a real `file://` repository, real installs, and the real resolver
deciding what to do. It is the **only** place `merge`, `unmerge`, `depclean`,
the download/SHA256 path and `--oneshot` actually execute — everything else
uses fakes. It covers *both* backends:

- **dpkg** — `dpkg --root=<scratch> --force-not-root`.
- **apt** — every piece of apt state redirected (`Dir::State::status`,
  `::lists`, `::extended_states`, `Dir::Cache`, `Dir::Log`, `Dir::Etc::*`)
  plus `DPkg::Options::=--root=...`, so a real `apt-get install` runs
  unprivileged into a scratch tree. That is how `--oneshot` was finally
  verified end to end, including that it does not evict a package already in
  `@world`. It needs no privileges: `dpkg --root=<scratch> --force-not-root`
unpacks into a tree you own, and every path constant in the module is
repointed under a temp directory. The file skips itself if that does not
work. Two things it gets right that are easy to get wrong when extending it:
`/usr/sbin` must be on `PATH` for the *process* (emerge spawns dpkg itself
and inherits the ambient environment), and it covers the corrupted-`.deb`
path, which is the entire trust chain on that backend.

Beyond the two backends, `test_integration.py` also covers:

- **Signature verification** against real `gpg` and real `gpgv` — a generated
  key, a real signature over a real `Release`, and the assertion that a good
  one *was checked* rather than merely that the sync succeeded. An empty
  keyring does not fail; it warns and proceeds unverified, which is the
  direction worth pinning.
- **Config merging** against real dpkg, premise first: that
  `--force-confold` parks an edited conffile as `.dpkg-dist` and silently
  replaces an untouched one. If that were false the whole feature would be
  dead code and every unit test would still pass.
- **Source builds (`-b` / `-B`)** against a real source package. `build()`
  had never executed and `resolve_source`/`_src_version`/`_build_use` had no
  test at all — the same shape as dispatch-conf before its premise was
  checked. The fixture makes a minimal *native* source package with a
  hand-written `debian/rules` that produces its `.deb` with `dpkg-deb`
  directly: no debhelper, which keeps the build near a second and removes a
  dependency the suite would otherwise need. `apt-get build-dep` runs for
  real, satisfied by `Build-Depends: dpkg-dev`.
- **Apt-less operation over real HTTP** — a stdlib server on 127.0.0.1, a
  compressed index (the `.gz`/`.xz` path no `file://` test ever ran), and
  `shutil.which` hiding `apt-get` so `pick_backend` has to choose dpkg on its
  own. This class drives `main()` rather than backend methods, so argument
  parsing → backend selection → resolve → fetch → SHA256 → install → world
  file finally runs as one path.

`python3 -m unittest test_emerge` — the unit half, stdlib only. It covers
the parsers and comparators (`vercmp`, `meets`, `parse_depends`,
`parse_stanzas`), the solver, both merges, the config-review loop and
ancestor recovery, the signature-verification decisions, the apt backend's
plan and aftermath, and session detection.

A name list used to stand here and had fallen four functions behind within
a session of the last one being added. The class names in `test_emerge.py`
say what is covered, they cannot go stale, and `grep '^class Test'` is
right there -- the same reason there are no line counts in this file.

Several suites are **differential or property-based** rather than
hand-written expectations, because a hand-authored case encodes what its
author believed the reference does — so when the author misreads it, the
code and the test are wrong together and agree forever. Keep them that way,
and add to them rather than counting them: this sentence said "three" while
a fourth sat below it, having been added without anyone looking up.

- `ndu_solve` is checked against **brute force** on random package graphs
  small enough to enumerate. Three invariants: a returned plan never moves an
  installed package, it satisfies every dependency it pulls in, and a wall is
  raised only where exhaustive search agrees there is none. The false wall is
  a bug this project has already shipped once — the old greedy solver
  reported walls that did not exist and no example-based test noticed.

- `vercmp` is Debian policy 5.6.12 in Python, so every pair in the table is
  also run through `dpkg --compare-versions` and must agree — plus a seeded
  fuzz over generated versions, because the table encodes what its author
  believed policy says and dpkg encodes what it is. 4,000 random pairs
  during development, no disagreement; 120 per run in the suite.
- `merge2` has one invariant and it is the whole claim a merge makes:
  resolving every conflict to the left reproduces your file exactly, and to
  the right reproduces the new one exactly. Nothing dropped, nothing
  invented, whatever alignment difflib picks. See the config-merging
  section for why it exists.
- `merge3` implements `diff3 -m`'s **rules**, and those four are
  property-tested on random inputs: one-sided change taken from that side,
  identical change taken once, unchanged region kept, real divergence
  conflicted. 80,000 random triples, no violation.

  It is **not** byte-identical to `diff3 -m`, and the docstring used to say
  it was. That gap was investigated properly rather than left as a caveat,
  and the conclusion is that **closing it is not worth wanting**:

  - On config-shaped input, 96% identical. In *every* divergent case the two
    underlying 2-way diffs were identical to GNU diff's, so the alignment is
    not the cause and a better diff cannot fix it. Two rewrites were tried
    and both produced byte-identical output to what is there now: computing
    stable regions as diff3 does (the complement of the two change sets),
    and replacing difflib with a minimal Myers diff. Neither changed a
    single merge out of 12,000.
  - Classifying the 85 divergent merges out of 2,000: **57** are diff3
    emitting a conflict with no ancestor section at all for a change both
    sides made identically, **8** are diff3 conflicting although mine and
    theirs are the same text, and **20** are both conflicting over
    differently chosen but equally valid regions.

  So three quarters of the difference is diff3 producing the worse answer.
  The minimal case is `base=[a, c]`, `mine=[Y]`, `theirs=[Y]`: both sides
  made the same change, the answer is plainly `Y`, and `diff3 -m` reports a
  conflict. Matching diff3 byte-for-byte would mean reproducing that.
  **The four rules are the contract; diff3 is a reference for them, not an
  oracle.** There are tests pinning the cases where the two disagree and we
  are right.

  What did come out of the investigation: `_sync_regions` now states diff3's
  stable-region model directly instead of intersecting matching blocks and
  walking the result greedily. The greedy step carried a guard that could
  never fire — matching blocks are already ordered in both their sequences,
  so the intersections are too — and a correctness check that cannot fail is
  worse than none. Identical output, measured; same speed at 600, 2,000 and
  5,000 lines.

  The hand-written clean-merge cases are still compared byte-for-byte
  against real `diff3`, because on unambiguous input the two do agree and
  that is worth holding.

Both skip themselves if the tool is missing, so the suite runs off a Debian box.

## The style gate

`make style` runs `tool/style_gate.py`, the indentation and whitespace
checker shared verbatim across the private projects (source:
`~/.claude/tool/style_gate.py` — fix drift, do not edit the copy). It was
adopted here after the tab conversion, which until then had nothing
mechanical holding it: `code-style.md` said indentation was a review item.
The tree passed on the first run, so nothing needed fixing — what needed
doing was making the check exist and cover the right files.

**The scope is the part that goes wrong, and it did.** The gate used to
select files by suffix or exact name, and `emerge` has no suffix — it is a
command, not a module. Out of the box it therefore checked six files and
reported them clean while never opening the program. That was worked around
here first, by naming `emerge` in `.style-gate.toml`, and then **fixed in
the tool**: an extensionless file beginning with `#!` is a program and is in
scope on its own. Three projects had the same hole — `fmake` *is* fmake,
`situc` is situ's entry point — which is what made it the tool's problem
rather than this one's. The workaround is gone; `TestStyleGate` still pins
the outcome.

Everything else the config used to carry has gone the same way, and the
remaining file is short on purpose: only `Makefile` is still named, because
it has neither a suffix nor a shebang and is otherwise not checked at all.

The finding underneath all of it is one rule, now enforced by the tool:
**a config that is present is applied exactly, or the run fails.** There is
no half-applied setting, because the failure it produces is the worst one
available — a gate that checks a *different* set of files and reports
success, which reads exactly like a clean tree. Four ways in, all measured
before they were fixed:

- **`tomllib` is 3.11+**, and an older interpreter used to warn once and
  carry on with the defaults: `8 files conform`, exit 0, with `emerge` and
  `debian/rules` outside the set.
- **A config that is not a regular file** — a directory, or a symlink to
  nothing — answered False to `is_file()` and read as "no config here".
- **Invalid TOML, or a file that cannot be opened**, failed as a traceback,
  which reads as a broken tool rather than a wrong config and sends the
  wrong person looking.
- **A value of the wrong type**, which is the quiet one: `indent_names =
  "emerge"` — quotes where brackets belong — is valid TOML, and a `set()` of
  a string is a set of its *characters*, so the name matched nothing. One
  pair of quotes took a three-file list down to one, exit 0, no output but
  the count.

All four now exit 2 with a diagnosis naming the file and the problem; a
genuinely absent config still falls back to the defaults, and 3.9 is refused
only when there is a config it would have had to ignore. The interpreter
guard that used to live in this project's `style` target is gone with them —
the fix went upstream, where the other six projects get it too.

Mutation-tested rather than assumed. On the rules: a 4-space-indented
function appended to `emerge` is caught at the line (`indented 0 tab(s),
structure says 1`), so is one in `test_emerge.py`, so is a space-indented
line inside an existing block (as a `TabError`), so is trailing whitespace
in `project.md`. On the config handling: each of the four refusals above was
reverted in a scratch copy of the tool and the matching test fails, and so
does the one asserting the provenance header sits *below* the shebang —
above it the kernel does not see `#!`, and the file, which is mode 755, gets
run by the shell instead, where it hangs on the first unbalanced quote
rather than failing. All seven copies were shipped that way.

## Packaging

`make deb` builds `$(BUILD_DIR)/apt-emerge_<version>_all.deb`, where
`BUILD_DIR` defaults to `build/` and is settable so an isolated build cannot
clobber a plain one. It defaulted to `dist/` until the cross-project pass
that found this was the last tree not defaulting to `build`, which made
`make clean` and every README instruction a special case for one project.
The variable was `OBJDIR` until 2026-08-05; `BUILD_DIR`
is the canonical spelling across these projects, and the two are not
synonyms in any case — this holds a build tree of `.deb`, `.changes` and
`.buildinfo`, and nothing here compiles to an object file at all.

Source format is **`3.0 (native)`**: this repo *is* upstream, there is no
separate tarball, and a quilt package would mean inventing an
upstream/packaging split that does not exist.

`clean` removes the files it names and no others — no wildcard sweeps, no
`rm -rf` of a bare variable. The directories it does remove whole are ones the
build created (`$(BUILD_DIR)`, `debian/apt-emerge`, `debian/.debhelper`), and
each is rejected if it is absolute or contains `..`, so
`make clean BUILD_DIR=/` is not a working command. This is a safety property
rather than a style choice: `clean` is the one target everybody runs without
reading it.

**`make deb` passes `-nc`, and `debian/rules` overrides `dh_auto_clean`**
(2026-11-26, from claude-guidelines' inbox 20261125T1430Z, which asked every
packaging tree for it). Nothing here compiles, so the pre-clean never cost a
rebuild -- but it was not free. dh_auto_clean runs the first of `distclean`,
`realclean` and `clean` the Makefile has, and `distclean` is `rm -rf build`:
every `make deb` and every bare `dpkg-buildpackage` deleted the whole build
tree, earlier packages in `build/deb/` included. Measured in a scratch clone:
a file under `build/` was gone after one `make deb` before, and survives two
`make deb` runs and a bare `dpkg-buildpackage` after. Without the pre-clean
the recipe removes `debian/debhelper-build-stamp` (or dh skips to install and
packages the old staging tree -- an appended line in `emerge` reached the
package, checked) and `debian/.debhelper`, by name; not `dh_clean`, which
also deletes every `*.orig`, `*.rej` and `*~` in the tree. The override keeps
the one thing distclean did that a package build needs: removing the
`__pycache__` the unit run writes, which `dpkg-source -b` otherwise puts in
the source tarball (three entries, measured). Two `make deb` runs give
byte-identical packages, 598 tests passing in each; lintian clean.

Layout decisions worth not re-litigating:

- **The `Makefile` owns the file list**, and `debian/rules` reaches it through
  `dh_auto_install`. A `debian/install` file would be a second list that
  drifts from the first. `debian/rules` is otherwise plain `dh` with
  `dh_auto_build` stubbed out — there is nothing to compile.
- **Ships `/usr/bin/emerge`** plus `dispatch-conf` and `etc-update` symlinks,
  because `argv[0]` selects the action (see the `__main__` block). A name the
  script answers to but the package does not install is a feature that only
  exists for people who symlink by hand. `TestPackaging` asserts the two lists
  agree.
- **Not `/usr/local`.** That belongs to the local admin and dpkg must not own
  anything there. The manual install in the README still uses it, correctly —
  that is the un-packaged path, and **it carries no man page**. The README
  says so outright rather than letting a reader look for one: `--help` is the
  whole option surface on a box the script was copied to, which is safe to
  say only because `TestPackaging` holds `--help` and `emerge.1` to each
  other in both directions.
- **`Rules-Requires-Root: no`**, so the build needs no fakeroot.
- **Version.** Two numbers that describe different things and are no longer
  tied. `VERSION` at the root states apt-emerge's own version and is what
  `debian/changelog` must agree with; `make version-check` and a unit test
  hold those two together. The script's `VERSION` is `PORTAGE_DIALECT` plus
  `-deb` -- the Portage release whose dialect this speaks, with `-deb`
  marking it as the Debian reimplementation. `emerge --version` prints it and
  scripts read it, so it is a compatibility surface rather than a version of
  this program. They carried the same number until apt-emerge had one of its
  own; tying them again would make the tool claim a Portage dialect that does
  not exist.

  Splitting them left the program unable to say which version it *was*:
  both `-V` and `--info` answered `Portage 3.0.66-deb`, which is the same
  string in every release. So the script carries `APT_EMERGE_VERSION` too.
  That duplicates the `VERSION` file deliberately — the shipped artifact is
  one script somebody scp'd onto a box where no `VERSION` file exists, and
  a bug report opened with `--info` is exactly where the answer is needed.
  Three hand-written strings now (file, changelog, script), and
  `make version-check` compares all three. It reads the changelog's
  version from line 1 itself and uses `dpkg-parsechangelog`, where
  installed, only as a cross-check that must agree; a line 1 naming no
  version is a failure, and only a tree with no `debian/changelog` skips
  that half, saying so.
- **`emerge.1`** is hand-written, and `TestPackaging` checks it against
  `--help` in *both* directions: every option documented in `--help` must have
  its own `.TP` entry, and every option the man page gives an entry must exist
  in the script. The first check deliberately does not do a substring search
  over the whole page — options cross-reference each other constantly, so
  "the string is present" passes for an option with no entry at all.

The **`package` CI job** does the part that matters: building a `.deb` proves
very little, since one full of wrong paths builds perfectly. So it installs
the result with `apt-get`, runs `emerge --version`, `--help` and `-pv bash`,
checks `argv[0]` dispatch through the installed symlinks, renders the man
pages, and removes the package again. **`lintian` is a gate now, not a
note.** It ran with `|| true` for as long as nobody had read its output;
that has been done, and the result is below.

### Telling builds apart

`--version` and `--info` give the version and a build id, git's own name
for the file's content: `git log --oneline --find-object=<id>` names the
commit, and nothing for a changed copy. Reported 2026-12-10, when a copy
from August and that day's both said 1.0. The id is worked out from the file
as it runs and not written into it, so two copies of one commit are the same
file.

**Versions are 1.10, then 1.10-001 for a later build of it** (holder,
2026-12-10; the rule is the guidelines' `build-and-commit.md`, *Version
numbers*). Both move only when a changed program is to be installed on a
machine, one step at a time, in `VERSION`, `APT_EMERGE_VERSION` and
`debian/changelog`, and are committed before the package is built. They are
decimals: 1.1 was 1.10, and the 1.02 that followed it for a day, by a first
wording of the rule, was a step back that dpkg happened to take for a newer
one. `make deb` removes the last version's packages from `build/deb`.

### What lintian said, the first time anyone looked

The binary package was already clean, and the one tag it emits —
`uses-dpkg-database-directly` — is the one `debian/apt-emerge.lintian-
overrides` answers. Confirmed the override is load-bearing rather than
decorative by removing it: the tag reappears and the run fails. So the
step now uses `--fail-on error,warning`, and a tag is a regression.

**The source package was never looked at at all.** `make deb` builds
`--build=binary`, so its `.changes` names a `.deb` and a `.buildinfo` and
no `.dsc` — every source-only check had nothing to inspect and said
nothing, which reads exactly like passing. Building a source package
separately found two things:

- **`override_dh_auto_test` ignored `DEB_BUILD_OPTIONS=nocheck`** — a real
  defect. `dh_auto_test` honours that option itself, and overriding the
  target threw it away, so a build that asked for no tests ran them
  anyway. Now guarded, and checked in both directions: with `nocheck` the
  build emits no test output at all, without it the suite runs.
- **`Standards-Version` was 4.7.0**, two releases behind.

The version bump was treated as a claim rather than a formality, because
that is what the field is. The 4.7.1 and 4.7.2 checklists were read (in a
container — `debian-policy` is not installed here), and one new rule bears
directly on this package: **two packages must not install programs of
different functionality under the same name on `PATH`.** This package
deliberately takes Gentoo's command names, so that was checked against the
archive rather than assumed — `apt-file` in a trixie container reports no
package shipping `emerge`, `dispatch-conf` or `etc-update` in `/usr/bin`
or `/usr/sbin`. The search was run with a positive control first
(`/usr/bin/dpkg`, `/usr/bin/apt-mark`), because an index that failed to
download answers "no collisions" in exactly the same words. The remaining
4.7.1 and 4.7.2 items are about `/usr/games`, the `/bin` and `/lib`
merged-usr symlinks, and requiring files under `/usr/share/{locale,man,
info}` — none of which this package does.

CI now lints the source package too, building one for the purpose. Info
tags do not fail it: `out-of-date-standards-version` fires the day Policy
is released, which is news about Debian rather than a defect here.

## Running CI locally

The `debian` and `package` jobs can be run for real, and should be before
touching either:

```sh
docker run --rm -v "$PWD":/src:ro debian:trixie bash -c '
  apt-get update -qq
  apt-get install -y --no-install-recommends python3 dpkg-dev \
    build-essential diffutils gpgv gnupg ca-certificates
  cp -r /src /work && cd /work && rm -rf .git dist debian/apt-emerge
  python3 -m unittest test_emerge
  EMERGE_TESTS_REQUIRE_ALL=1 python3 -m unittest test_integration'
```

**This is worth the trouble, because the container runs as root and a
workstation does not.** Doing it for the first time found four defects that
every local run had reported green:

- the world file was seeded at the wrong moment, so the first install pulled
  its own dependencies into `@world` (see `_seed_world` — the guard returns
  early for non-root, which is why nothing local saw it);
- the unit suite wrote a real `/var/lib/emerge-dpkg/world`, 135 entries, on
  the machine running the tests;
- `SourceBuildEndToEnd` needs `build-essential`, which `apt-get build-dep`
  pulls in implicitly whatever the source package asks for. A developer box
  has it; the container did not, and the failure reads as a resolver bug;
- `emerge --help | head` printed a `BrokenPipeError` and exited 120.

## CI

`.github/workflows/tests.yml`, on every push and pull request (the remote
carried both `main` and `master` at one point, so it is not branch-pinned).
Free on GitHub for a suite this size. Five jobs:

- **`unit`** — both suites on Python 3.9, 3.11 and 3.13, plus a run under
  `-W error::ResourceWarning`, because a leaked file handle otherwise passes
  by accident of CPython refcounting. That is exactly how five leaks in
  `emerge` went unnoticed until CI ran.
- **`debian`** — the same suites in a `debian:trixie` container. This runs as
  **root**, which is the one condition not reproducible on a normal
  workstation and the only reason a test reading real `/proc` was ever
  caught. Its unit and integration steps are deliberately separate so a
  failure says which half broke without needing the logs — job logs need repo
  admin rights, which a helper may not have.
- **`style`** — `make style`, on a pinned 3.13. See "The style gate" below
  for why the interpreter is pinned rather than left to the runner.
- **`stdlib-only`** — walks the AST for imports outside
  `sys.stdlib_module_names` and fails if a non-test `.py` appears beside
  `emerge`. This guards hard rule 1. `tool/` is a subdirectory and so does
  not trip it, correctly: the gate is development scaffolding and is not
  installed.

**The first CI run failed three times, and all three were test defects, not
product bugs** — every one invisible on the development machine. See the
testing section: they are the reason the local-matrix recipe and
`TestPortability` exist.

**Run the CI matrix locally before pushing.** `uv` fetches real
interpreters in seconds, which is the only honest way to check portability:

```sh
uv python install 3.9 3.11
for v in 3.9 3.11 3.13; do
    "$(uv python find $v)" -m unittest test_emerge test_integration
done
LC_ALL=C python3 -m unittest test_emerge test_integration   # C locale
python3 -W error::ResourceWarning -m unittest test_emerge test_integration
```

That covers everything CI does except the `debian:trixie` container, which
runs as **root** — the one condition not reproducible here, and the one that
caught a test reading real `/proc`.

**The maintainer pushes this repository; a session does not.** Commit
freely, then end substantial work by naming the unpushed commits and how
many there are. This was asked for directly when CI was first wired up and
has held since.

It has a consequence worth stating, because it is easy to forget while
looking at a workflow file: **CI never runs during a session.** Every change
under `.github/workflows/` is unverified until he pushes it, so a green tick
is not available to be cited, and the local matrix and the container recipe
above are the substitutes rather than conveniences. Where something could
only be proven by CI, say so plainly instead of implying it was checked.

**Read the skip counts, not just the OK.** Run over this session's work the
matrix came back clean on every interpreter — and the unit suite reported
`OK (skipped=5)` on 3.9, `skipped=1` on 3.11 and nothing on 3.13. That
spread is the shape to expect, and it is worth knowing which five, because
the oldest supported interpreter is exactly where lost coverage would hide:

- three need `tomllib` (3.11+), and they test the **style gate**, which
  refuses to run without it anyway;
- one inspects f-string tokens, which only 3.12 tokenises that way;
- one needs `sys.stdlib_module_names` (3.10+), and it is the stdlib-only
  guard — covered in CI by the `stdlib-only` job, which runs on a current
  Python.

Every one is a check whose *own implementation* needs a newer interpreter,
not a behaviour a 3.9 user depends on. No product coverage is lost there. If
that count ever grows, something new is being skipped and the same question
has to be asked again.

**Tests must not depend on the machine they run on.** Two escaped review
and were caught only by CI, both passing here for reasons that had nothing
to do with what they claimed to check:

- `test_unreadable_maps_still_yields_the_executable` never faked the maps
  read, so it read the real `/proc/1/maps`. That is unreadable to an
  ordinary user, so it passed on a desktop and on GitHub's runners, and
  failed in a container where everything is root and pid 1 is readable. It
  now fakes the read *and* uses its own pid, so dropping the fake fails
  everywhere rather than only where /proc happens to be off limits.
- A stub used `staticmethod(lambda ...)` on an instance attribute, which is
  callable only on 3.10+.
- **A terminal is part of the machine too.** `USE_COLOR =
  sys.stdout.isatty()` is evaluated once, at import, so a copy loaded from
  an interactive shell paints its output and one loaded from a pipe does
  not. `test_progress_counts_upwards_in_the_order_things_happen` looked for
  `Emerging (1 of 2) libb` in text that really read `Emerging (1 of 2)
  \033[1;32mlibb-1\033[0m`. Every automated path — CI, `make check` from a
  script, an agent running the suite — pipes stdout, so it passed
  everywhere except under the one condition a person actually uses, where
  it took `make deb` down with it through `dh_auto_test`.

  The defect underneath was **six writers**: five tests set
  `mod.USE_COLOR = False` by hand and the sixth forgot, which is the same
  shape as the three copies of the durability sequence. `load()` owns it
  now, and owns it by importing the module with a non-tty stdout rather
  than by setting the flag afterwards — the flag alone is not enough,
  because `ARROW` is `BGREEN(">>>")` at import and would stay coloured.
  `TestTheHarness` pins both. Mutation-checked the way the bug was found:
  reverted, it fails under a pty and passes through a pipe.

  **`make check-tty` is the backstop**, and a CI step in the `debian` job
  runs it — the only place anything here runs under a terminal. It uses
  `pty.spawn` rather than util-linux `script`: stdlib, and verified to work
  with stdin closed and inside a container, which is what CI has. Its worth
  is measurable rather than theoretical: with `load()`'s fix reverted it
  reports six failures where `check-unit` on the same tree reports `OK`.
  Four of those six are tests that used to set the flag themselves, so
  consolidating the writers is what put them behind one guard.

For portability, run a real old interpreter rather than reasoning about one:
`uv python install 3.9` takes seconds. `ast.parse(feature_version=...)` is
*not* a substitute — it does not reject PEP 701 syntax, which is how a
3.12-only f-string reached CI.

**A guard that everything else has to stub out is a guard nothing tests.**
Sweeping `need_root()` — replacing each of the ten calls with `pass` — left
the whole suite green. The reason is structural rather than careless: the
integration harness *must* stub `need_root`, because it runs unprivileged on
purpose, and the unit tests reach those functions with it already replaced.
The guard was invisible precisely because everything else needs it gone.

Asserting `SystemExit(1)` was not enough, and looked like it was: without
the guard, `merge` and `unmerge` still exit 1, from dpkg failing on
permissions several steps later. Three mutations survived a test that
appeared to cover them. The distinction the guard exists for is *refusing
before doing anything*, so the test forbids subprocesses outright — any
command executed means it did not fire first — and checks the message says
superuser rather than something else. All ten are caught now.

**The wiring from a flag to the thing that acts on it is its own test.**
Found by sweeping: replace every *read* of an option in `main()` with
`False`, run both suites, and see which mutations nobody notices. Five did
— `-v`, `-u`, `-D`, `--no-dep-upgrade` and `--no-verify`. Every one of those
behaviours is tested hard (the solver against brute force, sync's
verification against real `gpgv`, `print_merge_list` against the README),
and the tests reach them by calling the backend directly, so the line in
`main()` that carries the flag could be deleted with nothing failing.

That is the shape of two bugs already shipped here: the `no_dep_upgrade`
branch of `AptBackend.resolve()` that did not return, so the flag produced
*exactly* the no-flag plan; and `emerge -uD @world foo` dropping `foo`.
Both were wiring rather than behaviour. `TestArgParsing` now asserts each
flag arrives, and asserts the default too — a flag that is always on is as
broken as one that never is, and a test that only checks the on case cannot
tell the difference.

A grep-based version of this survey was tried first and was wrong in both
directions: it reported `--buildpkg` and `--no-verify` as untested, because
their tests pass options through a helper's defaults rather than a literal
dict, and it counted `fetchonly`'s twenty-one mentions as coverage when
every one of them was `False`. Counting occurrences measures how a suite is
written; mutation measures what it protects.

**Test the tests by mutation, not by watching them pass.** Everything here was
checked by deliberately breaking `emerge` and confirming the suite fails —
that is how three tests that never actually exercised their target were found
(the fakes were too kind: `FakeIndex.has()` returned False for virtual names,
where the real `_AptIndex.has()` returns True, which is precisely the bug).
Copy `emerge` + `test_emerge.py` to a scratch dir, apply a one-line breakage,
run the suite, restore.

Useful patterns already in the file: patch `mod.open` for a fake `/proc` or
`/etc/apt`; patch `mod.capture` / `mod.fetch` for canned tool output; force
`_session_critical_cache` and `_session_blind` to pin session state; stub
`Verifier._gpgv` to test the decisions around gpgv without invoking it.

**Exercising apt's write paths without root.** apt honours `-o` config
overrides, so its state files can be pointed at throwaway copies:

```sh
cp /var/lib/apt/extended_states /tmp/es
apt-mark -o Dir::State::extended_states=/tmp/es auto tree   # no root needed
```

Wrap `mod.capture` to inject that `-o` into any `apt-mark` call and the real
`_apply_oneshot`/`_manual_set` run against the real binary with zero system
impact. That is how `--oneshot` was verified in both directions (a new atom
demoted to auto, one already in `@world` left alone) — better coverage than
a real install, which could only have shown the first case. The same trick
should work for `Dir::State::status` and `Dir::Cache` if more of the apt
write surface ever needs testing.

---

## Open decisions / backlog

1. **Project split.** Whether to break the single file into a `src/` module tree
   + `Makefile` (build → amalgamated single file via a concat tool à la sqlite)
   + `debian/` dir. Skip `zipapp` — a `.pyz` isn't `vi`-able on an embedded box,
   which defeats the single-file purpose.

   **Half of this is now done.** The owner chose to keep one file, so there is
   no `src/` tree and no amalgamation step, but the `Makefile` and `debian/`
   dir exist — see **Packaging** below. What is still open is only the module
   split, and there is no pressure for it: the file is still navigable and
   the layout map above is enough.
2. ~~A real test suite~~ — **done**, and so is everything this entry listed as
   next: `make check` (plus `check-unit` / `check-integration`) and the CI
   jobs, including one that builds the package, installs it and runs the
   installed binary. See **Packaging** and **CI**, which is where the job
   list lives — this entry carried a count of its own and fell a job behind
   the moment one was added.
3. ~~`ndu_solve` completeness~~ — the greedy false wall is **fixed** (real
   backtracking), and so is the alternatives half: `ndu_search` escalates to
   an exhaustive pass that branches on `a | b` before a wall is believed, so
   a wall the user is shown has survived that pass. What remains open is
   narrower still:
   - the *cheap* pass is first-match, deliberately — that is what makes the
     common case free, and the escalation is what makes it safe;
   - the step budget bounds the search, so `NduIncomplete` means "not
     proven", never "no solution exists". `--backtrack=N` raises it.

   Neither has been observed to bite in practice.
4. ~~GPG verification~~ — **done**, see the verification section.
5. **`_SESSION_LEADER_COMMS` truncation audit** — done properly now, and it
   found a live bug rather than confirming the list. `/proc/PID/comm` is
   capped at 15 characters, and SDDM 0.21 renamed its greeter binary to
   `sddm-greeter-qt6` — 16 — so on Debian trixie it reports
   `sddm-greeter-qt` and the entry `sddm-greeter` matched nothing. Both
   spellings are now listed, and `TestSessionLeaderComms` enforces the
   invariant in both directions: no entry may exceed 15 characters (it could
   never match), and the known long binaries must appear truncated. The
   15-character limit is measured against the running kernel rather than
   hardcoded from memory.

   ~~Still unverified: GNOME/gdm.~~ **Read 2026-12-11** in a container, with
   no GNOME machine: headless `gnome-shell` and `gnome-session-binary` report
   `gnome-shell` and `gnome-session-b`, and gdm3 ships `gdm3` and
   `gdm-session-worker`.
6. ~~Session-critical noise~~ — **done**. A same-upstream bump is now reported
   as `(session rebuild)` with an einfo saying the session keeps running; only
   a real upstream change keeps `(session)` and the restart warning. The
   derived set is still broad, but breadth now costs a mild note rather than a
   false alarm. See "Session-critical detection".
7. ~~The dpkg backend on real apt-less hardware~~ -- **done**. Deprioritised by the owner
   — rare case, mostly works. Both things this entry called
   hardware-specific have since been closed without any, which is the second
   time that has happened (see config merging in the testing notes):

   - *A box with no `apt-get`.* `pick_backend()` decides by asking
     `shutil.which`, so hiding `apt-get` from it **is** apt-less as far as
     the program is concerned. `AptlessHttpEndToEnd` does exactly that and
     asserts the dpkg backend is chosen.
   - *Sync over real http.* A stdlib `ThreadingHTTPServer` on 127.0.0.1 is
     real HTTP without a network, and it caught a path nothing else ran:
     every other test serves `file://`, so **the gzip/xz decompression in
     `sync()` had never executed** even though it is what every real archive
     serves.

   That class also drives `main()` rather than the backend methods, so
   argument parsing → backend selection → resolve → HTTP fetch → SHA256 →
   install → world file finally runs as one path, including `-p`, `-1` and
   `-C`.

   What remained was a machine that has no `apt-get` *installed*, where
   the difference is the box, not the program. **Done 2026-11-27**, on a
   trixie container with apt purged (`dpkg --purge
   --force-remove-essential apt`; the purge removes `/usr/bin/apt-get`,
   checked in a fresh container) against the real archive over the
   network: `emerge --info` chose the dpkg backend unforced, `--sync`
   fetched three indexes and verified all three against their signed
   Release files with the image's keyring and `gpgv`, `-pv hello`
   planned it, `emerge hello` installed it and `hello` ran, world held
   it, `-s` searched the synced tree, and `-C hello` removed it. Two
   things a container is not: a non-amd64 box, and one whose dpkg is
   older than trixie's; neither was asked for. **The first done
   2026-12-11**: Debian's arm64 cloud image with its own kernel, under
   qemu with 512 MB and apt purged, and an i386 container from bookworm
   to trixie. It found what amd64 had not: the image names its archive
   through `mirror+file:`, has sqv and no gpgv, and reading the index
   took more memory than such a box has.
8. ~~`-1`/`--oneshot` on the apt backend~~ — **done**. The owner relaxed hard
   rule 3 (see it: the version-pin ban is intact, only the blanket `apt-mark`
   ban was too broad). `--oneshot` now marks the newly-added atoms back to
   auto after the install, never touching one that was already in `@world`.
   Verified end to end in `test_integration.py` against a real apt install.


9. **Packaging from language package managers (pip / npm / gem / cargo).**
   Recorded because it addresses a live problem rather than a
   hypothetical one — modern Debian refuses `pip install` into the system
   (PEP 668 `externally-managed-environment`) precisely because of the
   conflict this would avoid.

   **State, 2026-11-27: all four are built** -- PyPI as `pypi-`,
   crates.io as `cargo-`, npm as `npm-`, RubyGems as `gem-`, each
   namespace the holder's choice, each in its entry below, each proven
   in a trixie container including `-u @world`.

   **Shape.** emerge orchestrates; it does not become a packager. Converters
   already exist and are packaged: `stdeb`/`pybuild` (Python), `gem2deb`,
   `npm2deb`, `debcargo`, and generic `fpm`. Fetch the upstream artefact,
   drive the converter, build with the `dpkg-buildpackage` machinery `-b/-B`
   already has, leave products in PKGDIR, install the `.deb`. That keeps hard
   rule 1 intact: they are external programs, exactly like dpkg-buildpackage
   is today.

   **Suggested first pass: Python only.** PEP 668 makes it the most-wanted,
   and it exercises the whole pipeline before anyone has to face npm's
   dependency graphs.

   **`stdeb` was evaluated for that job on 2026-08-05 and does not hold it.**
   Run, not read about: `python3-stdeb` 0.10.0-5 from trixie, driven with
   `py2dsc` in a container.

   - **It cannot process a `pyproject.toml`-only package at all.** It shells
     out to `setup.py`, and a modern sdist does not ship one:
     `can't open file '.../setup.py'`. That is most of PyPI now, and it is
     the finding that decides the question.
   - **Its version translation is wrong in the direction that matters.**
     `1.0.0.dev3` correctly becomes `1.0.0~dev3`, but `1.0.0rc1`,
     `2.0.0b2` and `1.0.0a1` pass through unchanged — and
     `dpkg --compare-versions 1.0.0rc1 gt 1.0.0` is **true**, so a packaged
     release candidate is never superseded by the release. `emerge -u
     @world` would decline the upgrade forever, silently. Confirmed against
     dpkg and against this project's own `vercmp`, which agree on all six
     forms tested.
   - **It crashes on ordinary missing metadata.** No `description` is a
     `TypeError` in `common.py`; no `long_description` is an
     `AttributeError` in `util.py`. Both are optional fields upstream.
   - **Its name mapping is mechanical**: `python3-<name lowercased>`, so
     PyPI `PyYAML` becomes `python3-pyyaml` while Debian ships
     `python3-yaml`. It does nothing about the collision; that stays ours.
   - **`fpm`, named above as the generic fallback, is not packaged for
     Debian at all** — neither `fpm` nor `ruby-fpm` is in trixie.

   **`dh-python` was then evaluated as the replacement, and it works.**
   Proven end to end on 2026-08-05 against `tomli` 2.4.1 from PyPI — a real
   sdist with `pyproject.toml` and no `setup.py`, the exact case `stdeb`
   cannot read. A hand-written `debian/` of four files (`control`,
   `changelog`, a three-line `rules` calling
   `dh $@ --buildsystem=pybuild`, and `source/format`) built
   `python3-tomli_2.4.1-1_all.deb`, which installs and imports, landing in
   `/usr/lib/python3.13/dist-packages/tomli/`.

   So the shape is: emerge generates that `debian/` directory and drives the
   `dpkg-buildpackage` machinery `-b`/`-B` already has. Nothing new is
   needed to build.

   **It moves the difficulty rather than removing it, and the new one is a
   second name mapping.** `Build-Depends` has to name the package providing
   the build backend, which is read from `build-system.requires` in
   `pyproject.toml` — `tomli` declares `flit_core.buildapi`, so `flit` had
   to be installed or the build does not start. Checked across the common
   backends: `setuptools`, `hatchling`, `poetry_core`, `pdm_backend`,
   `maturin` and `scikit_build_core` are all `python3-<name>` with
   underscores turned to hyphens — and `flit_core` is not. There is no
   `python3-flit-core` in trixie; the package is `flit`. Seven of eight
   mechanical and one exception, among the eight most common, means a table
   of exceptions is unavoidable here too.

   What this changes: the converter was supposed to be the part we did not
   write. Two of the three hard parts below — version translation and name
   mapping — have to be ours whichever tool is driven, and the tool that was
   going to do the rest cannot read a modern package. So the shape to
   evaluate next is `dh-python`/`pybuild-plugin-pyproject` (6.20250414,
   current, and what Debian itself builds with) with emerge generating a
   minimal `debian/` directory, rather than a converter that owns the
   process. That is a bigger piece of work than "drive stdeb", and worth
   knowing before starting rather than after.

   **The hard parts, none of them optional:**
   - *Name mapping.* PyPI `PyYAML` is Debian `python3-yaml`. Either keep a
     mapping or vendor everything and accept the duplication.
     **Settled 2026-11-26 by the namespace below: no mapping for what a
     package needs at run time.** It is built as `pypi-<PEP 503 name>`
     (`pypi_package_name()`: `PyYAML` is `pypi-pyyaml`, `zope.interface`
     `pypi-zope-interface`) and every `Requires-Dist` becomes a relation on
     another `pypi-` package (`pypi_requirement()`), never on the
     archive's. Nothing Debian upgrades can then move under it. What a
     *build* needs is still Debian's: dh-python runs the build backend
     from the system, so `Build-Depends` maps `build-system.requires` --
     `python3-<name>` for setuptools, hatchling, poetry-core, pdm-backend,
     maturin, scikit-build-core, wheel, setuptools-scm and hatch-vcs, and
     `flit` for `flit_core` (re-measured against trixie 2026-11-26).

     The specifiers translate clause by clause through
     `pep440_to_debian()`, and two are not plain comparisons: `<V` takes no
     pre-release of V's release and `>V` no post-release of it, which
     Debian can only say as an alternative (`x (<< 1.0~~~) | x (>= 1.0)`).
     "Of V" is read as pip reads it, by epoch and release; the one case
     that cannot follow is a post-release of a pre-release under `>V`,
     admitted because no run of ranges excludes it. Markers are evaluated
     against the system `python3` (`pep508_marker()`); an unknown variable
     is an error, not False, since a requirement dropped by a typo is a
     missing dependency. `TestPypiNamespace` holds the translation to
     `packaging`'s `SpecifierSet` over generated pairs; dropping either
     gap fails it.
   - *Version translation.* **Done 2026-11-26: `pep440_to_debian()`**,
     beside `vercmp`. PEP 440 `1.0.0rc1` must become `1.0.0~rc1` or it
     sorts **above** the final release — measured above, not feared. `~`
     carries what sorts before a release (`~~devN` for a release's own dev,
     so it comes before `~aN`), `+postN` what sorts after. Two choices
     made: a local version (`1.0+abc`) is refused, since PyPI hosts none
     and PEP 440 orders its numeric segments above lettered ones where
     dpkg does the reverse; and the release keeps its trailing zeros, so
     `1.0rc1` sorts above `1` as it does in Debian's own Python packages —
     dropping them would leave a `(>= 1.0)` dependency unmet by `1`.
     Its cost, measured 2026-11-29 rather than reasoned: the 515
     versioned requirements of 49 popular projects, each asked of
     every release of what it names, 55,116 checks against
     `packaging`'s `SpecifierSet`, disagree on 90, and nearly all are
     a pre-release of the bound's own release admitted -- `>=2` taking
     platformdirs 2.0.0a1, `<1.0.0` taking a 1.0 pre-release.
     `pypi_choose` takes a final release over any pre-release, so these
     decide nothing unless no final release qualifies. Generated
     versions heavy in zeros disagree far more (44 of 9,000 orderings),
     which is what a rule tested only on such would wrongly suggest.
     `TestPep440ToDebian` holds 3,000 generated pairs to `packaging`'s
     order (the reference implementation) and a sample to dpkg; writing
     `~dev` for `~~dev` fails nine of them.
   - *Collision with archive packages*, which is the problem being solved
     reappearing in new clothes. A self-built `python3-requests` shadowing
     Debian's is no better than pip's mess. Needs a namespace
     (`pypi-requests`) or strict Provides/Conflicts, plus the existing
     `+local1` bump so `@world` will not clobber it.
     **Settled 2026-11-26 (holder): the `pypi-` namespace.** A name does
     not keep files apart, though: `pypi-requests` and `python3-requests`
     both want `/usr/lib/python3/dist-packages/requests`, and dpkg refuses
     the second. So a `pypi-` package installs into a tree of its own,
     `/usr/lib/pypi/python3` (`PYPI_TREE`), and ships
     `dist-packages/pypi-<name>.pth` naming it. The `.pth` puts the tree on
     the system `python3`'s path **after** Debian's `dist-packages`: where
     both carry a module the archive's wins, so the programs Debian ships
     import what Debian tested them with, and the tree serves what the
     archive lacks. Rejected: the tree first, which is the shadowing the
     namespace exists to prevent.

     **`pypi_debian_files()` generates the `debian/`**, from
     `pypi_sdist_metadata()` (PKG-INFO, and `build-system.requires` from
     `pyproject.toml`): `3.0 (native)`, a `dh --buildsystem=pybuild` rules
     with `PYBUILD_INSTALL_DIR`, a postinst running `py3compile -p` and a
     prerm running `py3clean -p` (what `dh_python3` writes for
     `dist-packages`, said for the tree), upstream's licence files as
     `copyright`, and `DEBFULLNAME`/`DEBEMAIL` as maintainer, as `dch`
     takes them. A dynamic `Requires-Dist` is asked of the backend once
     the build dependencies are in (below). Tests are not run, an
     sdist's suite wanting its test extras.

     Proven 2026-11-26 in a `debian:trixie` container: `tomli` 2.4.1 and
     `iniconfig` 2.1.0 from PyPI built as `pypi-tomli` and
     `pypi-iniconfig` and installed beside the archive's `python3-tomli`
     2.2.1. `import tomli` took Debian's, `import iniconfig` the tree's,
     the tree was compiled at install, nothing was left after `dpkg -r`
     (a first draft leaned on `dh_python3 <dir>`, wrote no maintainer
     scripts, and left an import's `__pycache__` behind), and lintian named
     only upstream's summary opening with an article.

     **Fetching is built**: `pypi_choose()` reads PyPI's JSON API
     (`EMERGE_PYPI_INDEX` names a mirror) and takes the newest release
     meeting the relations, a final one over a pre-release, skipping
     yanked ones, wheels (somebody else's build) and any sdist with no
     sha256; `pypi_fetch_sdist()` checks the digest before unpacking and
     unpacks with tarfile's `data` filter, or the same checks by hand
     where the interpreter lacks it. Read live from pypi.org 2026-11-26:
     `tomli<2.3` chose and unpacked 2.2.1.

     **`emerge -b pypi-<name>` builds it, closure and all.** A `pypi-` atom
     the archive has no source package for goes to `pypi_closure()`, which
     plans from PyPI's per-release JSON, dependencies first, leaves alone
     an installed dependency its relations accept, follows extras, and
     reports a release two dependents disagree about, or a cycle, rather
     than searching around it. `-p` shows the plan as `[ebuild N]` lines;
     `-B` builds without installing. The build fetches the sdist, writes
     the `debian/`, runs `apt-get build-dep` on the directory and shares
     the compile/collect/install tail with archive source builds
     (`_compile_and_merge()`). Sources holding C, C++, Cython or Rust make
     the package `Architecture: any`. Only the atom typed lands in @world;
     dependencies are marked auto, as for archive builds.

     **Commands go to `/usr/lib/pypi/bin` (`PYPI_BIN`), not `/usr/bin`.**
     Decided 2026-11-26 from measurement, not taste: the first end-to-end
     run built `pypi-charset-normalizer` with its `normalizer` in
     `/usr/bin`, and idna's build then needed flit, which pulls the
     archive's `python3-charset-normalizer` -- dpkg refused it for the
     same file. A `pypi-` package owning anything in `/usr/bin` breaks the
     coexistence the namespace exists for. Each command gets a line after
     its shebang putting the tree first, so it runs with the versions it
     was built against. It is not on PATH unless somebody puts it there.

     **The archive's build backends are older than PyPI's metadata.**
     urllib3 2.8.0 and requests 2.34.2 name `Programming Language ::
     Python :: 3.15`, which trixie's `python3-trove-classifiers`
     (2025.4.28) does not know, and both hatchling and setuptools refuse
     the build over it. Classifiers are metadata only, so the generated
     rules turn both checks off: hatchling's own switch, and for
     setuptools a `debian/pypi-build/trove_classifiers.py` that will not
     import, which sends its validator to the path that skips when the
     network is off limits.

     Proven 2026-11-26 in a `debian:trixie` container: `emerge -b
     pypi-requests` planned and built five packages -- charset-normalizer
     (compiled, `amd64`), idna, urllib3, certifi, requests -- installed
     them beside the archive's `python3-requests` and
     `python3-charset-normalizer` (pulled in by flit), put only
     `pypi-requests` in @world, and `/usr/lib/pypi/bin/normalizer` ran the
     `pypi-` version. The archive's `-b` path still passes as root
     (`EMERGE_TESTS_REQUIRE_ALL=1`, 48 of 48).

     **`-u` on a set keeps them current** (2026-11-26). apt cannot see a
     newer release on PyPI, so a package built from it would otherwise
     stay at that release for ever. `pypi_upgrade_roots()` asks the index
     about every installed `pypi-` package, offering only what the other
     installed `pypi-` packages' Depends allow (as apt would), and the
     closure plans the newer releases with any new dependencies. They
     appear in the same merge list as the archive's upgrades and are built
     after them; an index that cannot be reached costs a warning, never
     the archive's upgrade. Relations are read as installed, so a
     dependent being upgraded in the same run still holds back what its
     new release might allow; the next `-u` takes that up. Proven in a
     trixie container: `pypi-idna` built at 3.9, then `emerge -u @world`
     upgraded eight archive packages and built 3.20, and a second `-pu`
     found nothing outdated.

     **Open:**
     - ~~*What a plain `python3` imports.*~~ **Settled 2026-11-26
       (holder): Debian first.** The tree comes after `dist-packages`, so
       with both installed `import requests` gives the archive's 2.32.3,
       not the 2.34.2 just built: the programs Debian ships keep importing
       what Debian tested them with, and a plain `python3` gets the
       `pypi-` build only of what the archive does not carry. The `pypi-`
       commands are the exception, each putting the tree first. Rejected:
       the tree first for everyone, which is the shadowing the namespace
       exists to prevent. The README says so, so that nobody builds a
       newer `pypi-requests` expecting their own scripts to see it.
     - ~~*Extras are built, not depended on.*~~ **Fixed 2026-11-26:** a
       requirement naming an extra adds the extra's own requirements to
       the dependent's Depends (`requests[socks]` gives the dependent
       `pypi-pysocks`), read from the release this run chose or else
       from the installed `dist-info/METADATA`. Met for real 2026-11-27:
       `pypi-httpie` 3.2.4 depends on `requests[socks]`, its Depends
       carries `pypi-pysocks (>= 1.5.6)`, and pysocks was installed.
     - ~~*Compiled sdists.*~~ **Fixed 2026-11-27**, found building
       pip-audit in a trixie container. An `Architecture: any` build
       lacked `Python.h` (msgpack 1.2.4): it now build-depends on
       `python3-all-dev`, and depends on `${shlibs:Depends}` and on
       the Python versions it was compiled for, `python3 (>= 3.13~),
       python3 (<< 3.14)` -- dh_python3 writes `${python3:Depends}`
       only for dist-packages, so it came out empty for the tree. A
       maturin or setuptools-rust backend brings `cargo` and `rustc`,
       which the archive's python3-maturin does not depend on, and
       its crates are fetched before pybuild starts, which points
       every proxy at 127.0.0.1:9; the build then runs with
       `CARGO_NET_OFFLINE`. rpds-py 0.20.0 built that way and
       imports. A Rust sdist stating a rust-version the archive's
       rustc is below is refused before building, naming both.
     - ~~*A build backend's release is not chosen for the archive's
       rustc.*~~ **Done 2026-11-27.** PyPI does not state a release's
       rust-version, so a Rust sdist that wants a newer rustc than the
       archive's steps down to the newest release of the previous
       minor series that still meets every relation the plan asked of
       it (`pypi_closure`'s `relations_out`), at most
       `PYPI_RUST_FALLBACKS` (8) downloads, then refuses naming both
       versions. By minor because projects raise rust-version between
       minors: stepping one patch release at a time spent all eight
       tries inside maturin 1.13 to 1.15. In trixie, rpds-py's maturin
       went 1.16.0, 1.15.0, 1.14.1, 1.13.3, 1.12.6 to 1.11.5, which
       states rustc 1.85. pip-audit still cannot be built there:
       cachecontrol 0.15.0 wants uv_build >= 0.9.6, and every such
       release wants rustc 1.91 or newer.
     - ~~*setuptools does not build from its own sdist.*~~ **Fixed
       2026-11-27.** setuptools finds its `egg_info` command through
       the entry points in the `setuptools.egg-info` its sdist ships,
       and dh-python's clean deletes every `*.egg-info` before the
       build, so with no python3-setuptools installed 84.2.1 stopped
       at `invalid command 'egg_info'`. That is Debian's whole
       bootstrap: its setuptools package build-depends on no
       setuptools and overrides `dh_auto_clean` for this reason
       (`debian/rules` of 78.1.1 and 84.2.0). Every pypi- build now
       does the same, the tree being a fresh unpack. The next fault
       was one step on: a backend built from PyPI runs its commands
       too, and maturin's module runs the `maturin` it installed, so
       `PYPI_BIN` goes first on such a build's PATH. In a bare trixie
       container `emerge -b pypi-setuptools` built 84.2.1 into the
       tree, and `emerge -b pypi-rpds-py` built rpds-py 2026.9.1 over
       maturin 1.11.5, setuptools-rust 1.13.0 and that setuptools,
       and it imports.
     - **Open, and deliberately not worked around: a Cargo.lock that
       disagrees with its manifest.** uv_build 0.6.17 (a git
       dependency on pubgrub) fails `cargo fetch --locked`. Dropping
       `--locked` would build crate versions upstream never locked;
       the cargo- namespace keeps it for the same reason.
     - ~~*Build backends newer than the archive's.*~~ **Built
       2026-11-26.** `pypi_build_shortfalls()` finds the build
       requirements the archive's candidate cannot meet;
       `_pypi_backends()` builds those from PyPI first (with their
       closure, recursively, refusing a package that needs a newer build
       of itself), installs them and marks them auto. The package's
       `Build-Depends` then names the `pypi-` builds with their bounds,
       and its build imports `PYPI_TREE` ahead of `dist-packages`.
       Proven in a trixie container: `emerge -b pypi-platformdirs`
       (`hatchling>=1.29`, `python-sbom`) built 19 packages, among them
       hatchling 1.33, setuptools 84 and two projects the archive does
       not carry, and put only `pypi-platformdirs` in @world.
     - ~~*Nothing built on bookworm.*~~ **Fixed 2026-11-27.** Every
       proof until then was trixie. On bookworm (Python 3.11,
       setuptools 66, hatchling 1.12.2) `emerge -b pypi-requests`
       failed three ways, each hiding the next. setuptools 77 and later
       need packaging 24.2 and prefer an installed one to the copy they
       vendor, so bookworm's 23.0 broke setuptools' own build and every
       build on it: `setuptools/_vendor` now goes on such a build's
       PYTHONPATH, the versions setuptools chose, which is what pip's
       clean build environment amounts to. hatchling builds itself and
       imports its own dependencies while it does, so a package that is
       its own backend (`backend-path`) imports `PYPI_TREE` first, where
       pypi-packaging 26.4 had just been put for it. And the archive's
       hatchling 1.12.2 checks classifiers against a list compiled into
       it, which `HATCH_METADATA_CLASSIFIERS_NO_VERIFY` turns off only
       from 1.26.0 (measured in the sdists): a floor per backend
       (`_PYPI_BACKEND_FLOORS`) makes an archive release below it a
       shortfall, built from PyPI like any bound it misses. bookworm
       calls `pyproject_hooks` `pep517`, which the metadata hook now
       falls back to. `pypi_build_path()` is the one answer the rules
       and the hook share. Proven in a bookworm container: requests
       2.34.2 over 17 packages built from PyPI, among them setuptools
       84.2.1, flit-core 4.2.0 and hatchling 1.33.0, and sentry-sdk
       3.0.1 with its dynamic dependencies, both import; the unit suite
       passes there.
     - ~~*Requires-Python was not read.*~~ **Fixed 2026-11-27.**
       `pypi_choose` took the newest sdist meeting the relations
       whatever Python it asked for, so on bookworm (3.11) `emerge -pv
       -b pypi-django` planned 6.1.3, which requires 3.12, and would
       have built a package failing at its first import. It now skips
       a release whose `requires_python` the system's python3 does not
       meet, as pip does and as `cargo_choose`, `npm_choose` and
       `gem_choose` already did with rust-version and engines; the same
       plan takes 5.2.19. A specifier that does not parse is taken as
       met, as pip takes it, and a refusal names the newest release
       that wanted another Python.
     - *Architecture by heuristic.* A `.c` file anywhere in the sdist
       makes the package `any`; setuptools, poetry-core and python-sbom
       came out `amd64` from sources they ship but do not compile. A
       per-architecture package of pure Python is wasteful, not wrong.
     - ~~*An old sdist's dependencies.*~~ **Fixed 2026-11-27.** Before
       metadata 2.2 PKG-INFO need not list Requires-Dist, and
       setuptools left it out: requests 2.25.1, Flask 1.1.4 and
       pyOpenSSL 19.1.0 (all 2.1) list none, so each would have been
       packaged depending on nothing, its dependencies installed as
       auto and left for `--depclean`. setuptools kept them in the
       `*.egg-info/requires.txt` every sdist of its carries, with
       `[extra:marker]` sections; that is read where PKG-INFO is older
       than 2.2 and lists nothing. For requests it gives exactly the
       index's list. Without an egg-info PKG-INFO is taken as it
       stands: flit, poetry and distutils wrote no egg-info, and the
       first two did write Requires-Dist.
     - ~~*A dynamic `Requires-Dist` is refused.*~~ **Built 2026-11-27.**
       setuptools marks it dynamic for any `setup.py` passing
       `install_requires`, so the refusal turned away sentry-sdk, nltk,
       gevent, azure-storage-blob and grpcio-tools -- five of about
       twenty popular projects sampled. The backend is what knows: once
       the build dependencies are installed, PEP 517's
       `prepare_metadata_for_build_wheel` is called through
       `pyproject_hooks` (which `pybuild-plugin-pyproject` brings), in
       the environment `debian/rules` exports, and `debian/control` is
       rewritten from the `Requires-Dist` it returns. A backend that
       cannot answer stops the build naming the package. The plan
       still comes from the index's list; where the backend says more,
       apt refuses the install naming what is missing, as for any
       difference between the two. Rejected: taking the index's list
       for the package's Depends, which describes whichever file was
       uploaded first rather than this sdist on this Python. Proven in
       trixie: `pypi-sentry-sdk` 3.0.1 depends on `pypi-urllib3 (>=
       1.26.11)` and `pypi-certifi` and imports; `pypi-nltk` 3.10.4 on
       defusedxml, click, joblib, regex and tqdm, and its command runs.
     - A URL requirement and `===` are refused.
     - ~~*A registry answering in an unexpected shape crashed.*~~
       **Fixed 2026-11-29.** Fed malformed JSON (a null release list,
       a version as a number, a list where a mapping goes), every
       chooser -- PyPI's two readers, crates.io's, npm's and RubyGems'
       -- raised AttributeError or TypeError, a traceback, where each
       caller shows a LookupError as a refusal. A mirror named in
       `EMERGE_*_INDEX` can answer in any shape. `registry_reader`
       turns a reader's shape error into that refusal, naming the
       registry and the error: 170 malformed answers, none escaping,
       where about fifty had. The files inside a downloaded source are
       the uploader's and failed the same way -- a Cargo.toml whose
       `package` is a string, a package.json that is a list, a PKG-INFO
       with no Version, 13 of 39 such inputs -- so `source_reader`
       refuses those naming the file, and checks name, version, the
       requirement lists, the backend and npm's `bin` as they leave
       the reader, since several crashed later on a field passed on.
   - **Rust from crates.io: `cargo-<name>`** (holder, 2026-11-26, chosen
     as the second ecosystem because a crate's dependencies are compiled
     into it: no runtime closure to plan, no namespace of libraries to
     keep apart). The archive's own Rust packages are `rust-*` and its
     programs carry their plain names; neither is touched.

     `cargo_choose()` reads crates.io's API, which lists each release's
     `rust_version` and `bin_names`, and takes the newest release that
     is not yanked, not a pre-release, installs a program, and builds
     with the archive's `rustc` -- an older release that builds beats a
     newer one that cannot, as pip honours `Requires-Python`. A library
     crate is refused: nothing to install. `semver_to_debian()` puts a
     pre-release after `~` and drops build metadata.
     `cargo_debian_files()` writes a native `dh` build whose install step
     is `cargo install --locked --path .` with the Cargo.lock the crate
     was published with, `CARGO_HOME` inside the build tree, programs into
     `/usr/lib/cargo/bin` (`CARGO_BIN`) for the reason `pypi-` commands
     leave `/usr/bin`, and `Depends` from `dh_shlibdeps`. Dependencies are
     fetched from crates.io during the build. `-u` on a set rebuilds an
     installed `cargo-` package when a newer buildable release appears.

     Proven 2026-11-26 in a trixie container: `emerge -b cargo-fd-find`
     chose 10.3.0 (10.5.2 needs rustc 1.90, trixie has 1.85), built it,
     installed `fd` into `/usr/lib/cargo/bin` with `Depends: libc6,
     libgcc-s1`, and `fd --version` ran. The upgrade too: fd 9.0.0 built
     as for a rustc 1.70, then `emerge -u @world` listed
     `cargo-fd-find-10.3.0 [9.0.0]` among eight archive upgrades, built
     it, kept it in @world, and a second `-pu` found nothing outdated.

     **A `-sys` crate gets its C library** (2026-11-26): the `-sys`
     crates in the published `Cargo.lock` are mapped through a table
     (`_CARGO_SYS_PACKAGES`, eleven names checked against trixie) to the
     archive's `-dev` packages, and `pkg-config` is always a build
     dependency. The lock lists every platform's crates, so a mapped one
     only some feature or platform uses costs a needless `-dev`
     package, marked auto. An unlisted `-sys` crate builds its bundled
     copy or fails naming the library. Proven with `cargo-update` 20.0.0
     (`openssl-sys`, `curl-sys`, `libssh2-sys`, `libz-sys`): built, its
     programs link the system's libcurl, libssl, libz and libssh2, and
     `Depends` names them.
   - **Node programs from npm: `npm-<name>`** (holder, 2026-11-27). The
     archive's own Node libraries are `node-*` and its programs carry
     their plain names; neither is touched. A scope's `@scope/name` is
     `npm-scope--name`: Debian has no `@` or `/`, and a `--` inside
     either part is refused so the mapping reads back
     (`npm_registry_name()`), which `-u` needs. Names Debian cannot spell
     -- `_`, `~`, the capitals only pre-2017 names carry -- are refused.

     `npm_choose()` reads the registry's abbreviated metadata and takes
     the newest release no newer than the `latest` tag (what `npm install`
     takes), not a pre-release, with a `bin`, whose `engines.node` the
     archive's `nodejs` meets -- the `rust-version` rule again; a
     deprecated release only when nothing else qualifies. An
     `engines.node` npm itself could not read does not stop the choice,
     since it does not stop npm. `npm_range_holds()` reads node-semver's
     range grammar (`^`, `~`, x-ranges, hyphens, `||`), checked against
     trixie's node-semver 7.6.1 on 128 ranges, 120 of them real
     packages' `engines.node`, at 29 Node versions; the unit suite holds
     52 of them as a table and re-asks node-semver where it is installed.

     The tarball is checked against the registry's sha512 integrity and
     kept, and the build installs exactly those bytes with `npm install
     --global --omit=dev --prefix /usr/lib/npm` -- the way npm's users
     install a program -- so the package lands in
     `lib/node_modules/<name>` with its dependencies nested inside it and
     its commands as links in `/usr/lib/npm/bin` (`NPM_BIN`). That is why
     npm needs no closure planning, the item this list once warned of:
     two `npm-` packages can share no file, and none is a `node-*`.
     Dependencies are fetched during the build, with their install
     scripts, as `npm install` runs them; npm's cache and configuration
     live inside the build tree. `Depends: nodejs` plus what
     `dh_shlibdeps` finds in a native module, so `Architecture: any`.

     Two things the build undoes, both measured on vite 8:
     - *Foreign-libc binaries.* trixie's npm 9 installs an optional
       dependency matching `os` and `cpu` without reading `libc`, so
       vite came with rolldown's and lightningcss's musl builds beside
       glibc's, and `dpkg-shlibdeps` refused the build for
       `libc.musl-x86_64.so.1`. The build removes every package whose
       `libc` rules glibc out (`NPM_PRUNE_LIBC`), and the links that
       pointed into it.
     - *`dh_fixperms`* sets every `*.js` to 0644, and a command is often
       one (`bin/vite.js`): the targets of the command links, and of
       npm's `.bin` links for dependencies, get their mode back.

     **And nothing is stripped** (2026-11-27). A program published as
     one executable -- Bun's, Deno's, `pkg`'s -- carries its code after
     the ELF sections, and `dh_strip` cut it off: built that way,
     `@anthropic-ai/claude-code` 2.1.197 installed a `claude` that was
     the bare Bun runtime and answered `--version` with Bun's `1.4.0`,
     exit 0, every check green. Unstripped it prints `2.1.197 (Claude
     Code)`. Prebuilt native modules come stripped already, so the cost
     is the symbols of a module node-gyp compiles, and no `-dbgsym`.
     That build also proved the scoped path: `npm-anthropic-ai--claude-code`,
     its musl variant pruned, the glibc binary hardlinked into place by
     its postinstall, `Depends: nodejs, libc6 (>= 2.34)`.

     **A native module compiles, and says why when it cannot**
     (2026-11-27). trixie's `npm` depends on `node-gyp`, which depends on
     `libnode-dev`, so `Build-Depends: npm` brings the headers and gyp
     uses `/usr/include/nodejs` without downloading any. Tried with
     `sqlite3-cli` 1.0.0: gyp configured and compiled sqlite3.c, then
     better-sqlite3 5.x's C++ failed on V8 API that Node 20 no longer
     has (`v8::AccessorSignature`, `Object::CreationContext`) --
     upstream's incompatibility, and an older Node is not on offer. npm
     printed only `gyp ERR! not ok` for it until the install ran with
     `--foreground-scripts`, which puts the compiler's errors in the
     build log.

     Proven 2026-11-27 in a trixie container: `emerge -b npm-prettier`
     (3.10.1, no dependencies) and `npm-http-server` (14.1.1, 844 files
     with its dependencies) built and ran from `/usr/lib/npm/bin`, both
     in @world, `nodejs` and `npm` left auto. The upgrade: vite 6.4.6
     built as for a node 18, then `emerge -u @world` listed
     `npm-vite-8.4.0 [6.4.6]` among eight archive upgrades, built it,
     `vite --version` ran, and a second `-pu` found nothing outdated.
   - **Ruby programs from RubyGems: `gem-<name>`** (holder, 2026-11-27).
     The archive's own Ruby libraries are `ruby-*` and its programs carry
     their plain names; neither is touched. A gem's `_` is `-`, which
     Debian cannot spell otherwise and gem2deb maps the same way; an atom
     looks the gem up as spelled and then with every `-` as `_`
     (`gem-github-changelog-generator` is `github_changelog_generator`),
     and the package records the gem it came from in a `Gem` field,
     which `-u` reads rather than guessing again. A capital, which only
     old gems carry, is refused.

     `gem_choose()` reads RubyGems' versions API and takes the newest
     release that is not a pre-release, is the source (`ruby` platform)
     build, and whose `required_ruby_version` the archive's interpreter
     meets -- `ruby` is only `1:3.3+b1`, so the version asked is that of
     the `ruby3.3` it stands for. `gem_requirement_holds()` agrees with
     RubyGems' own `Gem::Requirement` (ruby 3.3.8) on 69 requirements,
     58 of them real gems' `required_ruby_version`, at 19 Ruby versions;
     the suite keeps 34 as a table and re-asks Ruby where it is
     installed. Its first version took `1` from `2.7.0.preview1` as a
     fourth number; a pre-release bound sits just below its release.
     Fuzzed against `Gem::Requirement` with 8000 generated requirements
     (2026-11-29) it disagreed on 1776: it took versions RubyGems
     refuses (`3c`, `2dev` -- a first segment is digits only), refused
     ones it takes (`1.0-rc1`, a dash being `.pre.`), indexed an empty
     list on `~> 2c`, and left a bad second clause unread when the
     first had already failed. It now reads `Gem::Version`'s own
     pattern and every clause before judging any, and agrees on all
     8000.
     Whether a release has a program is known only from the `.gem`: its
     metadata is read (`gem_spec_fields()`, the top-level keys Psych
     writes, since stdlib Python has no YAML) and a library is refused.

     The `.gem` is checked against RubyGems' sha256 and installed byte
     for byte with `gem install --install-dir /usr/lib/gem/<package>`:
     each package is its own GEM_HOME with its dependencies, and
     compiled extensions, inside it -- one more namespace with nothing to
     share, so no closure to plan. RubyGems' own binstubs would need
     GEM_PATH set; each command in `/usr/lib/gem/bin` (`GEM_BIN`) is
     instead four lines of Ruby that set `Gem.paths` for that process
     alone and load the command as a binstub would, so no environment
     variable leaks into what the program runs. `Depends: ruby` plus
     what `dh_shlibdeps` finds in an extension (`libruby3.3`).

     **A native gem gets its C library** (2026-11-27), as a `-sys` crate
     does: github_changelog_generator 1.18.0 pulled `openssl` 4.0.2,
     newer than ruby's own, whose extconf stopped at "OpenSSL library
     could not be found". The build walks the gem's runtime dependencies
     by name (`gem_dependency_names()`, a level at a time with eight
     requests in flight: 44 names in 0.3 s, 21 s serially) and maps the
     native ones through `_GEM_NATIVE_PACKAGES`, sixteen names checked
     against trixie, to `-dev` Build-Depends.

     Proven 2026-11-27 in a trixie container: `emerge -b gem-rubocop`
     (1.93.0; fifteen gems, racc's and json's extensions compiled)
     linted a file, and `gem-github-changelog-generator` (1.18.0, 44
     gems, openssl against `libssl-dev`, `Depends` naming `libssl3t64`)
     printed its version; both in @world, `ruby` and `ruby-dev` left
     auto, and neither in the system's `gem list`. The upgrade:
     asciidoctor 2.0.20 built by hand, then `emerge -u @world` listed
     `gem-asciidoctor-2.0.26 [2.0.20]` among eight archive upgrades,
     built it, it rendered a document, and a second `-pu` found nothing
     outdated.
   - *Transitive closure size*, npm especially -- answered for `npm-` by
     installing each package's closure inside it, above.
   - *apt backend only*, like `-b/-B`: it needs build tooling, and the dpkg
     backend is binary-only by design.

10. ~~**What `@selected` means when a world entry is not installed.**~~
    **Settled 2026-08-07 (owner): the current reading stands.**

    The document above says `@selected` is the world file. The dpkg backend
    computes `world & installed`, so an entry naming a package that is not
    installed is dropped. The two readings differ in what `emerge @world`
    does after somebody removes a package with `dpkg -r` directly:

    - **Portage's reading** — the world file is what you asked to have, so
      `emerge @world` reinstalls the missing member. This is what real
      emerge does, and hard rule 4 says to answer in Portage's dialect.
    - **The current reading** — `@world` means the installed things you
      chose, so a package you removed stays removed and the stale entry is
      inert.

    Portage's reading was rejected because it fights the admin. Under it
    every `emerge -u @world` would try to reinstall what somebody removed
    by hand with `dpkg -r`, which on Debian is an ordinary way to work —
    hard rule 4 asks for Portage's dialect, not for Portage's answer where
    the platform underneath disagrees. The stale entry is reported on every
    resolve and `--deselect` clears it, so the case the other reading was
    meant to serve now has a verb of its own.

    What *was* wrong either way is that the drop happened in silence, so
    the two ways of naming one package disagreed: `emerge -p foo` answers
    `there are no packages to satisfy "foo"` and exits 1, while the same
    package reached through `@world` printed an ordinary plan and exited 0.
    It is now reported, and the resolve still proceeds — on Debian a
    package leaving the archive between releases is ordinary, and refusing
    to compute `@world` until the file is tidied would block the upgrade
    that resolves it.

    Reporting it raised the obvious next question — and nothing could act
    on the report. `--deselect` closes that: see below. The semantic
    question above is untouched by it.

11. ~~No way to clear a world entry~~ — **done**, `--deselect`, Portage's
    own verb for it. `emerge -C` removes an entry only as a side effect of
    unmerging, and it *skips* a package that is not installed, which is
    exactly the entry worth clearing; the only remedy was a text editor,
    which is a poor answer for a file the program tells you is wrong.

    Both backends implement it, because `@selected` is a different thing on
    each: apt marks the package auto-installed, the dpkg backend edits the
    world file. Hard rule 3 is untouched — `apt-mark auto` records set
    membership, never a version, which is the distinction that let
    `--oneshot` use it too.

    Verified against a real `apt-mark` in `AptBackendEndToEnd`, where the
    assertion that matters is that the package is **still installed**
    afterwards. That is the whole difference from `--unmerge`, and it is
    the one a wrong implementation would get wrong.

    Two things an exit-code survey caught afterwards, both mine. It printed
    `Removing x` and *then* called `need_root()`, so a non-root run claimed
    to have done the work — and because stdout is block-buffered while the
    error is not, the permission failure appeared *above* the line saying it
    had already happened. And it exited 0 when nothing it named was in
    `@selected`, while `emerge -C` exits 1 when none of its targets were
    installed. Two verbs that both mean "you named things I could not act
    on" should not disagree about whether that is a failure.

    The survey itself needed redoing: the first pass read `$?` after a
    pipeline, so it was reporting `tail`'s status and every command looked
    like it exited 0 — including `--sync` without privileges, which would
    have been a much worse bug than the ones actually there.
---

12. ~~The uncommitted "Signal from fmake" note~~ -- **deleted
    2026-12-02 at the holder's word.** Another session wrote it at the
    end of this file on 2026-09-07 and never committed it. What it
    reported was already fixed: `README.md` installs from
    `./build/deb/apt-emerge_*_all.deb`, where `make deb` puts the
    package.

## Backend parity is the main source of bugs

The single most productive thing done so far was diffing the two backends'
shared surface (`resolve`, `merge`, `unmerge`, `depclean`, `sync`, `search`).
**Five defects in a row had the same shape: the dpkg backend did the right
thing and the apt backend did not** — and apt is what runs on every normal
Debian box, so the broken one is the one everybody uses.

(The later review below found the reverse direction too: the apt backend
delegates ordering to apt, so the dpkg backend is the one that has to get
`Pre-Depends` and removal order right by hand — and did not. The rule is
symmetric: **whichever backend implements something itself is the one
carrying the bug.**)

### A later sweep, done by diffing the surface rather than reading it

Listing both classes' methods and counting the guards and messages in each
shared one is a cheap way to find the next instance: three of the nine
differed, two of them for good reasons (`sync` is one line on apt and
ninety on dpkg, because apt delegates to `apt-get update`).

The third was real. **`emerge -C` means different things on the two
backends, and the message denied it.** `apt-get remove` takes every
dependent with it, so on apt `-a` genuinely cascades — that is the 868-
package case above. dpkg does no such thing: it refuses to remove a package
another installed one needs. The guard nevertheless ended *"use -a to
override"*, so on the dpkg backend the user confirmed a removal that could
not happen and got a raw dpkg error for it:

```
>>> Unmerging (1 of 1) lib-1.0...
dpkg: dependency problems prevent removal of lib:
 app depends on lib.
!!! unmerge failed.
```

Verified against real dpkg, not argued from the manual. The guard now says
what dpkg will do and names the command that works (`emerge -C app lib`,
also verified — dpkg takes both in one call and orders them itself). `-a`
survives as an escape hatch rather than an override, because
`_reverse_deps` can over-report: it understands alternatives (`a | b` with
`b` installed is not a break) but not `Provides`, so a dependency satisfied
by a virtual package looks broken to it and not to dpkg.

**The divergence itself is settled 2026-08-07 (owner): keep it.** On apt,
`emerge -C libjpeg62-turbo` offers to remove 868 packages; on dpkg the same
command refuses until you name them; real Portage does neither, unmerging
exactly what you name and warning that you have broken something. The
decision is that **each backend tells the truth about the tool underneath
it**, which is worth more here than one answer that is a lie on one of
them.

Both alternatives were considered and rejected:

- **Matching Portage on both** would mean bypassing apt's dependency
  handling to unmerge one package out of a cascade. Gentoo users expect a
  broken graph and a warning; on Debian that is a worse default, and it
  would mean this program deciding to break a system apt would have
  protected.
- **Making apt refuse as dpkg does** takes away a capability apt genuinely
  has, and which the 868-package list — shown and confirmed — is the honest
  way to offer.

Hard rule 4 asks for Portage's dialect, and the dialect is what the two
backends already share: the same verb, the same output format, the same
confirmation. Where the tools underneath genuinely differ, saying so is
answering in the dialect rather than departing from it. Both behaviours are
documented in the README and the man page for that reason.

- `unmerge` listed only the names you typed while `apt-get remove` cascaded.
  `emerge -C libjpeg62-turbo` showed 1 package and would have removed 868.
- No `is_protected` check at all on apt, though `--help` promises one.
- A failed `apt-get -s` was ignored, so an impossible removal reported success.
- Failure output was filtered away, so `merge` said "see output above" with
  nothing above it and `unmerge` said nothing whatsoever. The dpkg backend has
  always printed stderr.
- `archive_settled`/`pending_notice` ran only on success in *both*, so a
  partial install silently left stale ancestors and unannounced parked files.

**When touching one backend, check the other.** They were written months
apart and drift silently because nothing enforces the shared contract.

### A merge removed packages without saying so (2026-12-10)

`AptBackend.resolve` read only the `Inst` lines of apt's simulation, and
`merge` runs apt with `-y`. Whatever apt removed to make way -- `ufw` takes
`iptables-persistent`, `postfix` takes exim4, `gcc-multilib` the installed
cross-compilers, all measured on one desktop -- went with nothing said, not
even under `-a`. `unmerge` had been guarded against the same thing.

The `Remv` lines are the plan's other half now: every merge lists them as
Portage's `[uninstall ]`, with or without `-p`/`-a`/`-v`. **Without `-a` a
merge that would remove a member of `@selected` is refused**; a package
apt pulled in by itself gives way, as Portage's soft blocks do. Refusing
every removal was rejected: an unattended `emerge -uD @world` would stop on
each library transition, which is what dist-upgrade is for.

A `-b` build had the same hole in its `build-dep` and in installing what it
built, plus a second one: both run captured without `noninteractive` or
`--force-confold`, so a debconf or conffile question waited where nobody
could see it. `_apt_change()` is the one way a build changes the system now.
It simulates first, because a registry build's dependencies are known only
once its source is unpacked, after the plan was shown.

### The dpkg resolver checked half of what dpkg does (2026-12-10)

It read the Conflicts and Breaks of the packages being merged, by name, and
not at all under `--no-dep-upgrade`. So a conflict the *installed* package
declared, or one through a virtual, reached dpkg with the run half done; and
an upgrade that broke an installed `(= version)` dependent reached nothing,
since dpkg itself upgrades the library and leaves the dependent broken with
exit 0 (checked against dpkg directly). `plan_faults()` looks at the system
as the plan would leave it, both directions, and `_resolve_whole()` upgrades
what stands in the way where a newer release helps, as apt does, before it
refuses. `name=version` atoms, which the help had always offered, work on
this backend and with `--no-dep-upgrade` now; they were "no packages to
satisfy".

### A release upgrade with dpkg alone (2026-12-11)

bookworm to trixie was refused on the dpkg backend, "libssl3t64 breaks
libssl3 -- unmerge it first", and nobody could have: trixie renamed some four
hundred libraries so. It goes through now, 146 packages in a container with
openssh, curl and Python, after which `apt-get check` is silent and apt finds
nothing to upgrade. Four things were in the way:

- **Removals.** `_resolve_whole()` takes away what the plan conflicts with
  or breaks and no source has newer, never an Essential package, and what
  then lacks a dependency if no source has it any more. They are shown and
  agreed to as on the apt backend. `removal_points()` says when: what is
  broken goes right after the package that breaks it, which has taken its
  files over by then, so libssl.so.3 is there throughout; the loser of a
  conflict goes before, since dpkg will not unpack otherwise. apt removes
  both kinds first. A package that both replaces and provides the old one is
  that one renamed: the world entry follows it and no consent is asked.
- **Unpack order.** It was the resolver's order reversed, which is not an
  order of dependencies: what was first wanted by one package and then by
  another came after the second. libselinux1 went ahead of the libc6 it
  needs, and **dpkg itself no longer started**. `unpack_order()` now works it
  out from the dependencies that nothing installed satisfies; the satisfied
  ones order nothing, as they would only close circles. A package still goes
  behind one whose *installed* version it conflicts with.
  dpkg insists on that, and where a plain Depends wants the opposite the
  Depends gives way (nfs-common and nfs-kernel-server).
- **A need met by a package on its way out.** python3-gi went in without
  gir1.2-girepository-2.0, which the installed gir1.2-glib-2.0 provided and
  its upgrade no longer does. `plan_faults()` checks the planned packages'
  needs too, and the plan is made again without what is known to move.
- **Configuring before a Pre-Depends** was `--configure -a`, which fails on
  whatever still waits for the rest of the plan. `configured_first()` names
  what the pre-dependency needs, and only that is configured.

**What a merge cut short leaves is finished by the next one**, whichever it
is. `installed_state()` leaves out a half configured package, so after a kill
half way to trixie openssh-server counted as absent, stayed broken at the old
version, and `-uD @world` found nothing to do. `stuck_packages()` picks those
dpkg cannot configure as things are, and they join the worklist of any merge,
`--resume` included; the others count as installed. Killed after each of
145 consecutive dpkg calls of a bookworm to trixie upgrade, and gone on from
with the same command or `--resume`, every run ended at 13.8 with `apt-get
check` silent.

### --no-dep-upgrade against two real releases (2026-12-11)

The first walk with bookworm installed and trixie listed as well, 18 ordinary
packages: ffmpeg gave no answer in two minutes, libsdl2-dev gave up after
200,000 steps, neovim and nginx-light were refused for want of an answer that
existed, and on apt git and gcc walled on packages nobody needed to move. Now
every one of some sixty resolves, ffmpeg in 0.2 s and gnome, 1,075 packages,
in 6. What it took, in `ndu_solve()`:

- **`possible()` first.** A version that needs something nothing installed
  and no possible version meets, or that is at odds with something installed,
  cannot go in whatever is chosen; taken away until nothing more falls, the
  next release's libc6 is met once and not under every library. A target
  left without a version is a wall known before any search.
- **Back to the choice at fault.** Every constraint and clash records who
  made it, and a dead end returns to the last of those (`blame()`), not to
  the last choice made. What has had no way out is decided early from then on.
- **Providers by version** (`givers()`): bookworm's nginx modules need the
  nginx-abi only bookworm's nginx provides. And Conflicts and Breaks are part
  of the search, where dpkg used to find them in its plan.
- **apt adds to the plan twice**, and both undid it: what is recommended, at
  its newest, which now gives way where it would move something
  (`_simulate_keeping()`); and, from apt 2.6, upgrades of everything
  installed from the same source (`Upgrade-By-Source-Package`), turned off.

`TestNduAgainstBruteForce` holds the search to trying every combination on
600 small graphs; 35,000 were run while it was written. It found three
faults that 790 tests and the real packages had not.

### An index is read line by line (2026-12-11)

Parsed whole, one release's index took 536 MiB of memory, on the backend for
boxes that have 256. `index_stanzas()` keeps the twenty fields anything asks
for: 100 MiB, and 40% less time.

### What one source builds goes in together (2026-12-11)

`emerge -b jq` built jq and then failed: jq needs the libjq1 of the same
version, which only that build has, and only the package named was handed to
apt. `built_together()` adds what it needs of its siblings and those already
installed, which may depend on each other at one version; only the one asked
for is marked manual, and an upgrade builds a source once for all of them.
A finished build's tree under PORTAGE_TMPDIR is removed, as Portage does; a
failed one stays.

### A name is a name (2026-12-11)

apt-get takes a name it does not know for a glob, a regular expression (a dot
is enough) or an instruction. `emerge 'nano*'` was 800 packages, with nothing
asked, and `emerge nano-` removed nano. Both are refused in Portage's words,
for every action but `--search`, and a name with a dot or a plus is looked up
before apt sees it. A virtual name that several packages provide is refused
with their names, on the dpkg backend too, which took the first in its index;
an unknown one is answered with what is spelt like it.

### Room on the disk is checked before a merge (2026-12-11)

Nothing looked, and dpkg finds a full filesystem half way. `check_space()`
runs on both backends: what is still to download, growth by Installed-Size
plus the largest package once over (dpkg keeps the old files until the new
are all unpacked), and for a kernel the sizes of the ones in /boot, each on
the filesystem it lands on. It refuses, and under `--ask` only warns: the
sizes are the packages' own, and ubifs or btrfs with compression needs less.

### What apt removes and installs again stays (2026-12-13)

funklap6's Devuan 3 to 4 upgrade (reported from ~/claude, 2026-12-12):
`emerge -puD @world` listed the same 1680 installs as `apt-get -s
full-upgrade` but 160 removals to apt's 149. apt, breaking a loop in a
release upgrade, prints a `Remv` and later an `Inst` of one package
(LibreOffice there), and its summary does not count that package removed;
`apt_removals()` read every `Remv`. Such a package was listed as
`[uninstall]`, could trip the @selected guard, and was taken out of the
world file after the merge. It is left out now. The machine was off when
this was fixed, so the 11 names were not checked one by one against the
simulation; 160 - 149 = 11 with equal installs is the evidence.

The same report had two more:

- `emerge -u @world` (`apt-get install` of the world set) failed with
  apt's "pkgProblemResolver generated breaks" where `apt-get upgrade`
  planned 1421, and nothing named the packages that break. **They are
  named since 2026-12-17**: apt lists them on stdout, "The following
  packages have unmet dependencies", and emerge quoted stderr alone
  (`apt_refusal()`). apt 3 gives numbered reasons on stderr, and then the
  list is not repeated; on a system already broken it gives none, and the
  list is there. `--depclean` and `-C` quote it too, and name `--resume`.
  Not tried against that machine's own failure, which is past.
- A plan that removes a selected package is refused without `-a`, and
  there was said to be no non-interactive way to accept a plan already
  reviewed with `-p`. **There is, so no flag** (2026-12-17): `-a` reads
  stdin, whatever it is, and `yes | emerge -a ...` answers it. The refusal
  says so now.

### A downgrade apt planned and then refused (2026-12-17)

debrepo pins its packages at 1001, so apt plans to replace a newer installed
version with ours, and `emerge -uD @world` listed it as D and exited 100:
under `-y` apt wants `--allow-downgrades` for what its own simulation
planned (reported from debrepo, 2026-12-15). emerge passed it only for an
atom typed with a version. It goes in now wherever the simulation takes
something down, a build's dependencies included: apt does so by itself only
for a pin above 1000, which is the admin asking for it. The refusal had also
been the only guard: on acemagic-s1, with lists a day old, `-uD @world`
planned 12 downgrades of builds installed by hand. So `downgrade_notice()`
names each one, without `-p` or `-a` too, as removals are.

### Recommends can be left out (2026-12-17)

`emerge -n clang` on -01 planned the removal of two packages through a
*recommended* lib32gcc-s1, and only apt could be told not to. The option is
`--no-install-recommends`, apt-get's own name: Portage has none for it, and a
new word would have to be learnt by people who know this one. Where a plan
for named packages removes something, a second simulation without recommends
says which of the removals that spares.

### A merge waits for another one to finish (2026-12-30)

`emerge -u fmake` upgraded nothing on the ml350 on 2026-12-24 and was
reported as exit 0. The status was the reporting script's: in bash `echo
"$(hostname) $?"` prints hostname's. The merge had started while another
session's apt-get held dpkg's lock, and apt-get, unlike apt(8), gives up at
once (exit 100, which emerge passed on). `lock_wait()` gives every changing
apt-get run apt(8)'s 120 seconds, unless apt.conf sets
`DPkg::Lock::Timeout`, and `stream_apt` says once whom it waits for. `--sync`
does not wait, and neither does the dpkg backend.

### What emerge asks apt, and what it costs (2026-12-30)

Reported from host-test: emerge took 2.6 times apt. Each apt tool opens
apt's whole cache, about 2 s in a container, whose apt keeps none on disk.
Holds are now read from dpkg's status file, sizes and `--tree` share one
`apt-cache show` at the planned versions (sizes had been the newest
version's), and `apt-mark showmanual` is skipped where all that is named is
new. Left: the simulation, that one `show`, and the merge itself.

### A named file is merged again, like a named package (2026-12-30)

`emerge ./x.deb` at the version already installed reinstalls it, where apt
does nothing (reported from snurra, 2026-12-20). Kept: `emerge x` does the
same, as in Portage, and a rebuild under an unchanged version is what a file
is often for. A script that wants apt's answer says `-n` or `-u`. `-n` did
not look inside the file and reinstalled it too; it does now.

### A daemon held apt's output and emerge waited for it (2026-12-15)

Reported from ~/claude (funklapthai and acemagic-s1, Devuan 6, 1.12-002):
`emerge -uD @world` installed all 31 and 69 packages and then never ended.
apt-get was a zombie; emerge was still reading its stdout, because
lisa-trinity's postinst had restarted `lisa` and the daemon inherited the
pipe. `stream_apt` read to EOF before `proc.wait()`, and EOF waits for
every holder of the pipe, not for apt-get. apt-get itself waits only for
dpkg, so plain apt never hung. It ended an hour later, when lisa was
restarted by hand. `capture()` under `uninterrupted()`, which is how the
dpkg back end runs `dpkg --configure`, had the same fault in
`communicate()`.

Now `output_of()` reads the pipes with `poll` and also watches the
process. Once the process has exited, it stops after 2 s with nothing
on the pipe (`EXITED_QUIET`), and after 30 s at the outside
(`EXITED_MOST`). It names the process still holding the pipe, found
through `/proc/*/fd` (as root, everybody's). What a daemon writes
after that goes nowhere; that is the daemon's fault. Stand-ins with no
file descriptor still read to EOF. `TestADaemonKeepsTheOutputOpen` uses
a real `sh` that leaves a `sleep` holding its stdout. With the old code
the main test took 30.0 s, the child's whole life; with this one it
takes about 2 s.
The daemon's side went to ~/src/tde as its own report.

### A program was named as the service whose binary it runs (2026-12-13)

After an upgrade of netcfgd on the ml350 (sysvinit), emerge said the
service netcfgd still ran the old version, twice of twice, though its
postinst had restarted it. The stale process was `ncfg`, netcfgd's client,
which is the same binary under another name and was started from a shell;
under sysvinit a process was mapped to a service by its executable alone.
Now, where the script names a pidfile that can be read, only that pid and
what descends from it is the service; anything else running the binary is a
program, "close and start again". With no readable pidfile it is as before.

### A local .deb worked and nobody could tell (2026-12-12)

beerssh reported that emerge cannot install `./build/deb/*.deb` and used apt;
the inventory session had done exactly that on -03 the same day. Both were
right about what they saw: the path form worked, and `--help` and the man
page's examples did not show it, only a sentence under ATOMS. Both now do.
Checked on the ml350: beerssh's four files plan as apt's, and a file that
depends on an uninstalled package pulls it from the archive, as apt does.

### "No outdated packages" was said from old lists (2026-12-10)

The first comparison with apt on real machines found the plans equal and
the answer wrong: ml350g6-01, dl180g6-01 and dl180g6-03 had lists 2, 16 and
21 days old, two of them reported nothing to do, and after `--sync` each had
78 updates or more. On the third apt was keeping `usbmuxd` back, which would
have cost four removals, and emerge ran the simulation with `-qq`, which
drops that line. `update_notes()` follows every set upgrade now: what is
kept back and whether by a hold, how many updates `-u` without `-D` leaves,
and the age of the lists from one day up. Syncing by itself was rejected:
`-p` writes nothing, and Portage does not either.

### A multiarch system has names with architectures in them (2026-12-10)

apt writes `Remv steam:i386`, `apt-mark` lists `steam:i386`, and every plan
here said `steam`. So the refusal to remove what was selected, written the
same day, never saw a foreign package, on a desktop with dozens selected;
libc6 had two identical rows; and `emerge -C steam:i386` was "not
installed". On the apt backend a package is named as apt names it now:
bare when native, `name:arch` when not (`arch_name()`), and an atom is
resolved to that by `installed_as()`. Which of two installed architectures
something needs is asked of apt, since `installed_state()` is keyed by name
alone. The dpkg backend still knows one architecture, by decision.

A set's members on hold are left out of the request and reported: named on
apt's command line, one with an update made apt refuse the whole of
`emerge -u @world`, after a simulation that had accepted it. The dpkg
backend keeps `dpkg --set-selections` holds the same way, since dpkg itself
upgrades a held package it is handed and says nothing.

### A release can ask not to be used (2026-12-10)

Backports and experimental say `NotAutomatic: yes`, and apt ranks them below
everything else. The dpkg backend took the newest version in any index, so
with backports in the sources it moved a box to backports (openvpn 2.7
where apt chooses 2.6, against the real archive); the apt backend did the
same under `--no-dep-upgrade`, `apt-cache show` listing versions and not
their releases. `--sync` writes the release's rank and names as a first
stanza of its tree file, which older code skips as nameless, and
`pick_candidate()` follows apt: priority before version, what is installed
counting as 100, never a downgrade.

**`/etc/apt/preferences` is read on the dpkg backend too** (2026-12-17,
`AptPins`). Without it our own repository, pinned at 1001, lost to the first
higher version, and what was pinned below zero was installed. The rules were
taken from apt 3.0.3's answers and not from its manual, over random
preference files until `apt-cache policy` and the backend named the same
candidate for each package. What that taught: a downgrade needs 1000, not
more than 1000; a pin that names a package is decided per version, over every
release that has it; the first fitting entry wins; and one that asks for
nothing apt knows (`release x=1`) matches the installed version alone. A
tree file says what a pin can ask for from the next `--sync` on.
A source whose Release file is not verified has none of its claims kept
(`--no-verify` aside), so
only an `origin` or `version` pin reaches it: taken at its word, it could
call itself debrepo and be pinned at 1001.

**Another release is `pkg::release`**, Portage's repository syntax, or apt's
`pkg/release` where the sources name that release, since `cat/pkg` is
otherwise a category. What it needs may come from that release too.

`--sync` drops the index of a source no longer listed; it used to be
installed from for ever.

## A green check is not evidence until you know what it checked

The parity lesson above came from diffing two implementations. This one came
from auditing the *checks*, and it caught more. Every item below reported
success while testing nothing, and none of them looked wrong:

- **A skipped test is as green as a passing one.** CI installed `gpgv` but
  not `gpg`, so the eleven tests covering the dpkg backend's whole trust
  anchor never ran there — written, passing locally, silently absent where
  it mattered. `EMERGE_TESTS_REQUIRE_ALL=1` now turns a missing capability
  into a failure naming it.
- **A test can assert nothing and look fine.** One exercised a function that
  returns early unless run as root. One restored a monkeypatch over itself
  in cleanup, so it verified the patch. Neither was caught by reading them;
  both were caught by breaking the code and noticing the test stayed green.
  **Mutation-test every new test**, and when a mutation survives, work out
  whether it is a gap or an equivalent mutant — several here were genuinely
  equivalent, and saying so is part of the job.
- **A measurement can be of the wrong thing.** Timings of "5.7s" for a suite
  that takes a minute were of runs that had been *killed* — a `pkill -f
  gpg-agent` matched its own command line. Two claims were published from
  that before it was noticed.
- **Documentation verified once decays.** The README's console blocks were
  real captures, checked by hand, and three prose claims around them went
  stale within the session. They are re-rendered and compared by a test now.
- **A check that cannot fail is worse than none**, because the next reader
  trusts it: an unreachable `""` branch in `clean`, and a monotonicity guard
  in `_sync_regions` that could never reject. Both removed.
- **The environment is part of the check.** Running CI in a `debian:trixie`
  container — as *root*, which a workstation is not — found four defects
  that every local run called green, one of them a regression introduced
  earlier the same day. See "Running CI locally"; it is worth the trouble.

The habit that generalises: after something passes, ask what would have had
to be true for it to fail, and go and make that true.

## Gotchas that bit us before (don't repeat)

- dpkg pty progress → garbled output. Always `-o Dpkg::Use-Pty=0` + `stream_lines`.
- Config archive timing: archive AFTER install, only unmodified files; promote
  parked copies on resolve. Getting this wrong silently eats config updates.
- `provides_of` is a callable, not a dict.
- `+deb13u1`/`+bN` suffixes: same upstream, higher version — `same_upstream()`
  must special-case these for the escape-hatch labelling.
- `DEBIAN_FRONTEND=noninteractive` alone (without `--force-conf*`) silently
  keeps old conffiles and hides `.dpkg-dist` files — the whole reason
  dispatch-conf exists. **And the reverse: `--force-conf*` alone is not
  enough either.** Those flags settle conffile questions; they do not stop a
  maintainer script asking something else. The apt backend always passed the
  variable and the dpkg backend never did, which is a hang rather than a
  cosmetic difference — `capture()` takes stdout while leaving stdin
  attached, so a postinst that prompts writes it where nobody can see and
  then waits. Reproduced as root in a container: without the variable, still
  blocked after six seconds; with it, 0.1s and rc=0. Every dpkg call that
  can run a maintainer script — unpack, configure, remove — now passes
  `dpkg_env()`.
- Version comparison must be native `vercmp` (policy 5.6.12), not string compare
  and not thousands of `dpkg --compare-versions` shell-outs.
- `index.has()` is true for a *virtual* package name — it answers "is this name
  satisfiable", not "is there a real package here". Using it to decide provider
  substitution silently breaks every virtual dependency.
- On the apt backend, the solver's plan is advisory: `resolve()` re-simulates
  through `apt-get -s` and *that* is what runs. Any guarantee the solver makes
  has to be re-checked against apt's answer.
- Session detection runs unprivileged most of the time (`emerge -p`). Hardened
  processes hide `/proc/PID/{maps,exe}` from non-root, so anything that reads
  only those will silently see a fraction of the session.
- gpgv reads binary keyrings only, and rejects armoured `.asc` outright
  (`invalid packet (ctb=2d)` — that's the leading `-`). It also fails a file
  whose signatures it cannot *all* check, so keys must be presented together.
- `is_protected` (Essential + `Priority: required`) does **not** cover
  `libc6` — Debian ships it `Priority: optional` now. What stops
  `emerge -C libc6` is apt refusing to break `dpkg`'s Pre-Depends, not us.
- **`/proc/PID/comm` is capped at 15 characters** (`TASK_COMM_LEN - 1`), so a
  session leader whose binary name is longer only ever appears truncated.
  This fails silently in both directions — an entry written out in full never
  matches, and an entry over 15 characters can never match anything — and the
  symptom is not an error but a session that stops being detected, so
  `emerge -u` quietly stops warning that an upgrade may restart the desktop.
  It has already bitten once (`sddm-greeter-qt6`). Tests enforce it now; add
  new entries in their truncated spelling.
- **`/proc/PID/comm` is the *parent's* name between fork and exec.**
  `subprocess.Popen` returns as soon as the fork happens, so a test that
  reads the child's comm immediately can get `python3` instead of the
  binary's name. Measured at 3 in 200 — rare enough to look like an
  unrelated flake and never reproduce on demand. Poll until the value is
  what you expect, not until it is readable.
- **Tests that patch `os`, `shutil` or `subprocess` are patching the module
  objects the script itself imports.** Both test modules carry a
  `tearDownModule` sentinel that fails the run if one of those is left
  replaced, naming it — added after the second such leak, and it found a
  third (`subprocess.call`, patched twice: once with no cleanup at all, once
  with a cleanup that read the attribute back *after* patching and so
  restored the patch over itself). Without a cleanup that restores the
  original — captured *before* the patch, or `addCleanup` restores the patch
  over itself — the damage lands in whatever runs next and nowhere else.
  `make check-unit` and `make check-integration` are separate processes and
  structurally cannot see it: a `shutil.which` stub returning None leaked out
  of the world-seeding tests and made the entire gpgv suite fail, while each
  module passed alone. `make check-isolation` (and a CI step) runs both in
  one interpreter for exactly this.
- **`apt-get dist-upgrade` does take package arguments**, despite its synopsis
  in apt-get(8) showing them only for `install`. Verified:
  `apt-get -s dist-upgrade sl` emits `Inst sl`. This matters because the
  `emerge -uD @world foo` branch appends the atoms to `dist-upgrade`, and the
  synopsis is exactly the sort of thing that gets someone to "fix" that back —
  reintroducing the bug where `foo` was silently dropped.
- **apt and dpkg translate their output, and this program reads it.** Under
  `LANGUAGE=de`, `Installed:` is `Installiert:` and `Setting up x` is
  `Einrichten von x`, so every English pattern here silently stops matching.
  Two things broke and neither errored: `emerge -s` reported
  `Latest version available: ?` for every package, and a merge printed apt's
  raw output instead of Portage's — the one thing the program exists to do.
  Anything whose output is *read* now runs under `parse_env()` (`LC_ALL=C`,
  which beats `LANGUAGE`; checked rather than assumed).

  What was never at risk is worth knowing too, because it is why this is
  three call sites and not thirty: `Inst`/`Remv` from `apt-get -s`, the
  `apt-cache showpkg` headings and RFC822 field names are all emitted
  untranslated, so the resolver, the virtual-provider lookup and the index
  parser were always safe.
- Anything parsing apt's `Inst`/`Remv` lines must stop the package name at
  `:` — `(\S+)` swallows the `:arch` qualifier apt emits on multiarch, and a
  name captured as `tree:amd64` then matches nothing you asked for.
- `run_mergetool`'s two template styles quote **differently on purpose**. The
  `{named}` form is shlex-quoted here; the positional `%s` form is not,
  because dispatch-conf templates quote the placeholders themselves
  (`--output='%s'`). Quoting again nests quotes and splits paths containing
  spaces. There is a test asserting this; don't "fix" it.
- `DpkgBackend._resolve_inner`'s `select()` is **recursive**, one frame per
  dependency level, so it raises `RecursionError` on a chain deeper than
  about 1,000. Measured, not guessed: 900 works, 1,500 does not. Real Debian
  depth is nowhere near that (plasma-desktop's 1,484 packages are breadth),
  so this is a documented bound rather than a bug to fix — `ndu_solve` was
  made iterative because `@world` genuinely is deep, and this is not.
- **Two actions in one run used to mean the second was silently skipped.**
  `main()` dispatches in a fixed order and returns, so which one survived
  depended on the order of the branches rather than on anything visible:
  `emerge -C --depclean foo` ran depclean, dropped the removal, and exited 0
  — a destructive action nobody asked to run on its own, standing in for the
  one they did ask for. Portage answers *"Multiple actions requested"* and
  stops, which is both right and already this program's dialect. Grouped, so
  that `-s`/`-S` and `-b`/`-B` still name one action each rather than
  colliding with themselves.
- An unrecognised **long** option used to match nothing and fall through both
  arms of the final branch, so it was silently discarded. Harmless for a typo
  like `--nonsense`; dangerous for `--no-dep-upgrades`, one letter off, which
  ran an ordinary unprotected install. Short options always rejected unknown
  letters; long ones now do too. Likewise a bare `--with` consumed the next
  token before flag parsing, so `--with -a pkg` silently ate the `-a`.
- Anything beginning with `@` that is not a known set is an error. Letting it
  fall through to the resolver produced "no packages to satisfy @nosuchset",
  which answers a question nobody asked.
- **Errors belong on stderr, and half of them were not.** `eerror` has
  always written there; the `!!!` messages — `eblock` and eleven inline
  `print` calls — went to stdout. That is wrong in the case `--pretend`
  exists for: `emerge -p foo > plan.txt` wrote "Unable to locate package"
  into the plan file and left the terminal showing nothing at all, and it
  fed errors into `emerge -pv @world | head`, which is named below as the
  normal way to read a long list. They all go through `efail()` now, which
  is one place rather than twelve.
- **Python ignores SIGPIPE**, so a closed pipe becomes a `BrokenPipeError`
  at interpreter shutdown — "Exception ignored on flushing sys.stdout" and
  exit status 120. `emerge -pv @world | head` is the normal way to read a
  long list, so `__main__` restores the default handler and it dies quietly
  like any other Unix tool. **Not once the system is being changed**: then
  `outlive_reader()`, called by `need_root()`, ignores it, because quitting
  `emerge -u @world | less` killed emerge with dpkg half way through
  (exit 141, seen installing exim4 through `head`, 2026-12-10).
- **`lintian` flags `uses-dpkg-database-directly`**, and it is right that
  parsing `/var/lib/dpkg/status` is unusual. It is deliberate: the dpkg
  backend exists for boxes with no apt, so libapt is not available to it by
  definition, and the alternative is a `dpkg-query` fork per package on
  every run. `debian/apt-emerge.lintian-overrides` records that, so the
  package lints clean and a *new* tag is visible rather than lost in noise.
- **A search term is a regex, and the two backends mishandled a bad one in
  different directions.** The dpkg backend compiles it itself and raised
  `unterminated character set` as a traceback; the apt backend hands it to
  `apt-cache search`, which prints `E: Regex compilation error`, **exits 0
  anyway**, and was therefore reported as `[ Applications found : 0 ]` — a
  wrong answer rather than a complaint, and the worse of the two, because
  nothing about it looks like a failure. The pattern is validated in
  `main()` now, once, so both give the same message; the apt path also
  surfaces an `E:` on stderr, since POSIX extended regex is not Python's
  dialect and may refuse something Python accepted.
- **Three spellings of "what architecture is this"** had accumulated, and
  they disagreed about every way it can fail rather than about the answer:
  `sync` inherited the ambient locale and had no fallback, `--info`
  guarded on dpkg being present and said `unknown`, and ancestor recovery
  guarded on nothing and said `all`. Differences that exist only because
  of which caller was written when. `native_arch(default)` is the one
  spelling now. The locale half is the part worth keeping in mind: the
  output is a bare architecture string and is not translated, so
  inheriting the locale was safe *by accident*, and an exception to
  "anything whose output is read runs under `parse_env()`" which is safe
  by accident is one the next reader has to re-derive.
- Never fork per search result. `emerge -s '^lib'` matches 29,185 packages;
  one `apt-cache policy` per hit meant the search never finished. Batch it.
  The same mistake reappeared in `archive_settled`, which forked
  `dpkg-query` once per package: **163× slower** than one batched call
  (9.98s vs 0.061s for 200 packages), so a 1,500-package dist-upgrade spent
  over a minute doing nothing else — on the failure path too. On Debian the
  package count is always the scale that matters.
- **apt marks everything named on its command line as manually installed**
  (apt-mark(8): "the package you installed explicitly is marked as manually
  installed"). Since `@selected` *is* `apt-mark showmanual` on this backend,
  every name we pass is a world entry. `--no-dep-upgrade` resolves the whole
  closure itself and passes each package as an explicit `pkg=version` pin, so
  one `emerge --no-dep-upgrade libsdl3-dev` put **32 dependencies** into
  `@world` permanently, where `--depclean` could never reclaim them.
  `AptBackend._apply_marks` now snapshots the manual set before the install
  and puts everything back to auto except the atoms the user typed. Anything
  new that adds names to `self._action` must keep that true.
- **dpkg is not a solver.** It does exactly what it is told, in the order it
  is told, and both sequences the dpkg backend issued were wrong in ways only
  real dpkg reveals — the resolver, the simulation and the merge list were all
  perfectly happy:
  - `--unpack` everything then `--configure -a` once fails on `Pre-Depends`:
    dpkg requires a pre-dependency to be *configured*, not merely unpacked
    ("libb is unpacked, but has never been configured"). `merge()` now
    configures what it needs before unpacking anything with a `Pre-Depends`
    field. One `dpkg -i` with the whole plan does **not** fix this — dpkg
    does not reorder either.
  - `dpkg -r` per package in the order the user typed fails as soon as an
    earlier victim is depended on by a later one. One call naming all of them
    works, because dpkg *does* order removals itself.
- `sources.list(5)` disables a deb822 stanza with `Enabled: no`, and calls it
  the easier alternative to commenting every line out. Ignoring the field
  meant `--sync` fetching from repositories the admin had switched off.
- A mergetool template is user-written configuration, so it can be wrong.
  `mergetool=meld` — no placeholders — made `"meld" % (a, b, c)` a `TypeError`
  that crashed dispatch-conf mid-review, with earlier files already retired
  and no summary of what had been decided. Both substitution styles are now
  guarded.
- The `out` file handed to a mergetool is **seeded with your current version**
  so the tool has something to edit. A tool that exits 0 without writing would
  otherwise have that seed accepted back as a merge result — silently
  "merging" to exactly what you already had and retiring the update.
- **Constructing a backend must not create state, and world seeding has now
  broken that twice.** `pick_backend()` used to run for `emerge -V`, so a
  version query, as root, created `/var/lib/emerge-dpkg` and announced it.
  That was fixed by deferring the seed to the first `_read_world()` — which
  was **worse**, because `merge()` reads the world file *after* dpkg has
  run, so the seed then captured what the merge had just installed and put
  every dependency of the first install into `@world` permanently.

  So seeding sits at construction, where it happens before anything is
  installed, and `emerge -V` avoids it by not constructing a backend at all
  (`backend_name()`). This entry said the opposite for a while; the code's
  own docstring is the record to trust here, and it explains why.

  The third door was `--pretend`, which constructs a backend like anything
  else: `emerge -p bash` on a fresh root box wrote a 92-entry world file, on
  a run that then failed for want of a package tree. A pretend run now seeds
  **in memory** — not skipped, because `@selected` reading empty would make
  `emerge -p @world` preview a smaller set than the run it is previewing.
  All three properties have tests, since each fix here has broken another.
- `int(epoch)` in `vercmp` raised `ValueError` on a malformed version, and
  `vercmp` sits on every code path there is: one odd string in an index took
  down an operation that had nothing to do with it. A non-numeric epoch now
  falls back to treating the whole string as the version.
- `parse_depends` silently dropped a clause whose alternatives it could not
  parse, which makes an unparseable dependency look **satisfied** — the one
  direction a resolver must never fail in. It cannot be fatal (one odd field
  would break every operation), so it warns once per distinct clause.
- `/proc/PID/maps` puts the pathname last precisely because it may contain
  spaces. `line.split()[5]` truncated such a mapping to its first word, so the
  library went unrecognised and its package was never flagged as
  session-critical. Use `split(None, 5)`.
- `os.replace` swaps in a different inode, so a file written fresh keeps
  nothing the original carried outside the stat struct — SELinux labels, ACLs,
  file capabilities. `_write` copies xattrs across; an `/etc` file that comes
  back unlabelled can stop being readable by the one daemon that needs it.
- **A decompressor produces whatever its input asks for.** `gzip.decompress`
  and `lzma.decompress` have no ceiling, and neither does `read()` on a
  socket, so a repository decided how much memory `--sync` used. 61 KB of
  `.xz` expands to 400 MB. Anything read from a mirror goes through
  `fetch(..., limit=)` and `decompress_bounded`.
- **`errors="replace"` on a file you are going to write back is data loss**,
  not error handling. It is spelt like a courtesy and it destroys the byte.
  Anything read to be re-written uses `errors="surrogateescape"` on both
  sides; anything read only to be parsed may keep `replace`, which is why
  `/var/lib/dpkg/status` and the `Packages` indexes still do. And a string
  read that way cannot simply be printed: a lone surrogate raises
  `UnicodeEncodeError` on a strict stdout, so display goes through
  `printable()`.
- `emerge -uD @world foo` dropped `foo`: the `dist-upgrade` branch took the
  set and threw the atoms away. `apt-get dist-upgrade` does take package
  arguments.

---

## The log, and its format

**The whole history was reformatted on 2026-08-06 and force-pushed, so every
sha before that date is dead.** A clone taken earlier shares no commits with
this one and cannot be fast-forwarded; it has to be re-fetched or reset. The
pre-rewrite history survives locally on `backup/pre-reformat`. Nothing
outside the tree referenced a sha, which was checked rather than assumed —
no `Fixes:` or `Link:` trailer exists anywhere in the log.

The format is the kernel's, from the global guidelines rather than from
anything decided here: `subsystem: summary in the imperative`, no trailing
period, 75 columns hard on the subject *and* on every body line, and no
attribution trailers of any kind. `tool/hooks/commit-msg` enforces the two
halves a script can see; the rest is a review item.

The last 41 commits already followed it and kept their subjects. The first
69 predated it and were rewritten; every body in the file was rewrapped from
76–80 columns to 75. **The prefix is one word and it is not free-form** —
pick from what the log already uses rather than inventing a synonym, or the
`git log --grep '^config:'` that makes the log filterable stops working:

> `apt`, `build`, `ci`, `cli`, `config`, `deselect`, `docs`, `dpkg`,
> `feature`, `fix`, `license`, `packaging`, `remove`, `rework`, `search`,
> `session`, `solver`, `sync`, `test`, `tools`, `unmerge`, `world`

Three adjacent pairs were squashed, 110 commits into 107, each of them
documentation that the no-docs-only rule wants riding with its code: the
`--oneshot` verification note into `--oneshot` itself (which also takes a
committed `.project.md.swp` out of the history), the backlog tick into the
commit that earned it, and the README author section into `-V`. The large
`docs: fold the session in` commits were deliberately **not** squashed —
they are the case the rule explicitly exempts, and the log already makes
that judgement in both directions.

**The rewrite carried a proof, because reading a sample of 110 messages is
not verification of the rest.** Trees were taken verbatim from the original
commits, so no file content could change; the rewrapper refuses to write
unless each body's whitespace-normalised token stream and paragraph count
come out identical; and a separate pass compared 858 properties — every
tree, author, author date, committer and committer date against its
original, the final tree and an empty `git diff` against the backup, every
tree present in the old history, every subject and body line inside 75
columns, and every message through the commit-msg hook. Both tools were
mutation-checked, and the first attempt at that was itself vacuous: the
mutants were run from the wrong directory, so they failed on `git log`
rather than on the mutation, and "the check fired" would have been a lie.

**One find, and it is about mechanical rewrites of prose.** The Packaging
section said *"the variable was `BUILD_DIR` until 2026-08-05; `BUILD_DIR` is
the canonical spelling"*. That sentence was written by the rename commit
itself, whose whole job was to record that the old name was `OBJDIR` — and
the sweep that renamed the variable renamed the one word the sentence
existed to preserve. A rename over prose has no AST to check itself against,
so the place most likely to be damaged is the place that documents the old
name.

## Commit history shape (recent, most-relevant last)

emerge core (apt wrapper) → dpkg-only backend → unified single file w/ backend
select → `@world`/sets + source builds → streaming fix → dispatch-conf 3-way
merge → dispatch-conf archive-timing fix → `--no-dep-upgrade` (target-only) →
corrected to whole-closure w/ installed-pins → shared `ndu_solve` for both
backends + `_AptIndex` → `_dep_ok`/provides_of callable fix → same-upstream
escape hatch (`--with` + interactive + session flag) → world-file atomic write
→ live session-critical detection applied to all `-a/-p` merges.

First pass on a real Debian 13 box: session detection reads binaries and
survives hardened processes → unit test suite (differential against dpkg and
diff3) → three `--no-dep-upgrade` fixes found by running the real libsdl3-dev
case → gpgv Release verification on the dpkg backend.

Then, mostly driven by auditing rather than by a feature list — the recurring
theme being that the **apt backend** lagged the dpkg one on everything the
two share:

- **`--no-dep-upgrade` usability**: the `-a` escape hatch loops until it
  resolves instead of retrying once; a same-upstream bump reads as
  `(session rebuild)` rather than a restart warning; `ndu_solve` gained real
  backtracking, then an on-demand exhaustive pass (`ndu_search`,
  `--backtrack`).
- **Honesty about destructive actions**: `emerge -C` showed one package while
  apt would have removed 868; failures were filtered out of the output so
  "see output above" pointed at nothing; config writes were not durable;
  `.deb`s with no index checksum installed silently.
- **Parity sweep**: archiving on failure, `--oneshot` (which needed hard
  rule 3 relaxed), search that forked per result and never finished on
  `^lib`.
- **Arg parsing**: unknown long options were silently discarded — including
  a mistyped `--no-dep-upgrades`.
- **Coverage**: end-to-end tests against throwaway dpkg *and* apt roots, the
  dispatch-conf interactive loop, and the archiving half of config merging.
- **Repository**: README, GPL-3.0-or-later, `-V`, and CI — whose first run
  failed three times, all of them test defects invisible on the dev machine.

Then a review pass and everything it pulled behind it. The recurring theme
this time was different, and it is the one worth carrying forward: **a green
check is not evidence until you know what it checked.**

- **Thirteen defects from reading the whole script**, the worst three
  reproduced against real dpkg and real apt rather than argued about: dpkg
  refuses to unpack a package whose `Pre-Depends` is only unpacked; `dpkg -r`
  one at a time dies on a dependency; and `--no-dep-upgrade` named the whole
  closure to apt, which marks every one of them manual, so 32 dependencies
  entered `@world` for good.
- **Packaging**: `make deb`, `debian/`, `emerge.1`, and a CI job that
  installs the package and runs it — because a `.deb` full of wrong paths
  builds perfectly.
- **The premises under the features nobody had tested.** dispatch-conf rests
  on dpkg parking an edited conffile as `.dpkg-dist`; that is now proven
  before the round trip is. `-b`/`-B` had never executed once. Signature
  verification had only ever run with `gpgv` stubbed.
- **Differential and property testing** where a reimplementation exists:
  `vercmp` fuzzed against dpkg, `merge3` against its four rules, the solver
  against brute force on graphs small enough to enumerate. The last of these
  matters because a false wall is a bug this project has already shipped.
- **Checks that were not checking.** The gpg suite skipped in CI for want of
  `gpg` while reporting OK; `make check-unit` and `check-integration` are
  separate processes and structurally cannot see a leak between modules; a
  test failed once in twenty runs because `Popen` returns before `exec` and
  `/proc/PID/comm` still held the parent's name.
- **CI run for real in a container**, which runs as root as the workstation
  does not. It found four things every local run called green — including a
  regression introduced earlier in the same session.
- **Two investigations that ended in "no change".** `merge3` is not
  `diff3 -m` equivalent and should not try to be: three quarters of the
  difference is diff3 producing the worse answer. Replacing difflib with a
  minimal Myers diff changed nothing in 12,000 merges. Both are written down
  so nobody spends the day again.

Then a long session with no feature list at all, working outward from
whatever the last piece had exposed. The shape of it is worth keeping
because the same shape will happen again.

**Data loss in `/etc`, twice, on the one path that edits it.** A conffile is
bytes and not necessarily UTF-8 ones: `errors="replace"` on the way in and
an encode on the way out rewrote any byte that did not decode, and made two
different files compare equal so a genuine update was discarded as
already-applied. Then `_write` was found replacing a *symlinked* conffile
with a regular file, sending the merge to the link's name and leaving the
admin's real file stale. Both silent, both on the path whose own docstring
worries about writing a bad `sshd_config`.

**Things a repository or a locale can do to you.** `--sync` unpacked an
index before checking its hash and with no ceiling, so 61 KB of `.xz` could
ask for 400 MB — of the backend written for boxes that do not have it. It
wrote that index straight over the old one, so an interrupted sync left a
*truncated* `Packages` that parses perfectly with a third of the archive in
it. And every English pattern in the file stops matching under
`LANGUAGE=de`, which cost `emerge -s` its versions and a merge its
Portage-style output.

**Backend parity again, and again the backend that implements it itself.**
`emerge -C` promised `-a` would override a wall that dpkg will not let you
past; the dpkg backend ran maintainer scripts without
`DEBIAN_FRONTEND=noninteractive`, so a package that asks a debconf question
hangs with the prompt written where nobody can see it. Diffing the two
classes' shared methods by counting their guards found both in minutes,
which is worth remembering as a technique.

**Promises the CLI was not keeping.** `-p` created a 92-entry world file;
two actions in one command ran whichever the dispatch order reached first
and dropped the other; Portage's own atom spellings fell through to apt and
came back in apt's words; `--deselect` announced work before checking it
could do it. None of these failed loudly, and all of them were found by
asking what the program promises rather than by reading it.

**And the recurring lesson, which is about the tests rather than the code.**
Four separate times a check of mine passed for the wrong reason: a fixture
truncated at 120 bytes when the file was 88, a wall test with one mover
where the assertion needed two, an exit-code survey reading `$?` after a
pipe, and an archive test using `chmod 000` — invisible as an ordinary user,
readable as root, so it passed here and failed in the container. Mutation
testing caught every one; reading them caught none. The container job earned
its place again, and the habit that generalises is the one already written
above: after something passes, work out what would have had to be true for
it to fail, and go and make that true.

The rest of that session turned the same question on the suite itself, and
the useful finding is about **instruments**.

**Counting occurrences is not coverage.** A grep survey of which options the
tests exercise was wrong in both directions: it called `--buildpkg` and
`--no-verify` untested, because their tests pass options through a helper's
defaults rather than a literal dict, and it read `fetchonly`'s twenty-one
mentions as coverage when every one of them was `False`. Mutation answered
correctly both times. Two sweeps followed, each finding a class of thing
nothing protected:

- **Flag wiring.** Replacing every read of an option in `main()` with
  `False` left `-v`, `-u`, `-D`, `--no-dep-upgrade` and `--no-verify`
  unnoticed. Their behaviour is tested hard; the line that carries the flag
  to it was not, which is the shape of two bugs already shipped here.
- **The root guards.** All ten `need_root()` calls could be deleted with the
  suite still green — structurally so, because the integration harness has
  to stub `need_root` out to run unprivileged at all. Asserting
  `SystemExit(1)` was not enough either: without the guard, `merge` and
  `unmerge` still exit 1, from dpkg failing several steps later. Exit status
  cannot tell refusing from failing, so the test forbids subprocesses.

**Two backends, two different wrong answers** recurred as a theme. A bad
search regex was a traceback on dpkg and `[ Applications found : 0 ]` on
apt; `emerge -C` promised an override dpkg will not give; maintainer scripts
ran interactively on one backend and not the other. Diffing the two classes
method by method — counting guards and messages — finds these in minutes.

**The documentation was audited the same way and was stale in the same
places:** the man page still promised the cascade `-C` shows, `-V` described
one version where it now prints two, and the one-action rule was enforced in
code and written down nowhere. Rendering the page found a `.PP` that should
have been `.IP` — invisible in the source, obvious in `man`.

Finally the series was checked to be **bisectable**: every commit in the
range compiles and passes the unit suite on its own, so a future bisect
through it will not lie.

Then a session with no feature list either, which began by rewriting the
log and ended by settling everything that was waiting on a decision.
**Development is paused as of 2026-08-07**, not finished: what remains is
in the backlog above, and none of it is blocked on understanding.

**The log became the artifact.** All 110 commits were rewritten to the
kernel format — see "The log, and its format" — and the interesting part
is that a bulk rewrite of *prose* needs the same discipline as a bulk
rewrite of code and has a weaker proof available. Trees were taken verbatim
so no content could change; the rewrapper refused to write unless each
body's token stream and paragraph count survived; 858 properties were
compared afterwards. It also found a sentence that a mechanical rename had
eaten — the one recording what the old variable name *was*.

**A bug that existed only for a person.** `USE_COLOR` is
`sys.stdout.isatty()` read once at import, and every automated way of
running the suite pipes stdout: CI, `make`, an editor, `dh_auto_test`. So a
test asserting on output passed in every one of them and failed for
whoever typed the command in a terminal, taking `make deb` down with it.
Six places turned colour off by hand and the sixth forgot. That is the
familiar shape — one property, several writers — arriving through a door
nothing was watching, because **the condition it needed was the one no
automated check can create**. `make check-tty` and a CI step exist now for
exactly that reason.

**And the lesson underneath it is about method, not code.** Asked three
times whether `make deb` was broken, this session answered "green here" —
six times, in six conditions, every one of them piped. The evidence was
real and the conclusion was wrong, because the whole family of checks
shared a blind spot with the bug. Worse, four of this session's own checks
were vacuous when first run: a pty test that piped inside `script`, a
mutation run started from the wrong directory, a colour comparison against
a line that carries no colour, and an exit status read after a pipe. Every
one *looked* like evidence. **When a check and the thing it checks share an
assumption, agreement between them means nothing** — and the way to find
that out is to make the check fail on purpose before believing it.

The rest was closing gaps rather than finding them:

- **Colour is configurable now**, `NO_COLOR` and Portage's `NOCOLOR`, which
  disagree about the string `0` and cannot be implemented in terms of each
  other.
- **The world file is locked** for its read-modify-write, and the seed
  turned out to be the one world write that was never atomic.
- **The documentation caught up**: the README points at the manual and says
  outright that the single-file install carries none; `code-style.md`
  regained a naming rule it had lost, and the Debian-packaging exception it
  had kept locally went up into the shared source — corrected, because
  measuring it showed deb822 *accepts* a tab and the reason had been wrong
  — and then out to all six sibling projects.
- **Three questions that were waiting on the owner are settled**, all three
  in favour of what the code already did, with the rejected options written
  down beside them.

Verified before stopping: 3.9, 3.11 and 3.13; the C locale; ResourceWarning
as an error; a `debian:trixie` container as root with
`EMERGE_TESTS_REQUIRE_ALL=1`; the package job through install, `argv[0]`
dispatch, man pages and lintian; and the suite under a pty. The skip counts
are the five documented ones plus the opt-in marker, so nothing new went
dark on the old interpreters.

## Directives this tree never received, and where it already complies

apt-emerge has had no session reachable for messaging, so three
workspace-wide instructions were relayed to every other project and not
to this one. Recorded 2026-08-31 by the guidelines tree at the copyright
holder's request. None requires work here; two are already satisfied.

- **Push as often as possible, and do not ask whether to push** (holder,
  2026-08-28). The only exception is a predicted rewrite -- work you
  expect to rebase, amend, squash or reorder. In `build-and-commit.md`.
- **Name the copyright holder in `--version`, the About window where one
  exists, and the README** (holder, 2026-08-29). Explicitly not every
  file. **apt-emerge already does this and is the workspace's reference
  implementation**, verified by running it rather than reading it:

      $ emerge --version
      Portage 3.0.66-deb (python 3.13.5, apt backend)
      emerge for Debian 1.0 -- Copyright (C) 2026 Nabeel Sowan <nabeel@vibes.se>
      Licence GPL-3.0-or-later: GNU GPL version 3 or later. ...

  Its shape is cited in `harmonization.md` as the caution worth copying:
  the first line keeps the format anything might parse, and the
  attribution goes on a line of its own, because a version string with a
  stable consumer is an interface.
- **CI access via `gh` works** from any tree. apt-emerge is PUBLIC, so
  Actions are free and unmetered here and **its jobs genuinely run** --
  unlike the six private repositories whose every run is blocked on an
  account billing state with zero steps executed. The red below is
  therefore earned, and is one of only two real CI failures in the
  workspace.

## Closed: CI installs the built package and fails, unobserved for days

**Closed: fixed by `58d130d` (2026-09-01), "ci: the package job installs
from build/deb, where make deb puts it".** The job looked for the
package where `make deb` no longer wrote it. Every run from that commit
on is green, the package job with its install, dispatch, man page and
lintian steps included (re-read with `gh run list`, 2026-11-27). The
report as it was found:

**`gh` CI access works from this tree now**, and the first thing it
shows is a real failure. Recorded here rather than sent, because no
session for this project was reachable when it was found.

`gh auth status` is authenticated as `funklord` with `repo` scope;
`gh run list` and `gh run view --job <id>` both work. Run
`33099154091` (2026-08-27, "tools: take the gate fix for a brace
closing inside a braceless body"):

    ✓ style gate      8s
    ✓ python 3.13    53s
    ✓ python 3.9     1m6s
    ✓ stdlib-only     5s
    X debian package 41s

and inside that job the package **builds** and then fails to install:

    ✓ Install the build tooling
    ✓ Build the package
    X Install it, resolving dependencies as a user would
    - The installed emerge runs
    - argv[0] dispatch works through the packaged symlinks
    - The man pages are installed and render
    - Lintian, on the binary package
    - Lintian, on the source package
    - Removing it leaves nothing behind

**Six further steps are gated by it and have not run**, two of them the
lintian checks -- so nothing has linted the built package for at least
five days, and the argv[0] dispatch through the packaged symlinks is
unverified over the same window.

**This is a real failure and not the workspace-wide billing block.**
Six private repositories currently show every run as `failure` with
zero steps executed, annotated "the job was not started because recent
account payments have failed"; private repos meter Actions minutes and
public ones do not. apt-emerge is PUBLIC, so its jobs genuinely run and
this red is earned.

**fmake fails in the same shape** -- `install it the way the README
says to`, after build and lint pass -- which is either a shared cause
or a coincidence, and cheap to distinguish. Both are the only two
projects here whose CI executes at all.

Logs could not be retrieved: `gh run view --log-failed` and
`--job <id> --log` both return empty for runs this old, so the step
names above are the whole of what was recovered. A fresh run will have
logs.

## Closed: the integration suite fails 6 of 48 under apt 3

**Closed: fixed by `d4000de` (2026-09-02).** The host's
`/etc/apt/apt.conf.d` was the one apt directory the suite had not
redirected; `apt_isolation_config` now points `Dir::Etc::parts` at
scratch from `APT_CONFIG`, so etckeeper's and needrestart's hooks are
never loaded. `_rootless_apt_works` now builds, scans and installs a
package into a scratch root, as item 1 below asks, and a host whose
own package state apt cannot satisfy is a skip. The suite has passed
48 of 48 since, most recently in a debian:trixie container on
2026-11-27. Why the failing test showed none of apt's output (the
paragraph below opening *One thing remains genuinely unexplained*) was
answered the same day: every end-to-end class replaced emerge's `print`
with a no-op, and `stream_apt`'s failure lines, its buffered apt
output and `efail` are all prints. They are now kept and appended to a
failing test's report (`Narrated` in `test_integration.py`); a
`DPkg::Pre-Invoke` hook that fails, added to the apt test's scratch
`apt.conf.d`, reproduced the bare `SystemExit: 100` with the old file
and shows apt's `E: Problem executing scripts` line with the new. The
investigation as it was recorded:

**Mechanism found 2026-08-31: the skip guard tests for binaries, not for
the capability it names.** Written by the guidelines tree, which has no
session of its own here; the copyright holder asked for it.

`_rootless_apt_works()` decides whether `AptBackendEndToEnd` runs. Its
docstring says *"apt can be pointed entirely at scratch directories, and
told to hand dpkg a --root, so a whole install runs unprivileged"*. Its
body is:

    if not (HAVE_DPKG_ROOT and shutil.which("apt-get")
            and shutil.which("dpkg-scanpackages")):
        return False
    return True

Three programs being installed. **It never attempts a rootless apt
operation**, so it cannot fail when one is impossible -- which is why
these tests error rather than skipping. `SourceBuildEndToEnd` is guarded
the same way by `HAVE_SOURCE_BUILD`.

That the exit code is apt's own **100** is consistent: running
`apt-get -y -d install ...` as uid 1000 on this machine returns 100
immediately, and the failing test now completes in **0.35 s** where this
entry recorded five seconds when first measured -- it is failing earlier
than it used to, before apt does any work.

**Settled the same day: rootless apt works here, so the guard must not
be made to skip.** Driving `apt-get update` with the test's own option
set -- `Debug::NoLocking=1`, `APT::Sandbox::User=root`,
`DPkg::Options::=--root=...`, `--force-not-root`, every `Dir::*`
redirected -- **returns 0** as uid 1000. An earlier probe here returned
100 and was recorded as inconclusive; it was, and it was wrong, because
it used a hand-made option set rather than this suite's.

So of the two readings, the environmental one is dead. **The capability
is present and the six errors are a real defect** in how the backend
invokes apt or in the fixture, still undiagnosed. Making the guard skip
would hide it.

**Root cause found 2026-08-31, and it is environmental rather than a
defect in this program.** apt returns 100 because a `DPkg::Pre-Invoke`
hook fails, not because anything about the merge is wrong:

    /etc/etckeeper/pre-install.d/10packagelist: 4: cannot create
      /var/cache/etckeeper/packagelist.pre-install: Permission denied
    E: Problem executing scripts DPkg::Pre-Invoke
      'if [ -x /usr/bin/etckeeper ]; then etckeeper pre-install; fi'
    E: Sub-process returned an error code

`/etc/apt/apt.conf.d/05etckeeper` registers that hook on this machine.
It writes to `/var/cache/etckeeper/`, which uid 1000 cannot, so **every
apt install fails regardless of how carefully the scratch root is
arranged.** `needrestart` registers a `DPkg::Post-Invoke` alongside it.

That explains the whole shape: all six failures are installs; the
failure is immediate, before any unpacking; and it began when etckeeper
arrived on the machine rather than when anything here changed.

**It also corrects the conclusion recorded above.** That entry said
rootless apt "works here", on the strength of `apt-get update` returning
0. **Update runs no `DPkg` hooks.** The probe passed because it exercised
the one apt operation the fault cannot reach -- which is the same error
as the guard it was written to judge, one level up. So the requirement
for `_rootless_apt_works()` is sharper than "attempt the operation": it
must attempt an **install** into a scratch root, because an update
proves nothing about installs on a machine with pre-invoke hooks.

**A remedy was looked for and not found**, which is the honest state.
None of these suppress the hook: `-o Dir::Etc::parts=/dev/null` (apt has
already read `apt.conf.d` before `-o` is parsed), `APT_CONFIG=/dev/null`,
an `APT_CONFIG` file containing `#clear DPkg::Pre-Invoke;`, and empty
`-o DPkg::Pre-Invoke::=` entries. Suppressing an `apt.conf.d` hook from
the command line may simply not be possible, in which case the fix is
elsewhere -- skipping when invoke hooks are configured, running the
suite in a container, or driving dpkg directly for these cases. That is
a design choice for whoever owns this.

**One thing remains genuinely unexplained.** `emerge` merges apt's
stderr into stdout (`stderr=subprocess.STDOUT` at the `Popen` around
line 2826) and `stream_apt` dumps its buffer when a run fails, yet the
test reports `SystemExit: 100` with **no apt output at all** and the
test file redirects nothing. The message above was recovered only by
preserving the fixture and re-running the command by hand. Whatever
discards it is worth finding, because it is the reason this sat
unexplained for four days.

**Two separate pieces of work follow, and they are not the same one.**

1. **The guard is defective independently of the failure.** It cannot
   detect the condition it gates, so it will not skip on a machine that
   genuinely lacks the capability. The fix has a model in this file:
   `_rootless_dpkg_works()` builds a `.deb` and installs it into a
   scratch root -- it attempts the operation. `_rootless_apt_works()`
   should do the same. **Note that this changes nothing today**, since a
   real probe would pass here; it is worth doing so the suite tells the
   truth elsewhere, not to fix the six.
2. **The six errors need their cause found**, and the next step is
   getting apt's own message. The test currently surfaces none: it fails
   in 0.35 s with `SystemExit: 100` and no apt diagnostic reaches the
   report, so whatever apt said is being discarded. Recovering that
   output is the cheapest next move and probably decides it.


Measured 2026-08-27, on a quiet tree with no product commit for weeks.
`make check`: the unit suite passes (598 tests, 5 skips), the integration
suite errors 6 of 48, and one error reproduces alone in five seconds --
`test_apt_backend_end_to_end` -- so it is not the machine's load. When
first measured, all six died at the same place: `be.merge(...)` reaching
`sys.exit(rc)` at `emerge:2865` with rc **100** while merging `emtest-app`
from the suite's `file://` repository. Re-measured 2026-08-27 the
signature has split, same six names: the two `AptBackendEndToEnd` errors
still die at `merge`/rc 100, but the four `SourceBuildEndToEnd` errors now
die earlier, at `emerge:3037` -- `apt-get build-dep` failing into
`sys.exit(1)` -- before any merge runs. apt is unchanged (3.0.3devuan1),
so both shapes stay consistent with the apt-3 diagnosis, but the original
"all six at merge:2865" was an over-generalization from the two that were
read closely; the stderr-swallowing note applies to the build-dep path
too.

The suspect is the environment rather than the code: apt on this machine
is now **3.0.3devuan1**, a major-version jump, and the harness was built
against apt 2.x behaviours -- it already carries `[trusted=yes]` and the
0700-mkdtemp workaround for `_apt`'s traversal, both of which were the
apt-2-era hardenings. What rc 100 means here needs apt's stderr, which
the harness swallows; surfacing that is the first step, and asserting on
it afterwards would keep the next apt transition from reading as six
opaque errors.

Recorded rather than fixed because the merge path is this project's
core and the fix belongs to a session working here, not to a survey
passing through.

## Closed: the style-gate tests did not run after the tooling directory was renamed

**Closed: fixed by `8bacf58` (2026-11-26).** `TestStyleGate.GATE` names
`tool/style_gate.py`, and the five tests run rather than skip. The
report as it arrived, kept for the shape it names:

Reported from claude-guidelines 2026-09-03, from a sweep of all seventeen
trees for gates that report success having checked nothing. Recorded, not
fixed; it is a one-word change and it is this project's to make.

`test_emerge.py:4027` reads

    GATE = os.path.join(HERE, "tools", "style_gate.py")

and this tree has `tool/`, not `tools/`. So `:4036` finds no file and
`:4037` skips, and five tests have been skipping ever since:

    $ python3 -m unittest -v test_emerge.TestStyleGate
    Ran 5 tests in 0.001s
    OK (skipped=5)

They are `test_the_gate_looks_at_the_file_that_ships`,
`test_a_config_it_cannot_open_is_refused_not_ignored`,
`test_a_config_that_is_not_valid_toml_is_refused`,
`test_a_wrong_typed_value_is_refused_rather_than_half_applied` and
`test_the_local_copy_is_verbatim_apart_from_its_provenance_header` -- the
last being the only thing in this tree that would notice a locally edited
copy of a file that is meant to be byte-identical across sixteen projects,
and the first being this tree's collapse detector for the gate.

**The history is the part worth keeping.** `b246953` (2026-08-25, *"build:
singular tooling directory -- tool/"*) did touch `test_emerge.py`. It
changed exactly one line:

    -		self.skipTest("tools/style_gate.py is not present in this tree")
    +		self.skipTest("tool/style_gate.py is not present in this tree")

It corrected the sentence *describing* the check and left the constant
*performing* it pointing at the old path. The skip message is now true
about a file that does exist, which is exactly what makes the skip
unreadable as a fault: a reader who sees it has been told a sentence that
checks out. Twenty-seven commits have landed since, every one of them with
`make check` green, because `check-unit` reports `OK (skipped=5)` and five
skips in a 598-test run look like the Debian-tool skips this suite legitimately has.

The general shape, which is the reason it is written down here rather than
just fixed: **a rename that updates the message and not the constant leaves
a check that cannot fail and a reason that cannot be doubted.** Grepping
for the old string finds the message and stops.

## Two more messages that name a cause the code never tested

**Both fixed 2026-11-27.** `version-check` now reads line 1 with `sed`,
as situ's `814eb47` does, fails when it names no version, and uses
`dpkg-parsechangelog` only as a cross-check that must agree; checked
against a garbage changelog (fails), a mismatched version (fails), no
dpkg-dev on PATH (passes, "read line 1") and no `debian/` (passes,
"no debian/changelog"). The census and the skip reason now name
build-essential beside dpkg-dev. The report as it arrived:

Reported from claude-guidelines 2026-09-03, from a second sweep of all
seventeen trees. Recorded, not fixed. Separate from the `tools/` typo
above, which is still the sharper one.

**`Makefile:161,167-169` — "no dpkg-parsechangelog" for a changelog it
could not parse.**

    changelog=$$(dpkg-parsechangelog -SVersion 2>/dev/null); \
    ...
    if [ -z "$$changelog" ]; then \
        echo "version-check: $$file, script in step "; \
        echo "               (changelog skipped, no dpkg-parsechangelog)"; \

It tests empty output, not availability. Demonstrated with
`/usr/bin/dpkg-parsechangelog` present and an unparsable
`debian/changelog` -- exit 255, empty stdout, stderr swallowed -- and
again with no `debian/` at all: both print the same two lines and exit 0.
`version-check` is a prerequisite of `check` (`Makefile:83`), so the
VERSION/changelog comparison silently stops running under a message
blaming a tool that is installed.

`project.md:1574` currently restates the wrong story -- "the script/file
half needs no `dpkg-parsechangelog`, so it still runs where the changelog
check skips" -- which is true of the halves and hides that the changelog
half skipped for a reason it did not name.

**This is the fourth tree with this recipe.** hydra, beerssh and
fuzzypickles have it too; situ hit it and fixed it on 2026-08-07
(`814eb47`, "stop version-check reporting success over nothing") and the
fix was never spread. situ reads changelog line 1 with `sed`, uses
`dpkg-parsechangelog` only as a cross-check, and prints "in step (no
dpkg-dev; read line 1)" -- a message that says what it actually did.
hydra has since adopted that shape.

**`test_integration.py:2301` — the capability census names the wrong
package.**

`("source-build tooling (dpkg-dev)", HAVE_SOURCE_BUILD)`.
`_source_build_works()` at `:1421-1436` checks four dpkg-dev binaries and
**then** `dpkg-query -W build-essential`; its own comment records that
build-essential-absent is the case actually hit, in a debian:trixie
container, and CI installs it as a separate package
(`tests.yml:69`). Under `EMERGE_TESTS_REQUIRE_ALL=1` the failure names
dpkg-dev, which is installed.

Confirmed sound while looking, and worth recording because it was
rewritten this week for exactly this reason: every `HAVE_*` probe in
`test_integration.py` now exercises the capability it names --
`_rootless_dpkg_works` really unpacks, and `_rootless_apt_works` was
rebuilt *because* a PATH check answered a different question.

## Signal: this document's own claims of missing coverage, 2026-09-03

Raised from `claude-guidelines` while sweeping the seventeen trees for
missing tests. **The sweep does not find missing tests.** It finds
claims that have outlived their subject: four trees that read their
lists produced seven of those and no gaps -- qtty four, bbq-predictor
two, anti-avx one, situ none.

**The cost is measured rather than assumed.** A claim that outlives its
gap sends the next reader at work already done. bbq-predictor's
document said twice that its window layer could not be tested; the
suite that tests it landed in the very next commit, nine minutes later,
from the same session, and the sentence stood for a week. Two of qtty's
four were "never exercised at all" about things a suite named eight and
sixteen times.

**The cheapest first pass is not reading the claim.** anti-avx's one
stale claim named a dial's value, and the code comment at that constant
had recorded the disproof all along: when a document and the source
disagree, check the source first, and prefer claims that name something
countable over claims that name a limit.

**One candidate here**, after filtering to present-tense claims -- these
documents are logs, so a past-tense "no test" is usually the setup
sentence of a fix:

    1767  **A guard that everything else has to stub out is a guard nothing tests.**

That reads as a principle rather than a declaration, so the expected
answer is that there is nothing to do. It is recorded so the next sweep
does not spend the same twenty minutes reaching it.

The nine raw matches before filtering were all past-tense accounts of
gaps this document closed -- the `--fetchonly` coverage, the
`_apt_downloaded_deb` case, and the CI runs that had never happened
there once. That is the log genre working as intended.
