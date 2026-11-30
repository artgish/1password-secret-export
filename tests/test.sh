#!/usr/bin/env bash
# Runs action.sh against a fake `op`, so no 1Password access is needed.

set -u -o pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
failures=0

mkdir "${work}/bin"
cat >"${work}/bin/op" <<'EOF'
#!/usr/bin/env bash
cat "${FAKE_ITEM}"
EOF
chmod +x "${work}/bin/op"

cat >"${work}/full.json" <<'EOF'
{"category": "SECURE_NOTE", "fields": [
  {"id": "notesPlain", "label": "notesPlain", "value": "note"},
  {"label": "FAKE_A", "value": "root-a", "section": {"id": "add more"}},
  {"label": "FAKE_B", "value": "50%25 $x \"q\" 'z'", "section": {"id": "add more"}},
  {"label": "FAKE_ML", "value": "line-one\n\nline: two\n", "section": {"id": "add more"}},
  {"label": "FAKE_A", "value": "beta-a", "section": {"id": "s1", "label": "beta"}},
  {"label": "FAKE_C", "value": "beta-c", "section": {"id": "s1", "label": "beta"}},
  {"label": "FAKE_D", "value": "gamma-d", "section": {"id": "s2", "label": "gamma"}}
]}
EOF
echo '{"category": "SECURE_NOTE", "fields": [{"label": "notesPlain", "value": "n"}]}' >"${work}/empty.json"

run() { # item sections
  : >"${work}/env"
  rm -f "${work}/file"
  PATH="${work}/bin:${PATH}" FAKE_ITEM="${work}/$1.json" OP_VAULT=v OP_ITEM=i \
    OP_SERVICE_ACCOUNT_TOKEN=fake OP_SECTIONS="$2" EXPORT_VARIABLES=true \
    EXPORT_TO_FILE="${work}/file" GITHUB_ENV="${work}/env" \
    bash "${root}/action.sh" >"${work}/out" 2>&1
}

check() { # name expected actual
  if [ "$2" == "$3" ]; then
    echo "ok: $1"
  else
    echo "FAIL: $1"
    diff <(printf '%s\n' "$2") <(printf '%s\n' "$3") | sed 's/^/    /'
    failures=$((failures + 1))
  fi
}

# prints "exit code, then exported values"
exported() {
  local rc=0
  run "$1" "$2" || rc=$?
  echo "rc=${rc}"
  if [ "${rc}" != 0 ]; then
    sed 's/::/: :/g' "${work}/out"
  fi
  cat "${work}/env"
}

entry() { printf '%s<<__OP_EOF__\n%s\n__OP_EOF__\n' "$1" "$2"; }
b="50%25 \$x \"q\" 'z'"
ml=$'line-one\n\nline: two\n'

check "root fields" \
  "rc=0"$'\n'"$(entry FAKE_A root-a; entry FAKE_B "$b"; entry FAKE_ML "$ml")" "$(exported full "")"
check "one section overrides root" \
  "rc=0"$'\n'"$(entry FAKE_A beta-a; entry FAKE_B "$b"; entry FAKE_ML "$ml"; entry FAKE_C beta-c)" "$(exported full beta)"
check "two sections" \
  "rc=0"$'\n'"$(entry FAKE_A beta-a; entry FAKE_B "$b"; entry FAKE_ML "$ml"; entry FAKE_C beta-c; entry FAKE_D gamma-d)" "$(exported full beta,gamma)"
check "missing section" \
  "rc=0"$'\n'"$(entry FAKE_A root-a; entry FAKE_B "$b"; entry FAKE_ML "$ml")" "$(exported full missing)"
check "no matching fields" "rc=0" "$(exported empty beta)"

run full "" || true
check "values are masked per line" \
  "$(printf '::add-mask::%s\n' root-a "50%2525 \$x \"q\" 'z'" line-one 'line: two')" \
  "$(cat "${work}/out")"

run full beta || true
# shellcheck disable=SC2016
file_values="$(env -i bash --norc -c '. "$1"; printf "%s|" "$FAKE_A" "$FAKE_C" "$FAKE_ML"' _ "${work}/file")"
check "export file" "$(printf '%s|' beta-a beta-c "$ml")" "${file_values}"

exit "$((failures > 0))"
