#!/bin/sh
# QtWebEngine GPU acceleration tuning for Samsung Exynos Mali-T760 (ported from herolte/gracerlte)
GPU_FEATURES="--enable-gpu-rasterization"
MEDIA_FEATURES="--enable-features=OverlayScrollbar"
export QTWEBENGINE_CHROMIUM_FLAGS="$GPU_FEATURES $MEDIA_FEATURES"
