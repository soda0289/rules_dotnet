#!/usr/bin/env bash
# Copyright 2017 The Bazel Authors. All rights reserved.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#    http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Launcher for a .Net test target built with a coverage tool configured.
#
# Under `bazel coverage`, Bazel's collect_coverage.sh sets COVERAGE=1 and runs the
# LCOV merger over COVERAGE_DIR afterwards, keeping only sources listed in
# COVERAGE_MANIFEST. Outside of that this behaves like the normal launcher.

# --- begin runfiles.bash initialization v3 ---
# Copy-pasted from the Bazel Bash runfiles library v3.
set -uo pipefail; set +e; f=bazel_tools/tools/bash/runfiles/runfiles.bash
source "${RUNFILES_DIR:-/dev/null}/$f" 2>/dev/null || \
  source "$(grep -sm1 "^$f " "${RUNFILES_MANIFEST_FILE:-/dev/null}" | cut -f2- -d' ')" 2>/dev/null || \
  source "$0.runfiles/$f" 2>/dev/null || \
  source "$(grep -sm1 "^$f " "$0.runfiles_manifest" | cut -f2- -d' ')" 2>/dev/null || \
  source "$(grep -sm1 "^$f " "$0.exe.runfiles_manifest" | cut -f2- -d' ')" 2>/dev/null || \
  { echo>&2 "ERROR: cannot find $f"; exit 1; }; f=; set -e
# --- end runfiles.bash initialization v3 ---
runfiles_export_envvars

set -o pipefail -o errexit -o nounset

export DOTNET_MULTILEVEL_LOOKUP="false"
export DOTNET_NOLOGO="1"
export DOTNET_CLI_TELEMETRY_OPTOUT="1"
TEMPLATED_environment

dotnet="$(rlocation TEMPLATED_dotnet)"
test_dll="$(rlocation TEMPLATED_executable)"
test_app_dir="$(dirname "$test_dll")"
export DOTNET_ROOT="$(dirname "$dotnet")"

# Not a coverage run: behave exactly like the plain launcher. COVERAGE_DIR is
# checked too because it is where the report has to land for Bazel's LCOV merger
# to find it; without it there is nowhere to collect to.
if [ -z "${COVERAGE:-}" ] || [ -z "${COVERAGE_DIR:-}" ]; then
  exec "$dotnet" exec --additionalprobingpath "$test_app_dir" "$test_dll" "$@"
fi

# Coverlet instruments by rewriting assembly IL in place, so it must never be
# pointed at the runfiles tree: those entries are symlinks into the read-only
# output base, and File.Copy(overwrite: true) follows a symlink and writes
# straight through into bazel-out. Instead, stage each instrumented assembly and
# PDB in two places under TEST_TMPDIR:
#
#   1. Flat at $stage/<basename>, passed via a single --include-directory "$stage".
#      Coverlet's Mono.Cecil DefaultAssemblyResolver searches the directory of
#      the module being instrumented, so flat staging lets sibling instrumented
#      assemblies resolve cross-assembly metadata (such as enum parameter
#      defaults and custom attribute arguments) without failing IL rewriting.
#   2. Hard-linked at $stage/<rlocation>, so Coverlet's in-place IL/PDB writes on
#      $stage/<basename> update the rlocation path too. generate_depsjson() keys
#      each dependency by its rlocation path, and passing $stage via
#      --additionalprobingpath makes the .NET host load the instrumented copies
#      ahead of the uninstrumented runfiles.
#
# Uninstrumented runtime dependencies (NuGet packages and first-party libraries
# excluded by --instrumentation_filter) and extra shared frameworks (such as
# Microsoft.AspNetCore.App) cannot be copied into $stage without Coverlet
# attempting to instrument them. Instead, write $stage/coverage.deps.json with
# "compile" entries pointing to their read-only resolved paths so Coverlet's
# NetstandardAwareAssemblyResolver resolves them on fallback without copying.
stage="${TEST_TMPDIR:-/tmp}/_rules_dotnet_coverage_stage"
rm -rf "$stage"
mkdir -p "$stage"

instrument_manifest="$(rlocation TEMPLATED_instrument_manifest)"
coverage_tool="$(rlocation TEMPLATED_coverage_tool)"

staged_any=0
staged_names="$stage/.staged_names"
ref_list="$stage/.ref_assemblies"
: > "$staged_names"
: > "$ref_list"

while read -r kind value || [ -n "${kind:-}" ]; do
  case "$kind" in
    F)
      if ! src="$(rlocation "$value")" || [ -z "$src" ] || [ ! -f "$src" ]; then
        echo >&2 "ERROR: coverage runfile '$value' could not be resolved to a file"
        exit 1
      fi

      base="${value##*/}"
      flat="$stage/$base"
      dest="$stage/$value"
      mkdir -p "$(dirname "$dest")"
      # -L so a runfiles symlink is dereferenced into a real, writable file.
      cp -L "$src" "$flat"
      chmod u+w "$flat"
      if [ "$flat" != "$dest" ]; then
        ln -f "$flat" "$dest"
      fi
      if [ "${base##*.}" = "dll" ]; then
        printf '%s\n' "${base%.dll}" >> "$staged_names"
      fi
      staged_any=1
      ;;
    R)
      ref_src="$(rlocation "$value" || true)"
      if [ -n "$ref_src" ] && [ -f "$ref_src" ]; then
        base="${value##*/}"
        printf '%s\t%s\n' "${base%.dll}" "$ref_src" >> "$ref_list"
      fi
      ;;
    S)
      fw_root="$DOTNET_ROOT/shared/$value"
      if [ -d "$fw_root" ]; then
        fw_dir="$(awk '
          BEGIN {
            best = ""
            for (i = 1; i < ARGC; i++) {
              cand = ARGV[i]
              sub(/\/$/, "", cand)
              ver = cand
              sub(/^.*\//, "", ver)
              if (best == "" || cmp_ver(ver, best_ver) > 0) {
                best = cand
                best_ver = ver
              }
            }
            if (best != "") print best
            exit 0
          }
          function cmp_ver(a, b,    na, nb, pa, pb, i, n, va, vb) {
            na = split(a, pa, /[.-]/)
            nb = split(b, pb, /[.-]/)
            n = (na > nb) ? na : nb
            for (i = 1; i <= n; i++) {
              va = (i <= na) ? pa[i] : "0"
              vb = (i <= nb) ? pb[i] : "0"
              if (va ~ /^[0-9]+$/ && vb ~ /^[0-9]+$/) {
                if ((va + 0) != (vb + 0)) return ((va + 0) > (vb + 0)) ? 1 : -1
              } else if (va != vb) {
                return (va > vb) ? 1 : -1
              }
            }
            return 0
          }
        ' "$fw_root"/*)"
        if [ -n "$fw_dir" ] && [ -d "$fw_dir" ]; then
          for fw_dll in "$fw_dir"/*.dll; do
            [ -f "$fw_dll" ] || continue
            base="${fw_dll##*/}"
            printf '%s\t%s\n' "${base%.dll}" "$fw_dll" >> "$ref_list"
          done
        fi
      fi
      ;;
  esac
done < "$instrument_manifest"

# Nothing to instrument (e.g. a test with no first-party library deps). Run the
# test normally rather than handing the host a probing path it would ignore.
if [ "$staged_any" -eq 0 ]; then
  rm -f "$staged_names" "$ref_list"
  exec "$dotnet" exec --additionalprobingpath "$test_app_dir" "$test_dll" "$@"
fi

awk -v stage="$stage" '
  function json_escape(s) {
    gsub(/\\/, "\\\\", s)
    gsub(/"/, "\\\"", s)
    return s
  }
  FILENAME == ARGV[1] {
    if ($0 != "") seen[$0] = 1
    next
  }
  {
    tab = index($0, "\t")
    if (tab == 0) next
    name = substr($0, 1, tab - 1)
    path = substr($0, tab + 1)
    if (name == "" || (name in seen)) next
    seen[name] = 1
    names[++n] = name
    paths[n] = path
  }
  END {
    if (n == 0) exit 0
    esc_stage = json_escape(stage)
    print "{"
    print "  \"runtimeTarget\": { \"name\": \".NETCoreApp,Version=v0.0\" },"
    print "  \"targets\": {"
    print "    \".NETCoreApp,Version=v0.0\": {"
    for (i = 1; i <= n; i++) {
      comma = (i < n) ? "," : ""
      printf "      \"%s/0.0.0\": { \"compile\": { \"%s\": {} } }%s\n", json_escape(names[i]), json_escape(paths[i]), comma
    }
    print "    }"
    print "  },"
    print "  \"libraries\": {"
    for (i = 1; i <= n; i++) {
      comma = (i < n) ? "," : ""
      printf "    \"%s/0.0.0\": { \"type\": \"package\", \"serviceable\": false, \"sha512\": \"\", \"path\": \"%s\" }%s\n", json_escape(names[i]), esc_stage, comma
    }
    print "  }"
    print "}"
  }
' "$staged_names" "$ref_list" > "$stage/coverage.deps.json.tmp"
if [ -s "$stage/coverage.deps.json.tmp" ]; then
  mv "$stage/coverage.deps.json.tmp" "$stage/coverage.deps.json"
else
  rm -f "$stage/coverage.deps.json.tmp"
fi
rm -f "$staged_names" "$ref_list"

# Write into COVERAGE_DIR rather than COVERAGE_OUTPUT_FILE. collect_coverage.sh
# runs the LCOV merger over COVERAGE_DIR and writes its result to
# COVERAGE_OUTPUT_FILE; producing only the latter means the merger finds no input
# and overwrites it with an empty report. The ".dat" extension is required for
# the merger to pick the file up.
raw_lcov="${COVERAGE_DIR}/coverlet.dat"
mkdir -p "$COVERAGE_DIR"

# Paths are quoted because --targetargs is a single string that the coverage tool
# re-parses, and both TEST_TMPDIR and the workspace path can contain spaces.
targetargs="exec --additionalprobingpath \"$stage\" --additionalprobingpath \"$test_app_dir\" \"$test_dll\""
for arg in "$@"; do
  arg="${arg//\\/\\\\}"
  arg="${arg//\"/\\\"}"
  targetargs="$targetargs \"$arg\""
done

set +o errexit
TEMPLATED_coverage_invocation \
  "$test_dll" \
  --include-directory "$stage" \
  --target "$dotnet" \
  --targetargs "$targetargs" \
  --format lcov \
  --output "$raw_lcov" \
  --exclude-assemblies-without-sources None \
  TEMPLATED_coverage_extra_args
test_status=$?
set -o errexit

if [ $test_status -ne 0 ]; then
  exit $test_status
fi

if [ ! -f "$raw_lcov" ]; then
  echo >&2 "ERROR: the coverage tool did not produce an LCOV report at $raw_lcov"
  exit 1
fi

# Keep the tool's report exactly as it came out, before any rewriting. Bazel
# deletes COVERAGE_DIR after the run, and when the normalization below does not
# match what the tool emitted the result is an empty-but-successful report -- so
# this copy is the only way to see what the SF: lines actually looked like.
if [ -n "${TEST_UNDECLARED_OUTPUTS_DIR:-}" ]; then
  cp "$raw_lcov" "$TEST_UNDECLARED_OUTPUTS_DIR/coverlet.raw.dat" 2>/dev/null || true
fi

# Two rewrites are needed before Bazel can consume this:
#
#  1. rules_dotnet compiles with -pathmap:$PWD=. (see compiler_wrapper.sh), so
#     PDB documents -- and therefore coverlet's SF: lines -- are workspace
#     relative but carry a leading "./". Bazel's CoverageOutputGenerator matches
#     them against COVERAGE_MANIFEST exec paths with an exact string comparison,
#     so without stripping that prefix every source is dropped and the report
#     comes back empty but successful.
#  2. Coverlet writes FN:/FNDA: records keyed by the full Cecil method signature,
#     which contains commas. Bazel's LcovParser splits those lines on "," and
#     rejects any method with two or more parameters, logging a warning per line.
#     Replace commas inside the method signature with spaces so function coverage
#     is preserved in LCOV without breaking Bazel's parser.
sed -E -e 's#^SF:.*/execroot/[^/]+/#SF:#' -e 's|^SF:\./|SF:|' "$raw_lcov" |
  awk '/^FN(DA)?:/ { i = index($0, ","); head = substr($0, 1, i); name = substr($0, i + 1); gsub(/,/, " ", name); print head name; next } { print }' \
    > "$raw_lcov.tmp"
mv "$raw_lcov.tmp" "$raw_lcov"

# If nothing survived, say so. Bazel's merger drops sources it cannot match
# against the coverage manifest and still exits 0, so without this the run looks
# like a pass with no coverage in it.
if ! grep -q '^SF:' "$raw_lcov"; then
  echo >&2 "WARNING: the coverage report contains no source files after normalization."
  echo >&2 "WARNING: the unnormalized report was saved as coverlet.raw.dat in the test outputs."
fi
