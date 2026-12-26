# Sourced by the build and session tests from the project root.
for source in Vendor/liblc3/src/*.c; do
    clang -arch "$(uname -m)" -mmacosx-version-min=15.0 -O2 -ffast-math -I Vendor/liblc3/include -c "$source" -o "$tmp/$(basename "$source" .c).o"
done
libtool -static -o "$tmp/liblc3.a" "$tmp"/*.o
