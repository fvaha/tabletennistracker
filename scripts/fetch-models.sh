#!/usr/bin/env bash
# Skida ONNX modele (loptica, reket) i MediaPipe pose model u web/models/.
set -euo pipefail
cd "$(dirname "$0")/../web"
mkdir -p models
base="https://tt.vaha.net/models"
for f in ball.w8.bin ball.f16.json ball.f16.bin ball.f32.json ball.f32.bin bat.w8.bin bat.f16.json bat.f16.bin bat.f32.json bat.f32.bin pose_landmarker_full.task; do
  echo "models/$f"
  curl -fL --retry 3 -o "models/$f" "$base/$f"
done
