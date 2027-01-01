# The knot on a Waveshare ESP32-S3-Touch-AMOLED-1.75: . $IDF_PATH/export.sh && idf.py build flash
cmake_minimum_required(VERSION 3.16)
set(EXTRA_COMPONENT_DIRS ../../../firmware)
set(COMPONENTS main)
include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(boardglass_knot)
