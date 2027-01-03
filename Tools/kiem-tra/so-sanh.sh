#!/bin/bash
# So G-code của mã đang sửa với một commit cũ, trên các file SVG thật.
#   Tools/kiem-tra/so-sanh.sh <commit cũ> file1.svg [file2.svg …]
# Dùng khi sửa phần sinh G-code: hình khắc phải y hệt (ĐẠT), chỉ thời gian được thay đổi.
# Nếu cố ý đổi hình / công suất / tốc độ thì kết quả SAI là đúng như mong đợi.
set -e
REF="$1"; shift
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; HERE="$ROOT/Tools/kiem-tra"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T"/{cu,moi,g-cu,g-moi}
git -C "$ROOT" archive "$REF" Sources/LaserDa | tar -x -C "$T/cu"
cp -R "$ROOT/Sources" "$T/moi/"
build() {
  rm -f "$T/$1/Sources/LaserDa/"{LaserDaApp,ContentView,MainWindow,AdvancedViews,Theme}.swift
  swiftc -O -parse-as-library -o "$T/kt-$1" "$T/$1/Sources/LaserDa/"*.swift "$HERE/MoPhong.swift" "$HERE/KiemTra.swift" 2>&1 | grep "error:" || true
}
build cu & build moi & wait
"$T/kt-cu" "$T/g-cu" "$@" > "$T/cu.txt" & "$T/kt-moi" "$T/g-moi" "$@" > "$T/moi.txt" & wait
echo "=== CŨ ($REF)"; cat "$T/cu.txt"; echo "=== MỚI"; cat "$T/moi.txt"
echo "=== So các đoạn được đốt"; python3 -I "$HERE/so_doan_dot.py" "$T/g-cu" "$T/g-moi"
