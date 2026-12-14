#!/usr/bin/env bash
# Sealed-rule gate test: Cortex Ctrl+Enter may descend into a .kapp's
# contents ONLY for an installed copy; an uninstalled .kapp must route to
# install/open behavior (openKapp) and must not descend.
#   bash tests/test_kapp_contents_gate.sh
set -uo pipefail
DIR="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$DIR/cortex_wl.k"
fail=0
check() { # check <label> <want:0=present,1=absent> <pattern>
    if grep -qE "$3" "$SRC"; then got=0; else got=1; fi
    if [ "$got" -ne "$2" ]; then echo "FAIL: $1"; fail=1; else echo "PASS: $1"; fi
}

# 1. Installed-root predicate exists with exactly the kapp.k roots.
check "isInstalledKapp defined" 0 'func isInstalledKapp\(path\)'
check "system root /kapsules/" 0 'startsWith\(path, "/kapsules/"\)'
check "user root ~/Kapsules/" 0 'startsWith\(path, home \+ "/Kapsules/"\)'
check "legacy root ~/.kapsules/" 0 'startsWith\(path, home \+ "/\.kapsules/"\)'

# 2. Ctrl+Enter handler: descend only inside the installed branch; the
#    uninstalled branch routes to openKapp and never assigns cwd.
HANDLER="$(sed -n '/Ctrl+Enter: show bundle contents/,/^                        }$/p' "$SRC" | head -25)"
if printf '%s' "$HANDLER" | grep -q 'isInstalledKapp(joinDir(cwd, bn)) == 1'; then
    echo "PASS: Ctrl+Enter gates on isInstalledKapp"
else
    echo "FAIL: Ctrl+Enter does not gate on isInstalledKapp"; fail=1
fi
INSTALLED_BRANCH="$(printf '%s' "$HANDLER" | sed -n '/isInstalledKapp(joinDir(cwd, bn)) == 1/,/} else {/p')"
if printf '%s' "$INSTALLED_BRANCH" | grep -q 'cwd = joinDir(cwd, bn)'; then
    echo "PASS: installed branch descends (cwd assignment inside gate)"
else
    echo "FAIL: installed branch does not descend"; fail=1
fi
UNINSTALLED_BRANCH="$(printf '%s' "$HANDLER" | sed -n '/} else {/,/^                            }$/p')"
if printf '%s' "$UNINSTALLED_BRANCH" | grep -q 'openKapp(joinDir(cwd, bn))'; then
    echo "PASS: uninstalled branch routes to openKapp (install/open)"
else
    echo "FAIL: uninstalled branch does not route to openKapp"; fail=1
fi
if printf '%s' "$UNINSTALLED_BRANCH" | grep -q 'cwd ='; then
    echo "FAIL: uninstalled branch assigns cwd (descends into contents)"; fail=1
else
    echo "PASS: uninstalled branch never assigns cwd (no descend)"
fi

# 3. Path-rule fixtures mirroring the predicate semantics.
is_installed() { # $1=path $2=home
    case "$1" in
        /kapsules/*) return 0 ;;
        "$2"/Kapsules/*) return 0 ;;
        "$2"/.kapsules/*) return 0 ;;
    esac
    return 1
}
H="/home/tester"
t() { # t <expect:installed|uninstalled> <path>
    if is_installed "$2" "$H"; then got=installed; else got=uninstalled; fi
    if [ "$got" = "$1" ]; then echo "PASS: $2 -> $1"; else echo "FAIL: $2 -> $got (want $1)"; fail=1; fi
}
t installed   "/kapsules/SocamDemo.kapp"
t installed   "$H/Kapsules/Foo.kapp"
t installed   "$H/.kapsules/Legacy.kapp"
t uninstalled "$H/Downloads/Foo.kapp"
t uninstalled "$H/Desktop/Foo.kapp"
t uninstalled "/kapsules"
t uninstalled "$H/Kapsules-backup/Foo.kapp"
t uninstalled "relative/Foo.kapp"

# 4. Sealed-rule action gates: duplicate/compress/extract/paste refuse
#    .kapp selections (extract also refuses .kip installers), so bundle
#    contents cannot be copied or archived out of the inspection path.
gate_line() { # gate_line <label> <keycode-pattern> <required-substring>
    local line
    line="$(grep -E "$2" "$SRC" | head -1)"
    if printf '%s' "$line" | grep -qF "$3"; then
        echo "PASS: $1 gated on isKapp"
    else
        echo "FAIL: $1 not gated ($3 missing in: $line)"; fail=1
    fi
}
gate_line "Ctrl+Shift+R duplicate" 'kc == 27 && ctrlDown == 1 && shiftDown == 1' 'isKapp(joinDir(cwd, entName(ent, sel))) == 0'
gate_line "Ctrl+Shift+Z compress" 'kc == 52 && ctrlDown == 1 && shiftDown == 1' 'isKapp(joinDir(cwd, entName(ent, sel))) == 0'
gate_line "Ctrl+E extract" 'kc == 26 && ctrlDown == 1' 'isKapp(joinDir(cwd, entName(ent, sel))) == 0'
gate_line "Ctrl+V paste (keyboard)" 'kc == 55 && ctrlDown == 1' 'isKapp(clipboard) == 0'
gate_line "menu paste (mrow==3)" 'mrow == 3' 'isKapp(clipboard) == 0'
if grep -E 'kc == 26 && ctrlDown == 1' "$SRC" | head -1 | grep -qF 'endsWith(entName(ent, sel), ".kip") == 0'; then
    echo "PASS: Ctrl+E extract also refuses .kip installers"
else
    echo "FAIL: Ctrl+E extract does not refuse .kip"; fail=1
fi

# 5. Terminal gate: a shell must not open with its working directory
#    inside a .kapp bundle; parent-directory terminals still work, and
#    renaming a .kapp (whole-app file op, no content access) stays allowed.
check "inKappPath defined" 0 'func inKappPath\(path\)'
TERM_SRC="$(sed -n '/^func openTerm/,/^}/p' "$SRC")"
if printf '%s' "$TERM_SRC" | grep -q 'inKappPath(cwd) == 1'; then
    echo "PASS: openTerm refuses bundle-internal cwd via inKappPath"
else
    echo "FAIL: openTerm does not check inKappPath"; fail=1
fi
if printf '%s' "$TERM_SRC" | grep -q 'terminal refused inside .kapp (sealed app)'; then
    echo "PASS: openTerm refusal shows a clear message"
else
    echo "FAIL: openTerm refusal message missing"; fail=1
fi
FIRST_CHECK="$(printf '%s' "$TERM_SRC" | grep -n 'inKappPath(cwd)' | head -1 | cut -d: -f1)"
FIRST_SHELL="$(printf '%s' "$TERM_SRC" | grep -n 'shellRun(' | head -1 | cut -d: -f1)"
if [ -n "$FIRST_CHECK" ] && [ -n "$FIRST_SHELL" ] && [ "$FIRST_CHECK" -lt "$FIRST_SHELL" ]; then
    echo "PASS: openTerm gate runs before any shell launch"
else
    echo "FAIL: openTerm launches shell before/without the gate"; fail=1
fi
if printf '%s' "$TERM_SRC" | grep -q 'setsid sh -c'; then
    echo "PASS: openTerm still launches a terminal for allowed cwd (parent dir)"
else
    echo "FAIL: openTerm no longer launches terminals at all"; fail=1
fi
if grep -q 'openTerm(fd, TOP, cwd)' "$SRC"; then
    echo "PASS: openTerm call sites pass fd/TOP for the refusal message"
else
    echo "FAIL: openTerm call sites not updated"; fail=1
fi
in_kapp() { # mirror inKappPath segment rule
    local IFS=/ seg
    for seg in $1; do case "$seg" in *.kapp) return 0 ;; esac; done
    return 1
}
tk() { # tk <expect:inside|outside> <path>
    if in_kapp "$2"; then got=inside; else got=outside; fi
    if [ "$got" = "$1" ]; then echo "PASS: inKappPath($2) -> $1"; else echo "FAIL: inKappPath($2) -> $got (want $1)"; fail=1; fi
}
tk inside  "/kapsules/Foo.kapp"
tk inside  "/kapsules/Foo.kapp/Exec"
tk inside  "/home/tester/Kapsules/Foo.kapp/Data/sub/dir"
tk inside  "/home/tester/Downloads/Foo.kapp"
tk outside "/home/tester/Downloads"
tk outside "/kapsules"
tk outside "/home/tester/Foo.kapp-backup"
tk outside "/home/tester/my.kapp.txt"
# Rename stays allowed: F2 handler remains a plain mode-1 rename with no isKapp gate.
if grep -E 'kc == 68' "$SRC" | grep -q 'mode = 1' && ! grep -E 'kc == 68' "$SRC" | grep -q 'isKapp'; then
    echo "PASS: F2 rename of .kapp remains allowed (no content access)"
else
    echo "FAIL: rename handler changed unexpectedly"; fail=1
fi

# 6. Mouse descend gate: re-clicking a selected dir (idx == sel) must
#    apply the same installed-only rule as Ctrl+Enter, never descend
#    into an uninstalled .kapp.
MOUSE_BLOCK="$(sed -n '/if idx == sel && entIsDir(ent, idx)/,/sel = idx/p' "$SRC" | head -12)"
if printf '%s' "$MOUSE_BLOCK" | grep -q 'isInstalledKapp(joinDir(cwd, nm)) == 1'; then
    echo "PASS: mouse descend gates on isInstalledKapp"
else
    echo "FAIL: mouse descend (idx==sel) not gated"; fail=1
fi
if printf '%s' "$MOUSE_BLOCK" | grep -q 'openKapp(joinDir(cwd, nm))'; then
    echo "PASS: mouse descend routes uninstalled .kapp to openKapp"
else
    echo "FAIL: mouse descend uninstalled route missing"; fail=1
fi

# 7. Developer inspector (Cortex-only): reachable only inside an
#    installed .kapp, shows `klaunch info` verbatim (manifest fields +
#    signature verdict, tamper-visible), refuses elsewhere.
check "bundleRootOf defined" 0 'func bundleRootOf\(path\)'
check "inspectBundle defined" 0 'func inspectBundle\(fd, TOP, cwd\)'
INSP_SRC="$(sed -n '/^func inspectBundle/,/^}/p' "$SRC")"
if printf '%s' "$INSP_SRC" | grep -q 'isInstalledKapp(root) == 0'; then
    echo "PASS: inspector requires installed bundle (bundleRootOf + isInstalledKapp)"
else
    echo "FAIL: inspector installed-only gate missing"; fail=1
fi
if printf '%s' "$INSP_SRC" | grep -q 'inspector: installed bundles only'; then
    echo "PASS: inspector refusal shows a clear message"
else
    echo "FAIL: inspector refusal message missing"; fail=1
fi
if printf '%s' "$INSP_SRC" | grep -q 'klaunch info'; then
    echo "PASS: inspector renders klaunch info verbatim (signature verdict incl. tamper ERR)"
else
    echo "FAIL: inspector does not exec klaunch info"; fail=1
fi
if grep -q 'kc == 72.*inspectBundle' "$SRC"; then
    echo "PASS: F6 invokes inspector"
else
    echo "FAIL: F6 inspector wiring missing"; fail=1
fi
if grep -q 'mrow == 8.*inspectBundle' "$SRC" && grep -q 'Inspect Bundle' "$SRC"; then
    echo "PASS: context menu row 8 invokes inspector"
else
    echo "FAIL: menu inspector wiring missing"; fail=1
fi
bundle_root() { # mirror bundleRootOf segment rule -> prefix or empty
    local rest="$1" pre="" seg
    local IFS=/
    for seg in $rest; do
        pre="$pre$seg"
        case "$seg" in *.kapp) printf '%s' "$pre"; return 0 ;; esac
        pre="$pre/"
    done
    printf ''
}
tb() { # tb <expect-prefix> <path>
    got="$(bundle_root "$2")"
    if [ "$got" = "$1" ]; then echo "PASS: bundleRootOf($2) -> $1"; else echo "FAIL: bundleRootOf($2) -> [$got] (want [$1])"; fail=1; fi
}
tb "/kapsules/Foo.kapp" "/kapsules/Foo.kapp"
tb "/kapsules/Foo.kapp" "/kapsules/Foo.kapp/Exec"
tb "/home/tester/Kapsules/Foo.kapp" "/home/tester/Kapsules/Foo.kapp/Data/x"
tb "" "/home/tester/Downloads"
tb "" "/home/tester/Foo.kapp-backup"
tb "" "/home/tester/my.kapp.txt"

# 8. Syntax proof when kcc is available: IR emission must succeed.
if command -v kcc >/dev/null 2>&1; then
    if timeout 180 kcc --ir "$SRC" >/dev/null 2>/tmp/kapp-gate-ir.err; then
        echo "PASS: kcc --ir cortex_wl.k"
    else
        echo "FAIL: kcc --ir cortex_wl.k"; head -5 /tmp/kapp-gate-ir.err; fail=1
    fi
else
    echo "SKIP: kcc not on PATH (IR check)"
fi

[ "$fail" -eq 0 ] && echo "ALL PASS" || echo "FAILURES PRESENT"
exit "$fail"
