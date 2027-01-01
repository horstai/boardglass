idf_component_register(SRCS main.c ../../knot.c INCLUDE_DIRS ../.. PRIV_REQUIRES boardglass esp_lcd esp_driver_spi esp_driver_i2c esp_driver_gpio esp_timer)
target_compile_options(${COMPONENT_LIB} PRIVATE -O3 -ffast-math)
