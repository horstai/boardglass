# An ESP-IDF component. BOARDGLASS_ENABLED=0 takes all of it out of a release, for instance with
# idf_build_set_property(COMPILE_DEFINITIONS BOARDGLASS_ENABLED=0 APPEND) in the project's CMakeLists.txt.
idf_component_register(SRCS src/boardglass.c src/boardglass_esp_idf.c INCLUDE_DIRS include REQUIRES esp_timer driver vfs)
# With LVGL, whether it came from the registry or as a folder. Without it the rest still works.
idf_build_get_property(components BUILD_COMPONENTS)
foreach(name lvgl lvgl__lvgl)
    if(name IN_LIST components)
        idf_component_get_property(lvgl ${name} COMPONENT_LIB)
        target_sources(${COMPONENT_LIB} PRIVATE src/boardglass_lvgl.c)
        target_link_libraries(${COMPONENT_LIB} PUBLIC ${lvgl})
        break()
    endif()
endforeach()
