# The knot as a simulator: cmake -B build && cmake --build build && ./build/boardglass-knot --size 466x466 --round
# On a board: see esp32/README.md
cmake_minimum_required(VERSION 3.16)
project(boardglass_knot C)
set(CMAKE_C_STANDARD 11)
if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release)
endif()
set(BG ${CMAKE_CURRENT_LIST_DIR}/../../firmware/boardglass)
add_executable(boardglass-knot simulator.c knot.c ${BG}/src/boardglass.c ${BG}/src/boardglass_posix.c)
target_include_directories(boardglass-knot PRIVATE ${BG}/include)
target_compile_options(boardglass-knot PRIVATE -Wall -Wextra -Werror)
target_link_libraries(boardglass-knot m)
