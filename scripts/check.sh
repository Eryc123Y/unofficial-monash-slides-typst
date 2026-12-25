#!/usr/bin/env bash
# Compiles every deck in the repository through a temporary local package
# path and fails on any error or warning.
#
# Usage: scripts/check.sh [--ignore-system-fonts] [--require-fonts] [--thumbnail]
#   --ignore-system-fonts  compile with only the fonts embedded in Typst
#   --require-fonts        fail instead of skipping decks whose font is missing
#   --thumbnail            also regenerate thumbnail.png and docs/preview/*.png
set -euo pipefail

cd "$(dirname "$0")/.."

font_flags=()
thumbnail=false
require_fonts=false
for arg in "$@"; do
  case "$arg" in
    --ignore-system-fonts) font_flags+=(--ignore-system-fonts) ;;
    --require-fonts) require_fonts=true ;;
    --thumbnail) thumbnail=true ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

package_path="$(mktemp -d)"
trap 'rm -rf "$package_path"' EXIT
package_version="$(sed -n 's/^version = "\(.*\)"/\1/p' typst.toml)"
mkdir -p "$package_path/preview/unofficial-monash-touying"
ln -s "$PWD" "$package_path/preview/unofficial-monash-touying/$package_version"
export TYPST_PACKAGE_PATH="$package_path"

mkdir -p build
failures=0
skipped=0

# typst_compile <input> <output> [extra typst args...]
typst_compile() {
  local input="$1" output="$2"
  shift 2
  local log
  if ! log="$(typst compile --root . ${font_flags[@]+"${font_flags[@]}"} "$@" "$input" "$output" 2>&1)"; then
    echo "FAIL  $input"
    echo "$log" | sed 's/^/      /'
    failures=$((failures + 1))
  elif grep -q "warning" <<<"$log"; then
    echo "WARN  $input"
    echo "$log" | sed 's/^/      /'
    failures=$((failures + 1))
  else
    echo "ok    $input"
  fi
}

output_name() {
  echo "build/$(echo "${1%.typ}" | tr '/' '-').pdf"
}

decks=(template/main.typ)
for file in examples/*.typ tests/*.typ; do
  [[ -e "$file" ]] || continue
  [[ "$file" == tests/legacy.typ ]] && continue
  decks+=("$file")
done
decks+=(docs/reference.typ docs/preview.typ docs/preview-custom.typ)

for deck in "${decks[@]}"; do
  typst_compile "$deck" "$(output_name "$deck")"
done

# Parametrised test decks: each extra input set is compiled separately.
variant_runs=(
  "tests/stress.typ|aspect=4-3"
  "tests/options.typ|aspect=4-3"
  "tests/environments.typ|counter=shared"
  "tests/environments.typ|counter=off"
  "tests/slide-kinds.typ|sections=off"
  "tests/slide-kinds.typ|aspect=4-3"
  "tests/citations.typ|footnotes=off"
  "tests/visual.typ|notes=on"
  "tests/visual.typ|aspect=4-3"
  "examples/lecture.typ|handout=true"
  "tests/many-sections.typ|aspect=4-3"
  "tests/authors.typ|aspect=4-3"
  "tests/labels.typ|override=on"
  "tests/frames-extra.typ|style=plain"
  "tests/frames-extra.typ|counter=shared"
  "tests/backlinks.typ|backlinks=off"
  "tests/backlinks.typ|style=plain"
  "tests/backlinks.typ|bib=apa"
  "tests/backlinks.typ|bib=nature"
)
for variant in no-progress-bar logo logo-stacked logo-crest logo-plain-cover \
  logo-both logo-bar-only logo-bar-colour logo-oversized footer-auto authors-array \
  numbering-total numbering-none accent-teal no-section-slides no-outline \
  plain-cover; do
  variant_runs+=("tests/options.typ|variant=$variant")
done
variant_runs+=("tests/options.typ|variant=plain-cover,aspect=4-3")
variant_runs+=("tests/options.typ|variant=logo,aspect=4-3")
variant_runs+=("tests/options.typ|variant=logo-crest,aspect=4-3")
variant_runs+=("tests/options.typ|variant=logo-stacked,aspect=4-3")
variant_runs+=("tests/cover-meta.typ|aspect=4-3")
variant_runs+=("tests/cover-meta.typ|logo=on")
variant_runs+=("tests/cover-meta.typ|logo=on,aspect=4-3")
variant_runs+=("tests/stress.typ|logo=on")
variant_runs+=("tests/stress.typ|logo=on,aspect=4-3")
variant_runs+=("tests/options.typ|variant=logo-both,aspect=4-3")
for run in "${variant_runs[@]}"; do
  deck="${run%%|*}"
  inputs="${run#*|}"
  input_args=()
  IFS=',' read -ra pairs <<<"$inputs"
  for pair in "${pairs[@]}"; do input_args+=(--input "$pair"); done
  echo -n "[$inputs] "
  typst_compile "$deck" "build/$(basename "${deck%.typ}")-${inputs//[=,]/-}.pdf" "${input_args[@]}"
done

# Decks that name an installed font run only where that font exists. A deck
# lists its fonts in `// requires-font: <family>` lines.
installed_fonts="$(typst fonts ${font_flags[@]+"${font_flags[@]}"})"
font_available() {
  grep -Fqx "$1" <<<"$installed_fonts"
}
font_runs=()
for deck in tests/fonts/*.typ; do
  [[ -e "$deck" ]] || continue
  required="$(sed -n 's/^\/\/ requires-font: //p' "$deck" | head -1)"
  if [[ -z "$required" ]]; then
    echo "FAIL  $deck has no '// requires-font:' line"
    failures=$((failures + 1))
    continue
  fi
  font_runs+=("$deck||$required")
done
font_runs+=("tests/fonts/cjk.typ|cjk=off|Noto Sans CJK SC")
font_runs+=("tests/fonts/cjk.typ|latin=Arial|Arial")
font_runs+=("tests/fonts/arial.typ|aspect=4-3|Arial")
font_runs+=("examples/showcase.typ|font=Arial|Arial")
font_runs+=("tests/cover-meta.typ|font=Arial|Arial")
font_runs+=("tests/cover-meta.typ|font=Arial,aspect=4-3,logo=on|Arial")
for run in "${font_runs[@]}"; do
  IFS='|' read -r deck inputs font <<<"$run"
  if ! font_available "$font"; then
    if [[ "$require_fonts" == true ]]; then
      echo "FAIL  $deck [$inputs] (font \"$font\" not installed)"
      failures=$((failures + 1))
    else
      echo "skip  $deck [$inputs] (font \"$font\" not installed)"
      skipped=$((skipped + 1))
    fi
    continue
  fi
  input_args=()
  if [[ -n "$inputs" ]]; then
    IFS=',' read -ra pairs <<<"$inputs"
    for pair in "${pairs[@]}"; do input_args+=(--input "$pair"); done
  fi
  echo -n "[$inputs] "
  typst_compile "$deck" "build/fonts-$(basename "${deck%.typ}")-${inputs//[=,]/-}.pdf" ${input_args[@]+"${input_args[@]}"}
done

# Handout mode collapses animations: fewer pages than the presentation.
count_pages() {
  local dir
  dir="$(mktemp -d)"
  typst compile --root . ${font_flags[@]+"${font_flags[@]}"} --ppi 10 "$@" "$dir/p-{p}.png" >&2 || true
  ls "$dir" | wc -l | tr -d ' '
  rm -rf "$dir"
}
presentation_pages="$(count_pages tests/handout.typ)"
handout_pages="$(count_pages --input handout=true tests/handout.typ)"
if [[ "$presentation_pages" == 7 && "$handout_pages" == 4 ]]; then
  echo "ok    handout collapses 7 pages to 4"
else
  echo "FAIL  handout: expected 7 and 4 pages, got $presentation_pages and $handout_pages"
  failures=$((failures + 1))
fi

# With up to 12 sections the outline slide and every section divider fit on
# one page each: title + outline + n x (divider + slide) = 2 + 2n pages.
for aspect in 16-9 4-3; do
  for sections in 7 11 12; do
    pages="$(count_pages --input "aspect=$aspect" --input "sections=$sections" tests/many-sections.typ)"
    expected=$((2 + 2 * sections))
    if [[ "$pages" == "$expected" ]]; then
      echo "ok    $sections sections in $aspect fit on $pages pages"
    else
      echo "FAIL  $sections sections in $aspect: expected $expected pages, got $pages"
      failures=$((failures + 1))
    fi
  done
done

# Every 0.1.x option name must fail with a message naming the replacement.
legacy_cases=(
  "fontsize|renamed to \`font-size\`"
  "titlefontsize|renamed to \`title-font-size\`"
  "titlecolor|renamed to \`title-color\`"
  "titlegraphic|renamed to \`title-graphic\`"
  "toc|renamed to \`outline\`"
  "toc-args|\`toc-args\` was removed"
  "brand-motif|\`brand-motif\` was removed"
  "motto|\`motto\` was removed"
  "progress-position|\`progress-position\` was removed"
  "title-graphic-path|Pass \`title-graphic: image("
  "font-size-relative|\`font-size\` must be a positive absolute length"
  "numbering-no-symbol|\`slide-numbering\` must be \`none\` or a numbering pattern"
  "unknown-option|unknown option \`colour\`"
  "logo-bad-key|\`logo\` has no key \`corner\`; use \`cover\`, \`bar\`, and \`bar-fill\`"
  "logo-bad-fill|\`logo.bar-fill\` must be a colour"
  "logo-bad-value|\`logo.cover\` must be \`none\` or content"
  "math-font-bad|\`math-font\` must be \`auto\`, a font family name"
  "author-bad-affiliation|author affiliation 2 does not match an institution"
  "labels-bad-key|\`labels\` has no key \`theorm\`"
  "style-bad|\`style\` must be \"filled\" or \"plain\""
  "extra-bad|\`extra\` must be an array of environments"
  "backlinks-bad|\`backlinks\` must be \`true\` or \`false\`"
)
for case in "${legacy_cases[@]}"; do
  name="${case%%|*}"
  expected="${case#*|}"
  if log="$(typst compile --root . ${font_flags[@]+"${font_flags[@]}"} --input "legacy=$name" tests/legacy.typ build/legacy.pdf 2>&1)"; then
    echo "FAIL  legacy option $name compiled without an error"
    failures=$((failures + 1))
  elif grep -qF "$expected" <<<"$log"; then
    echo "ok    legacy option $name"
  else
    echo "FAIL  legacy option $name: message does not mention: $expected"
    echo "$log" | sed 's/^/      /'
    failures=$((failures + 1))
  fi
done

if [[ "$failures" -gt 0 ]]; then
  echo "$failures check(s) failed"
  [[ "$thumbnail" == true ]] && echo "Previews not regenerated because checks failed"
  exit 1
fi

# Every package import must name the version being built.
python3 - "$package_version" <<'PY'
import pathlib, re, sys
expected = sys.argv[1]
pat = re.compile(r"unofficial-monash-touying:([0-9]+\.[0-9]+\.[0-9]+(?:[-+][0-9A-Za-z.-]+)?)")
roots = [
    pathlib.Path("tests"),
    pathlib.Path("examples"),
    pathlib.Path("template"),
    pathlib.Path("docs"),
    pathlib.Path("README.md"),
]
count = 0
bad = []
for root in roots:
    paths = [root] if root.is_file() else sorted(p for p in root.rglob("*") if p.is_file())
    for p in paths:
        if p.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp", ".pdf", ".ico"}:
            continue
        text = p.read_text(encoding="utf-8")
        for line_no, line in enumerate(text.splitlines(), 1):
            for ver in pat.findall(line):
                count += 1
                if ver != expected:
                    bad.append(f"{p}:{line_no}: {ver} (expected {expected})")
if count == 0:
    print("FAIL  found zero unofficial-monash-touying version imports", file=sys.stderr)
    sys.exit(1)
if bad:
    for item in bad:
        print("FAIL ", item, file=sys.stderr)
    sys.exit(1)
PY
echo "ok    all package imports match $package_version"

# Standalone Quick Start sample in README.md must compile cleanly.
if [[ -f README.md ]]; then
  rm -rf build/readme
  mkdir -p build/readme
  awk '/^```typst$/ && !done {in_code=1; next} /^```$/ && in_code {in_code=0; done=1; next} in_code {print}' README.md > build/readme/quickstart.typ
  if [[ ! -s build/readme/quickstart.typ ]]; then
    echo "FAIL  README.md has no non-empty typst quickstart block"
    exit 1
  fi
  typst_compile build/readme/quickstart.typ build/readme/quickstart.pdf
fi

# Fresh typst init from an isolated copy of shippable files only, rooted at init_dir.
ship_dir="$package_path/isolated/preview/unofficial-monash-touying/$package_version"
mkdir -p "$ship_dir"
cp typst.toml lib.typ LICENSE README.md CHANGELOG.md thumbnail.png "$ship_dir/"
cp -R src template "$ship_dir/"
init_dir="build/fresh-init"
rm -rf "$init_dir"
if ! TYPST_PACKAGE_PATH="$package_path/isolated" typst init "@preview/unofficial-monash-touying:$package_version" "$init_dir" >/dev/null; then
  echo "FAIL  typst init from isolated bundle"
  exit 1
fi
if ! init_log="$(TYPST_PACKAGE_PATH="$package_path/isolated" typst compile --root "$init_dir" ${font_flags[@]+"${font_flags[@]}"} "$init_dir/main.typ" build/fresh-init.pdf 2>&1)"; then
  echo "FAIL  $init_dir/main.typ"
  echo "$init_log" | sed 's/^/      /'
  failures=$((failures + 1))
elif grep -q "warning" <<<"$init_log"; then
  echo "WARN  $init_dir/main.typ"
  echo "$init_log" | sed 's/^/      /'
  failures=$((failures + 1))
else
  echo "ok    $init_dir/main.typ (isolated --root)"
fi

if [[ "$failures" -gt 0 ]]; then
  echo "$failures check(s) failed"
  [[ "$thumbnail" == true ]] && echo "Previews not regenerated because checks failed"
  exit 1
fi

if [[ "$thumbnail" == true ]]; then
  preview_dir="$(mktemp -d)"
  trap 'rm -rf "$package_path" "$preview_dir"' EXIT
  typst compile --root . --ignore-system-fonts --ppi 100 docs/preview.typ "$preview_dir/p-{p}.png"
  if [[ "$(ls "$preview_dir" | wc -l | tr -d ' ')" != 4 ]]; then
    echo "FAIL  docs/preview.typ must have exactly 4 pages; previews not regenerated"
    exit 1
  fi
  cp "$preview_dir/p-1.png" thumbnail.png
  cp "$preview_dir/p-1.png" docs/preview/title-slide.png
  cp "$preview_dir/p-3.png" docs/preview/content-slide.png
  cp "$preview_dir/p-4.png" docs/preview/academic-frames.png
  typst compile --root . --ignore-system-fonts --ppi 100 --pages 1 docs/preview-custom.typ docs/preview/custom-cover.png
  echo "Regenerated thumbnail.png and docs/preview/*.png"
fi

# Local Universe thumbnail (post-regeneration) and prose hygiene checks.
python3 - <<'PY'
import pathlib, struct, subprocess, sys
thumb = pathlib.Path("thumbnail.png").read_bytes()
if len(thumb) > 3145728:
    print("FAIL  thumbnail size exceeds 3 MiB", file=sys.stderr)
    sys.exit(1)
if thumb[:8] != b"\x89PNG\r\n\x1a\n" or thumb[12:16] != b"IHDR":
    print("FAIL  thumbnail.png is not a valid PNG", file=sys.stderr)
    sys.exit(1)
w, h = struct.unpack(">II", thumb[16:24])
if max(w, h) < 1080:
    print(f"FAIL  thumbnail dimensions ({w}x{h}) below 1080px longest edge", file=sys.stderr)
    sys.exit(1)
files = subprocess.check_output(["git", "ls-files"], text=True).splitlines()
for rel in files:
    p = pathlib.Path(rel)
    if p.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp", ".pdf", ".ico"}:
        continue
    t = p.read_text(encoding="utf-8")
    if "\u2014" in t:
        print(f"FAIL  Unicode em-dash (U+2014) in {rel}", file=sys.stderr)
        sys.exit(1)
PY
echo "ok    thumbnail bounds and prose hygiene"

if [[ "$skipped" -gt 0 ]]; then
  echo "All checks passed ($skipped font-dependent run(s) skipped; use --require-fonts to fail instead)"
else
  echo "All checks passed"
fi
