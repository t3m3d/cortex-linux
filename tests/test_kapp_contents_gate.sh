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

# 5. Syntax proof when kcc is available: IR emission must succeed.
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
