#!/usr/bin/env bash
# The venue bake in one command (openspec/changes/small-tables-in-venues task 6.1):
#   tools/boardgen/venue_bake.sh <out dir> [foundry_vault watchmans_inn] [samples] [size]
# Step 1: Godot exports each venue's parts and lights (venue_bake_export.gd). Step 2: Blender 5.1.2 (pinned) bakes one lightmap atlas
# per venue (venue_bake.py). Each step runs capped in its own memory scope; the result artefact is <out>/<kind>_bake.json.
# GPU heavy: never while another heavy run owns the GPU (the project's day/night rule).
set -euo pipefail
out=$(realpath -m "$1"); shift || true
kinds=${1:-"foundry_vault watchmans_inn"}
samples=${2:-256}
size=${3:-2048}
godot=${GODOT:-$HOME/bin/godot}
blender=${BLENDER:-$HOME/.local/bin/blender}
repo=$(cd "$(dirname "$0")/../.." && pwd)
mkdir -p "$out"
for kind in $kinds; do
	# a real display: a headless (dummy) renderer keeps no MultiMesh instance transforms, every merged part would collapse to the origin
	DISPLAY=${DISPLAY:-:0} systemd-run --user --scope -p MemoryMax=12G timeout -k 10 300 "$godot" --path "$repo" -s "$repo/tools/boardgen/venue_bake_export.gd" -- "$out" "$kind" > "$out/${kind}_export.log" 2>&1
	grep -q "VBAKE_EXPORT_DONE" "$out/${kind}_export.log" || { echo "export failed: $out/${kind}_export.log"; exit 1; }
	systemd-run --user --scope -p MemoryMax=12G timeout -k 10 1800 "$blender" -b --factory-startup -P "$repo/tools/boardgen/venue_bake.py" -- \
		"$out/${kind}_room.glb" "$out/${kind}_lights.json" "$out" "$samples" "$size" > "$out/${kind}_bake.log" 2>&1
	[ -f "$out/${kind}_bake.json" ] || { echo "bake failed: $out/${kind}_bake.log"; exit 1; }
	echo "baked $kind: $out/${kind}_lightmap.exr $out/${kind}_baked.glb"
done
# Step 3: the shipped lightmap. The float EXR (about 50 MB) is imported by Godot as an HDR BC6H .ctex with mipmaps (5.6 MB at 2048 px,
# 1.4 MB at LIGHTMAP_PX=1024) into a scratch folder the project imports; never committed.
scratch="$repo/venue_sets_scratch"
mkdir -p "$scratch"
echo '*' > "$scratch/.gitignore"
for kind in $kinds; do
	cp "$out/${kind}_lightmap.exr" "$scratch/"
	printf '[remap]\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\ncompress/mode=2\ncompress/hdr_compression=2\nmipmaps/generate=true\nprocess/size_limit=%s\n' "${LIGHTMAP_PX:-2048}" > "$scratch/${kind}_lightmap.exr.import"
done
systemd-run --user --scope -p MemoryMax=12G timeout -k 10 600 "$godot" --headless --path "$repo" --import > "$out/lightmap_import.log" 2>&1
for kind in $kinds; do
	ctex=$(ls "$repo"/.godot/imported/${kind}_lightmap.exr-*.bptc.ctex 2>/dev/null | head -1)
	[ -n "$ctex" ] || { echo "lightmap import failed: $out/lightmap_import.log"; exit 1; }
	cp "$ctex" "$out/${kind}_lightmap.ctex"
	echo "shipped $kind: lightmap $(stat -c %s "$out/${kind}_lightmap.ctex") bytes, baked mesh $(stat -c %s "$out/${kind}_baked.glb") bytes"
done
rm -rf "$scratch"
