#!/bin/sh
set -eu

script_directory=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repository_root=$(CDPATH= cd -- "$script_directory/.." && pwd)
source_root="$script_directory/FixtureSources"
fixture_root="$repository_root/AnyDeGoTests/Fixtures"
temporary_root=$(mktemp -d /tmp/any-de-go-fixtures.XXXXXX)

cleanup() {
    case "$temporary_root" in
        /tmp/any-de-go-fixtures.*) rm -rf -- "$temporary_root" ;;
    esac
}
trap cleanup EXIT INT TERM

mkdir -p "$fixture_root" "$temporary_root/legacy" "$temporary_root/modern" "$temporary_root/oversized" "$temporary_root/malformed" "$temporary_root/missing" "$temporary_root/unsupported" "$temporary_root/meta-less-modern"

(cd "$source_root/xlsx" && zip -q -r "$fixture_root/multi-sheet.xlsx" .)

sqlite3 "$temporary_root/legacy/collection.anki2" < "$source_root/legacy.sql"
cp "$source_root/media-map.json" "$temporary_root/legacy/media"
(cd "$temporary_root/legacy" && zip -q "$fixture_root/legacy.apkg" collection.anki2 media)

sqlite3 "$temporary_root/modern/collection.sqlite" < "$source_root/modern.sql"
zstd -q -f "$temporary_root/modern/collection.sqlite" -o "$temporary_root/modern/collection.anki21b"
cp "$source_root/media-map.json" "$temporary_root/modern/media"
xxd -r -p "$source_root/package-meta.hex" "$temporary_root/modern/meta"
(cd "$temporary_root/modern" && zip -q "$fixture_root/modern.apkg" collection.anki21b media meta)

cp "$temporary_root/modern/collection.anki21b" "$temporary_root/unsupported/collection.anki21b"
xxd -r -p "$source_root/unsupported-package-meta.hex" "$temporary_root/unsupported/meta"
(cd "$temporary_root/unsupported" && zip -q "$fixture_root/unsupported-version.apkg" collection.anki21b meta)

cp "$temporary_root/modern/collection.anki21b" "$temporary_root/meta-less-modern/collection.anki21b"
(cd "$temporary_root/meta-less-modern" && zip -q "$fixture_root/meta-less-modern.apkg" collection.anki21b)

sqlite3 "$temporary_root/oversized/collection.anki2" < "$source_root/oversized.sql"
(cd "$temporary_root/oversized" && zip -q "$fixture_root/oversized.apkg" collection.anki2)

cp "$source_root/bad-collection.bin" "$temporary_root/malformed/collection.anki2"
(cd "$temporary_root/malformed" && zip -q "$fixture_root/malformed-sqlite.apkg" collection.anki2)

cp "$source_root/no-collection.txt" "$temporary_root/missing/README.txt"
(cd "$temporary_root/missing" && zip -q "$fixture_root/missing-collection.apkg" README.txt)

cp "$source_root/quoted.csv" "$fixture_root/quoted.csv"
iconv -f UTF-8 -t UTF-16 "$source_root/utf16.tsv" > "$fixture_root/utf16.tsv"
cp "$source_root/headerless.txt" "$fixture_root/headerless.txt"

echo "Generated deterministic fixtures in $fixture_root"
