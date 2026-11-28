#!/bin/sh
# Headless test of config/Common/LongExposure.js + the long rung readout (sp047 T4). No camera.
cd "$(dirname "$0")" || exit 1
QT_QPA_PLATFORM=offscreen exec /usr/lib/qt6/bin/qmltestrunner -input test-long-exposure.qml
